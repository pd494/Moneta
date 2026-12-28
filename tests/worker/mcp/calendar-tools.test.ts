import { describe, expect, it } from "vitest";
import { grantFor, linkAccount, signIn } from "../support/accounts";
import { connectAgent, type Agent } from "../support/agent";
import { CALENDAR_LIST, eventStore, events, FREE_BUSY, googleCalendar, type StoredEvent } from "../support/calendars";
import { TOKEN_ENDPOINT } from "../support/endpoints";
import { callsTo, fakeProviders, formOf, jsonOf, type ProviderCall } from "../support/providers";

const SERIES: StoredEvent = {
  id: "standup",
  status: "confirmed",
  summary: "Standup",
  start: { dateTime: "2027-01-04T10:00:00-05:00" },
  end: { dateTime: "2027-01-04T10:30:00-05:00" },
  recurrence: ["RRULE:FREQ=WEEKLY;BYDAY=MO"],
};
const OCCURRENCE: StoredEvent = {
  id: "standup_20270111T150000Z",
  status: "confirmed",
  summary: "Standup",
  recurringEventId: "standup",
  start: { dateTime: "2027-01-11T10:30:00-05:00" },
  end: { dateTime: "2027-01-11T11:00:00-05:00" },
  originalStartTime: { dateTime: "2027-01-11T10:00:00-05:00" },
};

async function agentWithSeries(): Promise<{ agent: Agent; calls: ProviderCall[] }> {
  const agent = await connectAgent();
  const calls = fakeProviders({ ...googleCalendar(), ...eventStore([], [SERIES, OCCURRENCE]).replies });
  return { agent, calls };
}

describe("reading the calendar", () => {
  it("lists the calendars of the sign-in account and a linked Google account", async () => {
    const grant = grantFor({ email: "me@example.com" });
    const session = await signIn(grant);
    await linkAccount(session, "google", { email: "work@example.com", refreshToken: "work-refresh" });
    const agent = await connectAgent(grant);
    fakeProviders({
      [TOKEN_ENDPOINT.google]: (call) => Response.json({ access_token: `access-${formOf(call).get("refresh_token")}`, expires_in: 3600 }),
      [CALENDAR_LIST]: (call) => {
        const work = call.headers.get("authorization") === "Bearer access-work-refresh";
        return Response.json({ items: [{ id: work ? "work-cal" : "me-cal", summary: work ? "Work" : "Me", accessRole: "owner", selected: true }] });
      },
    });
    const calendars = await agent.result<{ account: string; id: string }[]>("list_calendars");
    expect(calendars).toEqual([
      expect.objectContaining({ account: "me@example.com", id: "me-cal", name: "Me", writable: true }),
      expect.objectContaining({ account: "work@example.com", id: "work-cal", name: "Work", writable: true }),
    ]);
  });

  it("asks Google for the range in the user's zone and answers in local times", async () => {
    const agent = await connectAgent();
    const calls = fakeProviders({
      ...googleCalendar(),
      [events("GET")]: () => Response.json({ items: [{ id: "e-1", status: "confirmed", summary: "Lunch", start: { dateTime: "2027-01-05T17:00:00Z" }, end: { dateTime: "2027-01-05T18:00:00Z" } }] }),
    });
    const listed = await agent.result<{ timeZone: string; events: unknown[]; more: boolean }>("list_events", { from: "2027-01-05", to: "2027-01-06" });
    const [request] = callsTo(calls, events("GET"));
    expect(request?.url.searchParams.get("timeMin")).toBe("2027-01-05T05:00:00Z");
    expect(request?.url.searchParams.get("timeMax")).toBe("2027-01-06T05:00:00Z");
    expect(listed).toEqual({
      timeZone: "America/New_York",
      more: false,
      events: [expect.objectContaining({ account: expect.any(String), calendar: "primary", id: "e-1", title: "Lunch", start: "2027-01-05T12:00", end: "2027-01-05T13:00" })],
    });
  });

  it("finds the gaps between busy times that are long enough", async () => {
    const agent = await connectAgent();
    const busy = [
      { start: "2027-01-05T15:00:00Z", end: "2027-01-05T16:00:00Z" },
      { start: "2027-01-05T16:00:00Z", end: "2027-01-05T16:45:00Z" },
    ];
    fakeProviders({ ...googleCalendar(), [FREE_BUSY]: () => Response.json({ calendars: { primary: { busy } } }) });
    const found = await agent.result<{ free: unknown[] }>("find_free_time", { from: "2027-01-05T09:00", to: "2027-01-05T12:00", minutes: 30 });
    expect(found.free).toEqual([{ start: "2027-01-05T09:00", end: "2027-01-05T10:00" }]);
  });

  it("measures a gap by the clock time that passes when the clocks change", async () => {
    const agent = await connectAgent();
    fakeProviders({ ...googleCalendar(), [FREE_BUSY]: () => Response.json({ calendars: { primary: { busy: [] } } }) });
    const night = { from: "2027-03-14T01:00", to: "2027-03-14T04:00" };
    expect((await agent.result<{ free: unknown[] }>("find_free_time", { ...night, minutes: 150 })).free).toEqual([]);
    expect((await agent.result<{ free: unknown[] }>("find_free_time", { ...night, minutes: 120 })).free).toEqual([{ start: "2027-03-14T01:00", end: "2027-03-14T04:00" }]);
  });
});

