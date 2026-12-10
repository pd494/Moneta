import type { Migration } from "../user-do";
import type { JsonObject } from "./google-wire";

export const FAKE_GRAPH_MIGRATIONS: readonly Migration[] = [
  {
    version: 3,
    statements: [
      `CREATE TABLE graph_state (
         id INTEGER PRIMARY KEY CHECK (id = 1),
         cursor INTEGER NOT NULL,
         owner TEXT NOT NULL,
         default_calendar TEXT NOT NULL
       )`,
      `CREATE TABLE graph_calendars (id TEXT PRIMARY KEY, body TEXT NOT NULL)`,
      `CREATE TABLE graph_events (
         id TEXT PRIMARY KEY,
         calendar_id TEXT NOT NULL,
         body TEXT NOT NULL,
         version INTEGER NOT NULL,
         deleted INTEGER NOT NULL DEFAULT 0,
         master_id TEXT,
         transaction_id TEXT UNIQUE
       )`,
      `CREATE INDEX graph_events_by_version ON graph_events (calendar_id, version)`,
      `CREATE TABLE graph_subscriptions (
         id TEXT PRIMARY KEY,
         calendar_id TEXT NOT NULL,
         body TEXT NOT NULL,
         expires_at INTEGER NOT NULL
       )`,
    ],
  },
];

export interface StoredEvent {
  id: string;
  calendarId: string;
  body: JsonObject;
  version: number;
  deleted: boolean;
  masterId: string | undefined;
}

export interface StoredSubscription {
  id: string;
  calendarId: string;
  body: JsonObject;
  expiresAt: number;
}

type EventRow = { id: string; calendar_id: string; body: string; version: number; deleted: number; master_id: string | null };
type SubscriptionRow = { id: string; calendar_id: string; body: string; expires_at: number };
type BodyRow = { body: string };

function readEvent(row: EventRow): StoredEvent {
  return {
    id: row.id,
    calendarId: row.calendar_id,
    body: JSON.parse(row.body) as JsonObject,
    version: row.version,
    deleted: row.deleted === 1,
    masterId: row.master_id ?? undefined,
  };
}

function readSubscription(row: SubscriptionRow): StoredSubscription {
  return { id: row.id, calendarId: row.calendar_id, body: JSON.parse(row.body) as JsonObject, expiresAt: row.expires_at };
}

export class GraphStore {
  private readonly sql: SqlStorage;

  constructor(storage: DurableObjectStorage) {
    this.sql = storage.sql;
  }

  isSeeded(): boolean {
    return this.sql.exec("SELECT id FROM graph_state").toArray().length > 0;
  }

  seed(owner: string, defaultCalendar: string): void {
    this.sql.exec("INSERT INTO graph_state (id, cursor, owner, default_calendar) VALUES (1, 0, ?, ?)", owner, defaultCalendar);
  }

  owner(): string {
    return this.sql.exec<{ owner: string }>("SELECT owner FROM graph_state").one().owner;
  }

  defaultCalendar(): string {
    return this.sql.exec<{ default_calendar: string }>("SELECT default_calendar FROM graph_state").one().default_calendar;
  }

  cursor(): number {
    return this.sql.exec<{ cursor: number }>("SELECT cursor FROM graph_state").one().cursor;
  }

  bump(): number {
    return this.sql.exec<{ cursor: number }>("UPDATE graph_state SET cursor = cursor + 1 RETURNING cursor").one().cursor;
  }

  calendars(): JsonObject[] {
    return this.sql.exec<BodyRow>("SELECT body FROM graph_calendars ORDER BY rowid").toArray().map((row) => JSON.parse(row.body) as JsonObject);
  }

  calendar(id: string): JsonObject | undefined {
    const row = this.sql.exec<BodyRow>("SELECT body FROM graph_calendars WHERE id = ?", id).toArray()[0];
    return row === undefined ? undefined : (JSON.parse(row.body) as JsonObject);
  }

  saveCalendar(body: JsonObject): void {
    this.sql.exec("INSERT OR REPLACE INTO graph_calendars (id, body) VALUES (?, ?)", String(body["id"]), JSON.stringify(body));
  }

  event(id: string): StoredEvent | undefined {
    const row = this.sql.exec<EventRow>("SELECT * FROM graph_events WHERE id = ?", id).toArray()[0];
    return row === undefined ? undefined : readEvent(row);
  }

  eventByTransaction(transactionId: string): StoredEvent | undefined {
    const row = this.sql.exec<EventRow>("SELECT * FROM graph_events WHERE transaction_id = ?", transactionId).toArray()[0];
    return row === undefined ? undefined : readEvent(row);
  }

  eventsChanged(calendarId: string, afterVersion: number, upToVersion: number): StoredEvent[] {
    const query = "SELECT * FROM graph_events WHERE calendar_id = ? AND version > ? AND version <= ? ORDER BY version, id";
    return this.sql.exec<EventRow>(query, calendarId, afterVersion, upToVersion).toArray().map(readEvent);
  }

  exceptionsOf(masterId: string): StoredEvent[] {
    return this.sql.exec<EventRow>("SELECT * FROM graph_events WHERE master_id = ? AND deleted = 0", masterId).toArray().map(readEvent);
  }

  saveEvent(stored: StoredEvent): void {
    const transactionId = typeof stored.body["transactionId"] === "string" ? stored.body["transactionId"] : null;
    this.sql.exec(
      "INSERT OR REPLACE INTO graph_events (id, calendar_id, body, version, deleted, master_id, transaction_id) VALUES (?, ?, ?, ?, ?, ?, ?)",
      stored.id,
      stored.calendarId,
      JSON.stringify(stored.body),
      stored.version,
      stored.deleted ? 1 : 0,
      stored.masterId ?? null,
      transactionId,
    );
  }

  subscription(id: string): StoredSubscription | undefined {
    const row = this.sql.exec<SubscriptionRow>("SELECT * FROM graph_subscriptions WHERE id = ?", id).toArray()[0];
    return row === undefined ? undefined : readSubscription(row);
  }

  liveSubscriptions(calendarId: string, now: number): StoredSubscription[] {
    const query = "SELECT * FROM graph_subscriptions WHERE calendar_id = ? AND expires_at > ?";
    return this.sql.exec<SubscriptionRow>(query, calendarId, now).toArray().map(readSubscription);
  }

  saveSubscription(stored: StoredSubscription): void {
    this.sql.exec(
      "INSERT OR REPLACE INTO graph_subscriptions (id, calendar_id, body, expires_at) VALUES (?, ?, ?, ?)",
      stored.id,
      stored.calendarId,
      JSON.stringify(stored.body),
      stored.expiresAt,
    );
  }

  deleteSubscription(id: string): boolean {
    return this.sql.exec("DELETE FROM graph_subscriptions WHERE id = ? RETURNING id", id).toArray().length > 0;
  }
}
