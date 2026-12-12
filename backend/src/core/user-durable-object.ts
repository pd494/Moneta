import { DurableObject, RpcTarget } from "cloudflare:workers";
import type { Env } from "./worker";
import { LinkTickets, LINK_TICKET_MIGRATION_STATEMENTS, SIGN_IN_CHALLENGE_MIGRATION_STATEMENTS, type SignInRedemption } from "../auth/account-link-tickets";
import { Vault, VAULT_MIGRATION_STATEMENTS } from "../auth/token-vault";
import { Channels, CHANNEL_MIGRATION_STATEMENTS } from "../calendar-push/google-channels";
import { GraphSubscriptions, GRAPH_SUBSCRIPTION_MIGRATION_STATEMENTS } from "../calendar-push/graph-subscriptions";
import { JOB_MIGRATION_STATEMENTS, Jobs } from "../calendar-push/job-scheduler";
import { DEVICE_MIGRATION_STATEMENTS, Push } from "../push/device-push";
import { Records } from "../sync/todo-records";
import {
  formatLinkTicket,
  formatSessionToken,
  hashSecret,
  newSessionSecret,
  parseSessionToken,
  type AccountId,
  type AccountKind,
  type AccountSummary,
  type ChannelId,
  type Device,
  type DeviceToken,
  type GraphNotification,
  type Identity,
  type MintResult,
  type RemoteCalendarId,
  type PatchAck,
  type RecordPatch,
  type Seq,
  type SocketMessage,
  type UserKey,
  type UserProfile,
  type WatchResult,
} from "./protocol";

const DAY_MS = 24 * 60 * 60 * 1000;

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
  { version: 4, statements: VAULT_MIGRATION_STATEMENTS },
  { version: 5, statements: LINK_TICKET_MIGRATION_STATEMENTS },
  { version: 6, statements: [...JOB_MIGRATION_STATEMENTS, ...CHANNEL_MIGRATION_STATEMENTS] },
  { version: 7, statements: GRAPH_SUBSCRIPTION_MIGRATION_STATEMENTS },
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
  {
    version: 9,
    statements: [
      `CREATE TABLE devices (
         token TEXT PRIMARY KEY,
         platform TEXT NOT NULL CHECK (platform IN ('ios', 'macos')),
         environment TEXT NOT NULL CHECK (environment IN ('sandbox', 'production')),
         bundle_id TEXT NOT NULL,
         last_pushed_at INTEGER NOT NULL DEFAULT 0
       )`,
    ],
  },
  { version: 10, statements: ["DROP TABLE issue_links"] },
  { version: 11, statements: ["ALTER TABLE jobs ADD COLUMN version INTEGER NOT NULL DEFAULT 0"] },
  {
    version: 12,
    statements: ["ALTER TABLE applied_patches ADD COLUMN applied_at INTEGER NOT NULL DEFAULT 0", "UPDATE applied_patches SET applied_at = unixepoch() * 1000"],
  },
  {
    version: 13,
    statements: ["ALTER TABLE sessions ADD COLUMN last_used_at INTEGER NOT NULL DEFAULT 0", "UPDATE sessions SET last_used_at = unixepoch() * 1000"],
  },
  {
    version: 14,
    statements: [
      `CREATE TABLE pending_accounts (
         id TEXT PRIMARY KEY,
         kind TEXT NOT NULL,
         email TEXT NOT NULL,
         refresh_ciphertext BLOB NOT NULL,
         refresh_iv BLOB NOT NULL,
         created_at INTEGER NOT NULL
       )`,
    ],
  },
  { version: 15, statements: ["ALTER TABLE pending_accounts ADD COLUMN code_hash BLOB"] },
  { version: 16, statements: ["ALTER TABLE record_meta DROP COLUMN tombstone_floor"] },
  { version: 17, statements: SIGN_IN_CHALLENGE_MIGRATION_STATEMENTS },
  {
    version: 18,
    statements: [
      "DELETE FROM jobs WHERE kind = 'gcTombstones'",
      `INSERT INTO jobs (id, kind, run_at, payload, attempts) VALUES ('dailyCleanup:', 'dailyCleanup', unixepoch() * 1000 + ${DAY_MS}, '{}', 0)`,
    ],
  },
  { version: 19, statements: DEVICE_MIGRATION_STATEMENTS },
];

