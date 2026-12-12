import type { Vault } from "../auth/token-vault";
import type { Env } from "../core/worker";
import { RENEW_BEFORE_EXPIRY_MS, type Jobs } from "./job-scheduler";
import { routingHmac, sameText, toHex, type AccountId, type ChannelId, type GoogleHook, type RemoteCalendarId, type SocketMessage, type UserKey, type WatchResult } from "../core/protocol";

export const CHANNEL_MIGRATION_STATEMENTS: readonly string[] = [
  `CREATE TABLE channels (
     id TEXT PRIMARY KEY,
     account_id TEXT NOT NULL,
     kind TEXT NOT NULL CHECK (kind IN ('list', 'events')),
     calendar TEXT,
     resource_id TEXT NOT NULL,
     expires_at INTEGER NOT NULL,
     CHECK ((kind = 'events') = (calendar IS NOT NULL))
   )`,
  `CREATE UNIQUE INDEX channels_by_target ON channels (account_id, kind, COALESCE(calendar, ''))`,
];

const CHANNEL_TTL_SECONDS = 7 * 24 * 60 * 60;
const SELECT_CHANNELS = "SELECT id, account_id AS accountId, calendar, resource_id AS resourceId, expires_at AS expiresAt FROM channels";

type Channel = {
  id: ChannelId;
  accountId: AccountId;
  calendar: RemoteCalendarId | null;
  resourceId: string;
  expiresAt: number;
};

async function signChannelToken(routingKey: string, userKey: UserKey, channelId: ChannelId): Promise<string> {
  return `${userKey}.${toHex(await routingHmac(routingKey, `${userKey}:${channelId}`))}`;
}

export async function isGenuineChannelToken(routingKey: string, hook: GoogleHook): Promise<boolean> {
  return sameText(hook.token, await signChannelToken(routingKey, hook.userKey, hook.channelId));
}

export function serialQueue(): <T>(task: () => Promise<T>) => Promise<T> {
  let tail: Promise<unknown> = Promise.resolve();
  return (task) => {
    const next = tail.then(task, task);
    tail = next.catch(() => undefined);
    return next;
  };
}

export async function sendJson(url: string, method: "POST" | "PATCH" | "DELETE", accessToken: string, body?: unknown): Promise<Response | undefined> {
  try {
    return await fetch(url, {
      method,
      headers: { authorization: `Bearer ${accessToken}`, "content-type": "application/json" },
      body: body === undefined ? null : JSON.stringify(body),
    });
  } catch {
    return undefined;
  }
}

export class Channels {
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

  receive(channelId: ChannelId, state: "sync" | "changed"): boolean {
    const channel = this.find(channelId);
    if (channel === undefined) return false;
    if (state === "changed") {
      this.broadcast({ type: "calendarsDirty", accountId: channel.accountId, calendars: channel.calendar === null ? "list" : [channel.calendar] });
    }
    return true;
  }

  watch(account: AccountId, calendars: readonly RemoteCalendarId[]): Promise<WatchResult> {
    return this.serially(async () => {
      const minted = await this.vault.mint(account);
      if (!minted.ok) return minted;
      const { accessToken } = minted.token;
      const wanted = new Set<RemoteCalendarId | null>([null, ...calendars]);
      const held = new Set<RemoteCalendarId | null>();
      for (const channel of this.forAccount(account)) {
        if (wanted.has(channel.calendar)) {
          held.add(channel.calendar);
          continue;
        }
        this.forget(channel.id);
        await this.stopRemote(channel, accessToken);
      }
      const watched = calendars.filter((calendar) => held.has(calendar));
      for (const calendar of wanted) {
        if (held.has(calendar)) continue;
        const created = await this.createRemote(account, calendar, accessToken);
        if (created === "unwatchable") continue;
        if (created === undefined) return { ok: false, reason: "providerUnavailable" };
        await this.adopt(created);
        if (calendar !== null) watched.push(calendar);
      }
      return { ok: true, calendars: watched };
    });
  }

