import { eq } from "drizzle-orm";
import { z } from "zod";
import { hmacHex } from "../core/crypto";
import { ChannelId, formatTicket, type AccountId, type Refusal, type Token, type UserKey } from "../core/protocol";
import { channels } from "../core/schema";
import { CalendarWatch, type Opened } from "./calendar-watch";

const GOOGLE_CALENDAR_API = "https://www.googleapis.com/calendar/v3";
const CHANNEL_TTL_SECONDS = 7 * 24 * 60 * 60;
const PUSH_NOT_SUPPORTED = "pushNotSupportedForRequestedResource";
const ChannelReply = z.object({ resourceId: z.string(), expiration: z.string() });

type Channel = typeof channels.$inferSelect;

export class GoogleChannels extends CalendarWatch {
  static secret(routingKey: string, userKey: UserKey, channelId: ChannelId): Promise<string> {
    return hmacHex({ key: routingKey, message: `${userKey}:${channelId}` });
  }

  receive(channelId: ChannelId, state: "sync" | "changed"): boolean {
    const channel = this.find(channelId);
    if (channel !== undefined && state === "changed") {
      this.user.broadcast({ type: "calendarsDirty", accountId: channel.accountId, calendars: channel.calendar === null ? "list" : [channel.calendar] }, null);
    }
    return channel !== undefined;
  }

  watch(accountId: AccountId, calendars: readonly string[]): Promise<string[] | Refusal> {
    return this.serially(async () => {
      const minted = await this.user.vault.mint(accountId);
      if (typeof minted === "string") return minted;
      const watched = await this.reconcile(
        this.forAccount(accountId),
        [null, ...calendars],
        (calendar) => this.open(accountId, calendar, minted),
        (channel) => this.stop(channel, minted),
      );
      return typeof watched === "string" ? watched : watched.filter((calendar) => calendar !== null);
    });
  }

  renew(id: ChannelId): Promise<null> {
    return this.serially(async () => {
      const old = this.find(id);
      if (old === undefined) return null;
      const minted = await this.user.vault.mint(old.accountId);
      if (minted === "providerUnavailable") throw new Error(`cannot mint a token to renew ${id}`);
      if (typeof minted === "string") {
        this.forget(id);
        return null;
      }
      const opened = await this.open(old.accountId, old.calendar, minted, id);
      if (opened === "providerUnavailable") throw new Error(`provider refused to renew ${id}`);
      await this.stop(old, minted);
      return null;
    });
  }

  stopAll(accountId: AccountId): Promise<boolean> {
    return this.serially(async () => {
      const watched = this.forAccount(accountId);
      if (watched.length === 0) return true;
      const minted = await this.user.vault.mint(accountId);
      if (minted === "providerUnavailable") return false;
      if (typeof minted === "string") this.user.db.delete(channels).where(eq(channels.accountId, accountId)).run();
      else await Promise.all(watched.map((channel) => this.stop(channel, minted)));
      return true;
    });
  }

  private async open(accountId: AccountId, calendar: string | null, token: Token, replacing?: ChannelId): Promise<Opened> {
    const id = ChannelId.parse(crypto.randomUUID());
    const userKey = this.user.userKey();
    const path = calendar === null ? "/users/me/calendarList/watch" : `/calendars/${encodeURIComponent(calendar)}/events/watch`;
    const response = await this.send(`${GOOGLE_CALENDAR_API}${path}`, "POST", token, {
      id,
      type: "web_hook",
      address: `${this.user.env.PUBLIC_BASE}/v1/hooks/google`,
      token: formatTicket(userKey, await GoogleChannels.secret(this.user.env.ROUTING_KEY, userKey, id)),
      params: { ttl: String(CHANNEL_TTL_SECONDS) },
    });
    if (response === undefined) return "providerUnavailable";
    if (!response.ok) return response.status === 400 && (await response.text()).includes(PUSH_NOT_SUPPORTED) ? "unwatchable" : "providerUnavailable";
    const { resourceId, expiration } = ChannelReply.parse(await response.json());
    const expiresAt = Number(expiration);
    this.user.storage.transactionSync(() => {
      if (replacing !== undefined) this.forget(replacing);
      this.user.db.insert(channels).values({ id, accountId, kind: calendar === null ? "list" : "events", calendar, resourceId, expiresAt }).run();
    });
    await this.user.jobs.schedule("renewChannel", id, this.renewAt(expiresAt), { channelId: id });
    return "opened";
  }

  private async stop(channel: Channel, token: Token): Promise<void> {
    this.forget(channel.id);
    await this.send(`${GOOGLE_CALENDAR_API}/channels/stop`, "POST", token, { id: channel.id, resourceId: channel.resourceId });
  }

  private find(id: ChannelId): Channel | undefined {
    return this.user.db.select().from(channels).where(eq(channels.id, id)).get();
  }

  private forAccount(accountId: AccountId): Channel[] {
    return this.user.db.select().from(channels).where(eq(channels.accountId, accountId)).orderBy(channels.id).all();
  }

  private forget(id: ChannelId): void {
    this.user.db.delete(channels).where(eq(channels.id, id)).run();
  }
}
