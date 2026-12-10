import { DurableObject, RpcTarget } from "cloudflare:workers";
import type { Env } from "./worker";
import { Records, RECORD_MIGRATION_STATEMENTS } from "./records";
import { Sockets } from "./sockets";
import {
  formatSessionToken,
  newSessionSecret,
  parseSessionToken,
  parseStoredUser,
  type Identity,
  type MeResponse,
  type PatchAck,
  type RecordPatch,
  type Seq,
  type SocketMessage,
  type UserKey,
} from "./protocol";

export const UNAUTHORIZED_MESSAGE = "unauthorized";

export interface Migration {
  version: number;
  statements: readonly string[];
}

export const MIGRATIONS: readonly Migration[] = [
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
  { version: 2, statements: RECORD_MIGRATION_STATEMENTS },
];

export function runMigrations(storage: DurableObjectStorage, migrations: readonly Migration[] = MIGRATIONS): number[] {
  const { sql } = storage;
  sql.exec(`CREATE TABLE IF NOT EXISTS schema_migrations (version INTEGER PRIMARY KEY, applied_at INTEGER NOT NULL)`);
  const applied = new Set(sql.exec<{ version: number }>("SELECT version FROM schema_migrations").toArray().map((row) => row.version));
  const pending = migrations.filter((migration) => !applied.has(migration.version)).sort((a, b) => a.version - b.version);
  for (const migration of pending) {
    storage.transactionSync(() => {
      for (const statement of migration.statements) sql.exec(statement);
      sql.exec("INSERT INTO schema_migrations (version, applied_at) VALUES (?, ?)", migration.version, Date.now());
    });
  }
  return pending.map((migration) => migration.version);
}

async function hashSecret(secret: string): Promise<ArrayBuffer> {
  return crypto.subtle.digest("SHA-256", new TextEncoder().encode(secret));
}

export class UserDO extends DurableObject<Env> {
  private readonly sql: SqlStorage;
  private readonly records: Records;
  private readonly sockets: Sockets;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.records = new Records(ctx.storage);
    this.sockets = new Sockets(ctx);
    ctx.blockConcurrencyWhile(async () => {
      runMigrations(ctx.storage);
    });
  }

  async signIn(userKey: UserKey, identity: Identity): Promise<string> {
    const secret = newSessionSecret();
    const secretHash = await hashSecret(secret);
    const now = Date.now();
    this.sql.exec("INSERT OR IGNORE INTO user (id, user_key, identity, created_at) VALUES (1, ?, ?, ?)", userKey, identity, now);
    this.sql.exec("INSERT INTO sessions (id, secret_hash, created_at) VALUES (?, ?, ?)", crypto.randomUUID(), secretHash, now);
    return formatSessionToken({ userKey, secret });
  }

  async authenticate(secret: string): Promise<AuthedUser> {
    const profile = await this.profileFor(secret);
    if (profile === null) throw new Error(UNAUTHORIZED_MESSAGE);
    return new AuthedUser(profile, this.records, this.sockets);
  }

  override async fetch(request: Request): Promise<Response> {
    const token = parseSessionToken(request.headers.get("authorization"));
    if (!token.ok || (await this.profileFor(token.value.secret)) === null) return Response.json({ error: "invalid session" }, { status: 401 });
    return this.sockets.accept(this.records.currentSeq());
  }

  broadcast(message: SocketMessage): void {
    this.sockets.broadcast(message);
  }

  override webSocketMessage(socket: WebSocket): void {
    this.sockets.rejectMessage(socket);
  }

  private async profileFor(secret: string): Promise<MeResponse | null> {
    const secretHash = await hashSecret(secret);
    const session = this.sql.exec("SELECT id FROM sessions WHERE secret_hash = ?", secretHash).toArray();
    if (session.length === 0) return null;
    const row = this.sql.exec<{ user_key: string; identity: string }>("SELECT user_key, identity FROM user WHERE id = 1").one();
    const stored = parseStoredUser(row);
    if (!stored.ok) throw new Error(stored.error);
    return stored.value;
  }
}

export class AuthedUser extends RpcTarget {
  constructor(
    private readonly profile: MeResponse,
    private readonly records: Records,
    private readonly sockets: Sockets,
  ) {
    super();
  }

  me(): MeResponse {
    return this.profile;
  }

  applyPatches(patches: RecordPatch[]): PatchAck[] {
    const before = this.records.currentSeq();
    const acks = this.records.apply(patches, Date.now());
    const changes = this.records.changesAfter(before);
    if (changes.records.length > 0) this.sockets.broadcast({ type: "records", ...changes });
    return acks;
  }

  changesSince(since: Seq): string {
    return JSON.stringify(this.records.since(since));
  }
}
