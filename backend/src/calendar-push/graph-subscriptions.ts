import { z } from "zod";
import { hmacHex, sameText } from "../core/crypto";
import { formatTicket, parseTicket, type GraphNotification, type Refusal } from "../core/protocol";
import type { UserDO } from "../core/user-durable-object";
import { reconcile, RENEW_BEFORE_EXPIRY_MS, sendJson, serialQueue, type Opened } from "./calendar-watch";

const GRAPH_API = "https://graph.microsoft.com/v1.0";
const MINUTE_MS = 60 * 1000;
const GRAPH_MAX_SUBSCRIPTION_MINUTES = 4230;
const SUBSCRIPTION_EXPIRY_MARGIN_MINUTES = 30;
const SUBSCRIPTION_TTL_MS = (GRAPH_MAX_SUBSCRIPTION_MINUTES - SUBSCRIPTION_EXPIRY_MARGIN_MINUTES) * MINUTE_MS;
const CLIENT_STATE_MAC_LENGTH = 32;
const SELECT_SUBSCRIPTIONS = "SELECT id, account_id AS accountId, calendar FROM graph_subscriptions";
const SubscriptionReply = z.object({ id: z.string(), expirationDateTime: z.string() });

type Subscription = { id: string; accountId: string; calendar: string };

async function clientState(routingKey: string, userKey: string): Promise<string> {
  return formatTicket(userKey, (await hmacHex(routingKey, `${userKey}:graph`)).slice(0, CLIENT_STATE_MAC_LENGTH));
}

export async function userKeyOfClientState(routingKey: string, state: string): Promise<string | undefined> {
  const { userKey } = parseTicket(state);
  return sameText(state, await clientState(routingKey, userKey)) ? userKey : undefined;
}

function expiryFromNow(): string {
  return new Date(Date.now() + SUBSCRIPTION_TTL_MS).toISOString();
}

export class GraphSubscriptions {
  private readonly serially = serialQueue();

  constructor(private readonly user: UserDO) {}

  async receive(notifications: readonly GraphNotification[]): Promise<void> {
    const dirty = new Map<string, Set<string>>();
    for (const { subscriptionId, lifecycleEvent } of notifications) {
      const subscription = this.find(subscriptionId);
      if (subscription === undefined) continue;
      if (lifecycleEvent === "reauthorizationRequired" || lifecycleEvent === "subscriptionRemoved") {
        await this.user.jobs.schedule("renewSubscription", subscriptionId, Date.now(), { subscriptionId });
      } else {
        const { accountId, calendar } = subscription;
        dirty.set(accountId, (dirty.get(accountId) ?? new Set()).add(calendar));
      }
    }
    for (const [accountId, calendars] of dirty) this.user.broadcast({ type: "calendarsDirty", accountId, calendars: [...calendars] }, null);
  }

  watch(accountId: string, calendars: readonly string[]): Promise<string[] | Refusal> {
    return this.serially(async () => {
      const minted = await this.user.vault.mint(accountId);
      if (typeof minted === "string") return minted;
      return reconcile(
        this.forAccount(accountId),
        calendars,
        (calendar) => this.open(accountId, calendar, minted.accessToken),
        (subscription) => this.stop(subscription, minted.accessToken),
      );
    });
  }

  renew(id: string): Promise<number | null> {
    return this.serially(async () => {
      const old = this.find(id);
      if (old === undefined) return null;
      const minted = await this.user.vault.mint(old.accountId);
      if (minted === "providerUnavailable") throw new Error(`cannot mint a token to renew ${id}`);
      if (typeof minted === "string") {
        this.forget(id);
        return null;
      }
      const response = await sendJson(`${GRAPH_API}/subscriptions/${id}`, "PATCH", minted.accessToken, { expirationDateTime: expiryFromNow() });
      if (response?.status === 404) {
        const opened = await this.open(old.accountId, old.calendar, minted.accessToken, id);
        if (opened === "providerUnavailable") throw new Error(`provider refused to renew ${id}`);
        if (opened === "unwatchable") this.forget(id);
        else this.user.broadcast({ type: "calendarsDirty", accountId: old.accountId, calendars: [old.calendar] }, null);
        return null;
      }
      if (!response?.ok) throw new Error(`provider refused to renew subscription ${id}`);
      const expiresAt = Date.parse(SubscriptionReply.pick({ expirationDateTime: true }).parse(await response.json()).expirationDateTime);
      this.user.sql.exec("UPDATE graph_subscriptions SET expires_at = ? WHERE id = ?", expiresAt, id);
      return expiresAt - RENEW_BEFORE_EXPIRY_MS;
    });
  }

  stopAll(accountId: string): Promise<boolean> {
    return this.serially(async () => {
      const subscriptions = this.forAccount(accountId);
      if (subscriptions.length === 0) return true;
      const minted = await this.user.vault.mint(accountId);
      if (minted === "providerUnavailable") return false;
      if (typeof minted === "string") this.user.sql.exec("DELETE FROM graph_subscriptions WHERE account_id = ?", accountId);
      else await Promise.all(subscriptions.map((subscription) => this.stop(subscription, minted.accessToken)));
      return true;
    });
  }

  private async open(accountId: string, calendar: string, accessToken: string, replacing?: string): Promise<Opened> {
    const notificationUrl = `${this.user.env.PUBLIC_BASE}/v1/hooks/graph`;
    const response = await sendJson(`${GRAPH_API}/subscriptions`, "POST", accessToken, {
      changeType: "created,updated,deleted",
      notificationUrl,
      lifecycleNotificationUrl: notificationUrl,
      resource: `me/calendars/${encodeURIComponent(calendar)}/events`,
      expirationDateTime: expiryFromNow(),
      clientState: await clientState(this.user.env.ROUTING_KEY, this.user.userKey()),
    });
    if (response?.status === 404) return "unwatchable";
    if (!response?.ok) return "providerUnavailable";
    const { id, expirationDateTime } = SubscriptionReply.parse(await response.json());
    const expiresAt = Date.parse(expirationDateTime);
    this.user.storage.transactionSync(() => {
      if (replacing !== undefined) this.forget(replacing);
      this.user.sql.exec("INSERT INTO graph_subscriptions (id, account_id, calendar, expires_at) VALUES (?, ?, ?, ?)", id, accountId, calendar, expiresAt);
    });
    await this.user.jobs.schedule("renewSubscription", id, expiresAt - RENEW_BEFORE_EXPIRY_MS, { subscriptionId: id });
    return "opened";
  }

  private async stop(subscription: Subscription, accessToken: string): Promise<void> {
    this.forget(subscription.id);
    await sendJson(`${GRAPH_API}/subscriptions/${subscription.id}`, "DELETE", accessToken);
  }

  private find(id: string): Subscription | undefined {
    return this.user.sql.exec<Subscription>(`${SELECT_SUBSCRIPTIONS} WHERE id = ?`, id).toArray()[0];
  }

  private forAccount(accountId: string): Subscription[] {
    return this.user.sql.exec<Subscription>(`${SELECT_SUBSCRIPTIONS} WHERE account_id = ? ORDER BY id`, accountId).toArray();
  }

  private forget(id: string): void {
    this.user.sql.exec("DELETE FROM graph_subscriptions WHERE id = ?", id);
  }
}
