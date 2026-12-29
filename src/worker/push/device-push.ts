import { and, eq, ne } from "drizzle-orm";
import { z } from "zod";
import { signedJwt } from "../core/crypto";
import type { Payloads } from "../core/job-scheduler";
import { logError } from "../core/log";
import { fetchWithTimeout } from "../core/outbound";
import type { Device, DeviceToken, LiveActivity, SessionId } from "../core/protocol";
import { devices, jobs } from "../core/schema";
import type { UserDO } from "../core/user-durable-object";

const PUSH_INTERVAL_MS = 15_000;
const MAX_DEVICES = 10;
const MS_PER_SECOND = 1000;
const APNS_TOKEN_LIFETIME_MS = 50 * 60 * 1000;
const APNS_BASES = { production: "https://api.push.apple.com", sandbox: "https://api.sandbox.push.apple.com" } as const satisfies Record<Device["environment"], string>;
const APNS_HEADERS = { "apns-push-type": "background", "apns-priority": "5" };
const LIVE_HEADERS = { "apns-push-type": "liveactivity", "apns-priority": "10" };
const MAX_LIVE_ACTIVITIES = 100;
const LONGEST_LIVE_WAIT_MS = 5 * 24 * 60 * 60 * MS_PER_SECOND;
const LIVE_RETRY_MS = 60 * 60 * MS_PER_SECOND;
const ApnsRefusal = z.object({ reason: z.string() });

export class Push {
  private apnsToken: { jwt: string; issuedAt: number } | undefined;

  constructor(private readonly user: UserDO) {}

  async register(device: Device, sessionId: SessionId): Promise<boolean> {
    if ((await this.user.db.$count(devices, ne(devices.token, device.token))) >= MAX_DEVICES) return false;
    const owner = { sessionId, environment: device.environment, bundleId: device.bundleId };
    this.user.db.insert(devices).values({ token: device.token, ...owner }).onConflictDoUpdate({ target: devices.token, set: owner }).run();
    return true;
  }

  unregister(token: DeviceToken): void {
    this.user.db.delete(devices).where(eq(devices.token, token)).run();
  }

  unregisterSession(sessionId: SessionId): void {
    this.user.db.delete(devices).where(eq(devices.sessionId, sessionId)).run();
  }

  async notify(type: string, quietSessions: ReadonlySet<string>): Promise<void> {
    const now = Date.now();
    for (const device of this.user.db.select().from(devices).all()) {
      if (!quietSessions.has(device.sessionId)) await this.user.jobs.schedule("pushDevice", device.token, Math.max(now, device.lastPushedAt + PUSH_INTERVAL_MS), { token: device.token, type });
    }
  }

  async deliver({ token, type }: Payloads["pushDevice"]): Promise<number | null> {
    const device = this.user.db.select().from(devices).where(eq(devices.token, token)).get();
    if (device === undefined) return null;
    const nextAllowedAt = device.lastPushedAt + PUSH_INTERVAL_MS;
    if (Date.now() < nextAllowedAt) return nextAllowedAt;
    const response = await this.send(device, type);
    if (response.status === 429 || response.status >= 500) throw new Error(`apns answered ${response.status}`);
    this.user.db.update(devices).set({ lastPushedAt: Date.now() }).where(eq(devices.token, token)).run();
    if (response.ok) return null;
    const reason = ApnsRefusal.safeParse(await response.json().catch(() => null)).data?.reason;
    if (response.status === 410 || reason === "BadDeviceToken") this.unregister(token);
    else logError("apns refused a push", { status: response.status }, reason);
    return null;
  }

  async endLiveOnTime(activity: LiveActivity): Promise<boolean> {
    const others = await this.user.db.$count(jobs, and(eq(jobs.kind, "endLive"), ne(jobs.id, `endLive:${activity.id}`)));
    if (others >= MAX_LIVE_ACTIVITIES || activity.endsAt > Date.now() + LONGEST_LIVE_WAIT_MS) return false;
    await this.user.jobs.schedule("endLive", activity.id, activity.endsAt, activity);
    return true;
  }

  async endLive({ token, environment, bundleId, endsAt }: Payloads["endLive"]): Promise<number | null> {
    const now = Date.now();
    if (now < endsAt) return endsAt;
    if (now >= endsAt + LIVE_RETRY_MS) return null;
    const seconds = Math.floor(now / MS_PER_SECOND);
    const aps = { timestamp: seconds, event: "end", "dismissal-date": seconds - 1 };
    const response = await this.post({ token, environment }, { "apns-topic": `${bundleId}.push-type.liveactivity`, ...LIVE_HEADERS }, { aps });
    if (response.status === 429 || response.status >= 500) throw new Error(`apns answered ${response.status}`);
    if (!response.ok && response.status !== 410) logError("apns refused to end a live activity", { status: response.status }, await response.text());
    return null;
  }

  private send(device: typeof devices.$inferSelect, type: string): Promise<Response> {
    return this.post(device, { "apns-topic": device.bundleId, ...APNS_HEADERS }, { aps: { "content-available": 1 }, type });
  }

  private async post({ token, environment }: { token: string; environment: Device["environment"] }, headers: Record<string, string>, body: object): Promise<Response> {
    return fetchWithTimeout(`${APNS_BASES[environment]}/3/device/${token}`, {
      method: "POST",
      headers: { authorization: `bearer ${await this.providerToken()}`, "content-type": "application/json", ...headers },
      body: JSON.stringify(body),
    });
  }

  private async providerToken(): Promise<string> {
    const now = Date.now();
    if (this.apnsToken !== undefined && now - this.apnsToken.issuedAt < APNS_TOKEN_LIFETIME_MS) return this.apnsToken.jwt;
    const { APNS_TEAM_ID, APNS_KEY_ID, APNS_KEY } = this.user.env;
    const jwt = await signedJwt({ keyId: APNS_KEY_ID, privateKey: APNS_KEY, claims: { iss: APNS_TEAM_ID, iat: Math.floor(now / MS_PER_SECOND) } });
    this.apnsToken = { jwt, issuedAt: now };
    return jwt;
  }
}
