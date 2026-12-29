import { DurableObject } from "cloudflare:workers";
import { eq, lt, type SQL } from "drizzle-orm";
import { drizzle } from "drizzle-orm/durable-sqlite";
import { LinkTickets, type SignInRefusal } from "../auth/account-link-tickets";
import { Booking, type Booked, type BookingOffer, type BookingRefusal, type BookingRequest } from "../booking/booking";
import { Vault } from "../auth/token-vault";
import { GoogleChannels } from "../push/google-channels";
import { GraphSubscriptions } from "../push/graph-subscriptions";
import { Accounts } from "../mcp/accounts";
import { Calendars } from "../mcp/calendars";
import { Categories } from "../mcp/categories";
import { Contacts } from "../mcp/contacts";
import { Google } from "../mcp/google";
import { GoogleCalendar } from "../mcp/google-calendar";
import { Issues } from "../mcp/issues";
import { McpTools } from "../mcp/mcp-tools";
import { Settings } from "../mcp/settings";
import { Todos } from "../mcp/todos";
import { Push } from "../push/device-push";
import { Records } from "./todo-records";
import { randomSecret, sameText, sha256 } from "./crypto";
import { Jobs } from "./job-scheduler";
import { LiveDesign } from "./live-design";
import { logError } from "./log";
import { formatTicket, sessionToken, SessionId, ACCOUNT_KINDS, type AccountId, type DesignChanges, type OAuthKind, type ChannelId, type Grant, type GraphNotification, type Refusal, type SocketMessage, type UserKey } from "./protocol";
import { ACCOUNTS, SCHEMA, sessions, SINGLE_USER_ID, user } from "./schema";
import { Session } from "./session";
import type { Env } from "./worker";

const DAY_MS = 24 * 60 * 60 * 1000;
const SESSION_IDLE_MS = 90 * DAY_MS;
const AGENT_PASS = "agentPass";
const POLICY_VIOLATION = 1008;
const PROVIDER_PATIENCE_MS = 5000;

export class UserDO extends DurableObject<Env> {
  declare readonly env: Env;
  readonly storage = this.ctx.storage;
  readonly db = drizzle(this.ctx.storage, { casing: "snake_case" });
  readonly records = new Records(this);
  readonly vault = new Vault(this);
  readonly tickets = new LinkTickets(this.db);
  readonly channels = new GoogleChannels(this);
  readonly subscriptions = new GraphSubscriptions(this);
  readonly push = new Push(this);
  readonly google = new Google(this);
  readonly accounts = new Accounts(this);
  readonly calendars = new Calendars(this);
  readonly contacts = new Contacts(this);
  readonly settings = new Settings(this);
  readonly design = new LiveDesign(this);
  readonly calendar = new GoogleCalendar(this);
  readonly booking = new Booking(this);
  readonly categories = new Categories(this);
  readonly issues = new Issues(this);
  readonly todos = new Todos(this);
  readonly agentTools = new McpTools(this);
  readonly jobs = new Jobs(this.storage, this.db, {
    renewChannel: ({ channelId }) => this.channels.renew(channelId),
    renewSubscription: ({ subscriptionId }) => this.subscriptions.renew(subscriptionId),
    dailyCleanup: async () => {
      const now = Date.now();
      this.records.forgetAppliedPatches(now);
      this.records.sealReadable();
      this.vault.discardExpiredPending(now);
      this.endSessions(lt(sessions.lastUsedAt, now - SESSION_IDLE_MS));
      return now + DAY_MS;
    },
    pushDevice: (payload) => this.push.deliver(payload),
    endLive: (payload) => this.push.endLive(payload),
  });

