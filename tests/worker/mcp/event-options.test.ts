import { describe, expect, it } from "vitest";
import { connectAgent, type Agent } from "../support/agent";
import { events, eventStore, googleCalendar, type StoredEvent } from "../support/calendars";
import { callsTo, fakeProviders, jsonOf, type ProviderCall, type ProviderReplies } from "../support/providers";

type Body = Record<string, unknown>;

const TIMES = { start: { dateTime: "2027-01-05T10:00:00-05:00", timeZone: "America/New_York" }, end: { dateTime: "2027-01-05T11:00:00-05:00", timeZone: "America/New_York" } };

async function agentWith(ids: string[], seeded: StoredEvent[] = [], more: ProviderReplies = {}): Promise<{ agent: Agent; calls: ProviderCall[]; stored: Map<string, StoredEvent> }> {
  const agent = await connectAgent();
  const { stored, replies } = eventStore(ids, seeded);
  return { agent, stored, calls: fakeProviders({ ...googleCalendar(), ...replies, ...more }) };
}

const patchOf = (calls: ProviderCall[], id: string) => jsonOf<Body>(callsTo(calls, events("PATCH", "primary", id))[0]);

describe("event options", () => {
  it("creates an event with every option of the editor", async () => {
    const { agent, calls } = await agentWith(["focus"]);
    const options = { busy: false, visibility: "private", color: "tomato", guestsCanModify: true, guestsCanInviteOthers: false, guestsCanSeeOtherGuests: false, reminders: [] };
    const created = await agent.result<Body>("create_event", { title: "Focus", start: "2027-01-05T10:00", end: "2027-01-05T11:00", ...options });
    expect(jsonOf(callsTo(calls, events("POST"))[0])).toMatchObject({
      transparency: "transparent",
      visibility: "private",
      colorId: "11",
      guestsCanModify: true,
      guestsCanInviteOthers: false,
      guestsCanSeeOtherGuests: false,
      reminders: { useDefault: false, overrides: [] },
    });
    expect(created).toMatchObject(options);
  });

  it("changes only the given options, and goes back to the calendar's color and reminders with null", async () => {
    const { agent, calls } = await agentWith([], [{ id: "call", status: "confirmed", colorId: "11", ...TIMES }]);
    await agent.result("update_event", { id: "call", busy: true, color: null, reminders: null });
    expect(patchOf(calls, "call")).toEqual({ transparency: "opaque", colorId: null, reminders: { useDefault: true, overrides: null } });
  });

  it("reads each end of a flight in its own time zone", async () => {
    const { agent, calls } = await agentWith(["flight"]);
    const flight = { title: "To LA", start: "2027-01-05T10:00", startTimeZone: "America/New_York", end: "2027-01-05T06:30", endTimeZone: "America/Los_Angeles" };
    expect((await agent.call("create_event", flight)).isError).toBe(true);
    const created = await agent.result<Body>("create_event", { ...flight, end: "2027-01-05T13:00" });
    expect(jsonOf(callsTo(calls, events("POST"))[0])).toMatchObject({
      start: { dateTime: "2027-01-05T10:00:00", timeZone: "America/New_York" },
      end: { dateTime: "2027-01-05T13:00:00", timeZone: "America/Los_Angeles" },
    });
    expect(created).toMatchObject({ start: "2027-01-05T10:00", end: "2027-01-05T16:00" });
  });

  it("keeps the event's own time zone when it moves", async () => {
    const tokyo = { start: { dateTime: "2027-01-06T09:00:00+09:00", timeZone: "Asia/Tokyo" }, end: { dateTime: "2027-01-06T10:00:00+09:00", timeZone: "Asia/Tokyo" } };
    const { agent, calls } = await agentWith([], [{ id: "sync", status: "confirmed", ...tokyo }]);
    await agent.result("update_event", { id: "sync", start: "2027-01-05T20:00" });
    expect(patchOf(calls, "sync")).toMatchObject({ start: { dateTime: "2027-01-06T10:00:00", timeZone: "Asia/Tokyo" }, end: { dateTime: "2027-01-06T11:00:00", timeZone: "Asia/Tokyo" } });
  });

  it("saves the changes, then moves the event to another calendar", async () => {
    const move = `${events("POST", "primary", "call")}/move`;
    const { agent, calls } = await agentWith([], [{ id: "call", status: "confirmed", ...TIMES }], { [move]: () => Response.json({ id: "call", status: "confirmed", ...TIMES }) });
    expect(await agent.result("update_event", { id: "call", title: "Call", moveTo: "work" })).toMatchObject({ calendar: "work" });
    expect(patchOf(calls, "call")).toEqual({ summary: "Call" });
    expect(callsTo(calls, move)[0]?.url.searchParams.get("destination")).toBe("work");
  });
});

