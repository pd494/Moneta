import { DurableObject, RpcTarget } from "cloudflare:workers";
import { LinkTickets, type SignInRefusal } from "../auth/account-link-tickets";
import { Vault } from "../auth/token-vault";
import { GoogleChannels } from "../calendar-push/google-channels";
import { GraphSubscriptions } from "../calendar-push/graph-subscriptions";
import { Push } from "../push/device-push";
import { Records } from "../sync/todo-records";
import { randomSecret, sha256 } from "./crypto";
import { Jobs } from "./job-scheduler";
import { formatTicket, sessionToken, type AccountKind, type Device, type GraphNotification, type Patch, type Refusal, type SocketMessage } from "./protocol";
import { SCHEMA } from "./schema";
import type { Env } from "./worker";

const DAY_MS = 24 * 60 * 60 * 1000;
const SESSION_IDLE_MS = 90 * DAY_MS;
const POLICY_VIOLATION = 1008;

export class UserDO extends DurableObject<Env> {
  declare readonly env: Env;
  readonly storage = this.ctx.storage;
  readonly sql = this.ctx.storage.sql;
  readonly records = new Records(this);
  readonly vault = new Vault(this);
  readonly tickets = new LinkTickets(this.sql);
  readonly channels = new GoogleChannels(this);
  readonly subscriptions = new GraphSubscriptions(this);
  readonly push = new Push(this);
  readonly jobs = new Jobs(this.storage, {
    renewChannel: ({ channelId }) => this.channels.renew(channelId),
    renewSubscription: ({ subscriptionId }) => this.subscriptions.renew(subscriptionId),
    dailyCleanup: async () => this.cleanUp(Date.now()),
    pushDevice: (payload) => this.push.deliver(payload),
  });

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("ping", "pong"));
  }

  override async alarm(): Promise<void> {
    if (this.registered()) await this.jobs.runDue(Date.now());
  }

  override async fetch(request: Request): Promise<Response> {
    const token = sessionToken(request.headers.get("authorization") ?? undefined);
    const sessionId = token === undefined ? null : await this.sessionFor(token.secret);
    if (sessionId === null) return Response.json({ error: "invalid session" }, { status: 401 });
    const { 0: client, 1: server } = new WebSocketPair();
    this.ctx.acceptWebSocket(server, [sessionId]);
    server.send(JSON.stringify({ type: "hello", seq: this.records.currentSeq() }));
    return new Response(null, { status: 101, webSocket: client });
  }

  override webSocketMessage(socket: WebSocket): void {
    socket.close(POLICY_VIOLATION, "clients send only pings");
  }

  async signInCode(userKey: string, identity: string, kind: AccountKind, email: string, refreshToken: string, challenge: string): Promise<string> {
    await this.register(userKey, identity);
    await this.vault.store(kind, email, refreshToken);
    return formatTicket(userKey, await this.tickets.issueSignInCode(challenge));
  }

  async openSession(secret: string, verifier: string): Promise<{ session: string } | SignInRefusal> {
    if (!this.registered()) return "invalidCode";
    const redemption = await this.tickets.redeemSignInCode(secret, verifier);
    return redemption === "redeemed" ? { session: await this.startSession() } : redemption;
  }

  async holdGrant(kind: AccountKind, email: string, refreshToken: string): Promise<{ id: string; code: string }> {
    const secret = randomSecret();
    const id = await this.vault.hold(kind, email, refreshToken, await sha256(secret));
    return { id, code: formatTicket(this.userKey(), secret) };
  }

  async redeemLinkTicket(secret: string, provider: AccountKind): Promise<boolean> {
    return this.registered() && this.tickets.redeem(secret, provider);
  }

  async authenticate(secret: string): Promise<Session | null> {
    const sessionId = await this.sessionFor(secret);
    return sessionId === null ? null : new Session(this, sessionId);
  }

  receiveGoogleHook(channelId: string, state: "sync" | "changed"): boolean {
    return this.registered() && this.channels.receive(channelId, state);
  }

  async receiveGraphNotifications(notifications: GraphNotification[]): Promise<void> {
    if (this.registered()) await this.subscriptions.receive(notifications);
  }

  broadcast(message: SocketMessage, writerSession: string | null): void {
    const sockets = this.ctx.getWebSockets();
    const quietSessions = new Set(sockets.flatMap((socket) => this.ctx.getTags(socket)));
    if (writerSession !== null) quietSessions.add(writerSession);
    this.push.notify(message.type, quietSessions).catch((error: unknown) => console.error("scheduling pushes failed", error));
    const payload = JSON.stringify(message);
    for (const socket of sockets) socket.send(payload);
  }

  userKey(): string {
    return this.sql.exec<{ user_key: string }>("SELECT user_key FROM user").one().user_key;
  }

  endSessions(query: string, ...values: SqlStorageValue[]): void {
    for (const { id } of this.sql.exec<{ id: string }>(`DELETE FROM sessions ${query} RETURNING id`, ...values)) {
      this.push.unregisterSession(id);
      for (const socket of this.ctx.getWebSockets(id)) socket.close(POLICY_VIOLATION, "session ended");
    }
  }

  private registered(): boolean {
    return this.sql.exec("SELECT 1 FROM sqlite_master WHERE name = 'user'").toArray().length > 0;
  }

  private async register(userKey: string, identity: string): Promise<void> {
    this.storage.transactionSync(() => {
      for (const statement of SCHEMA) this.sql.exec(statement);
      this.sql.exec("INSERT OR IGNORE INTO user (id, user_key, identity, created_at) VALUES (1, ?, ?, ?)", userKey, identity, Date.now());
    });
    await this.jobs.schedule("dailyCleanup", "", Date.now() + DAY_MS, {});
  }

  private async startSession(): Promise<string> {
    const secret = randomSecret();
    const now = Date.now();
    this.sql.exec("INSERT INTO sessions (id, secret_hash, created_at, last_used_at) VALUES (?, ?, ?, ?)", crypto.randomUUID(), await sha256(secret), now, now);
    return `mt_${formatTicket(this.userKey(), secret)}`;
  }

  private async sessionFor(secret: string): Promise<string | null> {
    if (!this.registered()) return null;
    const secretHash = await sha256(secret);
    const session = this.sql.exec<{ id: string; last_used_at: number }>("SELECT id, last_used_at FROM sessions WHERE secret_hash = ?", secretHash).toArray()[0];
    if (session === undefined) return null;
    const idle = Date.now() - session.last_used_at;
    if (idle > SESSION_IDLE_MS) {
      this.endSessions("WHERE id = ?", session.id);
      return null;
    }
    if (idle > DAY_MS) this.sql.exec("UPDATE sessions SET last_used_at = ? WHERE id = ?", Date.now(), session.id);
    return session.id;
  }

  private cleanUp(now: number): number {
    this.records.forgetAppliedPatches(now);
    this.vault.discardExpiredPending(now);
    this.endSessions("WHERE last_used_at < ?", now - SESSION_IDLE_MS);
    return now + DAY_MS;
  }
}

