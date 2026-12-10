import type { Jobs } from "./jobs";
import {
  parseWatchedChannel,
  type AccountId,
  type ChannelId,
  type ChannelTarget,
  type ChannelToken,
  type MintResult,
  type RemoteCalendarId,
  type SocketMessage,
  type UserKey,
  type WatchResult,
} from "./protocol";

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

export const RENEW_BEFORE_EXPIRY_MS = 12 * 60 * 60 * 1000;
const CHANNEL_TTL_SECONDS = 7 * 24 * 60 * 60;

export interface Channel {
  id: ChannelId;
  accountId: AccountId;
  target: ChannelTarget;
  resourceId: string;
  expiresAt: number;
}

interface ChannelRow {
  id: string;
  account_id: string;
  kind: string;
  calendar: string | null;
  resource_id: string;
  expires_at: number;
  [column: string]: SqlStorageValue;
}

export async function routingHmac(routingKey: string, message: string): Promise<ArrayBuffer> {
  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey("raw", encoder.encode(routingKey), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return crypto.subtle.sign("HMAC", key, encoder.encode(message));
}

export function toHex(bytes: ArrayBuffer): string {
  return Array.from(new Uint8Array(bytes), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

export async function signChannelToken(routingKey: string, userKey: UserKey, channelId: ChannelId): Promise<string> {
  return `${userKey}.${toHex(await routingHmac(routingKey, `${userKey}:${channelId}`))}`;
}

export function sameText(givenText: string, wantedText: string): boolean {
  const given = new TextEncoder().encode(givenText);
  const wanted = new TextEncoder().encode(wantedText);
  return given.length === wanted.length && crypto.subtle.timingSafeEqual(given, wanted);
}

export async function isGenuineChannelToken(routingKey: string, token: ChannelToken, channelId: ChannelId): Promise<boolean> {
  return sameText(`${token.userKey}.${token.mac}`, await signChannelToken(routingKey, token.userKey, channelId));
}

export function dirtyMessage(channel: Channel): SocketMessage {
  const calendars = channel.target.kind === "list" ? "list" : [channel.target.calendar];
  return { type: "calendarsDirty", accountId: channel.accountId, calendars };
}

function targetKey(target: ChannelTarget): string {
  return target.kind === "list" ? "list" : `events:${target.calendar}`;
}

function readChannel(row: ChannelRow): Channel {
  const target: ChannelTarget = row.kind === "events" ? { kind: "events", calendar: String(row.calendar) as RemoteCalendarId } : { kind: "list" };
  return { id: row.id as ChannelId, accountId: row.account_id as AccountId, target, resourceId: row.resource_id, expiresAt: row.expires_at };
}

export interface ChannelsOptions {
  storage: DurableObjectStorage;
  jobs: Jobs;
  userKey: () => UserKey;
  routingKey: string;
  calendarApi: string;
  hookUrl: string;
  mint: (account: AccountId) => Promise<MintResult>;
}

export class Channels {
  private readonly sql: SqlStorage;
  private tail: Promise<unknown> = Promise.resolve();

  constructor(private readonly options: ChannelsOptions) {
    this.sql = options.storage.sql;
  }

  find(channelId: string): Channel | undefined {
    const row = this.sql.exec<ChannelRow>("SELECT * FROM channels WHERE id = ?", channelId).toArray()[0];
    return row === undefined ? undefined : readChannel(row);
  }

  watch(account: AccountId, calendars: readonly RemoteCalendarId[]): Promise<WatchResult> {
    return this.serially(async () => {
      const minted = await this.options.mint(account);
      if (!minted.ok) return minted;
      const wanted: ChannelTarget[] = [{ kind: "list" }, ...calendars.map((calendar): ChannelTarget => ({ kind: "events", calendar }))];
      const wantedKeys = new Set(wanted.map(targetKey));
      const existing = this.forAccount(account);
      const existingKeys = new Set(existing.map((channel) => targetKey(channel.target)));
      for (const channel of existing.filter((candidate) => !wantedKeys.has(targetKey(candidate.target)))) {
        this.forget(channel.id);
        await this.stopRemote(channel, minted.token.accessToken);
      }
      const watched: RemoteCalendarId[] = calendars.filter((calendar) => existingKeys.has(targetKey({ kind: "events", calendar })));
      for (const target of wanted.filter((candidate) => !existingKeys.has(targetKey(candidate)))) {
        const created = await this.createRemote(account, target, minted.token.accessToken);
        if (created === "unwatchable") continue;
        if (created === undefined) return { ok: false, reason: "providerUnavailable" };
        await this.adopt(created);
        if (target.kind === "events") watched.push(target.calendar);
      }
      return { ok: true, calendars: watched };
    });
  }

  renew(channelId: ChannelId): Promise<number | null> {
    return this.serially(async () => {
      const old = this.find(channelId);
      if (old === undefined) return null;
      const minted = await this.options.mint(old.accountId);
      if (!minted.ok && minted.reason !== "providerUnavailable") {
        this.forget(old.id);
        return null;
      }
      if (!minted.ok) throw new Error(`cannot mint a token to renew channel ${channelId}: ${minted.reason}`);
      const created = await this.createRemote(old.accountId, old.target, minted.token.accessToken);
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
      const minted = await this.options.mint(account);
      if (!minted.ok && minted.reason === "providerUnavailable") return false;
      for (const channel of channels) this.forget(channel.id);
      if (minted.ok) await Promise.all(channels.map((channel) => this.stopRemote(channel, minted.token.accessToken)));
      return true;
    });
  }

  private serially<T>(run: () => Promise<T>): Promise<T> {
    const next = this.tail.then(run, run);
    this.tail = next.catch(() => undefined);
    return next;
  }

  private forAccount(account: AccountId): Channel[] {
    return this.sql.exec<ChannelRow>("SELECT * FROM channels WHERE account_id = ? ORDER BY id", account).toArray().map(readChannel);
  }

  private forget(channelId: ChannelId): void {
    this.sql.exec("DELETE FROM channels WHERE id = ?", channelId);
  }

  private async adopt(channel: Channel, replacing?: ChannelId): Promise<void> {
    this.options.storage.transactionSync(() => {
      if (replacing !== undefined) this.forget(replacing);
      this.sql.exec(
        "INSERT INTO channels (id, account_id, kind, calendar, resource_id, expires_at) VALUES (?, ?, ?, ?, ?, ?)",
        channel.id,
        channel.accountId,
        channel.target.kind,
        channel.target.kind === "events" ? channel.target.calendar : null,
        channel.resourceId,
        channel.expiresAt,
      );
    });
    await this.options.jobs.schedule("renewChannel", channel.expiresAt - RENEW_BEFORE_EXPIRY_MS, { channelId: channel.id });
  }

  private async createRemote(account: AccountId, target: ChannelTarget, accessToken: string): Promise<Channel | "unwatchable" | undefined> {
    const id = crypto.randomUUID() as ChannelId;
    const path = target.kind === "list" ? "/users/me/calendarList/watch" : `/calendars/${encodeURIComponent(target.calendar)}/events/watch`;
    const response = await this.post(path, accessToken, {
      id,
      type: "web_hook",
      address: this.options.hookUrl,
      token: await signChannelToken(this.options.routingKey, this.options.userKey(), id),
      params: { ttl: String(CHANNEL_TTL_SECONDS) },
    });
    if (response === undefined) return undefined;
    if (!response.ok) return response.status === 400 && (await response.text()).includes("pushNotSupportedForRequestedResource") ? "unwatchable" : undefined;
    const watched = parseWatchedChannel(await response.json().catch(() => undefined));
    return watched.ok ? { id, accountId: account, target, ...watched.value } : undefined;
  }

  private async stopRemote(channel: Channel, accessToken: string): Promise<void> {
    await this.post("/channels/stop", accessToken, { id: channel.id, resourceId: channel.resourceId });
  }

  private async post(path: string, accessToken: string, body: unknown): Promise<Response | undefined> {
    try {
      return await fetch(`${this.options.calendarApi}${path}`, {
        method: "POST",
        headers: { authorization: `Bearer ${accessToken}`, "content-type": "application/json" },
        body: JSON.stringify(body),
      });
    } catch {
      return undefined;
    }
  }
}