  private deletion: Promise<void> | undefined;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("ping", "pong"));
    this.allowNewAccountKinds();
  }

  override async alarm(): Promise<void> {
    if (this.registered()) await this.jobs.runDue(Date.now());
  }

  override async fetch(request: Request): Promise<Response> {
    const token = sessionToken(request.headers.get("authorization"));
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

  override webSocketClose(socket: WebSocket): void {
    socket.close();
  }

  async signInCode({ userKey, identity, grant, challenge }: { userKey: UserKey; identity: string; grant: Grant; challenge: string }): Promise<string> {
    await this.register(userKey, identity);
    await this.vault.store(grant);
    return formatTicket(userKey, await this.tickets.issueSignInCode(challenge));
  }

  async connectAgent(grant: Grant): Promise<{ pass: string } | null> {
    if (!this.registered()) return null;
    await this.vault.store(grant);
    return { pass: this.agentPass() };
  }

  disconnectAgents(): void {
    this.storage.kv.put(AGENT_PASS, randomSecret());
  }

  async serveMcp(request: Request, pass: string): Promise<Response | null> {
    return this.admitsAgent(pass) ? this.agentTools.serve(request) : null;
  }

  admitsAgent(pass: string): boolean {
    return this.registered() && sameText(pass, this.agentPass());
  }

  async openSession(code: { secret: string; verifier: string }): Promise<{ session: string } | SignInRefusal> {
    if (!this.registered()) return "invalidCode";
    const redemption = await this.tickets.redeemSignInCode(code);
    if (redemption !== "redeemed") return redemption;
    const secret = randomSecret();
    const now = Date.now();
    this.db.insert(sessions).values({ id: SessionId.parse(crypto.randomUUID()), secretHash: await sha256(secret), createdAt: now, lastUsedAt: now }).run();
    return { session: `mt_${formatTicket(this.userKey(), secret)}` };
  }

  async holdGrant(grant: Grant): Promise<{ id: AccountId; code: string } | null> {
    if (!this.registered()) return null;
    const secret = randomSecret();
    const id = await this.vault.hold(grant, await sha256(secret));
    return { id, code: formatTicket(this.userKey(), secret) };
  }

  async redeemLinkTicket(secret: string, provider: OAuthKind): Promise<boolean> {
    return this.registered() && this.tickets.redeem(secret, provider);
  }

  async authenticate(secret: string): Promise<Session | null> {
    const sessionId = await this.sessionFor(secret);
    return sessionId === null ? null : new Session(this, sessionId);
  }

  changeDesign(changes: DesignChanges): { values: DesignChanges; openApps: number } | null {
    if (!this.registered()) return null;
    this.design.change(changes);
    return { values: this.design.values(), openApps: this.ctx.getWebSockets().length };
  }

  async bookingOffer(secret: string): Promise<BookingOffer | BookingRefusal> {
    return this.registered() ? this.booking.offer(secret) : "closed";
  }

  async book(secret: string, request: BookingRequest, visitor: string): Promise<Booked | BookingRefusal> {
    return this.registered() ? this.booking.book(secret, request, visitor) : "closed";
  }

  receiveGoogleHook(channelId: ChannelId, state: "sync" | "changed"): boolean {
    return this.registered() && this.channels.receive(channelId, state);
  }

  async receiveGraphNotifications(notifications: GraphNotification[]): Promise<void> {
    if (this.registered()) await this.subscriptions.receive(notifications);
  }

  broadcast(message: SocketMessage, writerSession: SessionId | null): void {
    const sockets = this.ctx.getWebSockets().filter((socket) => socket.readyState === WebSocket.OPEN);
    const quietSessions = new Set(sockets.flatMap((socket) => this.ctx.getTags(socket)));
    if (writerSession !== null) quietSessions.add(writerSession);
    this.push.notify(message.type, quietSessions).catch((error: unknown) => logError("scheduling pushes failed", { type: message.type }, error));
    const payload = JSON.stringify(message);
    for (const socket of sockets) socket.send(payload);
  }

  owner() {
    const owner = this.db.select({ userKey: user.userKey, identity: user.identity }).from(user).get();
    if (owner === undefined) throw new Error("the user is not registered");
    return owner;
  }

  userKey(): UserKey {
    return this.owner().userKey;
  }

  endSessions(which?: SQL): void {
    for (const { id } of this.db.delete(sessions).where(which).returning({ id: sessions.id }).all()) {
      this.push.unregisterSession(id);
      for (const socket of this.ctx.getWebSockets(id)) socket.close(POLICY_VIOLATION, "session ended");
    }
  }

  private async stopWatching(accountId: AccountId): Promise<boolean> {
    return (await this.channels.stopAll(accountId)) && (await this.subscriptions.stopAll(accountId));
  }

  async removeAccount(accountId: AccountId): Promise<"removed" | Refusal> {
    const kind = this.vault.find(accountId)?.kind;
    if (kind === "apple") return "signsIn";
    if (!(await this.stopWatching(accountId))) return "providerUnavailable";
    this.vault.remove(accountId);
    if (kind === "google") this.disconnectAgents();
    return "removed";
  }

  deleteUser(): Promise<void> {
    this.deletion ??= this.eraseUser().catch((error: unknown) => {
      this.deletion = undefined;
      throw error;
    });
    return this.deletion;
  }

  private async eraseUser(): Promise<void> {
    await this.bestEffort(Promise.all(this.vault.list().map(({ id }) => this.stopWatching(id))));
    await this.bestEffort(this.vault.revokeAll());
    this.endSessions();
    await this.storage.deleteAll();
  }

  abandonWork(): void {
    if (!this.registered()) this.ctx.abort("the user was deleted", { retryAlarm: false });
  }

  private async bestEffort(work: Promise<unknown>): Promise<void> {
    const failed = (error: unknown) => logError("leaving the providers failed", {}, error);
    await Promise.race([work.catch(failed), scheduler.wait(PROVIDER_PATIENCE_MS)]);
  }

  private agentPass(): string {
    return this.storage.kv.get<string>(AGENT_PASS) ?? "";
  }

  private registered(): boolean {
    return this.storage.sql.exec("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'user'").toArray().length > 0;
  }

  private allowNewAccountKinds(): void {
    const { sql } = this.storage;
    const [saved] = sql.exec<{ sql: string }>("SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'accounts'").toArray();
    if (saved === undefined || ACCOUNT_KINDS.every((kind) => saved.sql.includes(`'${kind}'`))) return;
    const columns = "id, kind, email, status, refresh_ciphertext, refresh_iv, created_at";
    const count = (table: string) => sql.exec<{ total: number }>(`SELECT count(*) AS total FROM ${table}`).one().total;
    try {
      this.storage.transactionSync(() => {
        sql.exec("ALTER TABLE accounts RENAME TO former_accounts");
        sql.exec(ACCOUNTS);
        sql.exec(`INSERT INTO accounts (${columns}) SELECT ${columns} FROM former_accounts`);
        const [before, after] = [count("former_accounts"), count("accounts")];
        if (before !== after) throw new Error(`Copied ${after} of ${before} accounts`);
        sql.exec("DROP TABLE former_accounts");
        console.log(JSON.stringify({ level: "info", event: "accounts_rebuilt", before, after }));
      });
    } catch (error) {
      logError("accounts_rebuild_failed", {}, error);
    }
  }

  private async register(userKey: UserKey, identity: string): Promise<void> {
    if (!this.registered()) this.disconnectAgents();
    this.storage.transactionSync(() => {
      for (const statement of SCHEMA) this.storage.sql.exec(statement);
      this.db.insert(user).values({ id: SINGLE_USER_ID, userKey, identity, createdAt: Date.now() }).onConflictDoNothing().run();
    });
    this.deletion = undefined;
    await this.jobs.schedule("dailyCleanup", "", Date.now() + DAY_MS, {});
  }

  private async sessionFor(secret: string): Promise<SessionId | null> {
    if (!this.registered()) return null;
    const secretHash = await sha256(secret);
    const session = this.db.select({ id: sessions.id, lastUsedAt: sessions.lastUsedAt }).from(sessions).where(eq(sessions.secretHash, secretHash)).get();
    if (session === undefined) return null;
    const idle = Date.now() - session.lastUsedAt;
    if (idle > SESSION_IDLE_MS) {
      this.endSessions(eq(sessions.id, session.id));
      return null;
    }
    if (idle > DAY_MS) this.db.update(sessions).set({ lastUsedAt: Date.now() }).where(eq(sessions.id, session.id)).run();
    return session.id;
  }
}
