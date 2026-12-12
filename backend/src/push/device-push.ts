import { encodeBase64Url } from "../core/base64url";
import type { Env } from "../core/worker";
import type { JobPayloads, Jobs } from "../calendar-push/job-scheduler";
import type { Device, DeviceToken } from "../core/protocol";

export const DEVICE_MIGRATION_STATEMENTS: readonly string[] = [
  "DROP TABLE devices",
  `CREATE TABLE devices (
     token TEXT PRIMARY KEY,
     session_id TEXT NOT NULL,
     environment TEXT NOT NULL CHECK (environment IN ('sandbox', 'production')),
     bundle_id TEXT NOT NULL,
     last_pushed_at INTEGER NOT NULL DEFAULT 0
   )`,
];

const PUSH_INTERVAL_MS = 15_000;
const MAX_DEVICES = 10;
const APNS_TOKEN_LIFETIME_MS = 50 * 60 * 1000;

type DeviceRow = {
  token: DeviceToken;
  session_id: string;
  environment: Device["environment"];
  bundle_id: string;
  last_pushed_at: number;
};

export class Push {
  private readonly sql: SqlStorage;
  private apnsToken: { jwt: string; issuedAt: number } | undefined;

  constructor(
    storage: DurableObjectStorage,
    private readonly jobs: Jobs,
    private readonly env: Env,
  ) {
    this.sql = storage.sql;
  }

  register(device: Device, sessionId: string): boolean {
    const { others } = this.sql.exec<{ others: number }>("SELECT COUNT(*) AS others FROM devices WHERE token != ?", device.token).one();
    if (others >= MAX_DEVICES) return false;
    this.sql.exec(
      `INSERT INTO devices (token, session_id, environment, bundle_id) VALUES (?, ?, ?, ?)
       ON CONFLICT (token) DO UPDATE SET session_id = excluded.session_id, environment = excluded.environment, bundle_id = excluded.bundle_id`,
      device.token,
      sessionId,
      device.environment,
      device.bundleId,
    );
    return true;
  }

  unregister(token: DeviceToken): void {
    this.sql.exec("DELETE FROM devices WHERE token = ?", token);
  }

  unregisterSession(sessionId: string): void {
    this.sql.exec("DELETE FROM devices WHERE session_id = ?", sessionId);
  }

  async notify(type: string, quietSessions: ReadonlySet<string>): Promise<void> {
    const now = Date.now();
    for (const device of this.sql.exec<DeviceRow>("SELECT * FROM devices").toArray()) {
      if (quietSessions.has(device.session_id)) continue;
      await this.jobs.schedule("pushDevice", Math.max(now, device.last_pushed_at + PUSH_INTERVAL_MS), { token: device.token, type });
    }
  }

  async deliver({ token, type }: JobPayloads["pushDevice"]): Promise<number | null> {
    const device = this.sql.exec<DeviceRow>("SELECT * FROM devices WHERE token = ?", token).toArray()[0];
    if (device === undefined) return null;
    const nextAllowedAt = device.last_pushed_at + PUSH_INTERVAL_MS;
    if (Date.now() < nextAllowedAt) return nextAllowedAt;
    const base = device.environment === "production" ? this.env.APNS_BASE : this.env.APNS_SANDBOX_BASE;
    const response = await fetch(`${base}/3/device/${token}`, {
      method: "POST",
      headers: {
        authorization: `bearer ${await this.providerToken()}`,
        "apns-topic": device.bundle_id,
        "apns-push-type": "background",
        "apns-priority": "5",
        "content-type": "application/json",
      },
      body: JSON.stringify({ aps: { "content-available": 1 }, type }),
    });
    if (response.status === 429 || response.status >= 500) throw new Error(`apns answered ${response.status}`);
    this.sql.exec("UPDATE devices SET last_pushed_at = ? WHERE token = ?", Date.now(), token);
    if (response.ok) return null;
    const { reason } = await response.json<{ reason: string }>();
    if (response.status === 410 || reason === "BadDeviceToken") this.unregister(token);
    else console.error(`apns refused a push with ${response.status}: ${reason}`);
    return null;
  }

  private async providerToken(): Promise<string> {
    const now = Date.now();
    if (this.apnsToken === undefined || now - this.apnsToken.issuedAt >= APNS_TOKEN_LIFETIME_MS) {
      const jwt = await signApnsToken(requireSecret("APNS_TEAM_ID", this.env.APNS_TEAM_ID), requireSecret("APNS_KEY_ID", this.env.APNS_KEY_ID), requireSecret("APNS_KEY", this.env.APNS_KEY), now);
      this.apnsToken = { jwt, issuedAt: now };
    }
    return this.apnsToken.jwt;
  }
}

function requireSecret(name: string, value: string | undefined): string {
  if (value === undefined || value === "") throw new Error(`${name} is not set`);
  return value;
}

export async function signApnsToken(teamId: string, keyId: string, privateKeyPem: string, now: number): Promise<string> {
  const header = encodeJsonPart({ alg: "ES256", kid: keyId });
  const claims = encodeJsonPart({ iss: teamId, iat: Math.floor(now / 1000) });
  const der = Uint8Array.from(atob(privateKeyPem.replace(/-----[A-Z ]+-----|\s/g, "")), (char) => char.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(`${header}.${claims}`));
  return `${header}.${claims}.${encodeBase64Url(signature)}`;
}

function encodeJsonPart(part: Record<string, string | number>): string {
  return encodeBase64Url(new TextEncoder().encode(JSON.stringify(part)));
}