  renew(channelId: ChannelId): Promise<null> {
    return this.serially(async () => {
      const old = this.find(channelId);
      if (old === undefined) return null;
      const minted = await this.vault.mint(old.accountId);
      if (!minted.ok && minted.reason !== "providerUnavailable") {
        this.forget(old.id);
        return null;
      }
      if (!minted.ok) throw new Error(`cannot mint a token to renew channel ${channelId}: ${minted.reason}`);
      const created = await this.createRemote(old.accountId, old.calendar, minted.token.accessToken);
      if (created === "unwatchable") {
        this.forget(old.id);
        await this.stopRemote(old, minted.token.accessToken);
        return null;
      }
      if (created === undefined) throw new Error(`provider refused to renew channel ${channelId}`);
      await this.adopt(created, old.id);
      await this.stopRemote(old, minted.token.accessToken);
      return null;
    });
  }

  stopAll(account: AccountId): Promise<boolean> {
    return this.serially(async () => {
      const channels = this.forAccount(account);
      if (channels.length === 0) return true;
      const minted = await this.vault.mint(account);
      if (!minted.ok && minted.reason === "providerUnavailable") return false;
      for (const channel of channels) this.forget(channel.id);
      if (minted.ok) await Promise.all(channels.map((channel) => this.stopRemote(channel, minted.token.accessToken)));
      return true;
    });
  }

  private find(channelId: ChannelId): Channel | undefined {
    return this.sql.exec<Channel>(`${SELECT_CHANNELS} WHERE id = ?`, channelId).toArray()[0];
  }

  private forAccount(account: AccountId): Channel[] {
    return this.sql.exec<Channel>(`${SELECT_CHANNELS} WHERE account_id = ? ORDER BY id`, account).toArray();
  }

  private forget(channelId: ChannelId): void {
    this.sql.exec("DELETE FROM channels WHERE id = ?", channelId);
  }

  private async adopt(channel: Channel, replacing?: ChannelId): Promise<void> {
    this.storage.transactionSync(() => {
      if (replacing !== undefined) this.forget(replacing);
      this.sql.exec(
        "INSERT INTO channels (id, account_id, kind, calendar, resource_id, expires_at) VALUES (?, ?, ?, ?, ?, ?)",
        channel.id,
        channel.accountId,
        channel.calendar === null ? "list" : "events",
        channel.calendar,
        channel.resourceId,
        channel.expiresAt,
      );
    });
    await this.jobs.schedule("renewChannel", channel.expiresAt - RENEW_BEFORE_EXPIRY_MS, { channelId: channel.id });
  }

  private async createRemote(account: AccountId, calendar: RemoteCalendarId | null, accessToken: string): Promise<Channel | "unwatchable" | undefined> {
    const id = crypto.randomUUID() as ChannelId;
    const path = calendar === null ? "/users/me/calendarList/watch" : `/calendars/${encodeURIComponent(calendar)}/events/watch`;
    const response = await this.post(path, accessToken, {
      id,
      type: "web_hook",
      address: `${this.env.PUBLIC_BASE}/v1/hooks/google`,
      token: await signChannelToken(this.env.ROUTING_KEY, this.userKey(), id),
      params: { ttl: String(CHANNEL_TTL_SECONDS) },
    });
    if (response === undefined) return undefined;
    if (!response.ok) return response.status === 400 && (await response.text()).includes("pushNotSupportedForRequestedResource") ? "unwatchable" : undefined;
    const { resourceId, expiration } = await response.json<{ resourceId: string; expiration: string }>();
    return { id, accountId: account, calendar, resourceId, expiresAt: Number(expiration) };
  }

  private async stopRemote(channel: Channel, accessToken: string): Promise<void> {
    await this.post("/channels/stop", accessToken, { id: channel.id, resourceId: channel.resourceId });
  }

  private post(path: string, accessToken: string, body: unknown): Promise<Response | undefined> {
    return sendJson(`${this.env.GOOGLE_CALENDAR_API_BASE}${path}`, "POST", accessToken, body);
  }
}
