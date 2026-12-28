import { beforeEach, describe, expect, it } from "vitest";
import { signIn } from "../support/accounts";
import { connectAgent, type Agent } from "../support/agent";
import { authed, postPatches, todo } from "../support/http";
import { connectGreeted } from "../support/socket";

const TIME_ZONE = "America/New_York";
const FIRST_KEY = "4611686018427387904";
const SECOND_KEY = "4611686022722355200";

type Stored = { id: string; body: Record<string, unknown> };

let session: string;
let agent: Agent;

beforeEach(async () => {
  session = await signIn({ kind: "apple", email: "" });
  agent = await connectAgent(session);
});

async function records(): Promise<Stored[]> {
  return (await (await authed(session, "/v1/records?since=0")).json<{ records: Stored[] }>()).records;
}

async function bodyOf(id: string): Promise<Record<string, unknown> | undefined> {
  return (await records()).find((record) => record.id === id)?.body;
}

async function appTodos(todos: Record<string, Record<string, unknown>>): Promise<void> {
  const patches = Object.entries(todos).map(([id, set], index) => todo(`seed-${id}`, { listId: "inbox", orderKey: String(index + 1), ...set }, id));
  expect((await postPatches(session, patches)).status).toBe(200);
}

describe("listing to-dos", () => {
  it("orders to-dos by the code points of their keys", async () => {
    await appTodos({ "t-1": { title: "Lower", orderKey: "a" }, "t-2": { title: "Upper", orderKey: "B" } });
    const listed = await agent.result<{ todos: { id: string }[] }>("list_todos", { timeZone: TIME_ZONE });
    expect(listed.todos.map((item) => item.id)).toEqual(["t-2", "t-1"]);
  });
});

describe("adding to-dos", () => {
  it("appends each new to-do to the inbox and tells the user's sockets", async () => {
    const socket = await connectGreeted(session);
    const first = await agent.result<{ id: string }>("add_todo", { timeZone: TIME_ZONE, title: "Buy milk" });
    const second = await agent.result<{ id: string }>("add_todo", { timeZone: TIME_ZONE, title: "Call mom" });
    expect(await bodyOf(first.id)).toEqual({ title: "Buy milk", listId: "inbox", orderKey: FIRST_KEY });
    expect(await bodyOf(second.id)).toEqual({ title: "Call mom", listId: "inbox", orderKey: SECOND_KEY });
    expect(await socket.next()).toMatchObject({ type: "records", records: [expect.objectContaining({ id: first.id })] });
  });

  it("refuses a date that does not exist and writes nothing", async () => {
    const before = await records();
    expect((await agent.call("add_todo", { timeZone: TIME_ZONE, title: "Leap", due: "2026-02-30" })).isError).toBe(true);
    expect(await records()).toEqual(before);
  });

  it("adds to a list named without case, and writes nothing for an unknown list", async () => {
    expect((await postPatches(session, [{ patchId: "list-1", kind: "list", id: "l-work", set: { name: "Work", orderKey: "1" } }])).status).toBe(200);
    const added = await agent.result<{ id: string }>("add_todo", { timeZone: TIME_ZONE, title: "Ship it", list: "work" });
    expect(await bodyOf(added.id)).toMatchObject({ listId: "l-work" });
    const before = await records();
    expect(await agent.call("add_todo", { timeZone: TIME_ZONE, title: "Lost", list: "Errands" })).toEqual({ isError: true, text: "no list named Errands" });
    expect(await records()).toEqual(before);
  });
});

describe("updating to-dos", () => {
  it("gives a to-do moved to another list a key at its end, and clears a date with null", async () => {
    expect((await postPatches(session, [{ patchId: "list-1", kind: "list", id: "l-work", set: { name: "Work", orderKey: "1" } }])).status).toBe(200);
    await appTodos({ "t-1": { title: "Plan", due: { day: "2030-01-07" } }, "t-2": { title: "Already there", listId: "l-work", orderKey: "7" } });
    await agent.result("update_todo", { timeZone: TIME_ZONE, id: "t-1", list: "Work", due: null });
    expect(await bodyOf("t-1")).toEqual({ title: "Plan", listId: "l-work", orderKey: "0000000004294967303", due: null });
  });

  it("answers with the to-do when nothing changes", async () => {
    await appTodos({ "t-1": { title: "Plan" } });
    const before = await records();
    expect(await agent.result("update_todo", { timeZone: TIME_ZONE, id: "t-1", list: "Inbox" })).toMatchObject({ id: "t-1", title: "Plan", listId: "inbox" });
    expect(await records()).toEqual(before);
  });
});

describe("completing to-dos", () => {
  it("sets completedAt", async () => {
    await appTodos({ "t-1": { title: "Pay rent" } });
    await agent.result("complete_todo", { timeZone: TIME_ZONE, id: "t-1" });
    expect(await bodyOf("t-1")).toMatchObject({ completedAt: expect.any(Number) });
  });

  it("moves a weekly to-do to its next week, keeps it open and reopens its sub-to-dos", async () => {
    await appTodos({
      "t-1": { title: "Water plants", due: { day: "2030-01-07" }, repeat: { kind: "schedule", rule: "FREQ=WEEKLY" } },
      "t-2": { title: "Fern", parentId: "t-1", completedAt: 1 },
    });
    await agent.result("complete_todo", { timeZone: TIME_ZONE, id: "t-1" });
    expect(await bodyOf("t-1")).toMatchObject({ due: { day: "2030-01-14" } });
    expect(await bodyOf("t-1")).not.toHaveProperty("completedAt");
    expect(await bodyOf("t-2")).toMatchObject({ completedAt: null });
  });
});

describe("deleting to-dos", () => {
  it("deletes the sub-to-dos", async () => {
    await appTodos({ "t-1": { title: "Trip" }, "t-2": { title: "Pack", parentId: "t-1" }, "t-3": { title: "Other" }, "t-4": { title: "Socks", parentId: "t-2" } });
    await agent.result("delete_todo", { id: "t-1" });
    expect((await records()).map((record) => record.id)).toEqual(["t-3"]);
  });
});
