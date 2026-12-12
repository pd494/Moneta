import { DurableObject, RpcTarget } from "cloudflare:workers";
import type { Env } from "./worker";
import { Records } from "../sync/todo-records";
import {
  formatSessionToken,
  hashSecret,
  newSessionSecret,
  parseSessionToken,
  type Identity,
  type PatchAck,
  type RecordPatch,
  type Seq,
  type SocketMessage,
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
    version: 2,
    statements: [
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
  { version: 16, statements: ["ALTER TABLE record_meta DROP COLUMN tombstone_floor"] },
];

const DAY_MS = 24 * 60 * 60 * 1000;
const SESSION_IDLE_MS = 90 * DAY_MS;
const POLICY_VIOLATION = 1008;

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
  private readonly records: Records;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.records = new Records(ctx.storage, (message) => this.broadcast(message));
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("ping", "pong"));
    if (this.hasUserTable()) runMigrations(ctx.storage);
  }

  async signIn(userKey: UserKey, identity: Identity): Promise<string> {
    this.register(userKey, identity);
    return this.startSession();
  }

  async authenticate(secret: string): Promise<AuthedUser | null> {
    const session = await this.profileFor(secret);
    if (session === null) return null;
    return new AuthedUser(session.profile, this.records, () => this.deleteSession(session.id), () => this.deleteAllSessions());
  }

  override async fetch(request: Request): Promise<Response> {
    const token = parseSessionToken(request.headers.get("authorization"));
    const session = token.ok ? await this.profileFor(token.value.secret) : null;
    if (session === null) return Response.json({ error: "invalid session" }, { status: 401 });
    const { 0: client, 1: server } = new WebSocketPair();
    this.ctx.acceptWebSocket(server, [session.id]);
    server.send(JSON.stringify({ type: "hello", seq: this.records.currentSeq() }));
    return new Response(null, { status: 101, webSocket: client });
  }

  broadcast(message: SocketMessage): void {
    const payload = JSON.stringify(message);
    for (const socket of this.ctx.getWebSockets()) socket.send(payload);
  }

  override webSocketMessage(socket: WebSocket): void {
    socket.close(POLICY_VIOLATION, "clients send only pings");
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
    this.closeSockets(this.sql.exec<{ id: string }>("DELETE FROM sessions WHERE id = ? RETURNING id", id));
  }

  private deleteAllSessions(): void {
    this.closeSockets(this.sql.exec<{ id: string }>("DELETE FROM sessions RETURNING id"));
  }

  private closeSockets(endedSessions: Iterable<{ id: string }>): void {
    for (const { id } of endedSessions) {
      for (const socket of this.ctx.getWebSockets(id)) socket.close(POLICY_VIOLATION, "session ended");
    }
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
    private readonly records: Records,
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

  applyPatches(patches: RecordPatch[]): PatchAck[] {
    return this.records.apply(patches, Date.now());
  }

  changesSince(since: Seq): string {
    return JSON.stringify(this.records.since(since));
  }
}