describe("copying and restoring events", () => {
  it("copies the options without the guests, the repeat and the to-do", async () => {
    const lunch: StoredEvent = {
      id: "lunch",
      status: "confirmed",
      summary: "Lunch",
      colorId: "5",
      recurringEventId: "series",
      attendees: [{ email: "ana@example.com" }],
      extendedProperties: { shared: { monetaTodo: "t-1" } },
      ...TIMES,
    };
    const { agent, calls } = await agentWith(["copy"], [lunch]);
    await agent.result("duplicate_event", { id: "lunch", start: "2027-01-07T12:00" });
    expect(jsonOf(callsTo(calls, events("POST"))[0])).toEqual({
      summary: "Lunch",
      colorId: "5",
      start: { dateTime: "2027-01-07T12:00:00", timeZone: "America/New_York", date: null },
      end: { dateTime: "2027-01-07T13:00:00", timeZone: "America/New_York", date: null },
    });
  });

  it("copies one event from a whole series", async () => {
    const { agent, calls } = await agentWith(["copy"], [{ id: "run", status: "confirmed", recurrence: ["RRULE:FREQ=WEEKLY"], ...TIMES }]);
    await agent.result("duplicate_event", { id: "run", start: "2027-01-07T12:00" });
    expect(jsonOf(callsTo(calls, events("POST"))[0])).not.toHaveProperty("recurrence");
  });

  it("brings back a deleted event", async () => {
    const { agent, calls } = await agentWith([], [{ id: "call", status: "cancelled", ...TIMES }]);
    await agent.result("restore_event", { id: "call" });
    expect(patchOf(calls, "call")).toEqual({ status: "confirmed" });
  });
});

describe("answering invitations", () => {
  const attendees = [{ email: "ana@example.com", organizer: true }, { email: "me@example.com", self: true, responseStatus: "needsAction" }];

  it("sends only the user's own answer and note", async () => {
    const { agent, calls } = await agentWith([], [{ id: "party", status: "confirmed", attendees, ...TIMES }]);
    await agent.result("answer_invitation", { id: "party", answer: "maybe", note: "Running late" });
    expect(patchOf(calls, "party")).toEqual({ attendeesOmitted: true, attendees: [{ email: "me@example.com", self: true, responseStatus: "tentative", comment: "Running late" }] });
  });

  it("refuses an event that the user is not invited to", async () => {
    const { agent } = await agentWith([], [{ id: "call", status: "confirmed", ...TIMES }]);
    expect(await agent.call("answer_invitation", { id: "call", answer: "yes" })).toEqual({ isError: true, text: "the user is not a guest of this event" });
  });
});

describe("a whole series that ends", () => {
  it("moves its end with its start, and leaves it alone when only the length changes", async () => {
    const { agent, calls } = await agentWith([], [{ id: "run", status: "confirmed", recurrence: ["RRULE:FREQ=DAILY;UNTIL=20270201T150000Z"], ...TIMES }]);
    await agent.result("update_event", { id: "run", scope: "all", end: "2027-01-05T12:00" });
    expect(patchOf(calls, "run")).not.toHaveProperty("recurrence");
    await agent.result("update_event", { id: "run", scope: "all", start: "2027-01-05T11:00" });
    expect(jsonOf(callsTo(calls, events("PATCH", "primary", "run"))[1])).toMatchObject({ recurrence: ["RRULE:FREQ=DAILY;UNTIL=20270201T160000Z"] });
  });
});

