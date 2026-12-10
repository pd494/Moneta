import { DurableObject, RpcTarget } from "cloudflare:workers";
import type { Env } from "./worker";
import { LinkTickets, LINK_TICKET_MIGRATION_STATEMENTS, hashSecret } from "./link-tickets";
import { Channels, CHANNEL_MIGRATION_STATEMENTS, dirtyMessage } from "./channels";
import { GraphSubscriptions, GRAPH_SUBSCRIPTION_MIGRATION_STATEMENTS } from "./graph-subscriptions";
import { JOB_MIGRATION_STATEMENTS, Jobs } from "./jobs";
import { githubIssues } from "./github-issues";
import { ISSUE_MIGRATION_STATEMENTS, Issues, type IssueResult } from "./issues";
import { linearIssues } from "./linear-issues";
import { DEVICE_MIGRATION_STATEMENTS, Push } from "./push";
import { Records, RECORD_MIGRATION_STATEMENTS } from "./records";
import { Sockets } from "./sockets";
import { providerApps, Vault, VAULT_MIGRATION_STATEMENTS } from "./vault";
import {
  formatSessionToken,
  newSessionSecret,
  parseSessionToken,
  parseStoredUser,
  type AccountId,
  type AccountKind,
  type LinkTicket,
  type Identity,
  type IssueImportRequest,
  type IssueSearchRequest,
  type IssueSnapshot,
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
  { version: 8, statements: ISSUE_MIGRATION_STATEMENTS },
  { version: 9, statements: DEVICE_MIGRATION_STATEMENTS },
];

