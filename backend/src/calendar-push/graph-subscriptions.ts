import { eq } from "drizzle-orm";
import { z } from "zod";
import { hmacHex, sameText } from "../core/crypto";
import { formatTicket, SubscriptionId, type AccountId, type GraphNotification, type Refusal, type Ticket, type Token, type UserKey } from "../core/protocol";
import { graphSubscriptions } from "../core/schema";
import { CalendarWatch, type Opened } from "./calendar-watch";

const GRAPH_API = "https://graph.microsoft.com/v1.0";
const MINUTE_MS = 60 * 1000;
const GRAPH_MAX_SUBSCRIPTION_MINUTES = 4230;
const SUBSCRIPTION_EXPIRY_MARGIN_MINUTES = 30;
const SUBSCRIPTION_TTL_MS = (GRAPH_MAX_SUBSCRIPTION_MINUTES - SUBSCRIPTION_EXPIRY_MARGIN_MINUTES) * MINUTE_MS;
const CLIENT_STATE_MAC_LENGTH = 32;
const SubscriptionReply = z.object({ id: SubscriptionId, expirationDateTime: z.string() });

type Subscription = typeof graphSubscriptions.$inferSelect;

function expiryFromNow(): string {
  return new Date(Date.now() + SUBSCRIPTION_TTL_MS).toISOString();
}

export class GraphSubscriptions extends CalendarWatch {
  static async isGenuine(routingKey: string, clientState: Ticket): Promise<boolean> {
    return sameText(clientState.secret, await GraphSubscriptions.clientStateMac(routingKey, clientState.userKey));
  }

  private static async clientStateMac(routingKey: string, userKey: UserKey): Promise<string> {
    return (await hmacHex({ key: routingKey, message: `${userKey}:graph` })).slice(0, CLIENT_STATE_MAC_LENGTH);
  }

  async receive(notifications: readonly GraphNotification[]): Promise<void> {
    const dirty = new Map<AccountId, Set<string>>();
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

  watch(accountId: AccountId, calendars: readonly string[]): Promise<string[] | Refusal> {
    return this.serially(async () => {
      const minted = await this.user.vault.mint(accountId);
      if (typeof minted === "string") return minted;
      return this.reconcile(
        this.forAccount(accountId),
        calendars,
        (calendar) => this.open(accountId, calendar, minted),
        (subscription) => this.stop(subscription, minted),
      );
    });
  }

  renew(id: SubscriptionId): Promise<number | null> {
    return this.serially(async () => {
      const old = this.find(id);
      if (old === undefined) return null;
      const minted = await this.user.vault.mint(old.accountId);
      if (minted === "providerUnavailable") throw new Error(`cannot mint a token to renew ${id}`);
      if (typeof minted === "string") {
        this.forget(id);
        return null;
      }
      const response = await this.send(`${GRAPH_API}/subscriptions/${id}`, "PATCH", minted, { expirationDateTime: expiryFromNow() });
      if (response?.status === 404) {
        const opened = await this.open(old.accountId, old.calendar, minted, id);
        if (opened === "providerUnavailable") throw new Error(`provider refused to renew ${id}`);
        if (opened === "unwatchable") this.forget(id);
        else this.user.broadcast({ type: "calendarsDirty", accountId: old.accountId, calendars: [old.calendar] }, null);
        return null;
      }
      if (!response?.ok) throw new Error(`provider refused to renew subscription ${id}`);
      const expiresAt = Date.parse(SubscriptionReply.pick({ expirationDateTime: true }).parse(await response.json()).expirationDateTime);
      this.user.db.update(graphSubscriptions).set({ expiresAt }).where(eq(graphSubscriptions.id, id)).run();
      return this.renewAt(expiresAt);
    });
  }

  stopAll(accountId: AccountId): Promise<boolean> {
    return this.serially(async () => {
      const subscriptions = this.forAccount(accountId);
      if (subscriptions.length === 0) return true;
      const minted = await this.user.vault.mint(accountId);
      if (minted === "providerUnavailable") return false;
      if (typeof minted === "string") this.user.db.delete(graphSubscriptions).where(eq(graphSubscriptions.accountId, accountId)).run();
      else await Promise.all(subscriptions.map((subscription) => this.stop(subscription, minted)));
      return true;
    });
  }

  private async open(accountId: AccountId, calendar: string, token: Token, replacing?: SubscriptionId): Promise<Opened> {
    const notificationUrl = `${this.user.env.PUBLIC_BASE}/v1/hooks/graph`;
    const userKey = this.user.userKey();
    const response = await this.send(`${GRAPH_API}/subscriptions`, "POST", token, {
      changeType: "created,updated,deleted",
      notificationUrl,
      lifecycleNotificationUrl: notificationUrl,
      resource: `me/calendars/${encodeURIComponent(calendar)}/events`,
      expirationDateTime: expiryFromNow(),
      clientState: formatTicket(userKey, await GraphSubscriptions.clientStateMac(this.user.env.ROUTING_KEY, userKey)),
    });
    if (response?.status === 404) return "unwatchable";
    if (!response?.ok) return "providerUnavailable";
    const { id, expirationDateTime } = SubscriptionReply.parse(await response.json());
    const expiresAt = Date.parse(expirationDateTime);
    this.user.storage.transactionSync(() => {
      if (replacing !== undefined) this.forget(replacing);
      this.user.db.insert(graphSubscriptions).values({ id, accountId, calendar, expiresAt }).run();
    });
    await this.user.jobs.schedule("renewSubscription", id, this.renewAt(expiresAt), { subscriptionId: id });
    return "opened";
  }

  private async stop(subscription: Subscription, token: Token): Promise<void> {
    this.forget(subscription.id);
    await this.send(`${GRAPH_API}/subscriptions/${subscription.id}`, "DELETE", token);
  }

  private find(id: SubscriptionId): Subscription | undefined {
    return this.user.db.select().from(graphSubscriptions).where(eq(graphSubscriptions.id, id)).get();
  }

  private forAccount(accountId: AccountId): Subscription[] {
    return this.user.db.select().from(graphSubscriptions).where(eq(graphSubscriptions.accountId, accountId)).orderBy(graphSubscriptions.id).all();
  }

  private forget(id: SubscriptionId): void {
    this.user.db.delete(graphSubscriptions).where(eq(graphSubscriptions.id, id)).run();
  }
}