export class Session extends RpcTarget {
  constructor(
    private readonly user: UserDO,
    private readonly id: string,
  ) {
    super();
  }

  me() {
    const user = this.user.sql.exec<{ userKey: string; identity: string }>("SELECT user_key AS userKey, identity FROM user").one();
    return { ...user, accounts: this.user.vault.list() };
  }

  signOut(): void {
    this.user.endSessions("WHERE id = ?", this.id);
  }

  signOutEverywhere(): void {
    this.user.endSessions("");
  }

  async issueLinkTicket(provider: AccountKind): Promise<string> {
    return formatTicket(this.user.userKey(), await this.user.tickets.issue(provider));
  }

  async confirmAccount(accountId: string, secret: string): Promise<boolean> {
    return this.user.vault.confirm(accountId, await sha256(secret));
  }

  mintToken(accountId: string) {
    return this.user.vault.mint(accountId);
  }

  async removeAccount(accountId: string): Promise<boolean> {
    const stopped = (await this.user.channels.stopAll(accountId)) && (await this.user.subscriptions.stopAll(accountId));
    if (stopped) this.user.vault.remove(accountId);
    return stopped;
  }

  async watch(accountId: string, calendars: string[]): Promise<string[] | Refusal> {
    const account = this.user.vault.list().find((candidate) => candidate.id === accountId);
    switch (account?.kind) {
      case undefined:
        return "notFound";
      case "google":
        return this.user.channels.watch(accountId, calendars);
      case "microsoft":
        return this.user.subscriptions.watch(accountId, calendars);
      case "github":
      case "linear":
        return "notCalendar";
    }
  }

  applyPatches(patches: Patch[]) {
    return this.user.records.apply(patches, Date.now(), this.id);
  }

  changesSince(since: number) {
    return this.user.records.since(since);
  }

  registerDevice(device: Device): boolean {
    return this.user.push.register(device, this.id);
  }

  removeDevice(token: string): void {
    this.user.push.unregister(token);
  }
}
