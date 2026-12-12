import type { ChannelId, DeviceToken, SubscriptionId } from "../core/protocol";

export interface JobPayloads {
  renewChannel: { channelId: ChannelId };
  renewSubscription: { subscriptionId: SubscriptionId };
  dailyCleanup: Record<string, never>;
  pushDevice: { token: DeviceToken; type: string };
}

type JobKind = keyof JobPayloads;
export type JobHandlers = { [K in JobKind]: (payload: JobPayloads[K]) => Promise<number | null> };

type JobRow = {
  id: string;
  kind: JobKind;
  payload: string;
  attempts: number;
  version: number;
};

export const JOB_MIGRATION_STATEMENTS: readonly string[] = [
  `CREATE TABLE jobs (
     id TEXT PRIMARY KEY,
     kind TEXT NOT NULL,
     run_at INTEGER NOT NULL,
     payload TEXT NOT NULL,
     attempts INTEGER NOT NULL DEFAULT 0
   )`,
  `CREATE INDEX jobs_by_run_at ON jobs (run_at)`,
];

const FIRST_RETRY_MS = 30_000;
const LONGEST_RETRY_MS = 60 * 60 * 1000;
export const RENEW_BEFORE_EXPIRY_MS = 12 * 60 * 60 * 1000;

export function retryDelayMs(attempts: number): number {
  return Math.min(FIRST_RETRY_MS * 2 ** attempts, LONGEST_RETRY_MS);
}

const keyOf: { [K in JobKind]: (payload: JobPayloads[K]) => string } = {
  renewChannel: (payload) => payload.channelId,
  renewSubscription: (payload) => payload.subscriptionId,
  dailyCleanup: () => "",
  pushDevice: (payload) => payload.token,
};

export class Jobs {
  private readonly sql: SqlStorage;

  constructor(
    private readonly storage: DurableObjectStorage,
    private readonly handlers: JobHandlers,
  ) {
    this.sql = storage.sql;
  }

  async schedule<K extends JobKind>(kind: K, runAt: number, payload: JobPayloads[K]): Promise<void> {
    this.sql.exec(
      `INSERT INTO jobs (id, kind, run_at, payload, attempts) VALUES (?, ?, ?, ?, 0)
       ON CONFLICT (id) DO UPDATE SET run_at = MIN(run_at, excluded.run_at), payload = excluded.payload, version = version + 1`,
      `${kind}:${keyOf[kind](payload)}`,
      kind,
      runAt,
      JSON.stringify(payload),
    );
    await this.arm();
  }

  async runDue(now: number): Promise<void> {
    const due = this.sql.exec<JobRow>("SELECT id, kind, payload, attempts, version FROM jobs WHERE run_at <= ? ORDER BY run_at, id", now).toArray();
    for (const job of due) await this.run(job, now);
    await this.arm();
  }

  private async run(job: JobRow, now: number): Promise<void> {
    const handler = this.handlers[job.kind] as (payload: unknown) => Promise<number | null>;
    try {
      const nextRunAt = await handler(JSON.parse(job.payload));
      if (nextRunAt === null) this.sql.exec("DELETE FROM jobs WHERE id = ? AND version = ?", job.id, job.version);
      else this.sql.exec("UPDATE jobs SET run_at = ?, attempts = 0 WHERE id = ? AND version = ?", nextRunAt, job.id, job.version);
    } catch (error) {
      console.error(`job ${job.id} failed`, error);
      this.sql.exec("UPDATE jobs SET run_at = ?, attempts = attempts + 1 WHERE id = ? AND version = ?", now + retryDelayMs(job.attempts), job.id, job.version);
    }
  }

  async arm(): Promise<void> {
    const { next } = this.sql.exec<{ next: number | null }>("SELECT MIN(run_at) AS next FROM jobs").one();
    if (next === null) await this.storage.deleteAlarm();
    else await this.storage.setAlarm(next);
  }
}
