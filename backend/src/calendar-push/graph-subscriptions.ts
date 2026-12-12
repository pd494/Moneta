import type { Vault } from "../auth/token-vault";
import type { Env } from "../core/worker";
import { sendJson, serialQueue } from "./google-channels";
import { RENEW_BEFORE_EXPIRY_MS, type Jobs } from "./job-scheduler";
import {
  routingHmac,
  sameText,
  toHex,
  type AccountId,
  type GraphNotification,
  type RemoteCalendarId,
  type SocketMessage,
  type SubscriptionId,
  type UserKey,
  type WatchResult,
} from "../core/protocol";

export const GRAPH_SUBSCRIPTION_MIGRATION_STATEMENTS: readonly string[] = [
  `CREATE TABLE graph_subscriptions (
     id TEXT PRIMARY KEY,
     account_id TEXT NOT NULL,
     calendar TEXT NOT NULL,
     expires_at INTEGER NOT NULL,
     UNIQUE (account_id, calendar)
   )`,
];

const MINUTE_MS = 60 * 1000;
const GRAPH_MAX_SUBSCRIPTION_MINUTES = 4230;
const SUBSCRIPTION_EXPIRY_MARGIN_MINUTES = 30;
const SUBSCRIPTION_TTL_MS = (GRAPH_MAX_SUBSCRIPTION_MINUTES - SUBSCRIPTION_EXPIRY_MARGIN_MINUTES) * MINUTE_MS;
const CLIENT_STATE_PATTERN = /^([0-9a-f]{64})\.[0-9a-f]{32}$/;
const CLIENT_STATE_MAC_LENGTH = 32;
const SELECT_SUBSCRIPTIONS = "SELECT id, account_id AS accountId, calendar, expires_at AS expiresAt FROM graph_subscriptions";

type Subscription = {
  id: SubscriptionId;
  accountId: AccountId;
  calendar: RemoteCalendarId;
  expiresAt: number;
};

type SubscriptionReply = { id: SubscriptionId; expirationDateTime: string };

async function signClientState(routingKey: string, userKey: UserKey): Promise<string> {
  const mac = toHex(await routingHmac(routingKey, `${userKey}:graph`)).slice(0, CLIENT_STATE_MAC_LENGTH);
  return `${userKey}.${mac}`;
}

export async function userKeyOfGenuineClientState(routingKey: string, clientState: string): Promise<UserKey | undefined> {
  const userKey = CLIENT_STATE_PATTERN.exec(clientState)?.[1] as UserKey | undefined;
  if (userKey === undefined) return undefined;
  return sameText(clientState, await signClientState(routingKey, userKey)) ? userKey : undefined;
}

function expiryFromNow(): string {
  return new Date(Date.now() + SUBSCRIPTION_TTL_MS).toISOString();
}

export class GraphSubscriptions {
  private readonly sql: SqlStorage;
  private readonly serially = serialQueue();

  constructor(
    private readonly storage: DurableObjectStorage,
    private readonly jobs: Jobs,
    private readonly env: Env,
    private readonly userKey: () => UserKey,
    private readonly vault: Vault,
    private readonly broadcast: (message: SocketMessage) => void,
  ) {
    this.sql = storage.sql;
  }

  watch(account: AccountId, calendars: readonly RemoteCalendarId[]): Promise<WatchResult> {
    return this.serially(async () => {
      const minted = await this.vault.mint(account);
      if (!minted.ok) return minted;
      const { accessToken } = minted.token;
      const held = new Set<RemoteCalendarId>();
      for (const subscription of this.forAccount(account)) {
        if (calendars.includes(subscription.calendar)) {
          held.add(subscription.calendar);
          continue;
        }
        this.forget(subscription.id);
        await this.send("DELETE", `/subscriptions/${subscription.id}`, accessToken);
      }
      const watched = calendars.filter((calendar) => held.has(calendar));
      for (const calendar of calendars) {
        if (held.has(calendar)) continue;
        const created = await this.createRemote(calendar, accessToken);
        if (created === "gone") continue;
        if (created === undefined) return { ok: false, reason: "providerUnavailable" };
        await this.adopt({ ...created, accountId: account, calendar });
        watched.push(calendar);
      }
      return { ok: true, calendars: watched };
    });
  }

  async receive(notifications: readonly GraphNotification[]): Promise<void> {
    const dirty = new Map<AccountId, Set<RemoteCalendarId>>();
    for (const { subscriptionId, event } of notifications) {
      const subscription = this.find(subscriptionId);
      if (subscription === undefined) continue;
      if (event === "reauthorizationRequired" || event === "subscriptionRemoved") {
        await this.jobs.schedule("renewSubscription", Date.now(), { subscriptionId });
      } else {
        dirty.set(subscription.accountId, (dirty.get(subscription.accountId) ?? new Set()).add(subscription.calendar));
      }
    }
    for (const [accountId, calendars] of dirty) this.broadcast({ type: "calendarsDirty", accountId, calendars: [...calendars] });
  }

