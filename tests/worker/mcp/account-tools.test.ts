import { beforeEach, describe, expect, it } from "vitest";
import { grantFor, linkAccount, signIn } from "../support/accounts";
import { connectAgent, type Agent } from "../support/agent";
import { events, eventStore, googleCalendar, noContent } from "../support/calendars";
import { GOOGLE_CALENDAR } from "../support/endpoints";
import { authed, postPatches } from "../support/http";
import { callsTo, fakeProviders, jsonOf } from "../support/providers";

const WORK = { id: "work@group.calendar.google.com", summary: "Work", accessRole: "owner", dataOwner: "me@example.com", selected: true, backgroundColor: "#f83a22" };
const PEOPLE = "GET https://people.googleapis.com/v1";
const listed = (method: string, id: string) => `${method} ${GOOGLE_CALENDAR}/users/me/calendarList/${encodeURIComponent(id)}`;
const calendar = (method: string, id: string) => `${method} ${GOOGLE_CALENDAR}/calendars/${encodeURIComponent(id)}`;

let session: string;
let agent: Agent;

beforeEach(async () => {
  const grant = grantFor({ email: "me@example.com" });
  session = await signIn(grant);
  agent = await connectAgent(grant);
});

async function saved(): Promise<Record<string, string>> {
  const { records } = await (await authed(session, "/v1/records?since=0")).json<{ records: { id: string; body: { value: string } }[] }>();
  return Object.fromEntries(records.map(({ id, body }) => [id, body.value]));
}

function calendarsWith(entry: typeof WORK) {
  return fakeProviders({
    ...googleCalendar(),
    [`POST ${GOOGLE_CALENDAR}/calendars`]: () => Response.json({ id: entry.id }),
    [listed("GET", entry.id)]: () => Response.json(entry),
    [listed("PATCH", entry.id)]: () => Response.json(entry),
    [listed("DELETE", entry.id)]: noContent,
    [calendar("PATCH", entry.id)]: () => Response.json({}),
    [calendar("DELETE", entry.id)]: noContent,
  });
}

