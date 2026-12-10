import { env, exports } from "cloudflare:workers";
import { runInDurableObject } from "cloudflare:test";
import { describe, expect, it } from "vitest";
import changesFixture from "../../protocol/fixtures/records/changes-response.json";
import patchAckFixture from "../../protocol/fixtures/records/patch-ack-response.json";
import patchRequestFixture from "../../protocol/fixtures/records/patch-request.json";
import resyncFixture from "../../protocol/fixtures/records/resync-response.json";
import { parsePatches } from "../src/protocol";
import { Records } from "../src/records";
import { runMigrations } from "../src/user-do";

const BASE = "https://moneta.test/v1";

interface Session {
  authorization: string;
  userKey: string;
}

interface Patch {
  patchId: string;
  kind: string;
  id: string;
  set?: Record<string, unknown>;
  delete?: true;
}

interface Changes {
  seq: number;
  more: boolean;
  records: { kind: string; id: string; body: Record<string, unknown>; seq: number; deletedAt: number | null }[];
}

let identityCounter = 0;

async function signIn(): Promise<Session> {
  identityCounter += 1;
  const response = await exports.default.fetch(`${BASE}/dev/session`, {
    method: "POST",
    body: JSON.stringify({ identity: `dev:records-${identityCounter}` }),
  });
  const { session } = (await response.json()) as { session: string };
  return { authorization: `Bearer ${session}`, userKey: session.slice("mt_".length, "mt_".length + 64) };
}

function postPatches(session: Session | null, patches: Patch[] | unknown) {
  const headers: Record<string, string> = session === null ? {} : { authorization: session.authorization };
  return exports.default.fetch(`${BASE}/records/patches`, { method: "POST", headers, body: JSON.stringify({ patches }) });
}

async function acks(session: Session, patches: Patch[]): Promise<{ patchId: string; seq: number }[]> {
  const response = await postPatches(session, patches);
  expect(response.status).toBe(200);
  return ((await response.json()) as { acks: { patchId: string; seq: number }[] }).acks;
}

function getChanges(session: Session | null, query = "since=0") {
  const headers: Record<string, string> = session === null ? {} : { authorization: session.authorization };
  return exports.default.fetch(`${BASE}/records?${query}`, { headers });
}

async function changesSince(session: Session, since: number): Promise<Changes> {
  const response = await getChanges(session, `since=${since}`);
  expect(response.status).toBe(200);
  return (await response.json()) as Changes;
}

function raiseTombstoneFloor(session: Session, floor: number) {
  return runInDurableObject(env.USER.getByName(session.userKey), (_instance, state) => {
    state.storage.sql.exec("UPDATE record_meta SET tombstone_floor = ? WHERE id = 1", floor);
  });
}

const todo = (patchId: string, set: Record<string, unknown>, id = "t-1"): Patch => ({ patchId, kind: "todo", id, set });