  renew(subscriptionId: SubscriptionId): Promise<number | null> {
    return this.serially(async () => {
      const old = this.find(subscriptionId);
      if (old === undefined) return null;
      const minted = await this.vault.mint(old.accountId);
      if (!minted.ok && minted.reason !== "providerUnavailable") {
        this.forget(old.id);
        return null;
      }
      if (!minted.ok) throw new Error(`cannot mint a token to renew subscription ${subscriptionId}: ${minted.reason}`);
      const response = await this.send("PATCH", `/subscriptions/${old.id}`, minted.token.accessToken, { expirationDateTime: expiryFromNow() });
      if (response?.status === 404) return this.recreate(old, minted.token.accessToken);
      if (response === undefined || !response.ok) throw new Error(`provider refused to renew subscription ${subscriptionId}`);
      const expiresAt = Date.parse((await response.json<SubscriptionReply>()).expirationDateTime);
      this.sql.exec("UPDATE graph_subscriptions SET expires_at = ? WHERE id = ?", expiresAt, old.id);
      return expiresAt - RENEW_BEFORE_EXPIRY_MS;
    });
  }

  stopAll(account: AccountId): Promise<boolean> {
    return this.serially(async () => {
      const subscriptions = this.forAccount(account);
      if (subscriptions.length === 0) return true;
      const minted = await this.vault.mint(account);
      if (!minted.ok && minted.reason === "providerUnavailable") return false;
      for (const subscription of subscriptions) this.forget(subscription.id);
      if (minted.ok) await Promise.all(subscriptions.map((subscription) => this.send("DELETE", `/subscriptions/${subscription.id}`, minted.token.accessToken)));
      return true;
    });
  }

  private async recreate(old: Subscription, accessToken: string): Promise<null> {
    const created = await this.createRemote(old.calendar, accessToken);
    if (created === "gone") {
      this.forget(old.id);
      return null;
    }
    if (created === undefined) throw new Error(`provider refused to recreate subscription ${old.id}`);
    await this.adopt({ ...created, accountId: old.accountId, calendar: old.calendar }, old.id);
    this.broadcast({ type: "calendarsDirty", accountId: old.accountId, calendars: [old.calendar] });
    return null;
  }

  private find(id: SubscriptionId): Subscription | undefined {
    return this.sql.exec<Subscription>(`${SELECT_SUBSCRIPTIONS} WHERE id = ?`, id).toArray()[0];
  }

  private forAccount(account: AccountId): Subscription[] {
    return this.sql.exec<Subscription>(`${SELECT_SUBSCRIPTIONS} WHERE account_id = ? ORDER BY calendar`, account).toArray();
  }

  private forget(id: SubscriptionId): void {
    this.sql.exec("DELETE FROM graph_subscriptions WHERE id = ?", id);
  }

  private async adopt(subscription: Subscription, replacing?: SubscriptionId): Promise<void> {
    this.storage.transactionSync(() => {
      if (replacing !== undefined) this.forget(replacing);
      this.sql.exec(
        "INSERT INTO graph_subscriptions (id, account_id, calendar, expires_at) VALUES (?, ?, ?, ?)",
        subscription.id,
        subscription.accountId,
        subscription.calendar,
        subscription.expiresAt,
      );
    });
    await this.jobs.schedule("renewSubscription", subscription.expiresAt - RENEW_BEFORE_EXPIRY_MS, { subscriptionId: subscription.id });
  }

  private async createRemote(calendar: RemoteCalendarId, accessToken: string): Promise<{ id: SubscriptionId; expiresAt: number } | "gone" | undefined> {
    const response = await this.send("POST", "/subscriptions", accessToken, {
      changeType: "created,updated,deleted",
      notificationUrl: `${this.env.PUBLIC_BASE}/v1/hooks/graph`,
      lifecycleNotificationUrl: `${this.env.PUBLIC_BASE}/v1/hooks/graph`,
      resource: `me/calendars/${encodeURIComponent(calendar)}/events`,
      expirationDateTime: expiryFromNow(),
      clientState: await signClientState(this.env.ROUTING_KEY, this.userKey()),
    });
    if (response?.status === 404) return "gone";
    if (response === undefined || !response.ok) return undefined;
    const { id, expirationDateTime } = await response.json<SubscriptionReply>();
    return { id, expiresAt: Date.parse(expirationDateTime) };
  }

  private send(method: "POST" | "PATCH" | "DELETE", path: string, accessToken: string, body?: unknown): Promise<Response | undefined> {
    return sendJson(`${this.env.GRAPH_API_BASE}${path}`, method, accessToken, body);
  }
}
