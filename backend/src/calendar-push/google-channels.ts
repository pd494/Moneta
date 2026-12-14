import { z } from "zod";
import { hmacHex } from "../core/crypto";
import { formatTicket, type Refusal } from "../core/protocol";
import type { UserDO } from "../core/user-durable-object";
import { reconcile, RENEW_BEFORE_EXPIRY_MS, sendJson, serialQueue, type Opened } from "./calendar-watch";

const GOOGLE_CALENDAR_API = "https://www.googleapis.com/calendar/v3";
const CHANNEL_TTL_SECONDS = 7 * 24 * 60 * 60;
const PUSH_NOT_SUPPORTED = "pushNotSupportedForRequestedResource";
const SELECT_CHANNELS = "SELECT id, account_id AS accountId, calendar, resource_id AS resourceId FROM channels";
const ChannelReply = z.object({ resourceId: z.string(), expiration: z.string() });

type Channel = { id: string; accountId: string; calendar: string | null; resourceId: string };

export async function channelToken(routingKey: string, userKey: string, channelId: string): Promise<string> {
  return formatTicket(userKey, await hmacHex(routingKey, `${userKey}:${channelId}`));
}

export class GoogleChannels {
  private readonly serially = serialQueue();

  constructor(private readonly user: UserDO) {}

  receive(channelId: string, state: "sync" | "changed"): boolean {
    const channel = this.find(channelId);
    if (channel !== undefined && state === "changed") {
      this.user.broadcast({ type: "calendarsDirty", accountId: channel.accountId, calendars: channel.calendar === null ? "list" : [channel.calendar] }, null);
    }
    return channel !== undefined;
  }

  watch(accountId: string, calendars: readonly string[]): Promise<string[] | Refusal> {
    return this.serially(async () => {
      const minted = await this.user.vault.mint(accountId);
      if (typeof minted === "string") return minted;
      const watched = await reconcile(
        this.forAccount(accountId),
        [null, ...calendars],
        (calendar) => this.open(accountId, calendar, minted.accessToken),
        (channel) => this.stop(channel, minted.accessToken),
      );
      return typeof watched === "string" ? watched : watched.filter((calendar) => calendar !== null);
    });
  }

  renew(id: string): Promise<null> {
    return this.serially(async () => {
      const old = this.find(id);
      if (old === undefined) return null;
      const minted = await this.user.vault.mint(old.accountId);
      if (minted === "providerUnavailable") throw new Error(`cannot mint a token to renew ${id}`);
      if (typeof minted === "string") {
        this.forget(id);
        return null;
      }
      const opened = await this.open(old.accountId, old.calendar, minted.accessToken, id);
      if (opened === "providerUnavailable") throw new Error(`provider refused to renew ${id}`);
      await this.stop(old, minted.accessToken);
      return null;
    });
  }

  stopAll(accountId: string): Promise<boolean> {
    return this.serially(async () => {
      const channels = this.forAccount(accountId);
      if (channels.length === 0) return true;
      const minted = await this.user.vault.mint(accountId);
      if (minted === "providerUnavailable") return false;
      if (typeof minted === "string") this.user.sql.exec("DELETE FROM channels WHERE account_id = ?", accountId);
      else await Promise.all(channels.map((channel) => this.stop(channel, minted.accessToken)));
      return true;
    });
  }

  private async open(accountId: string, calendar: string | null, accessToken: string, replacing?: string): Promise<Opened> {
    const id = crypto.randomUUID();
    const path = calendar === null ? "/users/me/calendarList/watch" : `/calendars/${encodeURIComponent(calendar)}/events/watch`;
    const response = await sendJson(`${GOOGLE_CALENDAR_API}${path}`, "POST", accessToken, {
      id,
      type: "web_hook",
      address: `${this.user.env.PUBLIC_BASE}/v1/hooks/google`,
      token: await channelToken(this.user.env.ROUTING_KEY, this.user.userKey(), id),
      params: { ttl: String(CHANNEL_TTL_SECONDS) },
    });
    if (response === undefined) return "providerUnavailable";
    if (!response.ok) return response.status === 400 && (await response.text()).includes(PUSH_NOT_SUPPORTED) ? "unwatchable" : "providerUnavailable";
    const { resourceId, expiration } = ChannelReply.parse(await response.json());
    const expiresAt = Number(expiration);
    this.user.storage.transactionSync(() => {
      if (replacing !== undefined) this.forget(replacing);
      const query = "INSERT INTO channels (id, account_id, kind, calendar, resource_id, expires_at) VALUES (?, ?, ?, ?, ?, ?)";
      this.user.sql.exec(query, id, accountId, calendar === null ? "list" : "events", calendar, resourceId, expiresAt);
    });
    await this.user.jobs.schedule("renewChannel", id, expiresAt - RENEW_BEFORE_EXPIRY_MS, { channelId: id });
    return "opened";
  }

  private async stop(channel: Channel, accessToken: string): Promise<void> {
    this.forget(channel.id);
    await sendJson(`${GOOGLE_CALENDAR_API}/channels/stop`, "POST", accessToken, { id: channel.id, resourceId: channel.resourceId });
  }

  private find(id: string): Channel | undefined {
    return this.user.sql.exec<Channel>(`${SELECT_CHANNELS} WHERE id = ?`, id).toArray()[0];
  }

  private forAccount(accountId: string): Channel[] {
    return this.user.sql.exec<Channel>(`${SELECT_CHANNELS} WHERE account_id = ? ORDER BY id`, accountId).toArray();
  }

  private forget(id: string): void {
    this.user.sql.exec("DELETE FROM channels WHERE id = ?", id);
  }
}