describe("applying patches", () => {
  it("merges fields from separate patches into one record", async () => {
    const session = await signIn();
    await acks(session, [todo("a", { title: "Write report", orderKey: "a0" })]);
    await acks(session, [todo("b", { notes: "draft first", estimateMinutes: 30 })]);

    const { records } = await changesSince(session, 0);
    expect(records).toHaveLength(1);
    expect(records[0]?.body).toEqual({ title: "Write report", orderKey: "a0", notes: "draft first", estimateMinutes: 30 });
  });

  it("lets the last arrival win per field and leaves other fields alone", async () => {
    const session = await signIn();
    await acks(session, [todo("a", { title: "first", notes: "keep" }), todo("b", { title: "second" })]);
    await acks(session, [todo("c", { title: "third" })]);

    const { records } = await changesSince(session, 0);
    expect(records[0]?.body).toEqual({ title: "third", notes: "keep" });
  });

  it("gives each applied patch the next seq in arrival order", async () => {
    const session = await signIn();
    const first = await acks(session, [todo("a", { title: "one" }, "t-1"), todo("b", { title: "two" }, "t-2")]);
    const second = await acks(session, [todo("c", { title: "three" }, "t-3")]);
    expect([...first, ...second].map((ack) => ack.seq)).toEqual([1, 2, 3]);
  });

  it("answers a repeated patchId with its first seq and changes nothing", async () => {
    const session = await signIn();
    const [first] = await acks(session, [todo("same", { title: "original" })]);
    await acks(session, [todo("other", { notes: "later" })]);
    const [repeat] = await acks(session, [todo("same", { title: "replayed" })]);

    expect(repeat).toEqual(first);
    const { seq, records } = await changesSince(session, 0);
    expect(seq).toBe(2);
    expect(records[0]?.body).toEqual({ title: "original", notes: "later" });
  });

  it("applies a patch id repeated inside one request once", async () => {
    const session = await signIn();
    const result = await acks(session, [todo("dup", { title: "once" }), todo("dup", { title: "twice" })]);
    expect(result.map((ack) => ack.seq)).toEqual([1, 1]);
    expect((await changesSince(session, 0)).records[0]?.body).toEqual({ title: "once" });
  });

  it("keeps the same record id separate across kinds", async () => {
    const session = await signIn();
    await acks(session, [todo("a", { title: "a todo" }, "x"), { patchId: "b", kind: "list", id: "x", set: { name: "a list" } }]);
    const { records } = await changesSince(session, 0);
    expect(records.map((record) => [record.kind, record.id])).toEqual([
      ["todo", "x"],
      ["list", "x"],
    ]);
  });

  it("accepts a todoOccurrence and the settings record", async () => {
    const session = await signIn();
    await acks(session, [
      { patchId: "a", kind: "todoOccurrence", id: "t-1:2026-12-09", set: { completedAt: 1700000000000 } },
      { patchId: "b", kind: "settings", id: "user", set: { weekStart: 1, workingHours: { mon: ["09:00-17:00"] } } },
    ]);
    const { records } = await changesSince(session, 0);
    expect(records.map((record) => record.kind)).toEqual(["todoOccurrence", "settings"]);
  });
});

describe("todo fields", () => {
  it("stores priority, deadline and parentId, and clears them with null", async () => {
    const session = await signIn();
    const fields = { priority: "high", deadline: { at: 1700000000000 }, parentId: "t-0" };
    await acks(session, [todo("a", { title: "child", ...fields })]);
    expect((await changesSince(session, 0)).records[0]?.body).toEqual({ title: "child", ...fields });

    await acks(session, [todo("b", { priority: null, deadline: null, parentId: null })]);
    expect((await changesSince(session, 0)).records[0]?.body).toEqual({ title: "child", priority: null, deadline: null, parentId: null });
  });

  it.each([
    ["an unknown priority", { priority: "urgent" }],
    ["a malformed deadline", { deadline: { day: "2026-02-30" } }],
    ["a malformed parentId", { parentId: "no spaces" }],
  ])("returns 400 for %s", async (_name, fields) => {
    expect((await postPatches(await signIn(), [todo("a", fields)])).status).toBe(400);
  });
});

describe("deleting", () => {
  it("shows a tombstone to clients that pull since before the delete", async () => {
    const session = await signIn();
    await acks(session, [todo("a", { title: "doomed" })]);
    await acks(session, [{ patchId: "b", kind: "todo", id: "t-1", delete: true }]);

    const { seq, records } = await changesSince(session, 1);
    expect(seq).toBe(2);
    expect(records).toHaveLength(1);
    expect(records[0]).toMatchObject({ kind: "todo", id: "t-1", body: {}, seq: 2 });
    expect(records[0]?.deletedAt).toBeGreaterThan(0);
  });

  it("creates a tombstone for an id it has never seen", async () => {
    const session = await signIn();
    await acks(session, [{ patchId: "a", kind: "todo", id: "ghost", delete: true }]);
    expect((await changesSince(session, 0)).records[0]?.deletedAt).not.toBeNull();
  });

  it("ignores later field patches to a deleted record and acks the delete's seq", async () => {
    const session = await signIn();
    const [, , late] = await acks(session, [todo("a", { title: "doomed" }), { patchId: "b", kind: "todo", id: "t-1", delete: true }, todo("c", { title: "zombie" })]);
    expect(late?.seq).toBe(2);

    const { seq, records } = await changesSince(session, 0);
    expect(seq).toBe(2);
    expect(records[0]).toMatchObject({ body: {}, seq: 2 });
  });
});