describe("calendars", () => {
  it("creates a calendar in the user's time zone with its color", async () => {
    const calls = calendarsWith(WORK);
    expect(await agent.result("create_calendar", { name: "Work", color: "tomato" })).toMatchObject({ id: WORK.id, name: "Work", color: "tomato", owned: true, shown: true });
    expect(jsonOf(callsTo(calls, `POST ${GOOGLE_CALENDAR}/calendars`)[0])).toEqual({ summary: "Work", timeZone: "America/New_York" });
    expect(jsonOf(callsTo(calls, listed("PATCH", WORK.id))[0])).toEqual({ colorId: "3" });
  });

  it("renames an owned calendar for everyone and hides it for the user", async () => {
    const calls = calendarsWith(WORK);
    await agent.result("update_calendar", { calendar: WORK.id, name: "Office", shown: false, reminders: [10], emails: ["agenda"] });
    expect(jsonOf(callsTo(calls, calendar("PATCH", WORK.id))[0])).toEqual({ summary: "Office" });
    expect(jsonOf(callsTo(calls, listed("PATCH", WORK.id))[0])).toEqual({
      summaryOverride: null,
      selected: false,
      defaultReminders: [{ method: "popup", minutes: 10 }],
      notificationSettings: { notifications: [{ type: "agenda", method: "email" }] },
    });
  });

  it("renames a calendar of someone else only for the user", async () => {
    const calls = calendarsWith({ ...WORK, accessRole: "reader" });
    await agent.result("update_calendar", { calendar: WORK.id, name: "Team" });
    expect(jsonOf(callsTo(calls, listed("PATCH", WORK.id))[0])).toEqual({ summaryOverride: "Team" });
    expect(callsTo(calls, calendar("PATCH", WORK.id))).toEqual([]);
  });

  it("deletes only a calendar that the user owns, and unsubscribes only from the others", async () => {
    let calls = calendarsWith(WORK);
    expect((await agent.call("unsubscribe_calendar", { calendar: WORK.id })).isError).toBe(true);
    await agent.result("delete_calendar", { calendar: WORK.id });
    expect(calls.filter(({ key }) => key.startsWith("DELETE")).map(({ key }) => key)).toEqual([calendar("DELETE", WORK.id)]);
    calls = calendarsWith({ ...WORK, dataOwner: "boss@example.com" });
    expect((await agent.call("delete_calendar", { calendar: WORK.id })).isError).toBe(true);
    await agent.result("unsubscribe_calendar", { calendar: WORK.id });
    expect(calls.filter(({ key }) => key.startsWith("DELETE")).map(({ key }) => key)).toEqual([listed("DELETE", WORK.id)]);
  });

  it("shares without an email, and stops sharing", async () => {
    const rules = `${calendar("POST", WORK.id)}/acl`;
    const rule = `${calendar("DELETE", WORK.id)}/acl/${encodeURIComponent("user:ana@example.com")}`;
    const calls = fakeProviders({
      ...googleCalendar(),
      [rules]: () => Response.json({}),
      [rule]: noContent,
      [`${calendar("GET", WORK.id)}/acl`]: () => Response.json({ items: [{ role: "reader", scope: { type: "user", value: "ana@example.com" } }, { role: "freeBusyReader", scope: { type: "default" } }] }),
    });
    expect(await agent.result("share_calendar", { calendar: WORK.id, with: "Ana@example.com", access: "details" })).toEqual([
      { with: "ana@example.com", access: "details" },
      { with: "everyone", access: "busy" },
    ]);
    expect(callsTo(calls, rules)[0]?.url.searchParams.get("sendNotifications")).toBe("false");
    expect(jsonOf(callsTo(calls, rules)[0])).toEqual({ role: "reader", scope: { type: "user", value: "ana@example.com" } });
    await agent.result("share_calendar", { calendar: WORK.id, with: "ana@example.com", access: "none" });
    expect(callsTo(calls, rule)).toHaveLength(1);
    expect((await agent.call("share_calendar", { calendar: WORK.id, with: "everyone", access: "edit" })).isError).toBe(true);
  });
});

describe("all-day reminders of a calendar", () => {
  it("are kept the way the app reads them, next to those of other calendars", async () => {
    calendarsWith(WORK);
    await postPatches(session, [{ patchId: "p-1", kind: "setting", id: "allDayAlerts", set: { value: '{"home":[900]}' } }]);
    const allDayReminders = ["sameDay9am", "dayBefore5pm", "weekBefore9am"];
    expect(await agent.result("update_calendar", { calendar: WORK.id, allDayReminders })).toMatchObject({ allDayReminders });
    expect(JSON.parse((await saved())["allDayAlerts"] ?? "")).toEqual({ home: [900], [WORK.id]: [-540, 420, 9540] });
    expect(await agent.result("update_calendar", { calendar: WORK.id, allDayReminders: [] })).toMatchObject({ allDayReminders: [] });
    expect(JSON.parse((await saved())["allDayAlerts"] ?? "")).toEqual({ home: [900] });
  });
});

describe("accounts", () => {
  type Listed = { id: string; kind: string; signsIn: boolean }[];

  it("removes a linked account, but not the one the user signs in with", async () => {
    const github = await linkAccount(session, "github");
    const [google] = await agent.result<Listed>("list_accounts");
    expect(google).toMatchObject({ kind: "google", signsIn: true });
    expect((await agent.call("remove_account", { id: google?.id })).isError).toBe(true);
    expect(await agent.result("remove_account", { id: github })).toEqual({ removed: github });
    expect(await agent.result<Listed>("list_accounts")).toHaveLength(1);
  });

  it("disconnects the AI apps when a Google account goes", async () => {
    const second = await linkAccount(session, "google");
    await agent.result("remove_account", { id: second });
    await expect(agent.call("list_accounts")).rejects.toThrow();
  });
});