const SESSION_IDLE_MS = 90 * DAY_MS;
const POLICY_VIOLATION = 1008;

export type OpenSessionResult = { ok: true; session: string } | { ok: false; reason: Exclude<SignInRedemption, "redeemed"> };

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
  private readonly vault: Vault;
  private readonly linkTickets: LinkTickets;
  private readonly jobs: Jobs;
  private readonly channels: Channels;
  private readonly graphSubscriptions: GraphSubscriptions;
  private readonly push: Push;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.records = new Records(ctx.storage, (message, writerSession) => this.broadcast(message, writerSession));
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("ping", "pong"));
    const userKey = (): UserKey => this.storedProfile().userKey;
    this.linkTickets = new LinkTickets(this.sql);
    this.vault = new Vault(this.sql, env, userKey, (accountId) => this.broadcast({ type: "accountNeedsReauth", accountId }, null));
    this.jobs = new Jobs(ctx.storage, {
      renewChannel: ({ channelId }) => this.channels.renew(channelId),
      renewSubscription: ({ subscriptionId }) => this.graphSubscriptions.renew(subscriptionId),
      dailyCleanup: async () => this.cleanUp(Date.now()),
      pushDevice: (job) => this.push.deliver(job),
    });
    this.channels = new Channels(ctx.storage, this.jobs, env, userKey, this.vault, (message) => this.broadcast(message, null));
    this.graphSubscriptions = new GraphSubscriptions(ctx.storage, this.jobs, env, userKey, this.vault, (message) => this.broadcast(message, null));
    this.push = new Push(ctx.storage, this.jobs, env);
    if (this.hasUserTable()) void ctx.blockConcurrencyWhile(() => this.migrate());
  }

  override async alarm(): Promise<void> {
    if (await this.hasUser()) await this.jobs.runDue(Date.now());
  }

  async signIn(userKey: UserKey, identity: Identity): Promise<string> {
    await this.register(userKey, identity);
    return this.startSession();
  }

  async signInCode(userKey: UserKey, identity: Identity, kind: AccountKind, email: string, refreshToken: string, challenge: string): Promise<string> {
    await this.register(userKey, identity);
    await this.vault.store(kind, email, refreshToken);
    return formatLinkTicket({ userKey, secret: await this.linkTickets.issueSignInCode(challenge) });
  }

  async openSession(secret: string, verifier: string): Promise<OpenSessionResult> {
    if (!(await this.hasUser())) return { ok: false, reason: "invalidCode" };
    const redemption = await this.linkTickets.redeemSignInCode(secret, verifier);
    if (redemption !== "redeemed") return { ok: false, reason: redemption };
    return { ok: true, session: await this.startSession() };
  }

  async holdGrant(kind: AccountKind, email: string, refreshToken: string): Promise<{ id: AccountId; code: string }> {
    const secret = newSessionSecret();
    const id = await this.vault.hold(kind, email, refreshToken, await hashSecret(secret));
    return { id, code: formatLinkTicket({ userKey: this.storedProfile().userKey, secret }) };
  }

  async authenticate(secret: string): Promise<AuthedUser | null> {
    const session = await this.profileFor(secret);
    if (session === null) return null;
    return new AuthedUser(
      session.id,
      session.profile,
      this.records,
      this.vault,
      this.linkTickets,
      this.channels,
      this.graphSubscriptions,
      this.push,
      () => this.deleteSession(session.id),
      () => this.deleteAllSessions(),
    );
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

  broadcast(message: SocketMessage, writerSession: string | null): void {
    const sockets = this.ctx.getWebSockets();
    const quietSessions = new Set(sockets.flatMap((socket) => this.ctx.getTags(socket)));
    if (writerSession !== null) quietSessions.add(writerSession);
    this.push.notify(message.type, quietSessions).catch((error: unknown) => console.error("scheduling pushes failed", error));
    const payload = JSON.stringify(message);
    for (const socket of sockets) socket.send(payload);
  }

  override webSocketMessage(socket: WebSocket): void {
    socket.close(POLICY_VIOLATION, "clients send only pings");
  }

  receiveGoogleHook(channelId: ChannelId, state: "sync" | "changed"): boolean {
    return this.channels.receive(channelId, state);
  }

  receiveGraphNotifications(notifications: GraphNotification[]): Promise<void> {
    return this.graphSubscriptions.receive(notifications);
  }

  async redeemLinkTicket(secret: string, provider: AccountKind): Promise<boolean> {
    return (await this.hasUser()) && this.linkTickets.redeem(secret, provider);
  }

  private async migrate(): Promise<void> {
    runMigrations(this.ctx.storage);
    await this.jobs.arm();
  }

  private async register(userKey: UserKey, identity: Identity): Promise<void> {
    await this.migrate();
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

  private async hasUser(): Promise<boolean> {
    if (!this.hasUserTable()) return false;
    if (this.sql.exec("SELECT 1 FROM user").toArray().length > 0) return true;
    await this.ctx.storage.deleteAlarm();
    await this.ctx.storage.deleteAll();
    return false;
  }

  private cleanUp(now: number): number {
    this.records.forgetAppliedPatches(now);
    this.vault.discardExpiredPending(now);
    this.endSessions(this.sql.exec<{ id: string }>("DELETE FROM sessions WHERE last_used_at < ? RETURNING id", now - SESSION_IDLE_MS));
    return now + DAY_MS;
  }

  private deleteSession(id: string): void {
    this.endSessions(this.sql.exec<{ id: string }>("DELETE FROM sessions WHERE id = ? RETURNING id", id));
  }

  private deleteAllSessions(): void {
    this.endSessions(this.sql.exec<{ id: string }>("DELETE FROM sessions RETURNING id"));
  }

  private endSessions(endedSessions: Iterable<{ id: string }>): void {
    for (const { id } of endedSessions) {
      this.push.unregisterSession(id);
      for (const socket of this.ctx.getWebSockets(id)) socket.close(POLICY_VIOLATION, "session ended");
    }
  }

  private async profileFor(secret: string): Promise<{ id: string; profile: UserProfile } | null> {
    if (!(await this.hasUser())) return null;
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
    private readonly sessionId: string,
    private readonly profile: UserProfile,
    private readonly records: Records,
    private readonly vault: Vault,
    private readonly linkTickets: LinkTickets,
    private readonly channels: Channels,
    private readonly graphSubscriptions: GraphSubscriptions,
    private readonly push: Push,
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

  me(): UserProfile & { accounts: AccountSummary[] } {
    return { ...this.profile, accounts: this.vault.list() };
  }

  storeGrant(kind: AccountKind, email: string, refreshToken: string): Promise<AccountId> {
    return this.vault.store(kind, email, refreshToken);
  }

  async issueLinkTicket(provider: AccountKind): Promise<string> {
    return formatLinkTicket({ userKey: this.profile.userKey, secret: await this.linkTickets.issue(provider) });
  }

  async confirmAccount(account: AccountId, secret: string): Promise<boolean> {
    return this.vault.confirm(account, await hashSecret(secret));
  }

  mintToken(account: AccountId): Promise<MintResult> {
    return this.vault.mint(account);
  }

  async removeAccount(account: AccountId): Promise<boolean> {
    const stopped = (await this.channels.stopAll(account)) && (await this.graphSubscriptions.stopAll(account));
    if (stopped) this.vault.remove(account);
    return stopped;
  }

  async watch(account: AccountId, calendars: RemoteCalendarId[]): Promise<WatchResult> {
    const summary = this.vault.list().find((candidate) => candidate.id === account);
    if (summary === undefined) return { ok: false, reason: "notFound" };
    if (summary.kind === "google") return this.channels.watch(account, calendars);
    if (summary.kind === "microsoft") return this.graphSubscriptions.watch(account, calendars);
    return { ok: false, reason: "notCalendar" };
  }

  applyPatches(patches: RecordPatch[]): PatchAck[] {
    return this.records.apply(patches, Date.now(), this.sessionId);
  }

  registerDevice(device: Device): boolean {
    return this.push.register(device, this.sessionId);
  }

  removeDevice(token: DeviceToken): void {
    this.push.unregister(token);
  }

  changesSince(since: Seq): string {
    return JSON.stringify(this.records.since(since));
  }
}
