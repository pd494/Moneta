import {
  isJsonObject,
  parseStoredRecord,
  type ChangesResponse,
  type Json,
  type PatchAck,
  type PatchId,
  type RecordChanges,
  type RecordKind,
  type RecordPatch,
  type Seq,
  type StoredRecord,
} from "./protocol";

export type FieldCheck = (value: Json) => boolean;
export type FieldSchema = Readonly<Record<string, FieldCheck>>;

const CIVIL_DAY_PATTERN = /^(\d{4})-(\d{2})-(\d{2})$/;
const ORDER_KEY_PATTERN = /^[0-9A-Za-z]{1,64}$/;
const REFERENCE_PATTERN = /^[A-Za-z0-9_.-]{1,128}$/;
const CLOCK_RANGE_PATTERN = /^([01]\d|2[0-3]):[0-5]\d-([01]\d|2[0-3]):[0-5]\d$/;
const WEEKDAYS = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"];
const MAX_RECORDS = 50_000;
const MAX_RANGES_PER_DAY = 10;
const PAGE_SIZE = 100;
const MAX_APPLIED_PATCHES = 10_000;

class RecordLimit extends Error {}

export function isCivilDay(value: string): boolean {
  const match = CIVIL_DAY_PATTERN.exec(value);
  if (match === null) return false;
  const [year, month, day] = [Number(match[1]), Number(match[2]), Number(match[3])];
  const date = new Date(Date.UTC(year, month - 1, day));
  return date.getUTCFullYear() === year && date.getUTCMonth() === month - 1 && date.getUTCDate() === day;
}

function integerBetween(min: number, max: number): FieldCheck {
  return (value) => typeof value === "number" && Number.isInteger(value) && value >= min && value <= max;
}

function text(maxLength: number): FieldCheck {
  return (value) => typeof value === "string" && value.length <= maxLength;
}

function matching(pattern: RegExp): FieldCheck {
  return (value) => typeof value === "string" && pattern.test(value);
}

function oneOf(...options: string[]): FieldCheck {
  return (value) => typeof value === "string" && options.includes(value);
}

function nullable(check: FieldCheck): FieldCheck {
  return (value) => value === null || check(value);
}

function exactObject(fields: FieldSchema): FieldCheck {
  return (value) => {
    if (!isJsonObject(value)) return false;
    const keys = Object.keys(value);
    return keys.length === Object.keys(fields).length && keys.every((key) => Object.hasOwn(fields, key) && fields[key]?.(value[key] ?? null) === true);
  };
}

function anyOf(...checks: FieldCheck[]): FieldCheck {
  return (value) => checks.some((check) => check(value));
}

const isBoolean: FieldCheck = (value) => typeof value === "boolean";
const epochMilliseconds = integerBetween(0, Number.MAX_SAFE_INTEGER);
const reference = matching(REFERENCE_PATTERN);
const orderKey = matching(ORDER_KEY_PATTERN);
const estimateMinutes = nullable(integerBetween(1, 1440));
const due = nullable(
  anyOf(
    exactObject({ day: (value) => typeof value === "string" && isCivilDay(value) }),
    exactObject({ at: epochMilliseconds }),
  ),
);
const repeat = nullable(
  anyOf(
    exactObject({ kind: oneOf("schedule"), rule: text(1000) }),
    exactObject({ kind: oneOf("afterCompletion"), days: integerBetween(1, 3650) }),
  ),
);
const issueSource = nullable(
  exactObject({
    provider: oneOf("github", "linear"),
    ref: text(256),
    url: text(2048),
    title: text(500),
    state: oneOf("open", "closed"),
  }),
);
const workingHours: FieldCheck = (value) =>
  isJsonObject(value) &&
  Object.entries(value).every(
    ([weekday, ranges]) => WEEKDAYS.includes(weekday) && Array.isArray(ranges) && ranges.length <= MAX_RANGES_PER_DAY && ranges.every(matching(CLOCK_RANGE_PATTERN)),
  );

export const recordSchemas: Readonly<Record<RecordKind, FieldSchema>> = {
  todo: {
    title: text(500),
    notes: text(20000),
    listId: reference,
    orderKey,
    due,
    deadline: due,
    estimateMinutes,
    priority: nullable(oneOf("low", "medium", "high")),
    parentId: nullable(reference),
    completedAt: nullable(epochMilliseconds),
    repeat,
    source: issueSource,
  },
  list: { name: text(200), orderKey, archived: isBoolean },
  todoOccurrence: { title: text(500), notes: text(20000), due, estimateMinutes, completedAt: nullable(epochMilliseconds), skipped: isBoolean },
  settings: {
    defaultCalendar: nullable(text(512)),
    defaultLengthMinutes: integerBetween(5, 1440),
    weekStart: integerBetween(0, 6),
    workingHours,
  },
};

type StoredRow = {
  kind: string;
  id: string;
  body: string;
  seq: number;
  deleted_at: number | null;
};

const RECORD_COLUMNS = "kind, id, body, seq, deleted_at";

export const TOMBSTONE_RETENTION_MS = 30 * 24 * 60 * 60 * 1000;

export class Records {
  private readonly sql: SqlStorage;

  constructor(private readonly storage: DurableObjectStorage) {
    this.sql = storage.sql;
  }

