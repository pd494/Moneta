import { RENEW_BEFORE_EXPIRY_MS, routingHmac, sameText, toHex } from "./channels";
import type { Jobs } from "./jobs";
import {
  parseWatchedSubscription,
  type AccountId,
  type GraphNotification,
  type MintResult,
  type RemoteCalendarId,
  type SocketMessage,
  type SubscriptionId,
  type UserKey,
  type WatchResult,
  type WatchedSubscription,
} from "./protocol";

export const GRAPH_SUBSCRIPTION_MIGRATION_STATEMENTS: readonly string[] = [
  `CREATE TABLE graph_subscriptions (
     id TEXT PRIMARY KEY,
     account_id TEXT NOT NULL,
     calendar TEXT NOT NULL,
     expires_at INTEGER NOT NULL,
     UNIQUE (account_id, calendar)
   )`,
];

export const SUBSCRIPTION_TTL_MS = (4230 - 30) * 60 * 1000;
const CLIENT_STATE_PATTERN = /^([0-9a-f]{64})\.[0-9a-f]{32}$/;
const CLIENT_STATE_MAC_LENGTH = 32;

export async function signClientState(routingKey: string, userKey: UserKey): Promise<string> {
  const mac = toHex(await routingHmac(routingKey, `${userKey}:graph`)).slice(0, CLIENT_STATE_MAC_LENGTH);
  return `${userKey}.${mac}`;
}

export async function userKeyOfGenuineClientState(routingKey: string, clientState: string): Promise<UserKey | undefined> {
  const userKey = CLIENT_STATE_PATTERN.exec(clientState)?.[1] as UserKey | undefined;
  if (userKey === undefined) return undefined;
  return sameText(clientState, await signClientState(routingKey, userKey)) ? userKey : undefined;
}

interface Subscription {
  id: SubscriptionId;
  accountId: AccountId;
  calendar: RemoteCalendarId;
  expiresAt: number;
}

interface SubscriptionRow {
  id: string;
  account_id: string;
  calendar: string;
  expires_at: number;
  [column: string]: SqlStorageValue;
}

function readSubscription(row: SubscriptionRow): Subscription {
  return { id: row.id as SubscriptionId, accountId: row.account_id as AccountId, calendar: row.calendar as RemoteCalendarId, expiresAt: row.expires_at };
}

export interface GraphSubscriptionsOptions {
  storage: DurableObjectStorage;
  jobs: Jobs;
  userKey: () => UserKey;
  routingKey: string;
  graphApi: string;
  hookUrl: string;
  mint: (account: AccountId) => Promise<MintResult>;
  broadcast: (message: SocketMessage) => void;
}

export class GraphSubscriptions {
  private readonly sql: SqlStorage;
  private tail: Promise<unknown> = Promise.resolve();

  constructor(private readonly options: GraphSubscriptionsOptions) {
    this.sql = options.storage.sql;
  }

  watch(account: AccountId, calendars: readonly RemoteCalendarId[]): Promise<WatchResult> {
    return this.serially(async () => {
      const minted = await this.options.mint(account);
      if (!minted.ok) return minted;
      const existing = this.forAccount(account);
      const wanted = new Set<string>(calendars);
      for (const stale of existing.filter((subscription) => !wanted.has(subscription.calendar))) {
        this.forget(stale.id);
        await this.send("DELETE", `/subscriptions/${stale.id}`, minted.token.accessToken);
      }
      const held = new Set<string>(existing.map((subscription) => subscription.calendar));
      for (const calendar of calendars.filter((candidate) => !held.has(candidate))) {
        const created = await this.createRemote(calendar, minted.token.accessToken);
        if (created === undefined || created === "gone") return { ok: false, reason: "providerUnavailable" };
        await this.adopt({ ...created, accountId: account, calendar });
      }
      return { ok: true, calendars: [...calendars] };
    });
  }

  async receive(notifications: readonly GraphNotification[]): Promise<void> {
    const dirty = new Map<AccountId, Set<RemoteCalendarId>>();
    for (const { subscriptionId, event } of notifications) {
      const subscription = this.find(subscriptionId);
      if (subscription === undefined) continue;
      if (event === "reauthorizationRequired" || event === "subscriptionRemoved") {
        await this.options.jobs.schedule("renewSubscription", Date.now(), { subscriptionId });
      } else {
        dirty.set(subscription.accountId, (dirty.get(subscription.accountId) ?? new Set()).add(subscription.calendar));
      }
    }
    for (const [accountId, calendars] of dirty) this.options.broadcast({ type: "calendarsDirty", accountId, calendars: [...calendars] });
  }