describe("writing events", () => {
  it("creates a weekly standup with guests, Meet and reminders, without emailing the guests", async () => {
    const agent = await connectAgent();
    const calls = fakeProviders({ ...googleCalendar(), ...eventStore(["standup"]).replies });
    await agent.result("create_event", {
      title: "Standup",
      start: "2027-01-04T10:00",
      end: "2027-01-04T10:30",
      recurrence: ["RRULE:FREQ=WEEKLY;BYDAY=MO"],
      guests: ["ana@example.com"],
      meet: true,
      reminders: [10],
      notifyGuests: false,
    });
    const [request] = callsTo(calls, events("POST"));
    expect(Object.fromEntries(request?.url.searchParams ?? [])).toEqual({ conferenceDataVersion: "1", sendUpdates: "none" });
    expect(jsonOf(request)).toEqual({
      summary: "Standup",
      start: { dateTime: "2027-01-04T10:00:00", timeZone: "America/New_York", date: null },
      end: { dateTime: "2027-01-04T10:30:00", timeZone: "America/New_York", date: null },
      recurrence: ["RRULE:FREQ=WEEKLY;BYDAY=MO"],
      attendees: [{ email: "ana@example.com" }],
      guestsCanModify: false,
      guestsCanInviteOthers: true,
      guestsCanSeeOtherGuests: true,
      conferenceData: { createRequest: { requestId: expect.any(String), conferenceSolutionKey: { type: "hangoutsMeet" } } },
      reminders: { useDefault: false, overrides: [{ method: "popup", minutes: 10 }] },
    });
  });

  it("moves the whole series by the shift of one occurrence, or only that occurrence", async () => {
    const { agent, calls } = await agentWithSeries();
    await agent.result("update_event", { id: OCCURRENCE.id, scope: "all", start: "2027-01-11T11:00" });
    expect(jsonOf(callsTo(calls, events("PATCH", "primary", "standup"))[0])).toMatchObject({
      start: { dateTime: "2027-01-04T11:00:00" },
      end: { dateTime: "2027-01-04T11:30:00" },
    });
    await agent.result("update_event", { id: OCCURRENCE.id, start: "2027-01-11T09:00" });
    expect(jsonOf(callsTo(calls, events("PATCH", "primary", OCCURRENCE.id))[0])).toMatchObject({
      start: { dateTime: "2027-01-11T09:00:00" },
      end: { dateTime: "2027-01-11T09:30:00" },
    });
  });

  it("keeps the series start when only the end of a moved occurrence changes", async () => {
    const { agent, calls } = await agentWithSeries();
    await agent.result("update_event", { id: OCCURRENCE.id, scope: "all", end: "2027-01-11T11:15" });
    expect(jsonOf(callsTo(calls, events("PATCH", "primary", "standup"))[0])).toMatchObject({
      start: { dateTime: "2027-01-04T10:00:00" },
      end: { dateTime: "2027-01-04T10:45:00" },
    });
  });

  it("refuses to change a series between all-day and timed", async () => {
    const { agent, calls } = await agentWithSeries();
    const reply = await agent.call("update_event", { id: OCCURRENCE.id, scope: "all", start: "2027-01-11", end: "2027-01-12" });
    expect(reply.isError).toBe(true);
    expect(calls.filter((call) => call.key.startsWith("PATCH"))).toEqual([]);
  });

  it("refuses a repeat change to one occurrence", async () => {
    const { agent, calls } = await agentWithSeries();
    const reply = await agent.call("update_event", { id: OCCURRENCE.id, recurrence: ["RRULE:FREQ=DAILY"] });
    expect(reply).toEqual({ isError: true, text: "a repeat change needs scope all or following" });
    expect(calls.filter((call) => call.key.startsWith("PATCH"))).toEqual([]);
  });

  it.each([["delete_event", {}], ["update_event", { title: "Standup" }]])("refuses the series id in %s without scope all", async (tool, change) => {
    const { agent, calls } = await agentWithSeries();
    const reply = await agent.call(tool, { id: SERIES.id, ...change });
    expect(reply).toEqual({ isError: true, text: "this id is the whole series: use scope all, or the id of one occurrence from list_events" });
    expect(calls.filter((call) => /^(PATCH|DELETE)/.test(call.key))).toEqual([]);
  });

  it("gives an all-day event one hour when it moves to a time", async () => {
    const agent = await connectAgent();
    const offsite: StoredEvent = { id: "offsite", status: "confirmed", summary: "Offsite", start: { date: "2027-01-05" }, end: { date: "2027-01-06" } };
    const calls = fakeProviders({ ...googleCalendar(), ...eventStore([], [offsite]).replies });
    await agent.result("update_event", { id: "offsite", start: "2027-01-05T09:00" });
    expect(jsonOf(callsTo(calls, events("PATCH", "primary", "offsite"))[0])).toMatchObject({ start: { dateTime: "2027-01-05T09:00:00" }, end: { dateTime: "2027-01-05T10:00:00" } });
  });

  it("makes a timed event a free day, and a day event busy at its new time", async () => {
    const agent = await connectAgent();
    const call: StoredEvent = { id: "call", status: "confirmed", start: { dateTime: "2027-01-05T10:00:00-05:00" }, end: { dateTime: "2027-01-05T11:00:00-05:00" } };
    const calls = fakeProviders({ ...googleCalendar(), ...eventStore([], [call]).replies });
    await agent.result("update_event", { id: "call", start: "2027-01-06" });
    await agent.result("update_event", { id: "call", start: "2027-01-06T14:00" });
    const [toDay, toTimed] = callsTo(calls, events("PATCH", "primary", "call")).map((patch) => jsonOf(patch));
    expect(toDay).toMatchObject({ start: { date: "2027-01-06" }, end: { date: "2027-01-07" }, transparency: "transparent" });
    expect(toTimed).toMatchObject({ start: { dateTime: "2027-01-06T14:00:00" }, transparency: "opaque" });
  });

  it("deletes the whole series from an occurrence", async () => {
    const { agent, calls } = await agentWithSeries();
    expect(await agent.result("delete_event", { id: OCCURRENCE.id, scope: "all" })).toEqual({ deleted: "standup" });
    expect(callsTo(calls, events("DELETE", "primary", "standup"))).toHaveLength(1);
    expect(callsTo(calls, events("DELETE", "primary", OCCURRENCE.id))).toEqual([]);
  });
});

