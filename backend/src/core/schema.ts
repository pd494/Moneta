import { customType, integer, primaryKey, sqliteTable, text } from "drizzle-orm/sqlite-core";
import type { JobKind } from "./job-scheduler";
import {
  ACCOUNT_KINDS,
  ACCOUNT_STATUSES,
  DEVICE_ENVIRONMENTS,
  type AccountId,
  type ChannelId,
  type DeviceToken,
  type RecordBody,
  type RecordKind,
  type SessionId,
  type SubscriptionId,
  type UserKey,
} from "./protocol";

export const SINGLE_USER_ID = 1;
const CHANNEL_KINDS = ["list", "events"] as const;

const bytes = customType<{ data: ArrayBuffer; driverData: ArrayBuffer }>({ dataType: () => "blob" });

export const user = sqliteTable("user", { id: integer().primaryKey(), userKey: text().$type<UserKey>().notNull(), identity: text().notNull(), createdAt: integer().notNull() });

export const sessions = sqliteTable("sessions", {
  id: text().$type<SessionId>().primaryKey(),
  secretHash: bytes().notNull().unique(),
  createdAt: integer().notNull(),
  lastUsedAt: integer().notNull().default(0),
});

export const records = sqliteTable(
  "records",
  {
    kind: text().$type<RecordKind>().notNull(),
    id: text().notNull(),
    body: text({ mode: "json" }).$type<RecordBody>().notNull(),
    seq: integer().notNull(),
    deletedAt: integer(),
  },
  (table) => [primaryKey({ columns: [table.kind, table.id] })],
);

export const appliedPatches = sqliteTable("applied_patches", { patchId: text().primaryKey(), seq: integer().notNull(), appliedAt: integer().notNull().default(0) });

export const accounts = sqliteTable("accounts", {
  id: text().$type<AccountId>().primaryKey(),
  kind: text({ enum: ACCOUNT_KINDS }).notNull(),
  email: text().notNull(),
  status: text({ enum: ACCOUNT_STATUSES }).notNull(),
  refreshCiphertext: bytes().notNull(),
  refreshIv: bytes().notNull(),
  accessToken: text(),
  accessExpiresAt: integer(),
  createdAt: integer().notNull(),
});

export const pendingAccounts = sqliteTable("pending_accounts", {
  id: text().$type<AccountId>().primaryKey(),
  kind: text({ enum: ACCOUNT_KINDS }).notNull(),
  email: text().notNull(),
  refreshCiphertext: bytes().notNull(),
  refreshIv: bytes().notNull(),
  createdAt: integer().notNull(),
  codeHash: bytes().notNull(),
});

export const linkTickets = sqliteTable("link_tickets", { secretHash: bytes().primaryKey(), purpose: text().notNull(), expiresAt: integer().notNull(), challenge: text() });

export const jobs = sqliteTable("jobs", {
  id: text().primaryKey(),
  kind: text().$type<JobKind>().notNull(),
  runAt: integer().notNull(),
  payload: text({ mode: "json" }).$type<unknown>().notNull(),
  attempts: integer().notNull().default(0),
  version: integer().notNull().default(0),
});

export const channels = sqliteTable("channels", {
  id: text().$type<ChannelId>().primaryKey(),
  accountId: text().$type<AccountId>().notNull(),
  kind: text({ enum: CHANNEL_KINDS }).notNull(),
  calendar: text(),
  resourceId: text().notNull(),
  expiresAt: integer().notNull(),
});

export const graphSubscriptions = sqliteTable("graph_subscriptions", {
  id: text().$type<SubscriptionId>().primaryKey(),
  accountId: text().$type<AccountId>().notNull(),
  calendar: text().notNull(),
  expiresAt: integer().notNull(),
});

export const devices = sqliteTable("devices", {
  token: text().$type<DeviceToken>().primaryKey(),
  sessionId: text().$type<SessionId>().notNull(),
  environment: text({ enum: DEVICE_ENVIRONMENTS }).notNull(),
  bundleId: text().notNull(),
  lastPushedAt: integer().notNull().default(0),
});