describe("pulling changes", () => {
  it("returns only records changed after the given seq", async () => {
    const session = await signIn();
    await acks(session, [todo("a", { title: "one" }, "t-1"), todo("b", { title: "two" }, "t-2")]);
    const { seq, records } = await changesSince(session, 1);
    expect(seq).toBe(2);
    expect(records.map((record) => record.id)).toEqual(["t-2"]);
  });

  it("returns an empty list when the client is current", async () => {
    const session = await signIn();
    await acks(session, [todo("a", { title: "one" })]);
    expect(await changesSince(session, 1)).toEqual({ seq: 1, records: [], more: false });
  });

  it("answers an empty account with seq 0", async () => {
    expect(await changesSince(await signIn(), 0)).toEqual({ seq: 0, records: [], more: false });
  });

  it("returns the full current snapshot for since=0 whatever the tombstone floor", async () => {
    const session = await signIn();
    await acks(session, [todo("a", { title: "one" }, "t-1"), todo("b", { title: "two" }, "t-2"), todo("c", { title: "three" }, "t-3")]);
    await raiseTombstoneFloor(session, 3);

    const { seq, records } = await changesSince(session, 0);
    expect(seq).toBe(3);
    expect(records.map((record) => record.id)).toEqual(["t-1", "t-2", "t-3"]);
  });

  it("pages a long list of changes with a more flag and a cursor", async () => {
    const session = await signIn();
    await runInDurableObject(env.USER.getByName(session.userKey), (_instance, state) => {
      state.storage.sql.exec(
        `INSERT INTO records (kind, id, body, seq, deleted_at)
         WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 250)
         SELECT 'todo', 'bulk-' || i, '{}', i, NULL FROM n`,
      );
      state.storage.sql.exec("UPDATE record_meta SET seq = 250 WHERE id = 1");
    });

    const first = await changesSince(session, 0);
    expect([first.records.length, first.seq, first.more]).toEqual([100, 100, true]);
    const second = await changesSince(session, first.seq);
    expect([second.records.length, second.seq, second.more]).toEqual([100, 200, true]);
    const third = await changesSince(session, second.seq);
    expect([third.records.length, third.seq, third.more]).toEqual([50, 250, false]);
    expect(third.records[0]?.id).toBe("bulk-201");
  });

  it("leaves deleted records out of a live read", async () => {
    const session = await signIn();
    await acks(session, [todo("l-1", { title: "one" }, "a"), todo("l-2", { title: "two" }, "b")]);
    await acks(session, [{ patchId: "l-3", kind: "todo", id: "a", delete: true }]);

    const live = (await (await getChanges(session, "since=0&live=1")).json()) as Changes;
    expect(live.records.map((record) => record.id)).toEqual(["b"]);
    const all = (await (await getChanges(session, "since=0")).json()) as Changes;
    expect(all.records.map((record) => record.id).sort()).toEqual(["a", "b"]);
  });

  it("never asks a live read for a resync", async () => {
    const session = await signIn();
    await acks(session, [todo("v-1", { title: "one" }, "a"), todo("v-2", { title: "two" }, "b"), todo("v-3", { title: "three" }, "c")]);
    await raiseTombstoneFloor(session, 3);
    const live = (await (await getChanges(session, "since=1&live=1")).json()) as Changes;
    expect(live.records.map((record) => record.id)).toEqual(["b", "c"]);
  });

  it("asks for a resync only when since is above 0 and below the tombstone floor", async () => {
    const session = await signIn();
    await acks(session, [todo("a", { title: "one" }, "t-1"), todo("b", { title: "two" }, "t-2"), todo("c", { title: "three" }, "t-3")]);
    await raiseTombstoneFloor(session, 3);

    expect(await changesSince(session, 1)).toEqual({ resync: true });
    expect(await changesSince(session, 2)).toEqual({ resync: true });
    expect(await changesSince(session, 3)).toEqual({ seq: 3, records: [], more: false });
  });

  it.each(["since=-1", "since=abc", "since=1.5", "since="])("rejects %s with 400", async (query) => {
    expect((await getChanges(await signIn(), query)).status).toBe(400);
  });
});

