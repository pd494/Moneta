import type { ChangesResponse, PatchAck, RecordKind, RecordPatch, Seq, SocketMessage, StoredRecord } from "../core/protocol";

const PAGE_SIZE = 100;
const FIRST_PULL: Seq = 0 as Seq;
export const APPLIED_PATCH_RETENTION_MS = 30 * 24 * 60 * 60 * 1000;

type Row = { kind: RecordKind; id: string; body: string; seq: Seq; deleted_at: number | null };

export class Records {
  constructor(
    private readonly storage: DurableObjectStorage,
    private readonly broadcast: (message: SocketMessage, writerSession: string) => void,
  ) {}

  apply(patches: readonly RecordPatch[], now: number, writerSession: string): PatchAck[] {
    const before = this.currentSeq();
    const acks = this.storage.transactionSync(() => patches.map((patch) => ({ patchId: patch.patchId, seq: this.applyOne(patch, now) })));
    const records = this.rowsAfter(before);
    if (records.length > 0) this.broadcast({ type: "records", seq: this.currentSeq(), records }, writerSession);
    return acks;
  }

  currentSeq(): Seq {
    return this.storage.sql.exec<{ seq: Seq }>("SELECT seq FROM record_meta").one().seq;
  }

  since(since: Seq): ChangesResponse {
    const page = this.rowsAfter(since, PAGE_SIZE + 1);
    const records = page.slice(0, PAGE_SIZE);
    const last = records.at(-1);
    if (page.length > PAGE_SIZE && last !== undefined) return { seq: last.seq, records, more: true };
    return { seq: this.currentSeq(), records, more: false };
  }

  forgetAppliedPatches(now: number): void {
    this.storage.sql.exec("DELETE FROM applied_patches WHERE applied_at < ?", now - APPLIED_PATCH_RETENTION_MS);
  }

  private rowsAfter(since: Seq, limit?: number): StoredRecord[] {
    const conditions = since === FIRST_PULL ? "seq > ? AND deleted_at IS NULL" : "seq > ?";
    const query = `SELECT kind, id, body, seq, deleted_at FROM records WHERE ${conditions} ORDER BY seq`;
    const rows = limit === undefined ? this.storage.sql.exec<Row>(query, since) : this.storage.sql.exec<Row>(`${query} LIMIT ?`, since, limit);
    return rows.toArray().map((row) => ({ kind: row.kind, id: row.id, body: JSON.parse(row.body), seq: row.seq, deletedAt: row.deleted_at }));
  }

  private applyOne(patch: RecordPatch, now: number): Seq {
    const { sql } = this.storage;
    const applied = sql.exec<{ seq: Seq }>("SELECT seq FROM applied_patches WHERE patch_id = ?", patch.patchId).toArray()[0];
    if (applied !== undefined) return applied.seq;

    const existing = sql.exec<Row>("SELECT body, seq, deleted_at FROM records WHERE kind = ? AND id = ?", patch.kind, patch.id).toArray()[0];
    if (existing !== undefined && existing.deleted_at !== null) return this.remember(patch.patchId, existing.seq, now);

    const seq = sql.exec<{ seq: Seq }>("UPDATE record_meta SET seq = seq + 1 RETURNING seq").one().seq;
    const deleted = "delete" in patch;
    const body = deleted ? {} : { ...(existing === undefined ? {} : JSON.parse(existing.body)), ...patch.set };
    sql.exec(
      `INSERT INTO records (kind, id, body, seq, deleted_at) VALUES (?, ?, ?, ?, ?)
       ON CONFLICT (kind, id) DO UPDATE SET body = excluded.body, seq = excluded.seq, deleted_at = excluded.deleted_at`,
      patch.kind,
      patch.id,
      JSON.stringify(body),
      seq,
      deleted ? now : null,
    );
    return this.remember(patch.patchId, seq, now);
  }

  private remember(patchId: string, seq: Seq, now: number): Seq {
    this.storage.sql.exec("INSERT INTO applied_patches (patch_id, seq, applied_at) VALUES (?, ?, ?)", patchId, seq, now);
    return seq;
  }
}