describe("this and the following occurrences", () => {
  const time = (day: string, hour = "10") => ({ dateTime: `2027-01-${day}T${hour}:00:00-05:00`, timeZone: "America/New_York" });
  const occurrence = (day: string, change: Body = {}): StoredEvent => ({
    id: `run_${day}`,
    status: "confirmed",
    summary: "Run",
    recurringEventId: "run",
    originalStartTime: time(day),
    start: time(day),
    end: time(day, "11"),
    ...change,
  });
  const series: StoredEvent = { id: "run", iCalUID: "run@google.com", status: "confirmed", summary: "Run", recurrence: ["RRULE:FREQ=WEEKLY;COUNT=6"], start: time("04"), end: time("04", "11") };
  const instances = (id: string) => `${events("GET", "primary", id)}/instances`;

  function runs() {
    const seeded = [series, occurrence("11"), occurrence("18"), occurrence("25", { summary: "Long run", start: time("25", "09") }), { id: "run_01", status: "cancelled", recurringEventId: "run", originalStartTime: { dateTime: "2027-02-01T10:00:00-05:00" } }];
    return agentWith(["later", "later_25"], seeded, {
      [instances("run")]: () => Response.json({ items: [{ id: "run_04", status: "confirmed", originalStartTime: time("04") }, occurrence("11")] }),
      [instances("later")]: () => Response.json({ items: [{ id: "later_25", status: "confirmed", originalStartTime: time("25") }] }),
    });
  }

  it("splits the series, and keeps the later changes and deletions", async () => {
    const { agent, calls } = await runs();
    await agent.result("update_event", { id: "run_18", scope: "following", location: "Park" });
    expect(jsonOf(callsTo(calls, events("POST"))[0])).toMatchObject({
      summary: "Run",
      location: "Park",
      start: { dateTime: "2027-01-18T10:00:00" },
      recurrence: ["RRULE:FREQ=WEEKLY;COUNT=4", "EXDATE:20270201T150000Z"],
    });
    expect(callsTo(calls, instances("later"))[0]?.url.searchParams.get("originalStart")).toBe("2027-01-25T10:00:00-05:00");
    expect(patchOf(calls, "later_25")).toEqual({ summary: "Long run", start: time("25", "09"), end: time("25", "11") });
    expect(patchOf(calls, "run")).toEqual({ recurrence: ["RRULE:FREQ=WEEKLY;UNTIL=20270118T145959Z"] });
  });

  it("moves the later part to a new time", async () => {
    const { agent, calls } = await runs();
    await agent.result("update_event", { id: "run_18", scope: "following", start: "2027-01-18T12:00" });
    expect(jsonOf(callsTo(calls, events("POST"))[0])).toMatchObject({
      start: { dateTime: "2027-01-18T12:00:00" },
      end: { dateTime: "2027-01-18T13:00:00" },
      recurrence: ["RRULE:FREQ=WEEKLY;COUNT=4", "EXDATE:20270201T170000Z"],
    });
    expect(callsTo(calls, instances("later"))).toEqual([]);
  });

  it("puts the series back when the split fails halfway", async () => {
    const { agent, calls } = await runs();
    let failures = 1;
    fakeProviders({ [events("PATCH", "primary", "run")]: (call) => { calls.push(call); return failures-- > 0 ? new Response("down", { status: 503 }) : Response.json(series); } });
    expect((await agent.call("update_event", { id: "run_18", scope: "following", title: "Walk" })).isError).toBe(true);
    expect(jsonOf(callsTo(calls, events("PATCH", "primary", "run"))[1])).toEqual({ recurrence: series.recurrence });
    expect(callsTo(calls, events("DELETE", "primary", "later"))).toHaveLength(1);
  });

  it("ends the series before a deleted occurrence", async () => {
    const { agent, calls } = await runs();
    await agent.result("delete_event", { id: "run_18", scope: "following" });
    expect(patchOf(calls, "run")).toEqual({ recurrence: ["RRULE:FREQ=WEEKLY;UNTIL=20270118T145959Z"] });
    expect(calls.filter((call) => call.key.startsWith("DELETE"))).toEqual([]);
  });

  it("means the whole series from the first occurrence", async () => {
    const { agent, calls } = await agentWith([], [series, occurrence("04")]);
    expect(await agent.result("delete_event", { id: "run_04", scope: "following" })).toEqual({ deleted: "run" });
    expect(callsTo(calls, events("DELETE", "primary", "run"))).toHaveLength(1);
  });
});