describe("rejecting bad patches", () => {
  it.each([
    ["an unknown field", [todo("a", { colour: "red" })]],
    ["a field of the wrong type", [todo("a", { title: 7 })]],
    ["an invalid nested value", [todo("a", { due: { day: "2026-02-30" } })]],
    ["a field that belongs to another kind", [{ patchId: "a", kind: "list", id: "l-1", set: { title: "nope" } }]],
    ["an inherited property name as a field", [todo("a", { constructor: "x" })]],
    ["an unknown kind", [{ patchId: "a", kind: "event", id: "e-1", set: { title: "x" } }]],
    ["a malformed occurrence id", [{ patchId: "a", kind: "todoOccurrence", id: "t-1", set: { skipped: true } }]],
    ["a settings id other than user", [{ patchId: "a", kind: "settings", id: "other", set: { weekStart: 1 } }]],
    ["an empty set", [todo("a", {})]],
    ["a patch with neither set nor delete", [{ patchId: "a", kind: "todo", id: "t-1" }]],
    ["a delete combined with set", [{ patchId: "a", kind: "todo", id: "t-1", delete: true, set: { title: "x" } }]],
    ["a missing patchId", [{ kind: "todo", id: "t-1", set: { title: "x" } }]],
    ["an empty patch list", []],
  ])("returns 400 for %s", async (_name, patches) => {
    expect((await postPatches(await signIn(), patches)).status).toBe(400);
  });

  it("returns 400 for a body that is not JSON", async () => {
    const session = await signIn();
    const response = await exports.default.fetch(`${BASE}/records/patches`, { method: "POST", headers: { authorization: session.authorization }, body: "nope" });
    expect(response.status).toBe(400);
  });

  it("applies none of the patches in a request that holds one invalid patch", async () => {
    const session = await signIn();
    const response = await postPatches(session, [todo("a", { title: "valid" }), todo("b", { colour: "red" })]);
    expect(response.status).toBe(400);
    expect(await changesSince(session, 0)).toEqual({ seq: 0, records: [], more: false });
  });
});

describe("authentication", () => {
  it("returns 401 for patches without a session", async () => {
    expect((await postPatches(null, [todo("a", { title: "x" })])).status).toBe(401);
  });

  it("returns 401 for changes without a session", async () => {
    expect((await getChanges(null)).status).toBe(401);
  });

  it("returns 401 before 400 when the session is wrong and the body is invalid", async () => {
    const session = await signIn();
    const forged: Session = { ...session, authorization: `Bearer mt_${session.userKey}.${"A".repeat(43)}` };
    expect((await postPatches(forged, [])).status).toBe(401);
    expect((await getChanges(forged, "since=abc")).status).toBe(401);
  });

  it("keeps each user's records separate", async () => {
    const [alice, bob] = [await signIn(), await signIn()];
    await acks(alice, [todo("a", { title: "alice only" })]);
    expect(await changesSince(bob, 0)).toEqual({ seq: 0, records: [], more: false });
  });
});

describe("contract fixtures", () => {
  it("decodes the patch request fixture", () => {
    const parsed = parsePatches(patchRequestFixture);
    expect(parsed.ok).toBe(true);
    expect(parsed.ok && parsed.value).toHaveLength(patchRequestFixture.patches.length);
  });

  it("answers the patch request fixture with the ack fixture", async () => {
    const response = await exports.default.fetch(`${BASE}/records/patches`, {
      method: "POST",
      headers: { authorization: (await signIn()).authorization },
      body: JSON.stringify(patchRequestFixture),
    });
    expect(await response.json()).toEqual(patchAckFixture);
  });

  it("serves the changes fixture after the patch request fixture is applied", async () => {
    const stub = env.USER.getByName("fixture-changes");
    const decoded = parsePatches(patchRequestFixture);
    if (!decoded.ok) throw new Error(decoded.error);
    const changes = await runInDurableObject(stub, (_instance, state) => {
      runMigrations(state.storage);
      const records = new Records(state.storage);
      records.apply(decoded.value, 1700000000000);
      return records.since(0 as never);
    });
    expect(changes).toEqual(changesFixture);
  });

  it("serves the resync fixture below a raised floor", async () => {
    const session = await signIn();
    await acks(session, [todo("a", { title: "one" }), todo("b", { notes: "two" })]);
    await raiseTombstoneFloor(session, 2);
    const response = await getChanges(session, "since=1");
    expect(await response.json()).toEqual(resyncFixture);
  });
});
