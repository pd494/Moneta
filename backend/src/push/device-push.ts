import { z } from "zod";
import { decodeBase64Url, encodeBase64Url, encodeJson } from "../core/crypto";
import type { Payloads } from "../core/job-scheduler";
import type { Device } from "../core/protocol";
import type { UserDO } from "../core/user-durable-object";

const PUSH_INTERVAL_MS = 15_000;
const MAX_DEVICES = 10;
const APNS_TOKEN_LIFETIME_MS = 50 * 60 * 1000;
const APNS_BASES = { production: "https://api.push.apple.com", sandbox: "https://api.sandbox.push.apple.com" } as const satisfies Record<Device["environment"], string>;
const APNS_HEADERS = { "apns-push-type": "background", "apns-priority": "5", "content-type": "application/json" };
const ApnsRefusal = z.object({ reason: z.string() });

type DeviceRow = { token: string; session_id: string; environment: Device["environment"]; bundle_id: string; last_pushed_at: number };

async function signApnsToken(teamId: string, keyId: string, privateKeyPem: string, now: number): Promise<string> {
  const unsigned = `${encodeJson({ alg: "ES256", kid: keyId })}.${encodeJson({ iss: teamId, iat: Math.floor(now / 1000) })}`;
  const der = decodeBase64Url(privateKeyPem.replace(/-----[A-Z ]+-----|\s/g, ""));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(unsigned));
  return `${unsigned}.${encodeBase64Url(signature)}`;
}

export class Push {
  private apnsToken: { jwt: string; issuedAt: number } | undefined;

  constructor(private readonly user: UserDO) {}

  register(device: Device, sessionId: string): boolean {
    const { others } = this.user.sql.exec<{ others: number }>("SELECT COUNT(*) AS others FROM devices WHERE token != ?", device.token).one();
    if (others >= MAX_DEVICES) return false;
    this.user.sql.exec(
      `INSERT INTO devices (token, session_id, environment, bundle_id) VALUES (?, ?, ?, ?)
       ON CONFLICT (token) DO UPDATE SET session_id = excluded.session_id, environment = excluded.environment, bundle_id = excluded.bundle_id`,
      device.token, sessionId, device.environment, device.bundleId,
    );
    return true;
  }

  unregister(token: string): void {
    this.user.sql.exec("DELETE FROM devices WHERE token = ?", token);
  }

  unregisterSession(sessionId: string): void {
    this.user.sql.exec("DELETE FROM devices WHERE session_id = ?", sessionId);
  }

  async notify(type: string, quietSessions: ReadonlySet<string>): Promise<void> {
    const now = Date.now();
    for (const device of this.user.sql.exec<DeviceRow>("SELECT * FROM devices").toArray()) {
      if (!quietSessions.has(device.session_id)) await this.user.jobs.schedule("pushDevice", device.token, Math.max(now, device.last_pushed_at + PUSH_INTERVAL_MS), { token: device.token, type });
    }
  }

  async deliver({ token, type }: Payloads["pushDevice"]): Promise<number | null> {
    const device = this.user.sql.exec<DeviceRow>("SELECT * FROM devices WHERE token = ?", token).toArray()[0];
    if (device === undefined) return null;
    const nextAllowedAt = device.last_pushed_at + PUSH_INTERVAL_MS;
    if (Date.now() < nextAllowedAt) return nextAllowedAt;
    const response = await this.send(device, type);
    if (response.status === 429 || response.status >= 500) throw new Error(`apns answered ${response.status}`);
    this.user.sql.exec("UPDATE devices SET last_pushed_at = ? WHERE token = ?", Date.now(), token);
    if (response.ok) return null;
    const reason = ApnsRefusal.safeParse(await response.json().catch(() => null)).data?.reason;
    if (response.status === 410 || reason === "BadDeviceToken") this.unregister(token);
    else console.error(`apns refused a push with ${response.status}: ${reason}`);
    return null;
  }

  private async send(device: DeviceRow, type: string): Promise<Response> {
    return fetch(`${APNS_BASES[device.environment]}/3/device/${device.token}`, {
      method: "POST",
      headers: { authorization: `bearer ${await this.providerToken()}`, "apns-topic": device.bundle_id, ...APNS_HEADERS },
      body: JSON.stringify({ aps: { "content-available": 1 }, type }),
    });
  }

  private async providerToken(): Promise<string> {
    const now = Date.now();
    if (this.apnsToken === undefined || now - this.apnsToken.issuedAt >= APNS_TOKEN_LIFETIME_MS) {
      const { APNS_TEAM_ID, APNS_KEY_ID, APNS_KEY } = this.user.env;
      this.apnsToken = { jwt: await signApnsToken(APNS_TEAM_ID, APNS_KEY_ID, APNS_KEY, now), issuedAt: now };
    }
    return this.apnsToken.jwt;
  }
}
