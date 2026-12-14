const FIRST_RETRY_MS = 30_000;
const LONGEST_RETRY_MS = 60 * 60 * 1000;

export type Payloads = {
  renewChannel: { channelId: string };
  renewSubscription: { subscriptionId: string };
  dailyCleanup: Record<string, never>;
  pushDevice: { token: string; type: string };
};
type JobKind = keyof Payloads;
export type JobHandlers = { [Kind in JobKind]: (payload: Payloads[Kind]) => Promise<number | null> };
type JobRow = { id: string; kind: JobKind; payload: string; attempts: number; version: number };

function retryDelayMs(attempts: number): number {
  return Math.min(FIRST_RETRY_MS * 2 ** attempts, LONGEST_RETRY_MS);
}

export class Jobs {
  constructor(
    private readonly storage: DurableObjectStorage,
    private readonly handlers: JobHandlers,
  ) {}

  async schedule<Kind extends JobKind>(kind: Kind, key: string, runAt: number, payload: Payloads[Kind]): Promise<void> {
    this.storage.sql.exec(
      `INSERT INTO jobs (id, kind, run_at, payload, attempts) VALUES (?, ?, ?, ?, 0)
       ON CONFLICT (id) DO UPDATE SET run_at = MIN(run_at, excluded.run_at), payload = excluded.payload, version = version + 1`,
      `${kind}:${key}`, kind, runAt, JSON.stringify(payload),
    );
    await this.arm();
  }

  async runDue(now: number): Promise<void> {
    const due = this.storage.sql.exec<JobRow>("SELECT id, kind, payload, attempts, version FROM jobs WHERE run_at <= ? ORDER BY run_at, id", now).toArray();
    for (const job of due) await this.run(job, now);
    await this.arm();
  }

  private async arm(): Promise<void> {
    const { next } = this.storage.sql.exec<{ next: number | null }>("SELECT MIN(run_at) AS next FROM jobs").one();
    if (next === null) await this.storage.deleteAlarm();
    else await this.storage.setAlarm(next);
  }

  private async run(job: JobRow, now: number): Promise<void> {
    try {
      const nextRunAt = await this.handlers[job.kind](JSON.parse(job.payload));
      if (nextRunAt === null) this.storage.sql.exec("DELETE FROM jobs WHERE id = ? AND version = ?", job.id, job.version);
      else this.storage.sql.exec("UPDATE jobs SET run_at = ?, attempts = 0 WHERE id = ? AND version = ?", nextRunAt, job.id, job.version);
    } catch (error) {
      console.error(`job ${job.id} failed`, error);
      this.storage.sql.exec("UPDATE jobs SET run_at = ?, attempts = attempts + 1 WHERE id = ? AND version = ?", now + retryDelayMs(job.attempts), job.id, job.version);
    }
  }
}
