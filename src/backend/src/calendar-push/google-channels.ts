import { eq } from "drizzle-orm";
import { z } from "zod";
import { hmacHex } from "../core/crypto";
import { ChannelId, formatTicket, type AccountId, type Token, type UserKey } from "../core/protocol";
import { channels } from "../core/schema";
import { CalendarWatch, type Opened } from "./calendar-watch";

const GOOGLE_CALENDAR_API = "https://www.googleapis.com/calendar/v3";
const CHANNEL_TTL_SECONDS = 7 * 24 * 60 * 60;
const PUSH_NOT_SUPPORTED = "pushNotSupportedForRequestedResource";
const ChannelReply = z.object({ resourceId: z.string(), expiration: z.string() });

type Channel = typeof channels.$inferSelect;

export class GoogleChannels extends CalendarWatch<Channel> {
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

  protected override targets(calendars: readonly string[]): (string | null)[] {
    return [null, ...calendars];
  }

  protected override async refresh(old: Channel, token: Token): Promise<null> {
    const opened = await this.open(old.accountId, old.calendar, token, old.id);
    if (opened === "providerUnavailable") throw new Error(`provider refused to renew ${old.id}`);
    await this.stop(old, token);
    return null;
  }

  protected override async open(accountId: AccountId, calendar: string | null, token: Token, replacing?: ChannelId): Promise<Opened> {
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

  protected override async stop(channel: Channel, token: Token): Promise<void> {
    this.forget(channel.id);
    await this.send(`${GOOGLE_CALENDAR_API}/channels/stop`, "POST", token, { id: channel.id, resourceId: channel.resourceId });
  }

  protected override find(id: ChannelId): Channel | undefined {
    return this.user.db.select().from(channels).where(eq(channels.id, id)).get();
  }

  protected override forAccount(accountId: AccountId): Channel[] {
    return this.user.db.select().from(channels).where(eq(channels.accountId, accountId)).orderBy(channels.id).all();
  }

  protected override forget(id: ChannelId): void {
    this.user.db.delete(channels).where(eq(channels.id, id)).run();
  }

  protected override forgetAccount(accountId: AccountId): void {
    this.user.db.delete(channels).where(eq(channels.accountId, accountId)).run();
  }
}
