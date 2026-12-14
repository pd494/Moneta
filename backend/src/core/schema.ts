import { ACCOUNT_KINDS, ACCOUNT_STATUSES, DEVICE_ENVIRONMENTS } from "./protocol";

const sqlList = (values: readonly string[]) => values.map((value) => `'${value}'`).join(", ");

export const SCHEMA: readonly string[] = [
  "CREATE TABLE IF NOT EXISTS user (id INTEGER PRIMARY KEY CHECK (id = 1), user_key TEXT NOT NULL, identity TEXT NOT NULL, created_at INTEGER NOT NULL)",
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
     id TEXT PRIMARY KEY, kind TEXT NOT NULL, email TEXT NOT NULL, refresh_ciphertext BLOB NOT NULL, refresh_iv BLOB NOT NULL, created_at INTEGER NOT NULL, code_hash BLOB)`,
  "CREATE TABLE IF NOT EXISTS link_tickets (secret_hash BLOB PRIMARY KEY, purpose TEXT NOT NULL, expires_at INTEGER NOT NULL, challenge TEXT)",
  `CREATE TABLE IF NOT EXISTS jobs (
     id TEXT PRIMARY KEY, kind TEXT NOT NULL, run_at INTEGER NOT NULL, payload TEXT NOT NULL,
     attempts INTEGER NOT NULL DEFAULT 0, version INTEGER NOT NULL DEFAULT 0)`,
  "CREATE INDEX IF NOT EXISTS jobs_by_run_at ON jobs (run_at)",
  `CREATE TABLE IF NOT EXISTS channels (
     id TEXT PRIMARY KEY, account_id TEXT NOT NULL, kind TEXT NOT NULL CHECK (kind IN ('list', 'events')), calendar TEXT,
     resource_id TEXT NOT NULL, expires_at INTEGER NOT NULL, CHECK ((kind = 'events') = (calendar IS NOT NULL)))`,
  "CREATE UNIQUE INDEX IF NOT EXISTS channels_by_target ON channels (account_id, kind, COALESCE(calendar, ''))",
  `CREATE TABLE IF NOT EXISTS graph_subscriptions (
     id TEXT PRIMARY KEY, account_id TEXT NOT NULL, calendar TEXT NOT NULL, expires_at INTEGER NOT NULL, UNIQUE (account_id, calendar))`,
  `CREATE TABLE IF NOT EXISTS devices (
     token TEXT PRIMARY KEY, session_id TEXT NOT NULL, environment TEXT NOT NULL CHECK (environment IN (${sqlList(DEVICE_ENVIRONMENTS)})),
     bundle_id TEXT NOT NULL, last_pushed_at INTEGER NOT NULL DEFAULT 0)`,
];
