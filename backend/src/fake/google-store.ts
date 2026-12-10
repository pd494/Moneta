import type { Migration } from "../user-do";
import type { JsonObject } from "./google-wire";

export const LIST_TARGET = "list";
export const eventsTarget = (calendarId: string) => `events:${calendarId}`;

export const FAKE_GOOGLE_MIGRATIONS: readonly Migration[] = [
  {
    version: 1,
    statements: [
      `CREATE TABLE state (
         id INTEGER PRIMARY KEY CHECK (id = 1),
         cursor INTEGER NOT NULL,
         primary_id TEXT NOT NULL
       )`,
      `CREATE TABLE calendars (
         id TEXT PRIMARY KEY,
         calendar TEXT NOT NULL,
         entry TEXT,
         epoch INTEGER NOT NULL
       )`,
      `CREATE TABLE events (
         calendar_id TEXT NOT NULL,
         id TEXT NOT NULL,
         body TEXT NOT NULL,
         version INTEGER NOT NULL,
         recurring_event_id TEXT,
         PRIMARY KEY (calendar_id, id)
       )`,
      `CREATE INDEX events_by_version ON events (calendar_id, version)`,
      `CREATE TABLE acl (
         calendar_id TEXT NOT NULL,
         id TEXT NOT NULL,
         body TEXT NOT NULL,
         PRIMARY KEY (calendar_id, id)
       )`,
    ],
  },
  {
    version: 2,
    statements: [
      `CREATE TABLE channels (
         id TEXT PRIMARY KEY,
         resource_id TEXT NOT NULL,
         target TEXT NOT NULL,
         address TEXT NOT NULL,
         token TEXT,
         expires_at INTEGER NOT NULL
       )`,
    ],
  },
];

export interface StoredCalendar {
  id: string;
  calendar: JsonObject;
  entry: JsonObject | undefined;
  epoch: number;
}

type CalendarRow = { id: string; calendar: string; entry: string | null; epoch: number };
type BodyRow = { body: string };

function parseBody(row: BodyRow): JsonObject {
  return JSON.parse(row.body) as JsonObject;
}

function parseCalendar(row: CalendarRow): StoredCalendar {
  return {
    id: row.id,
    calendar: JSON.parse(row.calendar) as JsonObject,
    entry: row.entry === null ? undefined : (JSON.parse(row.entry) as JsonObject),
    epoch: row.epoch,
  };
}

export class CalendarStore {
  private readonly sql: SqlStorage;
  private touched = new Set<string>();

  constructor(private readonly storage: DurableObjectStorage) {
    this.sql = storage.sql;
  }

  drainTouched(): ReadonlySet<string> {
    const drained = this.touched;
    this.touched = new Set();
    return drained;
  }

  isSeeded(): boolean {
    return this.sql.exec("SELECT id FROM state").toArray().length > 0;
  }

  seed(primaryId: string): void {
    this.sql.exec("INSERT INTO state (id, cursor, primary_id) VALUES (1, 0, ?)", primaryId);
  }

  cursor(): number {
    return this.sql.exec<{ cursor: number }>("SELECT cursor FROM state").one().cursor;
  }

  bump(): number {
    return this.sql.exec<{ cursor: number }>("UPDATE state SET cursor = cursor + 1 RETURNING cursor").one().cursor;
  }

  primaryId(): string {
    return this.sql.exec<{ primary_id: string }>("SELECT primary_id FROM state").one().primary_id;
  }

  calendar(idOrAlias: string): StoredCalendar | undefined {
    const id = idOrAlias === "primary" ? this.primaryId() : idOrAlias;
    const rows = this.sql.exec<CalendarRow>("SELECT * FROM calendars WHERE id = ?", id).toArray();
    return rows[0] === undefined ? undefined : parseCalendar(rows[0]);
  }

  calendars(): StoredCalendar[] {
    return this.sql.exec<CalendarRow>("SELECT * FROM calendars ORDER BY epoch, id").toArray().map(parseCalendar);
  }

  saveCalendar(stored: StoredCalendar): void {
    const entry = stored.entry === undefined ? null : JSON.stringify(stored.entry);
    this.touched.add(LIST_TARGET);
    this.sql.exec("INSERT OR REPLACE INTO calendars (id, calendar, entry, epoch) VALUES (?, ?, ?, ?)", stored.id, JSON.stringify(stored.calendar), entry, stored.epoch);
  }

  deleteCalendar(id: string): void {
    this.touched.add(LIST_TARGET);
    this.storage.transactionSync(() => {
      this.sql.exec("DELETE FROM calendars WHERE id = ?", id);
      this.sql.exec("DELETE FROM events WHERE calendar_id = ?", id);
      this.sql.exec("DELETE FROM acl WHERE calendar_id = ?", id);
    });
  }

  event(calendarId: string, id: string): JsonObject | undefined {
    const rows = this.sql.exec<BodyRow>("SELECT body FROM events WHERE calendar_id = ? AND id = ?", calendarId, id).toArray();
    return rows[0] === undefined ? undefined : parseBody(rows[0]);
  }

  saveEvent(calendarId: string, body: JsonObject, version: number): void {
    this.touched.add(eventsTarget(calendarId));
    const recurring = typeof body["recurringEventId"] === "string" ? body["recurringEventId"] : null;
    this.sql.exec(
      "INSERT OR REPLACE INTO events (calendar_id, id, body, version, recurring_event_id) VALUES (?, ?, ?, ?, ?)",
      calendarId,
      String(body["id"]),
      JSON.stringify(body),
      version,
      recurring,
    );
  }

  eventsBetween(calendarId: string, afterVersion: number, upToVersion: number): JsonObject[] {
    const query = "SELECT body FROM events WHERE calendar_id = ? AND version > ? AND version <= ? ORDER BY version, id";
    return this.sql.exec<BodyRow>(query, calendarId, afterVersion, upToVersion).toArray().map(parseBody);
  }

  exceptionsOf(calendarId: string, masterId: string): JsonObject[] {
    const query = "SELECT body FROM events WHERE calendar_id = ? AND recurring_event_id = ?";
    return this.sql.exec<BodyRow>(query, calendarId, masterId).toArray().map(parseBody);
  }

  aclRules(calendarId: string): JsonObject[] {
    return this.sql.exec<BodyRow>("SELECT body FROM acl WHERE calendar_id = ? ORDER BY id", calendarId).toArray().map(parseBody);
  }

  aclRule(calendarId: string, id: string): JsonObject | undefined {
    const rows = this.sql.exec<BodyRow>("SELECT body FROM acl WHERE calendar_id = ? AND id = ?", calendarId, id).toArray();
    return rows[0] === undefined ? undefined : parseBody(rows[0]);
  }

  saveAclRule(calendarId: string, body: JsonObject): void {
    this.sql.exec("INSERT OR REPLACE INTO acl (calendar_id, id, body) VALUES (?, ?, ?)", calendarId, String(body["id"]), JSON.stringify(body));
  }

  deleteAclRule(calendarId: string, id: string): void {
    this.sql.exec("DELETE FROM acl WHERE calendar_id = ? AND id = ?", calendarId, id);
  }
}
