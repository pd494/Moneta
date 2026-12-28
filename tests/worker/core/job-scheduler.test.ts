import { describe, expect, it, vi } from "vitest";
import { linkAccount, signIn } from "../support/accounts";
import { accessReply, channelWatch, openChannel, watch } from "../support/calendars";
import { TOKEN_ENDPOINT } from "../support/endpoints";
import { authed, postPatches, todo } from "../support/http";
import { fakeProviders } from "../support/providers";
import { execIn, makeJobsDue, rowsIn, runDueJobs } from "../support/storage";

const SECOND_MS = 1000;
const HOUR_MS = 60 * 60 * SECOND_MS;
const DAY_MS = 24 * HOUR_MS;
const STORED_CLOCK_RESOLUTION_MS = SECOND_MS;
const SHORT_LIVED_SECONDS = 60;
const FIRST_RETRY_MS = 30 * SECOND_MS;
const LONGEST_RETRY_MS = HOUR_MS;
const MANY_ATTEMPTS = 10;
const JOBS_PER_ALARM = 10;
const MORE_THAN_ONE_ALARM = 12;
const APPLIED_PATCH_RETENTION_MS = 30 * DAY_MS;

type JobRow = { run_at: number; attempts: number };

async function watchedListWithFailingRefresh(): Promise<string> {
  const session = await signIn();
  const account = await linkAccount(session, "google");
  fakeProviders({ ...accessReply("google", SHORT_LIVED_SECONDS), [channelWatch(null)]: openChannel });
  expect((await watch(session, account, [])).status).toBe(200);
  fakeProviders({ [TOKEN_ENDPOINT.google]: () => new Response("down", { status: 500 }) });
  return session;
}

async function failedRenewalDelay(session: string): Promise<{ delay: number; slack: number; attempts: number }> {
  await makeJobsDue(session, "renewChannel");
  const before = Date.now();
  await runDueJobs(session);
  const slack = Date.now() - before;
  const [job] = await rowsIn<JobRow>(session, "SELECT run_at, attempts FROM jobs WHERE kind = 'renewChannel'");
  return { delay: (job?.run_at ?? 0) - before, slack, attempts: job?.attempts ?? 0 };
}

function expectDelay({ delay, slack }: { delay: number; slack: number }, expected: number): void {
  expect(delay).toBeGreaterThanOrEqual(expected);
  expect(delay).toBeLessThanOrEqual(expected + slack);
}

describe("a failing job", () => {
  it("runs again after 30 seconds, then 60 seconds, and never more than an hour later", async () => {
    const session = await watchedListWithFailingRefresh();

    const first = await failedRenewalDelay(session);
    expectDelay(first, FIRST_RETRY_MS);
    expect(first.attempts).toBe(1);

    const second = await failedRenewalDelay(session);
    expectDelay(second, 2 * FIRST_RETRY_MS);
    expect(second.attempts).toBe(2);

    await execIn(session, "UPDATE jobs SET attempts = ? WHERE kind = 'renewChannel'", MANY_ATTEMPTS);
    expectDelay(await failedRenewalDelay(session), LONGEST_RETRY_MS);
  });
});

describe("many due jobs", () => {
  it("run ten at a time and set the alarm for the rest", async () => {
    const session = await signIn();
    for (let index = 0; index < MORE_THAN_ONE_ALARM; index += 1) {
      await execIn(session, "INSERT INTO jobs (id, kind, run_at, payload) VALUES (?, 'renewChannel', 1, ?)", `renewChannel:${index}`, JSON.stringify({ channelId: `gone-${index}` }));
    }
    const left = async () => (await rowsIn(session, "SELECT id FROM jobs WHERE kind = 'renewChannel'")).length;

    await runDueJobs(session);
    expect(await left()).toBe(MORE_THAN_ONE_ALARM - JOBS_PER_ALARM);
    await vi.waitFor(async () => expect(await left()).toBe(0));
  });
});

describe("daily cleanup", () => {
  async function cleanupRunAt(session: string): Promise<number> {
    const [job] = await rowsIn<JobRow>(session, "SELECT run_at, attempts FROM jobs WHERE kind = 'dailyCleanup'");
    return job?.run_at ?? 0;
  }

  it("is scheduled a day after sign-in", async () => {
    const before = Date.now();
    const session = await signIn();
    expect(await cleanupRunAt(session)).toBeGreaterThan(before + DAY_MS - STORED_CLOCK_RESOLUTION_MS);
  });

  it("forgets old applied patches, keeps tombstones so a retried patch cannot revive a record, and runs again a day later", async () => {
    const session = await signIn();
    await postPatches(session, [todo("p1", { title: "a" }, "a"), todo("p2", { title: "b" }, "b"), { patchId: "p3", kind: "todo", id: "a", delete: true }]);
    const old = Date.now() - APPLIED_PATCH_RETENTION_MS - DAY_MS;
    await execIn(session, "UPDATE applied_patches SET applied_at = ? WHERE patch_id IN ('p1', 'p3')", old);
    await execIn(session, "UPDATE records SET deleted_at = ? WHERE id = 'a'", old);
    await makeJobsDue(session, "dailyCleanup");
    const before = Date.now();

    await runDueJobs(session);

    const kept = await rowsIn<{ patch_id: string }>(session, "SELECT patch_id FROM applied_patches ORDER BY patch_id");
    expect(kept.map((row) => row.patch_id)).toEqual(["p2"]);
    expect(await cleanupRunAt(session)).toBeGreaterThanOrEqual(before + DAY_MS);

    expect((await postPatches(session, [todo("p1", { title: "a" }, "a")])).status).toBe(200);
    const changes = await (await authed(session, "/v1/records?since=2")).json<{ records: { id: string; deletedAt: number | null }[] }>();
    expect(changes.records).toMatchObject([{ id: "a" }]);
    expect(changes.records[0]?.deletedAt).not.toBeNull();
  });
});