describe("contacts", () => {
  it("finds each email once, without a company directory", async () => {
    const people = (...found: [string, string][]) => found.map(([displayName, value]) => ({ person: { names: [{ displayName }], emailAddresses: [{ value }] } }));
    fakeProviders({
      ...googleCalendar(),
      [`${PEOPLE}/people:searchContacts`]: ({ url }) => Response.json({ results: url.searchParams.get("query") ? people(["Ana", "ana@example.com"]) : [] }),
      [`${PEOPLE}/otherContacts:search`]: ({ url }) => Response.json(url.searchParams.get("query") ? { results: people(["Ana L", "ANA@example.com"], ["Anatole", "tole@example.com"]) } : {}),
      [`${PEOPLE}/people:searchDirectoryPeople`]: () => Response.json({ error: { status: "FAILED_PRECONDITION" } }, { status: 400 }),
    });
    expect(await agent.result("find_contacts", { query: "ana" })).toEqual([
      { name: "Ana", email: "ana@example.com" },
      { name: "Anatole", email: "tole@example.com" },
    ]);
  });
});

describe("settings", () => {
  it("saves only the changed settings, the way the app reads them", async () => {
    const changed = await agent.result("update_settings", { firstDayOfWeek: "sunday", weekends: true, secondTimeZone: "Asia/Tokyo", shownEvents: { declined: false }, groupTodosByDate: false });
    expect(changed).toMatchObject({ firstDayOfWeek: "sunday", secondTimeZone: "Asia/Tokyo", shownEvents: { declined: false, unanswered: true, fromGmail: true } });
    expect(await saved()).toEqual({ weekStart: "1", secondZone: '"Asia/Tokyo"', events: '{"declined":false,"unanswered":true,"fromGmail":true}', todosByDate: "false" });
    await agent.result("update_settings", { secondTimeZone: null });
    expect(await saved()).toMatchObject({ secondZone: "null" });
  });

  it("changes the theme, the time zone, the alerts and what comes from Health", async () => {
    await agent.result("update_settings", { theme: "dark", timeZone: "europe/paris", alerts: false, alertSound: false, alertsOnlyForAnswered: true, snoozeMinutes: 10, healthOnCalendar: ["sleep", "workouts", "sleep"] });
    expect(await saved()).toEqual({ appearance: "dark", zone: '"Europe/Paris"', alerts: "false", alertSound: "false", alertsAnsweredOnly: "true", snoozeMinutes: "10", health: '["workouts","sleep"]' });
    expect(await agent.result("list_settings")).toMatchObject({ theme: "dark", timeZone: "Europe/Paris", healthOnCalendar: ["workouts", "sleep"] });
    expect((await agent.call("update_settings", { timeZone: "+05:30" })).isError).toBe(true);
  });

  it("reads what the app saved, and the usual value for what it did not", async () => {
    const setting = (id: string, value: string) => ({ patchId: `p-${id}`, kind: "setting", id, set: { value } });
    await postPatches(session, [setting("defaultCalendar", "work"), setting("weekStart", "7"), setting("eventMinutes", "30"), setting("weekends", "broken")]);
    expect(await agent.result("list_settings")).toMatchObject({ defaultCalendar: "work", firstDayOfWeek: "saturday", newEventMinutes: 30, weekends: true });
  });

  it("gives new events with guests the user's guest settings", async () => {
    await agent.result("update_settings", { guestsCanModify: true, addMeetWithGuests: true });
    const calls = fakeProviders({ ...googleCalendar(), ...eventStore(["lunch", "alone"]).replies });
    await agent.result("create_event", { title: "Lunch", start: "2027-01-05T12:00", end: "2027-01-05T13:00", guests: ["ana@example.com"], guestsCanInviteOthers: false });
    await agent.result("create_event", { title: "Alone", start: "2027-01-05T12:00", end: "2027-01-05T13:00" });
    const [lunch, alone] = callsTo(calls, events("POST")).map((call) => jsonOf<Record<string, unknown>>(call));
    expect(lunch).toMatchObject({ guestsCanModify: true, guestsCanInviteOthers: false, guestsCanSeeOtherGuests: true, conferenceData: { createRequest: expect.any(Object) } });
    expect(alone).not.toHaveProperty("conferenceData");
    expect(alone).not.toHaveProperty("guestsCanModify");
  });
});
