import { badRequest, notFound, type JsonObject } from "./google-wire";

export const DEFAULT_CHANNEL_TTL_SECONDS = 7 * 24 * 60 * 60;

export interface Ping {
  address: string;
  headers: Record<string, string>;
}

interface StoredChannel {
  id: string;
  resource_id: string;
  target: string;
  address: string;
  token: string | null;
  expires_at: number;
  [column: string]: SqlStorageValue;
}

function ttlSeconds(params: unknown): number {
  const raw = typeof params === "object" && params !== null && "ttl" in params ? params.ttl : undefined;
  if (raw === undefined) return DEFAULT_CHANNEL_TTL_SECONDS;
  const ttl = Number(raw);
  if (typeof raw !== "string" || !Number.isInteger(ttl) || ttl <= 0) throw badRequest("Invalid value for: params.ttl");
  return ttl;
}

function ping(channel: StoredChannel, state: "sync" | "exists"): Ping {
  return {
    address: channel.address,
    headers: {
      "x-goog-channel-id": channel.id,
      "x-goog-resource-id": channel.resource_id,
      "x-goog-resource-state": state,
      ...(channel.token === null ? {} : { "x-goog-channel-token": channel.token }),
    },
  };
}

export class FakeChannels {
  private outbox: Ping[] = [];

  constructor(private readonly sql: SqlStorage) {}

  watch(target: string, body: JsonObject): JsonObject {
    const { id, type, address, token, params } = body;
    if (typeof id !== "string" || id === "") throw badRequest("Missing channel id.", "required");
    if (type !== "web_hook") throw badRequest("Invalid channel type.");
    if (typeof address !== "string" || !URL.canParse(address)) throw badRequest("Missing channel address.", "required");
    if (this.sql.exec("SELECT id FROM channels WHERE id = ?", id).toArray().length > 0) throw badRequest("Channel id not unique.", "channelIdNotUnique");
    const channel: StoredChannel = {
      id,
      resource_id: crypto.randomUUID(),
      target,
      address,
      token: typeof token === "string" ? token : null,
      expires_at: Date.now() + ttlSeconds(params) * 1000,
    };
    this.sql.exec(
      "INSERT INTO channels (id, resource_id, target, address, token, expires_at) VALUES (?, ?, ?, ?, ?, ?)",
      channel.id,
      channel.resource_id,
      channel.target,
      channel.address,
      channel.token,
      channel.expires_at,
    );
    this.outbox.push(ping(channel, "sync"));
    return { kind: "api#channel", id, resourceId: channel.resource_id, token: channel.token ?? undefined, expiration: String(channel.expires_at) };
  }

  stop(body: JsonObject): void {
    const removed = this.sql.exec("DELETE FROM channels WHERE id = ? AND resource_id = ? RETURNING id", String(body["id"]), String(body["resourceId"])).toArray();
    if (removed.length === 0) throw notFound();
  }

  collect(touchedTargets: ReadonlySet<string>): Ping[] {
    const changed = this.sql
      .exec<StoredChannel>("SELECT * FROM channels WHERE expires_at > ?", Date.now())
      .toArray()
      .filter((channel) => touchedTargets.has(channel.target));
    const pings = [...this.outbox, ...changed.map((channel) => ping(channel, "exists"))];
    this.outbox = [];
    return pings;
  }
}