describe("event ids", () => {
  it("refuses a dot segment instead of reaching another Google route", async () => {
    const agent = await connectAgent();
    fakeProviders(googleCalendar());
    expect(await agent.call("delete_event", { id: ".." })).toEqual({ isError: true, text: '".." is not a calendar or event id' });
  });
});

describe("Google failures", () => {
  it("tells the agent when the Google account needs a new sign-in", async () => {
    const agent = await connectAgent();
    fakeProviders({ [TOKEN_ENDPOINT.google]: () => Response.json({ error: "invalid_grant" }, { status: 400 }) });
    expect(await agent.call("list_calendars")).toEqual({ isError: true, text: "the Google account needs a new sign-in in Moneta" });
  });

  it("asks for a new token once when Google rejects the cached one", async () => {
    const agent = await connectAgent();
    let refusals = 1;
    const calls = fakeProviders({ ...googleCalendar(), [CALENDAR_LIST]: () => (refusals-- > 0 ? new Response("expired", { status: 401 }) : Response.json({ items: [] })) });
    expect(await agent.result("list_calendars")).toEqual([]);
    expect(callsTo(calls, CALENDAR_LIST)).toHaveLength(2);
  });

  it("passes Google's refusal to the agent", async () => {
    const agent = await connectAgent();
    fakeProviders({ ...googleCalendar(), [CALENDAR_LIST]: () => Response.json({ error: { message: "Rate Limit Exceeded" } }, { status: 403 }) });
    const reply = await agent.call("list_calendars");
    expect(reply.isError).toBe(true);
    expect(reply.text).toContain("403");
    expect(reply.text).toContain("Rate Limit Exceeded");
  });
});
