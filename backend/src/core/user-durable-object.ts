import { DurableObject, RpcTarget } from "cloudflare:workers";
import type { Env } from "./worker";
import {
  formatSessionToken,
  hashSecret,
  newSessionSecret,
  type Identity,
  type UserKey,
  type UserProfile,
} from "./protocol";

const MIGRATIONS = [
  {
    version: 1,
    statements: [
      `CREATE TABLE user (
         id INTEGER PRIMARY KEY CHECK (id = 1),
         user_key TEXT NOT NULL,
         identity TEXT NOT NULL,
         created_at INTEGER NOT NULL
       )`,
      `CREATE TABLE sessions (
         id TEXT PRIMARY KEY,
         secret_hash BLOB NOT NULL UNIQUE,
         created_at INTEGER NOT NULL
       )`,
    ],
  },
  {
    version: 8,
    statements: [
      `CREATE TABLE issue_links (
         todo_id TEXT PRIMARY KEY,
         account_id TEXT NOT NULL,
         ref TEXT NOT NULL,
         etag TEXT,
         UNIQUE (account_id, ref)
       )`,
    ],
  },
  { version: 10, statements: ["DROP TABLE issue_links"] },
  {
    version: 13,
    statements: ["ALTER TABLE sessions ADD COLUMN last_used_at INTEGER NOT NULL DEFAULT 0", "UPDATE sessions SET last_used_at = unixepoch() * 1000"],
  },
];

const DAY_MS = 24 * 60 * 60 * 1000;
const SESSION_IDLE_MS = 90 * DAY_MS;

export function runMigrations(storage: DurableObjectStorage): void {
  const { sql } = storage;
  sql.exec(`CREATE TABLE IF NOT EXISTS schema_migrations (version INTEGER PRIMARY KEY, applied_at INTEGER NOT NULL)`);
  const applied = new Set(sql.exec<{ version: number }>("SELECT version FROM schema_migrations").toArray().map((row) => row.version));
  for (const migration of MIGRATIONS) {
    if (applied.has(migration.version)) continue;
    storage.transactionSync(() => {
      for (const statement of migration.statements) sql.exec(statement);
      sql.exec("INSERT INTO schema_migrations (version, applied_at) VALUES (?, ?)", migration.version, Date.now());
    });
  }
}

export class UserDO extends DurableObject<Env> {
  private readonly sql: SqlStorage;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    if (this.hasUserTable()) runMigrations(ctx.storage);
  }

  async signIn(userKey: UserKey, identity: Identity): Promise<string> {
    this.register(userKey, identity);
    return this.startSession();
  }

  async authenticate(secret: string): Promise<AuthedUser | null> {
    const session = await this.profileFor(secret);
    if (session === null) return null;
    return new AuthedUser(session.profile, () => this.deleteSession(session.id), () => this.deleteAllSessions());
  }

  private register(userKey: UserKey, identity: Identity): void {
    runMigrations(this.ctx.storage);
    this.sql.exec("INSERT OR IGNORE INTO user (id, user_key, identity, created_at) VALUES (1, ?, ?, ?)", userKey, identity, Date.now());
  }

  private async startSession(): Promise<string> {
    const secret = newSessionSecret();
    const now = Date.now();
    this.sql.exec("INSERT INTO sessions (id, secret_hash, created_at, last_used_at) VALUES (?, ?, ?, ?)", crypto.randomUUID(), await hashSecret(secret), now, now);
    return formatSessionToken({ userKey: this.storedProfile().userKey, secret });
  }

  private hasUserTable(): boolean {
    return this.sql.exec("SELECT 1 FROM sqlite_master WHERE name = 'user'").toArray().length > 0;
  }

  private deleteSession(id: string): void {
    this.sql.exec("DELETE FROM sessions WHERE id = ?", id);
  }

  private deleteAllSessions(): void {
    this.sql.exec("DELETE FROM sessions");
  }

  private async profileFor(secret: string): Promise<{ id: string; profile: UserProfile } | null> {
    if (!this.hasUserTable()) return null;
    const secretHash = await hashSecret(secret);
    const session = this.sql.exec<{ id: string; last_used_at: number }>("SELECT id, last_used_at FROM sessions WHERE secret_hash = ?", secretHash).toArray()[0];
    if (session === undefined) return null;
    const now = Date.now();
    if (now - session.last_used_at > SESSION_IDLE_MS) {
      this.deleteSession(session.id);
      return null;
    }
    if (now - session.last_used_at > DAY_MS) this.sql.exec("UPDATE sessions SET last_used_at = ? WHERE secret_hash = ?", now, secretHash);
    return { id: session.id, profile: this.storedProfile() };
  }

  private storedProfile(): UserProfile {
    const row = this.sql.exec<{ user_key: UserKey; identity: Identity }>("SELECT user_key, identity FROM user WHERE id = 1").one();
    return { userKey: row.user_key, identity: row.identity };
  }
}

export class AuthedUser extends RpcTarget {
  constructor(
    private readonly profile: UserProfile,
    private readonly endSession: () => void,
    private readonly endAllSessions: () => void,
  ) {
    super();
  }

  signOut(): void {
    this.endSession();
  }

  signOutEverywhere(): void {
    this.endAllSessions();
  }

  me(): UserProfile {
    return this.profile;
  }
}
