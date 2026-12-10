import { DurableObject, RpcTarget } from "cloudflare:workers";
import type { Env } from "./worker";
import { CODE_LIFETIME_MS, LinkTickets, LINK_TICKET_MIGRATION_STATEMENTS, hashSecret } from "./link-tickets";
import { Channels, CHANNEL_MIGRATION_STATEMENTS, dirtyMessage } from "./channels";
import { GraphSubscriptions, GRAPH_SUBSCRIPTION_MIGRATION_STATEMENTS } from "./graph-subscriptions";
import { JOB_MIGRATION_STATEMENTS, Jobs } from "./jobs";
import { DEVICE_MIGRATION_STATEMENTS, Push } from "./push";
import { Records, RECORD_MIGRATION_STATEMENTS } from "./records";
import { providerApps, Vault, VAULT_MIGRATION_STATEMENTS } from "./vault";
import {
  formatLinkTicket,
  formatSessionToken,
  newSessionSecret,
  parseSessionToken,
  parseStoredUser,
  type AccountId,
  type AccountKind,
  type LinkTicket,
  type Identity,
  type MeResponse,
  type MintResult,
  type ChannelId,
  type Device,
  type DeviceToken,
  type GraphNotification,
  type PatchAck,
  type RecordPatch,
  type RemoteCalendarId,
  type Seq,
  type SocketMessage,
  type UserKey,
  type UserProfile,
  type WatchResult,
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
  { version: 9, statements: DEVICE_MIGRATION_STATEMENTS },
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
];

