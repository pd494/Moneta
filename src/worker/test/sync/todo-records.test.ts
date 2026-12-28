import { describe, expect, it } from "vitest";
import { signIn } from "../support/accounts";
import { authed, postPatches, send, todo } from "../support/http";

type Changes = {
  seq: number;
  more: boolean;
  records: { kind: string; id: string; body: Record<string, unknown>; seq: number; deletedAt: number | null }[];
};

const getChanges = (session: string, query: string) => authed(session, `/v1/records?${query}`);

async function acks(session: string, patches: unknown[]): Promise<number[]> {
  const response = await postPatches(session, patches);
  expect(response.status).toBe(200);
  return (await response.json<{ acks: { seq: number }[] }>()).acks.map((ack) => ack.seq);
}

async function changes(session: string, query = "since=0"): Promise<Changes> {
  const response = await getChanges(session, query);
  expect(response.status).toBe(200);
  return response.json<Changes>();
}

const remove = (patchId: string, id = "t-1") => ({ patchId, kind: "todo", id, delete: true });

describe("applying patches", () => {
  it("merges fields into one record, lets the last arrival win per field and numbers patches in order", async () => {
    const session = await signIn();
    expect(await acks(session, [todo("a", { title: "first", notes: "keep" }), todo("b", { title: "second" })])).toEqual([1, 2]);
    expect(await acks(session, [todo("c", { title: "third", estimateMinutes: 30 })])).toEqual([3]);

    const { seq, records } = await changes(session);
    expect(seq).toBe(3);
    expect(records).toEqual([{ kind: "todo", id: "t-1", body: { title: "third", notes: "keep", estimateMinutes: 30, listId: "inbox" }, seq: 3, deletedAt: null }]);
  });

  it("answers a repeated patchId with its first seq and changes nothing", async () => {
    const session = await signIn();
    expect(await acks(session, [todo("same", { title: "original" }), todo("same", { title: "twice" })])).toEqual([1, 1]);
    expect(await acks(session, [todo("same", { title: "replayed" })])).toEqual([1]);
    expect((await changes(session)).records[0]?.body).toEqual({ title: "original", listId: "inbox" });
  });

  it("ignores unknown keys on the patch envelope", async () => {
    const session = await signIn();
    expect(await acks(session, [{ ...todo("a", { title: "kept" }), clientVersion: 3 }])).toEqual([1]);
    expect((await changes(session)).records[0]?.body).toEqual({ title: "kept", listId: "inbox" });
  });

  it("stores nullable todo fields and clears them with null", async () => {
    const session = await signIn();
    const fields = { priority: "high", deadline: { at: 1700000000000 }, due: { day: "2024-02-29" }, parentId: "t-0", repeat: { kind: "schedule", rule: "FREQ=WEEKLY" } };
    await acks(session, [todo("a", { title: "child", ...fields })]);
    expect((await changes(session)).records[0]?.body).toEqual({ title: "child", listId: "inbox", ...fields });

    const cleared = { priority: null, deadline: null, due: null, parentId: null, repeat: null };
    await acks(session, [todo("b", cleared)]);
    expect((await changes(session)).records[0]?.body).toEqual({ title: "child", listId: "inbox", ...cleared });
  });
});

describe("the default list", () => {
  const list = (patchId: string, id: string) => ({ patchId, kind: "list", id, set: { name: id, orderKey: "a0" } });
  const listOf = async (session: string) => Object.fromEntries((await changes(session)).records.filter((record) => record.kind === "todo").map(({ id, body }) => [id, body.listId]));

  it("takes in the to-dos of a deleted list and the ones that name it later", async () => {
    const session = await signIn();
    await acks(session, [list("a", "home"), list("b", "work"), todo("c", { title: "one", listId: "home" }, "t-1"), todo("d", { title: "two", listId: "work" }, "t-2"), todo("e", { title: "three", listId: "home" }, "t-3")]);
    expect(await acks(session, [remove("f", "t-3"), { patchId: "g", kind: "list", id: "home", delete: true }])).toEqual([6, 8]);
    expect(await listOf(session)).toEqual({ "t-1": "inbox", "t-2": "work" });
    expect((await changes(session, "since=6")).records).toMatchObject([{ id: "t-1", body: { title: "one", listId: "inbox" }, seq: 7 }, { id: "home", seq: 8 }]);

    await acks(session, [todo("h", { title: "late", listId: "home" }, "t-4")]);
    expect((await listOf(session))["t-4"]).toBe("inbox");
  });

  it("keeps a list that has not arrived yet and cannot be deleted itself", async () => {
    const session = await signIn();
    await acks(session, [todo("a", { title: "early", listId: "soon" })]);
    expect(await listOf(session)).toEqual({ "t-1": "soon" });
    expect((await postPatches(session, [{ patchId: "b", kind: "list", id: "inbox", delete: true }])).status).toBe(400);
  });
});

describe("deleting", () => {
  it("leaves a tombstone that a pull after a seq shows, a first pull hides and later patches cannot revive", async () => {
    const session = await signIn();
    await acks(session, [todo("a", { title: "doomed" }), todo("b", { title: "kept" }, "t-2")]);
    expect(await acks(session, [remove("c"), todo("d", { title: "zombie" }), remove("e", "ghost")])).toEqual([3, 3, 4]);

    const { seq, records } = await changes(session, "since=2");
    expect(seq).toBe(4);
    expect(records).toMatchObject([
      { id: "t-1", body: {}, seq: 3 },
      { id: "ghost", body: {}, seq: 4 },
    ]);
    expect(records.every((record) => record.deletedAt !== null && record.deletedAt > 0)).toBe(true);
    expect((await changes(session, "since=0")).records.map((record) => record.id)).toEqual(["t-2"]);
  });

  it("sends a delete to a client that already holds the record, even when it asks for live records", async () => {
    const session = await signIn();
    await acks(session, [todo("a", { title: "held" })]);
    await acks(session, [remove("b")]);
    const { seq, records } = await changes(session, "since=1&live=1");
    expect(seq).toBe(2);
    expect(records).toMatchObject([{ id: "t-1", seq: 2 }]);
    expect(records[0]?.deletedAt).not.toBeNull();
  });
});