  apply(patches: readonly RecordPatch[], now: number): PatchAck[] | null {
    try {
      return this.storage.transactionSync(() => {
        const acks = patches.map((patch) => ({ patchId: patch.patchId, seq: this.applyOne(patch, now) }));
        if (this.count() > MAX_RECORDS) throw new RecordLimit();
        this.sql.exec("DELETE FROM applied_patches WHERE rowid <= (SELECT MAX(rowid) FROM applied_patches) - ?", MAX_APPLIED_PATCHES);
        return acks;
      });
    } catch (error) {
      if (error instanceof RecordLimit) return null;
      throw error;
    }
  }

  private count(): number {
    return this.sql.exec<{ total: number }>("SELECT COUNT(*) AS total FROM records").one().total;
  }

  currentSeq(): Seq {
    return this.sql.exec<{ seq: number }>("SELECT seq FROM record_meta WHERE id = 1").one().seq as Seq;
  }

  changesAfter(since: Seq): RecordChanges {
    return { seq: this.currentSeq(), records: this.rowsAfter(since, -1).map(readRecord) };
  }

  private rowsAfter(since: Seq, limit: number, live = false): StoredRow[] {
    const alive = live ? " AND deleted_at IS NULL" : "";
    return this.sql.exec<StoredRow>(`SELECT ${RECORD_COLUMNS} FROM records WHERE seq > ?${alive} ORDER BY seq LIMIT ?`, since, limit).toArray();
  }

  since(since: Seq, live = false): ChangesResponse {
    const { tombstone_floor: floor } = this.sql.exec<{ tombstone_floor: number }>("SELECT tombstone_floor FROM record_meta WHERE id = 1").one();
    if (!live && since > 0 && since < floor) return { resync: true };
    const rows = this.rowsAfter(since, PAGE_SIZE + 1, live);
    const page = rows.slice(0, PAGE_SIZE);
    const more = rows.length > PAGE_SIZE;
    return { seq: more ? (page[PAGE_SIZE - 1]?.seq as Seq) : this.currentSeq(), records: page.map(readRecord), more };
  }

  collectTombstones(now: number): void {
    const cutoff = now - TOMBSTONE_RETENTION_MS;
    const expired = "FROM records WHERE deleted_at IS NOT NULL AND deleted_at < ?";
    this.storage.transactionSync(() => {
      this.sql.exec("DELETE FROM applied_patches WHERE applied_at < ?", cutoff);
      const { highest } = this.sql.exec<{ highest: number | null }>(`SELECT MAX(seq) AS highest ${expired}`, cutoff).one();
      if (highest === null) return;
      this.sql.exec(`DELETE ${expired}`, cutoff);
      this.sql.exec("UPDATE record_meta SET tombstone_floor = MAX(tombstone_floor, ?) WHERE id = 1", highest);
    });
  }

  private applyOne(patch: RecordPatch, now: number): Seq {
    const applied = this.sql.exec<{ seq: number }>("SELECT seq FROM applied_patches WHERE patch_id = ?", patch.patchId).toArray()[0];
    if (applied !== undefined) return applied.seq as Seq;

    const existing = this.sql.exec<StoredRow>(`SELECT ${RECORD_COLUMNS} FROM records WHERE kind = ? AND id = ?`, patch.kind, patch.id).toArray()[0];
    const current = existing === undefined ? undefined : readRecord(existing);
    if (current !== undefined && current.deletedAt !== null) return this.remember(patch.patchId, current.seq, now);

    const seq = this.sql.exec<{ seq: number }>("UPDATE record_meta SET seq = seq + 1 WHERE id = 1 RETURNING seq").one().seq as Seq;
    const next = "delete" in patch ? { body: {}, deletedAt: now } : { body: { ...current?.body, ...patch.set }, deletedAt: null };
    this.sql.exec(
      `INSERT INTO records (kind, id, body, seq, deleted_at) VALUES (?, ?, ?, ?, ?)
       ON CONFLICT (kind, id) DO UPDATE SET body = excluded.body, seq = excluded.seq, deleted_at = excluded.deleted_at`,
      patch.kind,
      patch.id,
      JSON.stringify(next.body),
      seq,
      next.deletedAt,
    );
    return this.remember(patch.patchId, seq, now);
  }

  private remember(patchId: PatchId, seq: Seq, now: number): Seq {
    this.sql.exec("INSERT INTO applied_patches (patch_id, seq, applied_at) VALUES (?, ?, ?)", patchId, seq, now);
    return seq;
  }
}

function readRecord(row: StoredRow): StoredRecord {
  const parsed = parseStoredRecord(row);
  if (!parsed.ok) throw new Error(parsed.error);
  return parsed.value;
}

export const RECORD_MIGRATION_STATEMENTS: readonly string[] = [
  `CREATE TABLE records (
     kind TEXT NOT NULL,
     id TEXT NOT NULL,
     body TEXT NOT NULL,
     seq INTEGER NOT NULL,
     deleted_at INTEGER,
     PRIMARY KEY (kind, id)
   )`,
  `CREATE INDEX records_by_seq ON records (seq)`,
  `CREATE TABLE applied_patches (
     patch_id TEXT PRIMARY KEY,
     seq INTEGER NOT NULL
   )`,
  `CREATE TABLE record_meta (
     id INTEGER PRIMARY KEY CHECK (id = 1),
     seq INTEGER NOT NULL,
     tombstone_floor INTEGER NOT NULL
   )`,
  `INSERT INTO record_meta (id, seq, tombstone_floor) VALUES (1, 0, 0)`,
];