const DAY_MS = 24 * 60 * 60 * 1000;
const SESSION_IDLE_MS = 90 * DAY_MS;
const POLICY_VIOLATION = 1008;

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
    this.records = new Records(ctx.storage);
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("ping", "pong"));
    const userKey = (): UserKey => this.storedProfile().userKey;
    this.linkTickets = new LinkTickets(this.sql);
    this.vault = new Vault({
      storage: ctx.storage,
      userKey,
      apps: providerApps(env),
      vaultKey: env.VAULT_KEY,
      onNeedsReauth: (accountId) => this.broadcast({ type: "accountNeedsReauth", accountId }),
    });
    this.jobs = new Jobs(ctx.storage, {
      renewChannel: ({ channelId }) => this.channels.renew(channelId),
      renewSubscription: ({ subscriptionId }) => this.graphSubscriptions.renew(subscriptionId),
      pushDevice: (job) => this.push.deliver(job),
      gcTombstones: async () => {
        this.records.collectTombstones(Date.now());
        this.vault.discardExpiredPending(Date.now());
        this.deleteSessions("last_used_at < ?", Date.now() - SESSION_IDLE_MS);
        return Date.now() + DAY_MS;
      },
    });
    this.channels = new Channels({
      storage: ctx.storage,
      jobs: this.jobs,
      userKey,
      routingKey: env.ROUTING_KEY,
      calendarApi: env.GOOGLE_CALENDAR_API_BASE,
      hookUrl: `${env.PUBLIC_BASE}/v1/hooks/google`,
      mint: (account) => this.vault.mint(account),
    });
    this.graphSubscriptions = new GraphSubscriptions({
      storage: ctx.storage,
      jobs: this.jobs,
      userKey,
      routingKey: env.ROUTING_KEY,
      graphApi: env.GRAPH_API_BASE,
      hookUrl: `${env.PUBLIC_BASE}/v1/hooks/graph`,
      mint: (account) => this.vault.mint(account),
      broadcast: (message) => this.broadcast(message),
    });
    this.push = new Push({
      storage: ctx.storage,
      jobs: this.jobs,
      credentials: { teamId: env.APNS_TEAM_ID, keyId: env.APNS_KEY_ID, privateKey: env.APNS_KEY },
      bases: { production: env.APNS_BASE, sandbox: env.APNS_SANDBOX_BASE },
    });
    if (this.hasUserTable()) runMigrations(ctx.storage);
  }

  override async alarm(): Promise<void> {
    if (await this.hasUser()) await this.jobs.runDue(Date.now());
  }

  async signIn(userKey: UserKey, identity: Identity): Promise<string> {
    await this.register(userKey, identity);
    return this.startSession();
  }

  async signInCode(userKey: UserKey, identity: Identity): Promise<string> {
    await this.register(userKey, identity);
    return this.issueCode("signin");
  }

  async openSession(secret: string): Promise<string | null> {
    return (await this.hasUser()) && (await this.linkTickets.redeem(secret, "signin")) ? this.startSession() : null;
  }

  async holdGrant(kind: AccountKind, email: string, refreshToken: string): Promise<{ id: AccountId; code: string }> {
    const secret = newSessionSecret();
    const id = await this.vault.hold(kind, email, refreshToken, await hashSecret(secret));
    return { id, code: formatLinkTicket({ userKey: this.storedProfile().userKey, secret }) };
  }

  async authenticate(secret: string): Promise<AuthedUser> {
    const session = await this.profileFor(secret);
    if (session === null) throw new Error(UNAUTHORIZED_MESSAGE);
    return new AuthedUser(session.profile, this.records, (patches) => this.commit(patches), this.vault, this.linkTickets, this.channels, this.graphSubscriptions, this.push, () => this.endSession(secret), () => this.deleteSessions("1"));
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
    const sockets = this.ctx.getWebSockets();
    if (sockets.length === 0) this.push.notify(message.type).catch((error: unknown) => console.error("scheduling pushes failed", error));
    const payload = JSON.stringify(message);
    for (const socket of sockets) {
      try {
        socket.send(payload);
      } catch {
        socket.close(POLICY_VIOLATION, "send failed");
      }
    }
  }

  override webSocketMessage(socket: WebSocket): void {
    socket.close(POLICY_VIOLATION, "clients send only pings");
  }

  receiveGoogleHook(channelId: ChannelId, state: "sync" | "changed"): boolean {
    const channel = this.channels.find(channelId);
    if (channel === undefined) return false;
    if (state === "changed") this.broadcast(dirtyMessage(channel));
    return true;
  }

  receiveGraphNotifications(notifications: GraphNotification[]): Promise<void> {
    return this.graphSubscriptions.receive(notifications);
  }

  storeGrant(kind: AccountKind, email: string, refreshToken: string): Promise<AccountId> {
    return this.vault.store(kind, email, refreshToken);
  }

  async redeemLinkTicket(secret: string, provider: AccountKind): Promise<boolean> {
    return (await this.hasUser()) && this.linkTickets.redeem(secret, provider);
  }

  private async register(userKey: UserKey, identity: Identity): Promise<void> {
    runMigrations(this.ctx.storage);
    this.sql.exec("INSERT OR IGNORE INTO user (id, user_key, identity, created_at) VALUES (1, ?, ?, ?)", userKey, identity, Date.now());
    await this.jobs.schedule("gcTombstones", Date.now() + DAY_MS, {});
  }

  private async startSession(): Promise<string> {
    const secret = newSessionSecret();
    const now = Date.now();
    this.sql.exec("INSERT INTO sessions (id, secret_hash, created_at, last_used_at) VALUES (?, ?, ?, ?)", crypto.randomUUID(), await hashSecret(secret), now, now);
    return formatSessionToken({ userKey: this.storedProfile().userKey, secret });
  }

  private async issueCode(purpose: string): Promise<string> {
    const secret = await this.linkTickets.issue(purpose, CODE_LIFETIME_MS);
    return formatLinkTicket({ userKey: this.storedProfile().userKey, secret });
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

  private commit(patches: RecordPatch[]): PatchAck[] | null {
    const before = this.records.currentSeq();
    const acks = this.records.apply(patches, Date.now());
    if (acks === null) return null;
    const changes = this.records.changesAfter(before);
    if (changes.records.length > 0) this.broadcast({ type: "records", ...changes });
    return acks;
  }

  private async endSession(secret: string): Promise<void> {
    this.deleteSessions("secret_hash = ?", await hashSecret(secret));
  }

  private deleteSessions(condition: string, ...values: SqlStorageValue[]): void {
    for (const { id } of this.sql.exec<{ id: string }>(`DELETE FROM sessions WHERE ${condition} RETURNING id`, ...values)) {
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
      this.deleteSessions("secret_hash = ?", secretHash);
      return null;
    }
    if (now - session.last_used_at > DAY_MS) this.sql.exec("UPDATE sessions SET last_used_at = ? WHERE secret_hash = ?", now, secretHash);
    return { id: session.id, profile: this.storedProfile() };
  }

  private storedProfile(): UserProfile {
    const row = this.sql.exec<{ user_key: string; identity: string }>("SELECT user_key, identity FROM user WHERE id = 1").one();
    const stored = parseStoredUser(row);
    if (!stored.ok) throw new Error(stored.error);
    return stored.value;
  }
}

export class AuthedUser extends RpcTarget {
  constructor(
    private readonly profile: UserProfile,
    private readonly records: Records,
    private readonly commit: (patches: RecordPatch[]) => PatchAck[] | null,
    private readonly vault: Vault,
    private readonly linkTickets: LinkTickets,
    private readonly channels: Channels,
    private readonly graphSubscriptions: GraphSubscriptions,
    private readonly push: Push,
    private readonly endSession: () => Promise<void>,
    private readonly endAllSessions: () => void,
  ) {
    super();
  }

  signOut(): Promise<void> {
    return this.endSession();
  }

  signOutEverywhere(): void {
    this.endAllSessions();
  }

  me(): MeResponse {
    return { ...this.profile, accounts: this.vault.list() };
  }

  async issueLinkTicket(provider: AccountKind): Promise<LinkTicket> {
    return { userKey: this.profile.userKey, secret: await this.linkTickets.issue(provider) };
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

  applyPatches(patches: RecordPatch[]): PatchAck[] | null {
    return this.commit(patches);
  }

  registerDevice(device: Device): Device | null {
    return this.push.register(device) ? device : null;
  }

  removeDevice(token: DeviceToken): void {
    this.push.unregister(token);
  }

  listDevices(): Device[] {
    return this.push.list();
  }

  changesSince(since: Seq, live: boolean): string {
    return JSON.stringify(this.records.since(since, live));
  }
}