describe("pulling changes", () => {
  it("returns only records changed after the given seq", async () => {
    const session = await signIn();
    expect(await changes(session)).toEqual({ seq: 0, records: [], more: false });
    await acks(session, [todo("a", { title: "one" }, "t-1"), todo("b", { title: "two" }, "t-2")]);
    expect((await changes(session, "since=1")).records.map((record) => record.id)).toEqual(["t-2"]);
    expect(await changes(session, "since=2")).toEqual({ seq: 2, records: [], more: false });
  });

  it("pages a long list of changes with a more flag and a cursor", async () => {
    const session = await signIn();
    const bulk = Array.from({ length: 250 }, (_, index) => todo(`p-${index}`, { title: "bulk" }, `bulk-${index + 1}`));
    await acks(session, bulk.slice(0, 200));
    await acks(session, bulk.slice(200));

    const first = await changes(session);
    expect([first.records.length, first.seq, first.more]).toEqual([100, 100, true]);
    const second = await changes(session, `since=${first.seq}`);
    expect([second.records.length, second.seq, second.more]).toEqual([100, 200, true]);
    const third = await changes(session, `since=${second.seq}`);
    expect([third.records.length, third.seq, third.more]).toEqual([50, 250, false]);
    expect(third.records[0]?.id).toBe("bulk-201");
  });

  it.each(["since=-1", "since=abc", "since=1.5", "since="])("rejects %s with 400", async (query) => {
    expect((await getChanges(await signIn(), query)).status).toBe(400);
  });
});

describe("settings and category looks", () => {
  it("keeps the last value of each setting and the look of a category", async () => {
    const session = await signIn();
    const setting = (patchId: string, id: string, value: string) => ({ patchId, kind: "setting", id, set: { value } });
    const look = { tone: "#6F63D9" };
    await acks(session, [setting("a", "weekends", "true"), setting("b", "todosByDate", "true"), setting("c", "weekends", "false")]);
    await acks(session, [{ patchId: "d", kind: "list", id: "l-1", set: { name: "Home", orderKey: "1" } }, { patchId: "e", kind: "list", id: "l-1", set: { look } }]);

    expect((await changes(session)).records.map(({ kind, id, body }) => [kind, id, body])).toEqual([
      ["setting", "todosByDate", { value: "true" }],
      ["setting", "weekends", { value: "false" }],
      ["list", "l-1", { name: "Home", orderKey: "1", look }],
    ]);
  });
});

describe("rejecting bad patches", () => {
  it.each([
    ["an unknown field", [todo("a", { colour: "red" })]],
    ["a field of the wrong type", [todo("a", { title: 7 })]],
    ["a title over 500 characters", [todo("a", { title: "x".repeat(501) })]],
    ["a zero estimate", [todo("a", { estimateMinutes: 0 })]],
    ["an impossible due day", [todo("a", { due: { day: "2026-02-30" } })]],
    ["a due with two keys", [todo("a", { due: { day: "2026-02-03", at: 1 } })]],
    ["an unknown priority", [todo("a", { priority: "urgent" })]],
    ["a malformed parentId", [todo("a", { parentId: "no spaces" })]],
    ["a field that belongs to another kind", [{ patchId: "a", kind: "list", id: "l-1", set: { title: "nope" } }]],
    ["an inherited property name as a field", [todo("a", { constructor: "x" })]],
    ["an unknown kind", [{ patchId: "a", kind: "event", id: "e-1", set: { title: "x" } }]],
    ["a setting over 4000 characters", [{ patchId: "a", kind: "setting", id: "s", set: { value: "x".repeat(4001) } }]],
    ["a look without a color", [{ patchId: "a", kind: "list", id: "l-1", set: { look: { tone: "red" } } }]],
    ["an empty set", [todo("a", {})]],
    ["a patch with neither set nor delete", [{ patchId: "a", kind: "todo", id: "t-1" }]],
    ["a delete combined with set", [{ ...remove("a"), set: { title: "x" } }]],
    ["a missing patchId", [{ kind: "todo", id: "t-1", set: { title: "x" } }]],
    ["an empty patch list", []],
  ])("returns 400 for %s", async (_name, patches) => {
    expect((await postPatches(await signIn(), patches)).status).toBe(400);
  });

  it("applies none of the patches in a request that holds one invalid patch", async () => {
    const session = await signIn();
    expect((await postPatches(session, [todo("a", { title: "valid" }), todo("b", { colour: "red" })])).status).toBe(400);
    expect(await changes(session)).toEqual({ seq: 0, records: [], more: false });
  });
});

describe("authentication", () => {
  it("returns 401 without a session, and before 400 when the session is wrong", async () => {
    const session = await signIn();
    const forged = `${session.slice(0, -43)}${"A".repeat(43)}`;
    expect((await send("/v1/records/patches", { method: "POST", body: "{}" })).status).toBe(401);
    expect((await send("/v1/records?since=0")).status).toBe(401);
    expect((await postPatches(forged, [])).status).toBe(401);
    expect((await getChanges(forged, "since=abc")).status).toBe(401);
  });

  it("keeps each user's records separate", async () => {
    const [alice, bob] = [await signIn(), await signIn()];
    await acks(alice, [todo("a", { title: "alice only" })]);
    expect(await changes(bob)).toEqual({ seq: 0, records: [], more: false });
  });
});
