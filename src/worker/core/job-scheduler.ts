import { and, eq, lte, sql } from "drizzle-orm";
import type { DrizzleSqliteDODatabase } from "drizzle-orm/durable-sqlite";
import { z } from "zod";
import { logError } from "./log";
import { ChannelId, DeviceToken, LiveActivity, SubscriptionId } from "./protocol";
import { jobs } from "./schema";

const FIRST_RETRY_MS = 30_000;
const LONGEST_RETRY_MS = 60 * 60 * 1000;
const MAX_JOBS_PER_ALARM = 10;

const Payloads = {
  renewChannel: z.object({ channelId: ChannelId }),
  renewSubscription: z.object({ subscriptionId: SubscriptionId }),
  dailyCleanup: z.strictObject({}),
  pushDevice: z.object({ token: DeviceToken, type: z.string() }),
  endLive: LiveActivity,
} as const;
export type JobKind = keyof typeof Payloads;
export type Payloads = { [Kind in JobKind]: z.infer<(typeof Payloads)[Kind]> };
const schemas: { [Kind in JobKind]: z.ZodType<Payloads[Kind]> } = Payloads;
type JobHandlers = { [Kind in JobKind]: (payload: Payloads[Kind]) => Promise<number | null> };
type Job = typeof jobs.$inferSelect;

export class Jobs {
  constructor(
    private readonly storage: DurableObjectStorage,
    private readonly db: DrizzleSqliteDODatabase,
    private readonly handlers: JobHandlers,
  ) {}

  async schedule<Kind extends JobKind>(kind: Kind, key: string, runAt: number, payload: Payloads[Kind]): Promise<void> {
    const reschedule = { runAt: sql`MIN(${jobs.runAt}, ${runAt})`, payload, version: sql`${jobs.version} + 1` };
    this.db.insert(jobs).values({ id: `${kind}:${key}`, kind, runAt, payload }).onConflictDoUpdate({ target: jobs.id, set: reschedule }).run();
    await this.arm();
  }

  async runDue(now: number): Promise<void> {
    const due = this.db.select().from(jobs).where(lte(jobs.runAt, now)).orderBy(jobs.runAt, jobs.id).limit(MAX_JOBS_PER_ALARM).all();
    for (const job of due) await this.run(job, now);
    await this.arm();
  }

  private async arm(): Promise<void> {
    const next = this.db.select({ runAt: jobs.runAt }).from(jobs).orderBy(jobs.runAt).limit(1).get();
    if (next === undefined) await this.storage.deleteAlarm();
    else await this.storage.setAlarm(next.runAt);
  }

  private handle<Kind extends JobKind>(kind: Kind, payload: unknown): Promise<number | null> {
    return this.handlers[kind](schemas[kind].parse(payload));
  }

  private async run(job: Job, now: number): Promise<void> {
    const unchanged = and(eq(jobs.id, job.id), eq(jobs.version, job.version));
    try {
      const nextRunAt = await this.handle(job.kind, job.payload);
      if (nextRunAt === null) this.db.delete(jobs).where(unchanged).run();
      else this.db.update(jobs).set({ runAt: nextRunAt, attempts: 0 }).where(unchanged).run();
    } catch (error) {
      logError("job failed", { jobId: job.id, attempts: job.attempts }, error);
      const delay = Math.min(FIRST_RETRY_MS * 2 ** job.attempts, LONGEST_RETRY_MS);
      this.db.update(jobs).set({ runAt: now + delay, attempts: sql`${jobs.attempts} + 1` }).where(unchanged).run();
    }
  }
}
