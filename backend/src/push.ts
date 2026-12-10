import { ApnsAuth, type ApnsCredentials } from "./apns-auth";
import type { JobPayloads, Jobs } from "./jobs";
import type { ApnsEnvironment, Device, DevicePlatform, DeviceToken } from "./protocol";

export const DEVICE_MIGRATION_STATEMENTS: readonly string[] = [
  `CREATE TABLE devices (
     token TEXT PRIMARY KEY,
     platform TEXT NOT NULL CHECK (platform IN ('ios', 'macos')),
     environment TEXT NOT NULL CHECK (environment IN ('sandbox', 'production')),
     bundle_id TEXT NOT NULL,
     last_pushed_at INTEGER NOT NULL DEFAULT 0
   )`,
];

export const PUSH_INTERVAL_MS = 15_000;
const MAX_DEVICES = 10;

export interface PushOptions {
  storage: DurableObjectStorage;
  jobs: Jobs;
  credentials: ApnsCredentials;
  bases: Record<ApnsEnvironment, string>;
}

interface DeviceRow {
  token: string;
  platform: DevicePlatform;
  environment: ApnsEnvironment;
  bundle_id: string;
  last_pushed_at: number;
  [column: string]: SqlStorageValue;
}

const toDevice = (row: DeviceRow): Device => ({ token: row.token as DeviceToken, platform: row.platform, environment: row.environment, bundleId: row.bundle_id });

export class Push {
  private readonly sql: SqlStorage;
  private readonly auth: ApnsAuth;

  constructor(private readonly options: PushOptions) {
    this.sql = options.storage.sql;
    this.auth = new ApnsAuth(options.credentials, Date.now);
  }

  register(device: Device): boolean {
    const { others } = this.sql.exec<{ others: number }>("SELECT COUNT(*) AS others FROM devices WHERE token != ?", device.token).one();
    if (others >= MAX_DEVICES) return false;
    this.sql.exec(
      `INSERT INTO devices (token, platform, environment, bundle_id) VALUES (?, ?, ?, ?)
       ON CONFLICT (token) DO UPDATE SET platform = excluded.platform, environment = excluded.environment, bundle_id = excluded.bundle_id`,
      device.token,
      device.platform,
      device.environment,
      device.bundleId,
    );
    return true;
  }

  unregister(token: DeviceToken): void {
    this.sql.exec("DELETE FROM devices WHERE token = ?", token);
  }

  list(): Device[] {
    return this.sql.exec<DeviceRow>("SELECT * FROM devices ORDER BY token").toArray().map(toDevice);
  }

  async notify(type: string): Promise<void> {
    const now = Date.now();
    for (const row of this.sql.exec<DeviceRow>("SELECT * FROM devices").toArray()) {
      await this.options.jobs.schedule("pushDevice", Math.max(now, row.last_pushed_at + PUSH_INTERVAL_MS), { token: row.token as DeviceToken, type });
    }
  }

  async deliver({ token, type }: JobPayloads["pushDevice"]): Promise<number | null> {
    const row = this.sql.exec<DeviceRow>("SELECT * FROM devices WHERE token = ?", token).toArray()[0];
    if (row === undefined) return null;
    if (Date.now() < row.last_pushed_at + PUSH_INTERVAL_MS) return row.last_pushed_at + PUSH_INTERVAL_MS;
    const response = await fetch(`${this.options.bases[row.environment]}/3/device/${token}`, {
      method: "POST",
      headers: {
        authorization: `bearer ${await this.auth.token()}`,
        "apns-topic": row.bundle_id,
        "apns-push-type": "background",
        "apns-priority": "5",
        "content-type": "application/json",
      },
      body: JSON.stringify({ aps: { "content-available": 1 }, type }),
    });
    if (response.status === 429 || response.status >= 500) throw new Error(`apns answered ${response.status}`);
    this.sql.exec("UPDATE devices SET last_pushed_at = ? WHERE token = ?", Date.now(), token);
    if (response.ok) return null;
    if (await isDeadToken(response)) this.unregister(token);
    else console.error(`apns refused a push with ${response.status}`, await response.text());
    return null;
  }
}

async function isDeadToken(response: Response): Promise<boolean> {
  if (response.status === 410) return true;
  const body: unknown = await response.clone().json().catch(() => undefined);
  return response.status === 400 && typeof body === "object" && body !== null && "reason" in body && body.reason === "BadDeviceToken";
}