  renew(subscriptionId: SubscriptionId): Promise<number | null> {
    return this.serially(async () => {
      const old = this.find(subscriptionId);
      if (old === undefined) return null;
      const minted = await this.options.mint(old.accountId);
      if (!minted.ok && minted.reason !== "providerUnavailable") {
        this.forget(old.id);
        return null;
      }
      if (!minted.ok) throw new Error(`cannot mint a token to renew subscription ${subscriptionId}: ${minted.reason}`);
      const response = await this.send("PATCH", `/subscriptions/${old.id}`, minted.token.accessToken, { expirationDateTime: expiryFromNow() });
      if (response?.status === 404) {
        const created = await this.createRemote(old.calendar, minted.token.accessToken);
        if (created === "gone") {
          this.forget(old.id);
          return null;
        }
        if (created === undefined) throw new Error(`provider refused to recreate subscription ${subscriptionId}`);
        await this.adopt({ ...created, accountId: old.accountId, calendar: old.calendar }, old.id);
        this.options.broadcast({ type: "calendarsDirty", accountId: old.accountId, calendars: [old.calendar] });
        return null;
      }
      const renewed = response?.ok === true ? parseWatchedSubscription(await response.json().catch(() => undefined)) : undefined;
      if (renewed === undefined || !renewed.ok) throw new Error(`provider refused to renew subscription ${subscriptionId}`);
      this.sql.exec("UPDATE graph_subscriptions SET expires_at = ? WHERE id = ?", renewed.value.expiresAt, old.id);
      return renewed.value.expiresAt - RENEW_BEFORE_EXPIRY_MS;
    });
  }

  stopAll(account: AccountId): Promise<boolean> {
    return this.serially(async () => {
      const subscriptions = this.forAccount(account);
      if (subscriptions.length === 0) return true;
      const minted = await this.options.mint(account);
      if (!minted.ok && minted.reason === "providerUnavailable") return false;
      for (const subscription of subscriptions) this.forget(subscription.id);
      if (minted.ok) await Promise.all(subscriptions.map((subscription) => this.send("DELETE", `/subscriptions/${subscription.id}`, minted.token.accessToken)));
      return true;
    });
  }

  private serially<T>(run: () => Promise<T>): Promise<T> {
    const next = this.tail.then(run, run);
    this.tail = next.catch(() => undefined);
    return next;
  }

  private find(id: SubscriptionId): Subscription | undefined {
    const row = this.sql.exec<SubscriptionRow>("SELECT * FROM graph_subscriptions WHERE id = ?", id).toArray()[0];
    return row === undefined ? undefined : readSubscription(row);
  }

  private forAccount(account: AccountId): Subscription[] {
    return this.sql.exec<SubscriptionRow>("SELECT * FROM graph_subscriptions WHERE account_id = ? ORDER BY calendar", account).toArray().map(readSubscription);
  }

  private forget(id: SubscriptionId): void {
    this.sql.exec("DELETE FROM graph_subscriptions WHERE id = ?", id);
  }

  private async adopt(subscription: Subscription, replacing?: SubscriptionId): Promise<void> {
    this.options.storage.transactionSync(() => {
      if (replacing !== undefined) this.forget(replacing);
      this.sql.exec(
        "INSERT INTO graph_subscriptions (id, account_id, calendar, expires_at) VALUES (?, ?, ?, ?)",
        subscription.id,
        subscription.accountId,
        subscription.calendar,
        subscription.expiresAt,
      );
    });
    await this.options.jobs.schedule("renewSubscription", subscription.expiresAt - RENEW_BEFORE_EXPIRY_MS, { subscriptionId: subscription.id });
  }

  private async createRemote(calendar: RemoteCalendarId, accessToken: string): Promise<WatchedSubscription | "gone" | undefined> {
    const response = await this.send("POST", "/subscriptions", accessToken, {
      changeType: "created,updated,deleted",
      notificationUrl: this.options.hookUrl,
      lifecycleNotificationUrl: this.options.hookUrl,
      resource: `me/calendars/${encodeURIComponent(calendar)}/events`,
      expirationDateTime: expiryFromNow(),
      clientState: await signClientState(this.options.routingKey, this.options.userKey()),
    });
    if (response?.status === 404) return "gone";
    if (response === undefined || !response.ok) return undefined;
    const watched = parseWatchedSubscription(await response.json().catch(() => undefined));
    return watched.ok ? watched.value : undefined;
  }

  private async send(method: string, path: string, accessToken: string, body?: unknown): Promise<Response | undefined> {
    try {
      return await fetch(`${this.options.graphApi}${path}`, {
        method,
        headers: { authorization: `Bearer ${accessToken}`, "content-type": "application/json" },
        ...(body === undefined ? {} : { body: JSON.stringify(body) }),
      });
    } catch {
      return undefined;
    }
  }
}

function expiryFromNow(): string {
  return new Date(Date.now() + SUBSCRIPTION_TTL_MS).toISOString();
}