const TOMBSTONE_GC_INTERVAL_MS = 24 * 60 * 60 * 1000;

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
  private readonly sockets: Sockets;
  private readonly vault: Vault;
  private readonly linkTickets: LinkTickets;
  private readonly jobs: Jobs;
  private readonly channels: Channels;
  private readonly graphSubscriptions: GraphSubscriptions;
  private readonly issues: Issues;
  private readonly push: Push;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.records = new Records(ctx.storage);
    this.sockets = new Sockets(ctx);
    this.linkTickets = new LinkTickets(this.sql);
    this.vault = new Vault({
      storage: ctx.storage,
      userKey: () => this.storedProfile().userKey,
      apps: providerApps(env),
      vaultKey: env.VAULT_KEY,
      fetcher: (input, init) => fetch(input, init),
      onNeedsReauth: (accountId) => this.announce({ type: "accountNeedsReauth", accountId }),
    });
    this.jobs = new Jobs(ctx.storage, {
      renewChannel: ({ channelId }) => this.channels.renew(channelId),
      renewSubscription: ({ subscriptionId }) => this.graphSubscriptions.renew(subscriptionId),
      pollIssues: () => this.issues.poll(),
      closeIssue: ({ todoId }) => this.issues.closeUpstream(todoId),
      pushDevice: (job) => this.push.deliver(job),
      gcTombstones: async () => {
        this.records.collectTombstones(Date.now());
        return Date.now() + TOMBSTONE_GC_INTERVAL_MS;
      },
    });
    this.channels = new Channels({
      storage: ctx.storage,
      jobs: this.jobs,
      userKey: () => this.storedProfile().userKey,
      routingKey: env.ROUTING_KEY,
      calendarApi: env.GOOGLE_CALENDAR_API_BASE,
      hookUrl: `${env.PUBLIC_BASE}/v1/hooks/google`,
      mint: (account) => this.vault.mint(account),
      fetcher: (input, init) => fetch(input, init),
    });
    this.graphSubscriptions = new GraphSubscriptions({
      storage: ctx.storage,
      jobs: this.jobs,
      userKey: () => this.storedProfile().userKey,
      routingKey: env.ROUTING_KEY,
      graphApi: env.GRAPH_API_BASE,
      hookUrl: `${env.PUBLIC_BASE}/v1/hooks/graph`,
      mint: (account) => this.vault.mint(account),
      broadcast: (message) => this.announce(message),
      fetcher: (input, init) => fetch(input, init),
    });
    const fetcher: typeof fetch = (input, init) => fetch(input, init);
    this.issues = new Issues({
      storage: ctx.storage,
      records: this.records,
      jobs: this.jobs,
      vault: this.vault,
      sources: { github: githubIssues(env.GITHUB_API_BASE, fetcher), linear: linearIssues(env.LINEAR_API_URL, fetcher) },
      commit: (patches) => this.commit(patches),
    });
    this.push = new Push({
      storage: ctx.storage,
      jobs: this.jobs,
      credentials: { teamId: env.APNS_TEAM_ID, keyId: env.APNS_KEY_ID, privateKey: env.APNS_KEY },
      bases: { production: env.APNS_BASE, sandbox: env.APNS_SANDBOX_BASE },
      fetcher,
    });
    ctx.blockConcurrencyWhile(async () => {
      runMigrations(ctx.storage);
      await this.jobs.schedule("gcTombstones", Date.now() + TOMBSTONE_GC_INTERVAL_MS, {});
    });
  }

  override async alarm(): Promise<void> {
    await this.jobs.runDue(Date.now());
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
    return new AuthedUser(profile, this.records, (patches) => this.commit(patches), this.vault, this.linkTickets, this.channels, this.graphSubscriptions, this.issues, this.push);
  }

  override async fetch(request: Request): Promise<Response> {
    const token = parseSessionToken(request.headers.get("authorization"));
    if (!token.ok || (await this.profileFor(token.value.secret)) === null) return Response.json({ error: "invalid session" }, { status: 401 });
    return this.sockets.accept(this.records.currentSeq());
  }

  broadcast(message: SocketMessage): void {
    this.announce(message);
  }

  override webSocketMessage(socket: WebSocket): void {
    this.sockets.rejectMessage(socket);
  }

  receiveGoogleHook(channelId: ChannelId, state: "sync" | "changed"): boolean {
    const channel = this.channels.find(channelId);
    if (channel === undefined) return false;
    if (state === "changed") this.announce(dirtyMessage(channel));
    return true;
  }

  receiveGraphNotifications(notifications: GraphNotification[]): Promise<void> {
    return this.graphSubscriptions.receive(notifications);
  }

  storeGrant(kind: AccountKind, email: string, refreshToken: string): Promise<AccountId> {
    return this.vault.store(kind, email, refreshToken);
  }

  redeemLinkTicket(secret: string, provider: AccountKind): Promise<boolean> {
    return this.linkTickets.redeem(secret, provider);
  }

  private commit(patches: RecordPatch[]): PatchAck[] {
    const before = this.records.currentSeq();
    const acks = this.records.apply(patches, Date.now());
    const changes = this.records.changesAfter(before);
    if (changes.records.length > 0) this.announce({ type: "records", ...changes });
    return acks;
  }

  private announce(message: SocketMessage): void {
    if (!this.sockets.hasOpen()) this.push.notify(message.type).catch((error: unknown) => console.error("scheduling pushes failed", error));
    this.sockets.broadcast(message);
  }

  private async profileFor(secret: string): Promise<UserProfile | null> {
    const secretHash = await hashSecret(secret);
    const session = this.sql.exec("SELECT id FROM sessions WHERE secret_hash = ?", secretHash).toArray();
    return session.length === 0 ? null : this.storedProfile();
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
    private readonly commit: (patches: RecordPatch[]) => PatchAck[],
    private readonly vault: Vault,
    private readonly linkTickets: LinkTickets,
    private readonly channels: Channels,
    private readonly graphSubscriptions: GraphSubscriptions,
    private readonly issues: Issues,
    private readonly push: Push,
  ) {
    super();
  }

  me(): MeResponse {
    return { ...this.profile, accounts: this.vault.list() };
  }

  async issueLinkTicket(provider: AccountKind): Promise<LinkTicket> {
    return { userKey: this.profile.userKey, secret: await this.linkTickets.issue(provider) };
  }

  mintToken(account: AccountId): Promise<MintResult> {
    return this.vault.mint(account);
  }

  async removeAccount(account: AccountId): Promise<void> {
    await this.channels.stopAll(account);
    await this.graphSubscriptions.stopAll(account);
    this.vault.remove(account);
  }

  async watch(account: AccountId, calendars: RemoteCalendarId[]): Promise<WatchResult> {
    const summary = this.vault.list().find((candidate) => candidate.id === account);
    if (summary === undefined) return { ok: false, reason: "notFound" };
    if (summary.kind === "google") return this.channels.watch(account, calendars);
    if (summary.kind === "microsoft") return this.graphSubscriptions.watch(account, calendars);
    return { ok: false, reason: "notCalendar" };
  }

  async applyPatches(patches: RecordPatch[]): Promise<PatchAck[]> {
    const acks = this.commit(patches);
    await this.issues.todosCompleted(patches);
    return acks;
  }

  registerDevice(device: Device): Device {
    this.push.register(device);
    return device;
  }

  removeDevice(token: DeviceToken): void {
    this.push.unregister(token);
  }

  listDevices(): Device[] {
    return this.push.list();
  }

  searchIssues(request: IssueSearchRequest): Promise<IssueResult<IssueSnapshot[]>> {
    return this.issues.search(request);
  }

  async importIssue(request: IssueImportRequest): Promise<IssueResult<string>> {
    const imported = await this.issues.import(request);
    return imported.ok ? { ok: true, value: JSON.stringify(imported.value) } : imported;
  }

  changesSince(since: Seq): string {
    return JSON.stringify(this.records.since(since));
  }
}
