import { describe, expect, it, vi } from "vitest";
import { signIn } from "../support/accounts";
import { authed, postPatches, todo } from "../support/http";
import { execIn, makeJobsDue, rowsIn, runDueJobs } from "../support/storage";

const SECOND_MS = 1000;
const DAY_MS = 24 * 60 * 60 * SECOND_MS;
const STORED_CLOCK_RESOLUTION_MS = SECOND_MS;
const JOBS_PER_ALARM = 10;
const MORE_THAN_ONE_ALARM = 12;
const APPLIED_PATCH_RETENTION_MS = 30 * DAY_MS;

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
    const [job] = await rowsIn<{ run_at: number }>(session, "SELECT run_at FROM jobs WHERE kind = 'dailyCleanup'");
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
