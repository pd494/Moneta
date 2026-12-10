import { env, exports } from "cloudflare:workers";
import { runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { describe, expect, it, vi } from "vitest";
import { Jobs, type JobHandlers } from "../src/jobs";
import { runMigrations } from "../src/user-do";
import type { ChannelId, DeviceToken } from "../src/protocol";
import { TOMBSTONE_RETENTION_MS } from "../src/records";

const id = (value: string) => value as ChannelId;
const HOUR = 60 * 60 * 1000;
const DAY = 24 * HOUR;
const T = Date.now() + 2 * HOUR;
const BASE = "https://moneta.test/v1";

type JobRow = {
  id: string;
  run_at: number;
  attempts: number;
};

function handlers(overrides: Partial<JobHandlers> = {}): JobHandlers {
  return { renewChannel: async () => null, renewSubscription: async () => null, gcTombstones: async () => null, pushDevice: async () => null, ...overrides };
}

function jobRows(storage: DurableObjectStorage, kind: string): JobRow[] {
  return storage.sql.exec<JobRow>("SELECT id, run_at, attempts FROM jobs WHERE kind = ? ORDER BY id", kind).toArray();
}

describe("jobs table", () => {
  it("keeps one job per kind and key and lets the earliest run time win", async () => {
    const stub = env.USER.getByName("jobs-idempotent");
    const result = await runInDurableObject(stub, async (_instance, state) => {
      runMigrations(state.storage);
      const jobs = new Jobs(state.storage, handlers());
      await jobs.schedule("renewChannel", T + 9_000, { channelId: id("c1") });
      await jobs.schedule("renewChannel", T + 5_000, { channelId: id("c1") });
      await jobs.schedule("renewChannel", T + 7_000, { channelId: id("c1") });
      await jobs.schedule("renewChannel", T + 8_000, { channelId: id("c2") });
      return { rows: jobRows(state.storage, "renewChannel"), alarm: await state.storage.getAlarm() };
    });
    expect(result.rows.map((row) => [row.id, row.run_at])).toEqual([
      ["renewChannel:c1", T + 5_000],
      ["renewChannel:c2", T + 8_000],
    ]);
    expect(result.alarm).toBe(T + 5_000);
  });

  it("runs only due jobs, reschedules the ones that ask to, and drops the finished ones", async () => {
    const stub = env.USER.getByName("jobs-run-due");
    const ran: string[] = [];
    const next = new Map<string, number | null>([["again", T + 50_000], ["once", null]]);
    const jobs = (storage: DurableObjectStorage) =>
      new Jobs(
        storage,
        handlers({
          renewChannel: async ({ channelId }) => {
            ran.push(channelId);
            return next.get(channelId) ?? null;
          },
        }),
      );
    const result = await runInDurableObject(stub, async (_instance, state) => {
      runMigrations(state.storage);
      const subject = jobs(state.storage);
      await subject.schedule("renewChannel", T + 1_000, { channelId: id("again") });
      await subject.schedule("renewChannel", T + 2_000, { channelId: id("once") });
      await subject.schedule("renewChannel", T + 90_000, { channelId: id("later") });
      await subject.runDue(T + 10_000);
      return { rows: jobRows(state.storage, "renewChannel"), alarm: await state.storage.getAlarm() };
    });
    expect(ran).toEqual(["again", "once"]);
    expect(result.rows.map((row) => [row.id, row.run_at, row.attempts])).toEqual([
      ["renewChannel:again", T + 50_000, 0],
      ["renewChannel:later", T + 90_000, 0],
    ]);
    expect(result.alarm).toBe(T + 50_000);
  });

  it("retries a failing job with a growing delay and resets the count after a success", async () => {
    const stub = env.USER.getByName("jobs-backoff");
    let failing = true;
    const result = await runInDurableObject(stub, async (_instance, state) => {
      runMigrations(state.storage);
      const subject = new Jobs(
        state.storage,
        handlers({
          renewChannel: async () => {
            if (failing) throw new Error("provider down");
            return T + 1_000_000;
          },
        }),
      );
      vi.spyOn(console, "error").mockImplementation(() => undefined);
      await subject.schedule("renewChannel", T, { channelId: id("flaky") });
      const states: JobRow[] = [];
      for (const now of [T + 1_000, T + 31_000, T + 91_000]) {
        await subject.runDue(now);
        states.push(...jobRows(state.storage, "renewChannel"));
      }
      failing = false;
      await subject.runDue(T + 10_000_000);
      return { states, final: jobRows(state.storage, "renewChannel") };
    });
    expect(result.states.map((row) => [row.run_at, row.attempts])).toEqual([
      [T + 31_000, 1],
      [T + 91_000, 2],
      [T + 211_000, 3],
    ]);
    expect(result.final.map((row) => [row.run_at, row.attempts])).toEqual([[T + 1_000_000, 0]]);
    vi.restoreAllMocks();
  });
});

describe("jobs rescheduled while they run", () => {
  it("keeps a job that is scheduled again while its handler runs", async () => {
    const stub = env.USER.getByName("jobs-rescheduled-during-run");
    const rows = await runInDurableObject(stub, async (_instance, state) => {
      runMigrations(state.storage);
      const subject: Jobs = new Jobs(
        state.storage,
        handlers({
          pushDevice: async (payload) => {
            await subject.schedule("pushDevice", T + 20_000, payload);
            return null;
          },
        }),
      );
      await subject.schedule("pushDevice", T, { token: "t1" as DeviceToken, type: "records" });
      await subject.runDue(T + 1_000);
      return jobRows(state.storage, "pushDevice");
    });
    expect(rows.map((row) => [row.id, row.run_at])).toEqual([["pushDevice:t1", T]]);
  });

  it("still deletes a finished job that nothing rescheduled", async () => {
    const stub = env.USER.getByName("jobs-finished-plain");
    const rows = await runInDurableObject(stub, async (_instance, state) => {
      runMigrations(state.storage);
      const subject = new Jobs(state.storage, handlers());
      await subject.schedule("pushDevice", T, { token: "t2" as DeviceToken, type: "records" });
      await subject.runDue(T + 1_000);
      return jobRows(state.storage, "pushDevice");
    });
    expect(rows).toEqual([]);
  });
});

describe("tombstone garbage collection", () => {
  async function signIn(identity: string): Promise<string> {
    const response = await exports.default.fetch(`${BASE}/dev/session`, { method: "POST", body: JSON.stringify({ identity }) });
    return ((await response.json()) as { session: string }).session;
  }

  function call(session: string, path: string, body?: unknown): Promise<Response> {
    return exports.default.fetch(`${BASE}${path}`, {
      method: body === undefined ? "GET" : "POST",
      headers: { authorization: `Bearer ${session}` },
      ...(body === undefined ? {} : { body: JSON.stringify(body) }),
    });
  }

  it("removes old tombstones, raises the floor to their highest seq and keeps applied patches", async () => {
    const session = await signIn("dev:gc-floor");
    const stub = env.USER.getByName(session.slice("mt_".length).split(".")[0] ?? "");
    await call(session, "/records/patches", {
      patches: [
        { patchId: "p1", kind: "todo", id: "a", set: { title: "a" } },
        { patchId: "p2", kind: "todo", id: "b", set: { title: "b" } },
        { patchId: "p3", kind: "todo", id: "a", delete: true },
        { patchId: "p4", kind: "todo", id: "b", delete: true },
      ],
    });
    const before = await runInDurableObject(stub, (_instance, state) => {
      state.storage.sql.exec("UPDATE records SET deleted_at = ? WHERE id = 'a'", Date.now() - TOMBSTONE_RETENTION_MS - DAY);
      state.storage.sql.exec("UPDATE jobs SET run_at = 1 WHERE kind = 'gcTombstones'");
      return state.storage.sql.exec<{ n: number }>("SELECT COUNT(*) AS n FROM applied_patches").one().n;
    });

    expect(await runDurableObjectAlarm(stub)).toBe(true);

    const stale = (await (await call(session, "/records?since=1")).json()) as { resync?: boolean };
    expect(stale).toEqual({ resync: true });
    const atFloor = (await (await call(session, "/records?since=3")).json()) as { records: { id: string; deletedAt: number | null }[] };
    expect(atFloor.records.map((record) => record.id)).toEqual(["b"]);
    const snapshot = (await (await call(session, "/records?since=0")).json()) as { records: { id: string }[] };
    expect(snapshot.records.map((record) => record.id)).toEqual(["b"]);

    const after = await runInDurableObject(stub, async (_instance, state) => ({
      applied: state.storage.sql.exec<{ n: number }>("SELECT COUNT(*) AS n FROM applied_patches").one().n,
      floor: state.storage.sql.exec<{ tombstone_floor: number }>("SELECT tombstone_floor FROM record_meta").one().tombstone_floor,
      gc: jobRows(state.storage, "gcTombstones"),
      alarm: await state.storage.getAlarm(),
    }));
    expect(after.applied).toBe(before);
    expect(after.floor).toBe(3);
    expect(after.gc).toHaveLength(1);
    expect(after.gc[0]?.run_at).toBeGreaterThan(Date.now() + DAY - 60_000);
    expect(after.alarm).toBe(after.gc[0]?.run_at);
  });

  it("forgets applied patches older than the retention window and keeps newer ones", async () => {
    const session = await signIn("dev:gc-patches");
    const stub = env.USER.getByName(session.slice("mt_".length).split(".")[0] ?? "");
    await call(session, "/records/patches", {
      patches: [
        { patchId: "old", kind: "todo", id: "a", set: { title: "a" } },
        { patchId: "new", kind: "todo", id: "b", set: { title: "b" } },
      ],
    });
    await runInDurableObject(stub, (_instance, state) => {
      state.storage.sql.exec("UPDATE applied_patches SET applied_at = ? WHERE patch_id = 'old'", Date.now() - TOMBSTONE_RETENTION_MS - DAY);
      state.storage.sql.exec("UPDATE jobs SET run_at = 1 WHERE kind = 'gcTombstones'");
    });

    await runDurableObjectAlarm(stub);

    const patches = await runInDurableObject(stub, (_instance, state) => state.storage.sql.exec<{ patch_id: string }>("SELECT patch_id FROM applied_patches").toArray());
    expect(patches.map((row) => row.patch_id)).toEqual(["new"]);
  });

  it("leaves the floor alone when no tombstone is old enough", async () => {
    const session = await signIn("dev:gc-fresh");
    const stub = env.USER.getByName(session.slice("mt_".length).split(".")[0] ?? "");
    await call(session, "/records/patches", {
      patches: [
        { patchId: "q1", kind: "todo", id: "a", set: { title: "a" } },
        { patchId: "q2", kind: "todo", id: "a", delete: true },
      ],
    });
    await runInDurableObject(stub, (_instance, state) => state.storage.sql.exec("UPDATE jobs SET run_at = 1 WHERE kind = 'gcTombstones'"));
    await runDurableObjectAlarm(stub);
    expect(await (await call(session, "/records?since=1")).json()).toMatchObject({ seq: 2 });
  });
});
