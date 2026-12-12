import { env } from "cloudflare:workers";
import { runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { describe, expect, it } from "vitest";
import { retryDelayMs } from "../../src/calendar-push/job-scheduler";
import { runMigrations } from "../../src/core/user-durable-object";
import type { ChannelId } from "../../src/core/protocol";
import { APPLIED_PATCH_RETENTION_MS } from "../../src/sync/todo-records";
import { authed, postPatches, signIn, todo, userKeyOf } from "../support/support";

const DAY = 24 * 60 * 60 * 1000;
const HOUR = 60 * 60 * 1000;
const T = Date.now() + HOUR;

describe("retryDelayMs", () => {
  it("doubles from 30 seconds and stops at one hour", () => {
    expect([0, 1, 2, 3, 7, 8, 30].map(retryDelayMs)).toEqual([30_000, 60_000, 120_000, 240_000, 3_600_000, 3_600_000, 3_600_000]);
  });
});

describe("jobs", () => {
  it("keeps one job per kind and key and lets the earliest run time win", async () => {
    const stub = env.USER.getByName(userKeyOf(await signIn()));
    const result = await runInDurableObject(stub, async (instance, state) => {
      const jobs = instance["jobs"];
      await jobs.schedule("renewChannel", T + 9_000, { channelId: "c1" as ChannelId });
      await jobs.schedule("renewChannel", T + 5_000, { channelId: "c1" as ChannelId });
      await jobs.schedule("renewChannel", T + 8_000, { channelId: "c2" as ChannelId });
      const rows = state.storage.sql.exec<{ id: string; run_at: number }>("SELECT id, run_at FROM jobs WHERE kind = 'renewChannel' ORDER BY id").toArray();
      return { rows, alarm: await state.storage.getAlarm() };
    });
    expect(result.rows.map((row) => [row.id, row.run_at])).toEqual([
      ["renewChannel:c1", T + 5_000],
      ["renewChannel:c2", T + 8_000],
    ]);
    expect(result.alarm).toBe(T + 5_000);
  });
});

describe("daily cleanup", () => {
  function cleanupRunAt(stub: DurableObjectStub): Promise<number[]> {
    return runInDurableObject(stub, (_instance, state) =>
      state.storage.sql.exec<{ run_at: number }>("SELECT run_at FROM jobs WHERE kind = 'dailyCleanup'").toArray().map((row) => row.run_at),
    );
  }

  it("is scheduled for an object migrated from before the job existed", async () => {
    const stub = env.USER.getByName(userKeyOf(await signIn()));
    await runInDurableObject(stub, (_instance, state) => {
      state.storage.sql.exec("DELETE FROM jobs");
      state.storage.sql.exec("DELETE FROM schema_migrations WHERE version = 18");
      runMigrations(state.storage);
    });
    const [runAt] = await cleanupRunAt(stub);
    expect(runAt).toBeGreaterThan(Date.now() + DAY - 60_000);
  });

  it("forgets old applied patches, keeps tombstones so a retried patch cannot revive a record, and runs again a day later", async () => {
    const session = await signIn();
    const stub = env.USER.getByName(userKeyOf(session));
    await postPatches(session, [todo("p1", { title: "a" }, "a"), todo("p2", { title: "b" }, "b"), { patchId: "p3", kind: "todo", id: "a", delete: true }]);
    const old = Date.now() - APPLIED_PATCH_RETENTION_MS - DAY;
    await runInDurableObject(stub, (_instance, state) => {
      state.storage.sql.exec("UPDATE applied_patches SET applied_at = ? WHERE patch_id IN ('p1', 'p3')", old);
      state.storage.sql.exec("UPDATE records SET deleted_at = ? WHERE id = 'a'", old);
      state.storage.sql.exec("UPDATE jobs SET run_at = 1 WHERE kind = 'dailyCleanup'");
    });
    expect(await runDurableObjectAlarm(stub)).toBe(true);

    const kept = await runInDurableObject(stub, async (_instance, state) => ({
      patches: state.storage.sql.exec<{ patch_id: string }>("SELECT patch_id FROM applied_patches ORDER BY patch_id").toArray().map((row) => row.patch_id),
      alarm: await state.storage.getAlarm(),
    }));
    expect(kept.patches).toEqual(["p2"]);
    const [nextCleanup] = await cleanupRunAt(stub);
    expect(nextCleanup).toBeGreaterThan(Date.now() + DAY - 60_000);
    expect(kept.alarm).toBe(nextCleanup);

    expect((await postPatches(session, [todo("p1", { title: "a" }, "a")])).status).toBe(200);
    const changes = (await (await authed(session, "/v1/records?since=2")).json()) as { records: { id: string; deletedAt: number | null }[] };
    expect(changes.records).toMatchObject([{ id: "a" }]);
    expect(changes.records[0]?.deletedAt).not.toBeNull();
  });
});
