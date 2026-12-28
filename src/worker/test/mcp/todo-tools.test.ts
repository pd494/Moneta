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

describe("listing to-dos", () => {
  it("orders to-dos by the code points of their keys", async () => {
    await appTodos({ "t-1": { title: "Lower", orderKey: "a" }, "t-2": { title: "Upper", orderKey: "B" } });
    const listed = await agent.result<{ todos: { id: string }[] }>("list_todos");
    expect(listed.todos.map((item) => item.id)).toEqual(["t-2", "t-1"]);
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

  it("adds to a list named without case, and writes nothing for an unknown list", async () => {
    expect((await postPatches(session, [{ patchId: "list-1", kind: "list", id: "l-work", set: { name: "Work", orderKey: "1" } }])).status).toBe(200);
    const added = await agent.result<{ id: string }>("add_todo", { title: "Ship it", list: "work" });
    expect(await bodyOf(added.id)).toMatchObject({ listId: "l-work" });
    const before = await records();
    expect(await agent.call("add_todo", { title: "Lost", list: "Errands" })).toEqual({ isError: true, text: "no list named Errands" });
    expect(await records()).toEqual(before);
  });
});

describe("updating to-dos", () => {
  it("gives a to-do moved to another list a key at its end, and clears a date with null", async () => {
    expect((await postPatches(session, [{ patchId: "list-1", kind: "list", id: "l-work", set: { name: "Work", orderKey: "1" } }])).status).toBe(200);
    await appTodos({ "t-1": { title: "Plan", due: { day: "2030-01-07" } }, "t-2": { title: "Already there", listId: "l-work", orderKey: "7" } });
    await agent.result("update_todo", { id: "t-1", list: "Work", due: null });
    expect(await bodyOf("t-1")).toEqual({ title: "Plan", listId: "l-work", orderKey: "0000000004294967303", due: null });
  });

  it("answers with the to-do when nothing changes", async () => {
    await appTodos({ "t-1": { title: "Plan" } });
    const before = await records();
    expect(await agent.result("update_todo", { id: "t-1", list: "Inbox" })).toMatchObject({ id: "t-1", title: "Plan", listId: "inbox" });
    expect(await records()).toEqual(before);
  });

  it("renames the time block when the title changes", async () => {
    await appTodos({ "t-1": { title: "Draft" } });
    await agent.result("schedule_todo", { id: "t-1", start: "2030-01-07T09:00" });
    await agent.result("update_todo", { id: "t-1", title: "Final draft" });
    expect(stored.get("block-1")).toMatchObject({ summary: "Final draft" });
  });
});

describe("completing to-dos", () => {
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
