import { eq, ne } from "drizzle-orm";
import { z } from "zod";
import { decodeBase64Url, encodeBase64Url, encodeJson } from "../core/crypto";
import type { Payloads } from "../core/job-scheduler";
import { logError } from "../core/log";
import type { Device, DeviceToken, SessionId } from "../core/protocol";
import { devices } from "../core/schema";
import type { UserDO } from "../core/user-durable-object";

const PUSH_INTERVAL_MS = 15_000;
const MAX_DEVICES = 10;
const MS_PER_SECOND = 1000;
const APNS_TOKEN_LIFETIME_MS = 50 * 60 * 1000;
const APNS_BASES = { production: "https://api.push.apple.com", sandbox: "https://api.sandbox.push.apple.com" } as const satisfies Record<Device["environment"], string>;
const APNS_HEADERS = { "apns-push-type": "background", "apns-priority": "5", "content-type": "application/json" };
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

  private async send(device: typeof devices.$inferSelect, type: string): Promise<Response> {
    return fetch(`${APNS_BASES[device.environment]}/3/device/${device.token}`, {
      method: "POST",
      headers: { authorization: `bearer ${await this.providerToken()}`, "apns-topic": device.bundleId, ...APNS_HEADERS },
      body: JSON.stringify({ aps: { "content-available": 1 }, type }),
    });
  }

  private async providerToken(): Promise<string> {
    const now = Date.now();
    if (this.apnsToken === undefined || now - this.apnsToken.issuedAt >= APNS_TOKEN_LIFETIME_MS) {
      this.apnsToken = { jwt: await this.signProviderToken(now), issuedAt: now };
    }
    return this.apnsToken.jwt;
  }

  private async signProviderToken(now: number): Promise<string> {
    const { APNS_TEAM_ID, APNS_KEY_ID, APNS_KEY } = this.user.env;
    const unsigned = `${encodeJson({ alg: "ES256", kid: APNS_KEY_ID })}.${encodeJson({ iss: APNS_TEAM_ID, iat: Math.floor(now / MS_PER_SECOND) })}`;
    const der = decodeBase64Url(APNS_KEY.replace(/-----[A-Z ]+-----|\s/g, ""));
    const key = await crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
    const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(unsigned));
    return `${unsigned}.${encodeBase64Url(signature)}`;
  }
}