const sqlList = (values: readonly string[]) => values.map((value) => `'${value}'`).join(", ");

export const SCHEMA: readonly string[] = [
  `CREATE TABLE IF NOT EXISTS user (id INTEGER PRIMARY KEY CHECK (id = ${SINGLE_USER_ID}), user_key TEXT NOT NULL, identity TEXT NOT NULL, created_at INTEGER NOT NULL)`,
  `CREATE TABLE IF NOT EXISTS sessions (
     id TEXT PRIMARY KEY, secret_hash BLOB NOT NULL UNIQUE, created_at INTEGER NOT NULL, last_used_at INTEGER NOT NULL DEFAULT 0)`,
  `CREATE TABLE IF NOT EXISTS records (
     kind TEXT NOT NULL, id TEXT NOT NULL, body TEXT NOT NULL, seq INTEGER NOT NULL, deleted_at INTEGER, PRIMARY KEY (kind, id))`,
  "CREATE INDEX IF NOT EXISTS records_by_seq ON records (seq)",
  "CREATE TABLE IF NOT EXISTS applied_patches (patch_id TEXT PRIMARY KEY, seq INTEGER NOT NULL, applied_at INTEGER NOT NULL DEFAULT 0)",
  `CREATE TABLE IF NOT EXISTS accounts (
     id TEXT PRIMARY KEY,
     kind TEXT NOT NULL CHECK (kind IN (${sqlList(ACCOUNT_KINDS)})),
     email TEXT NOT NULL,
     status TEXT NOT NULL CHECK (status IN (${sqlList(ACCOUNT_STATUSES)})),
     refresh_ciphertext BLOB NOT NULL, refresh_iv BLOB NOT NULL, access_token TEXT, access_expires_at INTEGER, created_at INTEGER NOT NULL,
     CHECK ((access_token IS NULL) = (access_expires_at IS NULL)))`,
  `CREATE TABLE IF NOT EXISTS pending_accounts (
     id TEXT PRIMARY KEY, kind TEXT NOT NULL, email TEXT NOT NULL, refresh_ciphertext BLOB NOT NULL, refresh_iv BLOB NOT NULL, created_at INTEGER NOT NULL, code_hash BLOB NOT NULL)`,
  "CREATE TABLE IF NOT EXISTS link_tickets (secret_hash BLOB PRIMARY KEY, purpose TEXT NOT NULL, expires_at INTEGER NOT NULL, challenge TEXT)",
  `CREATE TABLE IF NOT EXISTS jobs (
     id TEXT PRIMARY KEY, kind TEXT NOT NULL, run_at INTEGER NOT NULL, payload TEXT NOT NULL,
     attempts INTEGER NOT NULL DEFAULT 0, version INTEGER NOT NULL DEFAULT 0)`,
  "CREATE INDEX IF NOT EXISTS jobs_by_run_at ON jobs (run_at)",
  `CREATE TABLE IF NOT EXISTS channels (
     id TEXT PRIMARY KEY, account_id TEXT NOT NULL, kind TEXT NOT NULL CHECK (kind IN (${sqlList(CHANNEL_KINDS)})), calendar TEXT,
     resource_id TEXT NOT NULL, expires_at INTEGER NOT NULL, CHECK ((kind = 'events') = (calendar IS NOT NULL)))`,
  "CREATE UNIQUE INDEX IF NOT EXISTS channels_by_target ON channels (account_id, kind, COALESCE(calendar, ''))",
  `CREATE TABLE IF NOT EXISTS graph_subscriptions (
     id TEXT PRIMARY KEY, account_id TEXT NOT NULL, calendar TEXT NOT NULL, expires_at INTEGER NOT NULL, UNIQUE (account_id, calendar))`,
  `CREATE TABLE IF NOT EXISTS devices (
     token TEXT PRIMARY KEY, session_id TEXT NOT NULL, environment TEXT NOT NULL CHECK (environment IN (${sqlList(DEVICE_ENVIRONMENTS)})),
     bundle_id TEXT NOT NULL, last_pushed_at INTEGER NOT NULL DEFAULT 0)`,
];
