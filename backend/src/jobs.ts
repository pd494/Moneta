import type { ChannelId, DeviceToken, SubscriptionId } from "./protocol";

export interface JobPayloads {
  renewChannel: { channelId: ChannelId };
  renewSubscription: { subscriptionId: SubscriptionId };
  gcTombstones: Record<string, never>;
  pollIssues: Record<string, never>;
  closeIssue: { todoId: string };
  pushDevice: { token: DeviceToken; type: string };
}

export type JobKind = keyof JobPayloads;
export type JobHandlers = { [K in JobKind]: (payload: JobPayloads[K]) => Promise<number | null> };

type Scheduled = { [K in JobKind]: { kind: K; payload: JobPayloads[K] } }[JobKind];

interface JobRow {
  id: string;
  kind: string;
  payload: string;
  attempts: number;
  [column: string]: SqlStorageValue;
}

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

const keyOf: { [K in JobKind]: (payload: JobPayloads[K]) => string } = {
  renewChannel: (payload) => payload.channelId,
  renewSubscription: (payload) => payload.subscriptionId,
  gcTombstones: () => "",
  pollIssues: () => "",
  closeIssue: (payload) => payload.todoId,
  pushDevice: (payload) => payload.token,
};

function parseScheduled(row: JobRow): Scheduled | undefined {
  const payload: unknown = JSON.parse(row.payload);
  if (typeof payload !== "object" || payload === null) return undefined;
  if (row.kind === "gcTombstones") return { kind: row.kind, payload: {} };
  if (row.kind === "pollIssues") return { kind: row.kind, payload: {} };
  const channelId = "channelId" in payload ? payload.channelId : undefined;
  if (row.kind === "renewChannel" && typeof channelId === "string") return { kind: row.kind, payload: { channelId: channelId as ChannelId } };
  const subscriptionId = "subscriptionId" in payload ? payload.subscriptionId : undefined;
  if (row.kind === "renewSubscription" && typeof subscriptionId === "string") return { kind: row.kind, payload: { subscriptionId: subscriptionId as SubscriptionId } };
  const todoId = "todoId" in payload ? payload.todoId : undefined;
  if (row.kind === "closeIssue" && typeof todoId === "string") return { kind: row.kind, payload: { todoId } };
  const token = "token" in payload ? payload.token : undefined;
  const type = "type" in payload ? payload.type : undefined;
  if (row.kind === "pushDevice" && typeof token === "string" && typeof type === "string") return { kind: row.kind, payload: { token: token as DeviceToken, type } };
  return undefined;
}

function dispatch(handlers: JobHandlers, job: Scheduled): Promise<number | null> {
  switch (job.kind) {
    case "renewChannel":
      return handlers.renewChannel(job.payload);
    case "renewSubscription":
      return handlers.renewSubscription(job.payload);
    case "gcTombstones":
      return handlers.gcTombstones(job.payload);
    case "pollIssues":
      return handlers.pollIssues(job.payload);
    case "closeIssue":
      return handlers.closeIssue(job.payload);
    case "pushDevice":
      return handlers.pushDevice(job.payload);
  }
}

function retryDelay(attempts: number): number {
  return Math.min(FIRST_RETRY_MS * 2 ** (attempts - 1), LONGEST_RETRY_MS);
}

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
       ON CONFLICT (id) DO UPDATE SET run_at = MIN(run_at, excluded.run_at), payload = excluded.payload`,
      `${kind}:${keyOf[kind](payload)}`,
      kind,
      runAt,
      JSON.stringify(payload),
    );
    await this.arm();
  }

  async runDue(now: number): Promise<void> {
    const due = this.sql.exec<JobRow>("SELECT id, kind, payload, attempts FROM jobs WHERE run_at <= ? ORDER BY run_at, id", now).toArray();
    for (const row of due) await this.run(row, now);
    await this.arm();
  }

  private async run(row: JobRow, now: number): Promise<void> {
    const job = parseScheduled(row);
    if (job === undefined) {
      this.sql.exec("DELETE FROM jobs WHERE id = ?", row.id);
      return;
    }
    try {
      const nextRunAt = await dispatch(this.handlers, job);
      if (nextRunAt === null) this.sql.exec("DELETE FROM jobs WHERE id = ?", row.id);
      else this.sql.exec("UPDATE jobs SET run_at = ?, attempts = 0 WHERE id = ?", nextRunAt, row.id);
    } catch (error) {
      console.error(`job ${row.id} failed`, error);
      this.sql.exec("UPDATE jobs SET run_at = ?, attempts = attempts + 1 WHERE id = ?", now + retryDelay(row.attempts + 1), row.id);
    }
  }

  private async arm(): Promise<void> {
    const { next } = this.sql.exec<{ next: number | null }>("SELECT MIN(run_at) AS next FROM jobs").one();
    if (next === null) await this.storage.deleteAlarm();
    else await this.storage.setAlarm(next);
  }
}
