import { beforeEach, describe, expect, it } from "vitest";
import { grantFor, signIn } from "../support/accounts";
import { connectAgent, type Agent } from "../support/agent";
import { eventStore, events, googleCalendar, type StoredEvent } from "../support/calendars";
import { authed, postPatches, todo } from "../support/http";
import { callsTo, fakeProviders, jsonOf, type ProviderCall } from "../support/providers";
import { connectGreeted } from "../support/socket";

const FIRST_KEY = "4611686018427387904";
const SECOND_KEY = "4611686022722355200";

type Stored = { id: string; body: Record<string, unknown> };

let session: string;
let agent: Agent;
let calls: ProviderCall[];
let stored: Map<string, StoredEvent>;

beforeEach(async () => {
  const grant = grantFor();
  session = await signIn(grant);
  agent = await connectAgent(grant);
  const store = eventStore(["block-1"]);
  stored = store.stored;
  calls = fakeProviders({ ...googleCalendar(), ...store.replies });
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

async function order(filter: Record<string, unknown> = {}): Promise<string[]> {
  return (await agent.result<{ todos: { id: string }[] }>("list_todos", filter)).todos.map(({ id }) => id);
}

describe("listing to-dos", () => {
  it("puts the newest to-do first like the app, by the code points of the keys, and each sub-to-do under its parent", async () => {
    await appTodos({
      "t-1": { title: "Lower", orderKey: "a" },
      "t-2": { title: "Upper", orderKey: "B" },
      "t-3": { title: "Second step", orderKey: "d", parentId: "t-2" },
      "t-4": { title: "First step", orderKey: "c", parentId: "t-2" },
    });
    expect(await order()).toEqual(["t-1", "t-2", "t-4", "t-3"]);
  });

  it("finds a to-do by its title or notes", async () => {
    await appTodos({ "t-1": { title: "Call Ana" }, "t-2": { title: "Gift", notes: "for ana" }, "t-3": { title: "Taxes" } });
    expect(await order({ query: "ANA" })).toEqual(["t-2", "t-1"]);
  });
});

describe("adding to-dos", () => {
  it("appends each new to-do to the inbox and tells the user's sockets", async () => {
    const socket = await connectGreeted(session);
    const first = await agent.result<{ id: string }>("add_todo", { title: "Buy milk" });
    const second = await agent.result<{ id: string }>("add_todo", { title: "Call mom" });
    expect(await bodyOf(first.id)).toEqual({ title: "Buy milk", listId: "inbox", orderKey: FIRST_KEY });
    expect(await bodyOf(second.id)).toEqual({ title: "Call mom", listId: "inbox", orderKey: SECOND_KEY });
    expect(await socket.next()).toMatchObject({ type: "records", records: [expect.objectContaining({ id: first.id })] });
  });

  it("refuses a date that does not exist and writes nothing", async () => {
    const before = await records();
    expect((await agent.call("add_todo", { title: "Leap", due: "2026-02-30" })).isError).toBe(true);
    expect(await records()).toEqual(before);
  });

  it("adds to a category named without case, and writes nothing for an unknown category or field", async () => {
    expect((await postPatches(session, [{ patchId: "list-1", kind: "list", id: "l-work", set: { name: "Work", orderKey: "1" } }])).status).toBe(200);
    const added = await agent.result<{ id: string }>("add_todo", { title: "Ship it", category: "work" });
    expect(await bodyOf(added.id)).toMatchObject({ listId: "l-work" });
    const before = await records();
    expect(await agent.call("add_todo", { title: "Lost", category: "Errands" })).toEqual({ isError: true, text: "no category named Errands" });
    expect((await agent.call("add_todo", { title: "Lost", list: "work" })).isError).toBe(true);
    expect(await records()).toEqual(before);
  });
});

describe("updating to-dos", () => {
  it("gives a to-do moved to another category the last key, and clears a date with null", async () => {
    expect((await postPatches(session, [{ patchId: "list-1", kind: "list", id: "l-work", set: { name: "Work", orderKey: "1" } }])).status).toBe(200);
    await appTodos({ "t-1": { title: "Plan", due: { day: "2030-01-07" } }, "t-2": { title: "Already there", listId: "l-work", orderKey: "7" } });
    await agent.result("update_todo", { id: "t-1", category: "Work", due: null });
    expect(await bodyOf("t-1")).toEqual({ title: "Plan", listId: "l-work", orderKey: SECOND_KEY, due: null });
  });

  it("answers with the to-do when nothing changes", async () => {
    await appTodos({ "t-1": { title: "Plan" } });
    const before = await records();
    expect(await agent.result("update_todo", { id: "t-1", category: "Inbox" })).toMatchObject({ id: "t-1", title: "Plan", category: "inbox" });
    expect(await records()).toEqual(before);
  });

  it("renames the time block when the title changes", async () => {
    await appTodos({ "t-1": { title: "Draft" } });
    await agent.result("schedule_todo", { id: "t-1", start: "2030-01-07T09:00" });
    await agent.result("update_todo", { id: "t-1", title: "Final draft" });
    expect(stored.get("block-1")).toMatchObject({ summary: "Final draft" });
  });
});

describe("sub-to-dos", () => {
  it("adds a to-do with its steps in order, in the category of the parent", async () => {
    const { id: category } = await agent.result<{ id: string }>("create_category", { name: "Trips" });
    const trip = await agent.result<{ id: string }>("add_todo", { title: "Lisbon", category: "Trips", steps: ["Book flights", "Pack"] });
    const tickets = await agent.result<{ id: string }>("add_todo", { title: "Museum tickets", parent: trip.id });
    const { todos } = await agent.result<{ todos: Record<string, unknown>[] }>("list_todos");
    expect(todos.map(({ title }) => title)).toEqual(["Lisbon", "Book flights", "Pack", "Museum tickets"]);
    expect(await bodyOf(tickets.id)).toMatchObject({ listId: category, parentId: trip.id });
  });

  it("moves a to-do under another one, out again, and never under itself", async () => {
    await appTodos({ "t-1": { title: "Trip" }, "t-2": { title: "Pack" }, "t-3": { title: "Socks", parentId: "t-2" } });
    await agent.result("update_todo", { id: "t-2", parent: "t-1" });
    expect(await bodyOf("t-2")).toMatchObject({ parentId: "t-1" });
    expect((await agent.call("update_todo", { id: "t-1", parent: "t-3" })).isError).toBe(true);
    await agent.result("update_todo", { id: "t-2", parent: null });
    expect(await bodyOf("t-2")).toMatchObject({ parentId: null });
  });

  it("takes a sub-to-do moved to another category out of its parent", async () => {
    await agent.result("create_category", { name: "Home" });
    await appTodos({ "t-1": { title: "Trip" }, "t-2": { title: "Water plants", parentId: "t-1" } });
    await agent.result("update_todo", { id: "t-2", category: "Home" });
    expect(await bodyOf("t-2")).toMatchObject({ parentId: null });
  });
});

describe("reordering to-dos", () => {
  beforeEach(async () => {
    await appTodos({ "t-1": { title: "A" }, "t-2": { title: "B" }, "t-3": { title: "C" }, "s-1": { title: "a", parentId: "t-1" }, "s-2": { title: "b", parentId: "t-1" }, "s-3": { title: "c", parentId: "t-1" } });
  });

  it.each([
    { id: "t-1", before: "t-3", expected: ["t-1", "t-3", "t-2"] },
    { id: "t-1", before: "t-2", expected: ["t-3", "t-1", "t-2"] },
    { id: "t-3", before: null, expected: ["t-2", "t-1", "t-3"] },
    { id: "s-3", before: "s-1", expected: ["s-3", "s-1", "s-2"] },
    { id: "s-1", before: null, expected: ["s-2", "s-3", "s-1"] },
  ])("puts $id before $before", async ({ id, before, expected }) => {
    const moved = await agent.result<{ order: { id: string }[] }>("reorder_todo", { id, before });
    expect(moved.order.map((item) => item.id)).toEqual(expected);
  });

  it("refuses a to-do of another parent", async () => {
    expect((await agent.call("reorder_todo", { id: "t-1", before: "s-1" })).isError).toBe(true);
  });
});

describe("duplicating to-dos", () => {
  it("copies the to-do and its steps as open ones, without the issue", async () => {
    const source = { provider: "github", ref: "a/b#1", url: "https://github.com/a/b/issues/1", title: "Trip", state: "open" };
    await appTodos({ "t-1": { title: "Trip", notes: "Lisbon", priority: "high", completedAt: 1, source }, "t-2": { title: "Pack", parentId: "t-1", completedAt: 1 } });
    const copy = await agent.result<{ id: string }>("duplicate_todo", { id: "t-1" });
    expect(await bodyOf(copy.id)).toEqual({ title: "Trip", notes: "Lisbon", priority: "high", listId: "inbox", orderKey: expect.any(String) });
    const steps = (await records()).filter(({ body }) => body.parentId === copy.id);
    expect(steps.map(({ body }) => body)).toEqual([{ title: "Pack", listId: "inbox", parentId: copy.id, orderKey: expect.any(String) }]);
  });
});

describe("completing to-dos", () => {
  it("opens a completed to-do again", async () => {
    await appTodos({ "t-1": { title: "Pay rent", completedAt: 1 } });
    expect(await agent.result("complete_todo", { id: "t-1", completed: false })).toMatchObject({ completed: false });
    expect(await bodyOf("t-1")).toMatchObject({ completedAt: null });
  });

  it("sets completedAt and marks the time block done", async () => {
    await appTodos({ "t-1": { title: "Pay rent" } });
    await agent.result("schedule_todo", { id: "t-1", start: "2030-01-07T09:00" });
    await agent.result("complete_todo", { id: "t-1" });
    expect(await bodyOf("t-1")).toMatchObject({ completedAt: expect.any(Number) });
    expect(jsonOf(callsTo(calls, events("PATCH", "primary", "block-1"))[0])).toMatchObject({ extendedProperties: { shared: { monetaDone: "true" } } });
  });

  it("moves a weekly to-do to its next week, keeps it open and reopens its sub-to-dos", async () => {
    await appTodos({
      "t-1": { title: "Water plants", due: { day: "2030-01-07" }, repeat: { kind: "schedule", rule: "FREQ=WEEKLY" } },
      "t-2": { title: "Fern", parentId: "t-1", completedAt: 1 },
    });
    await agent.result("complete_todo", { id: "t-1" });
    expect(await bodyOf("t-1")).toMatchObject({ due: { day: "2030-01-14" } });
    expect(await bodyOf("t-1")).not.toHaveProperty("completedAt");
    expect(await bodyOf("t-2")).toMatchObject({ completedAt: null });
  });
});

describe("when Google fails", () => {
  it.each(["complete_todo", "delete_todo"])("%s changes nothing, so it can be tried again", async (tool) => {
    await appTodos({ "t-1": { title: "Water plants", due: { day: "2030-01-07" }, repeat: { kind: "schedule", rule: "FREQ=WEEKLY" } } });
    const before = await records();
    fakeProviders({ ...googleCalendar(), [events("GET")]: () => new Response("down", { status: 503 }) });
    expect((await agent.call(tool, { id: "t-1" })).isError).toBe(true);
    expect(await records()).toEqual(before);
  });
});

describe("a repeating time block", () => {
  it("is deleted once as a series, past its changed and cancelled occurrences", async () => {
    await appTodos({ "t-1": { title: "Run" } });
    const extendedProperties = { shared: { monetaTodo: "t-1" } };
    const times = { start: { dateTime: "2030-01-07T09:00:00-05:00" }, end: { dateTime: "2030-01-07T09:30:00-05:00" } };
    const store = eventStore([], [
      { id: "moved", status: "confirmed", recurringEventId: "run", extendedProperties, ...times },
      { id: "gone", status: "cancelled", recurringEventId: "run", extendedProperties },
      { id: "run", status: "confirmed", recurrence: ["RRULE:FREQ=WEEKLY"], extendedProperties, ...times },
    ]);
    const googleCalls = fakeProviders({ ...googleCalendar(), ...store.replies });
    await agent.result("delete_todo", { id: "t-1" });
    expect(googleCalls.filter((call) => call.key.startsWith("DELETE")).map((call) => call.key)).toEqual([events("DELETE", "primary", "run")]);
  });
});

describe("deleting to-dos", () => {
  it("deletes the sub-to-dos and the time block", async () => {
    await appTodos({ "t-1": { title: "Trip" }, "t-2": { title: "Pack", parentId: "t-1" }, "t-3": { title: "Other" }, "t-4": { title: "Socks", parentId: "t-2" } });
    await agent.result("schedule_todo", { id: "t-1", start: "2030-01-07T09:00" });
    await agent.result("delete_todo", { id: "t-1" });
    expect((await records()).map((record) => record.id)).toEqual(["t-3"]);
    expect(callsTo(calls, events("DELETE", "primary", "block-1"))).toHaveLength(1);
  });
});

describe("scheduling to-dos", () => {
  it("creates a 30-minute block, then moves it and keeps its length", async () => {
    await appTodos({ "t-1": { title: "Write report" } });
    await agent.result("schedule_todo", { id: "t-1", start: "2030-01-07T09:00" });
    expect(jsonOf(callsTo(calls, events("POST"))[0])).toMatchObject({
      summary: "Write report",
      start: { dateTime: "2030-01-07T09:00:00", timeZone: "America/New_York" },
      end: { dateTime: "2030-01-07T09:30:00", timeZone: "America/New_York" },
      extendedProperties: { shared: { monetaTodo: "t-1", monetaBlock: "1" } },
    });
    await agent.result("update_todo", { id: "t-1", estimateMinutes: 45 });
    const moved = await agent.result<{ id: string; start: string; end: string }>("schedule_todo", { id: "t-1", start: "2030-01-08T14:00" });
    expect(moved).toMatchObject({ id: "block-1", start: "2030-01-08T14:00", end: "2030-01-08T14:45" });
    expect(callsTo(calls, events("POST"))).toHaveLength(1);
  });

  it("keeps the link of an issue in the notes when it is scheduled, moved and renamed", async () => {
    const url = "https://github.com/a/b/issues/1";
    await appTodos({ "t-1": { title: "Trip", source: { provider: "github", ref: "a/b#1", url, title: "Trip", state: "open" } } });
    const { id } = await agent.result<{ id: string }>("schedule_todo", { id: "t-1", start: "2030-01-07T09:00" });
    expect(stored.get(id)).toMatchObject({ description: url });
    stored.set(id, { ...stored.get(id)!, description: "Bring slides" });
    await agent.result("schedule_todo", { id: "t-1", start: "2030-01-08T14:00" });
    await agent.result("update_todo", { id: "t-1", title: "Trip to Lisbon" });
    expect(stored.get(id)).toMatchObject({ summary: "Trip to Lisbon", description: `Bring slides\n${url}` });
  });

  it("takes a to-do off the calendar and keeps it", async () => {
    await appTodos({ "t-1": { title: "Write report" } });
    await agent.result("schedule_todo", { id: "t-1", start: "2030-01-07T09:00" });
    expect(await agent.result("unschedule_todo", { id: "t-1" })).toEqual({ deleted: ["block-1"] });
    expect(stored.size).toBe(0);
    expect(await bodyOf("t-1")).toMatchObject({ title: "Write report" });
  });

  it("switches a block between all-day and timed without leftover fields", async () => {
    await appTodos({ "t-1": { title: "Errands" } });
    await agent.result("schedule_todo", { id: "t-1", start: "2030-01-07T09:00" });
    await agent.result("schedule_todo", { id: "t-1", start: "2030-01-08" });
    expect(stored.get("block-1")?.start).toEqual({ date: "2030-01-08" });
    expect(stored.get("block-1")?.end).toEqual({ date: "2030-01-09" });
    await agent.result("schedule_todo", { id: "t-1", start: "2030-01-09T10:00" });
    expect(stored.get("block-1")?.start).toEqual({ dateTime: "2030-01-09T10:00:00-05:00", timeZone: "America/New_York" });
    expect(jsonOf(callsTo(calls, events("PATCH", "primary", "block-1")).at(-1))).toMatchObject({ reminders: { useDefault: true, overrides: null } });
  });

  it("opens the done block of a repeating to-do when it is scheduled again", async () => {
    await appTodos({ "t-1": { title: "Water plants", due: { day: "2030-01-07" }, repeat: { kind: "schedule", rule: "FREQ=WEEKLY" } } });
    await agent.result("schedule_todo", { id: "t-1", start: "2030-01-07T09:00" });
    await agent.result("complete_todo", { id: "t-1" });
    expect(stored.get("block-1")).toMatchObject({ extendedProperties: { shared: { monetaDone: "true" } } });
    const moved = await agent.result<{ done: boolean }>("schedule_todo", { id: "t-1", start: "2030-01-14T09:00" });
    expect(moved.done).toBe(false);
    expect(stored.get("block-1")?.extendedProperties).toEqual({ shared: { monetaTodo: "t-1", monetaBlock: "1" } });
  });

  it("makes a day start a one-day free block", async () => {
    await appTodos({ "t-1": { title: "Errands" } });
    await agent.result("schedule_todo", { id: "t-1", start: "2030-01-07" });
    expect(jsonOf(callsTo(calls, events("POST"))[0])).toMatchObject({ start: { date: "2030-01-07" }, end: { date: "2030-01-08" }, transparency: "transparent" });
  });
});
