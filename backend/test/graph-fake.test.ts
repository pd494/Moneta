import { exports } from "cloudflare:workers";
import { afterEach, describe, expect, it, vi } from "vitest";
import { GRAPH, defaultCalendarId, graph, type Body } from "./graph-support";

afterEach(() => vi.restoreAllMocks());

const HOOK = "https://hook.test/graph";

function stubHook(): { handshakes: string[]; notifications: Body[] } {
  const hook = { handshakes: [] as string[], notifications: [] as Body[] };
  vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
    const request = new Request(input, init);
    const url = new URL(request.url);
    if (url.origin + url.pathname !== HOOK) return new Response("not a hook", { status: 404 });
    const token = url.searchParams.get("validationToken");
    if (token === null) {
      hook.notifications.push(((await request.json()) as { value: Body[] }).value[0]!);
      return new Response(null, { status: 202 });
    }
    hook.handshakes.push(token);
    return new Response(token, { headers: { "content-type": "text/plain" } });
  });
  return hook;
}

const newToken = () => `graph-acct-${crypto.randomUUID()}`;
const nine = (day: string) => ({ start: { dateTime: `${day}T09:00:00`, timeZone: "UTC" }, end: { dateTime: `${day}T10:00:00`, timeZone: "UTC" } });
const WINDOW = "startDateTime=2026-12-01T00:00:00Z&endDateTime=2027-01-31T00:00:00Z";
const PAGE_OF_TWO = { prefer: "odata.maxpagesize=2" };

async function createEvent(token: string, fields: Body): Promise<Body> {
  const created = await graph(token, "POST", "/me/events", fields);
  expect(created.status).toBe(201);
  return created.body;
}

function pathOf(link: unknown): string {
  const url = new URL(String(link));
  return `${GRAPH}${url.pathname.slice("/fake/graph/v1.0".length)}${url.search}`;
}

async function readDelta(token: string, first: string, headers: Record<string, string> = {}): Promise<{ items: Body[]; pages: number; deltaLink: string }> {
  const items: Body[] = [];
  let next: string | undefined = first;
  let pages = 0;
  while (next !== undefined) {
    const { body }: { body: Body } = await graph(token, "GET", next, undefined, headers);
    items.push(...(body["value"] as Body[]));
    pages += 1;
    const link = body["@odata.nextLink"];
    if (link === undefined) return { items, pages, deltaLink: pathOf(body["@odata.deltaLink"]) };
    next = pathOf(link);
  }
  throw new Error("unreachable");
}

describe("fake Graph authorization and calendars", () => {
  it("answers a missing bearer token in Graph's error shape", async () => {
    const response = await exports.default.fetch(`${GRAPH}/me/calendars`);
    expect(response.status).toBe(401);
    const { error } = (await response.json()) as { error: { code: string; message: string; innerError: Body } };
    expect(error.code).toBe("InvalidAuthenticationToken");
    expect(error.innerError["request-id"]).toBeTypeOf("string");
  });

  it("lists one default calendar in v1.0 wire format and creates more", async () => {
    const token = newToken();
    const { body } = await graph(token, "GET", "/me/calendars");
    expect(body["@odata.context"]).toContain("$metadata#me/calendars");
    expect(body["value"]).toEqual([expect.objectContaining({ name: "Calendar", isDefaultCalendar: true, canEdit: true, owner: expect.objectContaining({ address: expect.stringContaining("@") }) })]);
    expect((await graph(token, "POST", "/me/calendars", { name: "Team" })).status).toBe(201);
    expect(((await graph(token, "GET", "/me/calendars")).body["value"] as Body[]).map((calendar) => calendar["name"])).toEqual(["Calendar", "Team"]);
  });
});

describe("fake Graph events", () => {
  it("returns camelCase events with UTC start and end whatever zone was posted", async () => {
    const token = newToken();
    const calendar = await defaultCalendarId(token);
    const created = await graph(token, "POST", `/me/calendars/${calendar}/events`, {
      subject: "Lunch",
      start: { dateTime: "2026-12-14T09:00:00", timeZone: "America/New_York" },
      end: { dateTime: "2026-12-14T10:00:00", timeZone: "America/New_York" },
    });
    expect(created.status).toBe(201);
    expect(created.body).toMatchObject({
      subject: "Lunch",
      type: "singleInstance",
      isAllDay: false,
      start: { dateTime: "2026-12-14T14:00:00.0000000", timeZone: "UTC" },
      end: { dateTime: "2026-12-14T15:00:00.0000000", timeZone: "UTC" },
      originalStartTimeZone: "America/New_York",
    });
    expect(created.body["@odata.etag"]).toMatch(/^W\/"\d+"$/);
    const listed = (await graph(token, "GET", `/me/calendars/${calendar}/events`)).body["value"] as Body[];
    expect(listed.map((event) => event["id"])).toEqual([created.body["id"]]);
  });

  it("patches and deletes an event and then answers 404", async () => {
    const token = newToken();
    const event = await createEvent(token, { subject: "Old", ...nine("2026-12-14") });
    const patched = await graph(token, "PATCH", `/me/events/${event["id"]}`, { subject: "New" });
    expect(patched.body).toMatchObject({ id: event["id"], subject: "New" });
    expect((await graph(token, "DELETE", `/me/events/${event["id"]}`)).status).toBe(204);
    const gone = await graph(token, "GET", `/me/events/${event["id"]}`);
    expect(gone.status).toBe(404);
    expect((gone.body["error"] as Body)["code"]).toBe("ErrorItemNotFound");
  });

  it("returns the same event when a create is retried with the same transactionId", async () => {
    const token = newToken();
    const first = await createEvent(token, { transactionId: "tx-1", subject: "Once", ...nine("2026-12-14") });
    const retry = await createEvent(token, { transactionId: "tx-1", subject: "Once", ...nine("2026-12-14") });
    const other = await createEvent(token, { transactionId: "tx-2", subject: "Twice", ...nine("2026-12-15") });
    expect(retry["id"]).toBe(first["id"]);
    expect(retry["transactionId"]).toBe("tx-1");
    expect(other["id"]).not.toBe(first["id"]);
    const calendar = await defaultCalendarId(token);
    expect(((await graph(token, "GET", `/me/calendars/${calendar}/events`)).body["value"] as Body[]).length).toBe(2);
  });

  it("returns extended properties only when expanded and filtered by id", async () => {
    const token = newToken();
    const eventId = "String {66f5a359-4659-4830-9070-00047ec6ac6e} Name monetaEventId";
    const todoId = "String {66f5a359-4659-4830-9070-00047ec6ac6e} Name monetaTodoId";
    const other = "String {66f5a359-4659-4830-9070-00047ec6ac6e} Name other";
    const event = await createEvent(token, {
      ...nine("2026-12-14"),
      singleValueExtendedProperties: [
        { id: eventId, value: "ev1" },
        { id: todoId, value: "todo1" },
        { id: other, value: "x" },
      ],
    });
    expect(event["singleValueExtendedProperties"]).toBeUndefined();
    expect((await graph(token, "GET", `/me/events/${event["id"]}`)).body["singleValueExtendedProperties"]).toBeUndefined();
    const expand = encodeURI(`$expand=singleValueExtendedProperties($filter=id eq '${eventId}' or id eq '${todoId}')`);
    const hydrated = await graph(token, "GET", `/me/events/${event["id"]}?${expand}`);
    expect(hydrated.body["singleValueExtendedProperties"]).toEqual([
      { id: eventId, value: "ev1" },
      { id: todoId, value: "todo1" },
    ]);
  });

  it("rejects an end before the start and an unknown time zone", async () => {
    const token = newToken();
    const backwards = await graph(token, "POST", "/me/events", { start: nine("2026-12-14").end, end: nine("2026-12-14").start });
    expect(backwards.status).toBe(400);
    const zone = await graph(token, "POST", "/me/events", { start: { dateTime: "2026-12-14T09:00:00", timeZone: "Mars/Base" }, end: nine("2026-12-14").end });
    expect((zone.body["error"] as Body)["code"]).toBe("ErrorInvalidTimeZone");
  });
});

describe("fake Graph calendarView/delta", () => {
  it("pages with nextLink, ends with a deltaLink, and reports changes since the deltaLink", async () => {
    const token = newToken();
    const ids = new Set<unknown>();
    for (const day of ["14", "15", "16", "17", "18"]) ids.add((await createEvent(token, { subject: day, ...nine(`2026-12-${day}`) }))["id"]);
    await createEvent(token, { subject: "outside the window", ...nine("2028-01-01") });

    const initial = await readDelta(token, `${GRAPH}/me/calendarView/delta?${WINDOW}`, PAGE_OF_TWO);
    expect(initial.pages).toBe(3);
    expect(new Set(initial.items.map((item) => item["id"]))).toEqual(ids);

    const [first, second] = [...ids];
    const added = await createEvent(token, { subject: "added", ...nine("2026-12-20") });
    await graph(token, "PATCH", `/me/events/${first}`, { subject: "changed" });
    await graph(token, "DELETE", `/me/events/${second}`);

    const changes = await readDelta(token, initial.deltaLink, PAGE_OF_TWO);
    expect(changes.items).toEqual([
      expect.objectContaining({ id: added["id"], subject: "added" }),
      expect.objectContaining({ id: first, subject: "changed" }),
      { id: second, "@removed": { reason: "deleted" } },
    ]);
    expect((await readDelta(token, changes.deltaLink)).items).toEqual([]);
  });

  it("requires a window and answers 410 for a token it does not know", async () => {
    const token = newToken();
    expect((await graph(token, "GET", "/me/calendarView/delta")).status).toBe(400);
    const stale = await graph(token, "GET", "/me/calendarView/delta?$deltatoken=garbage");
    expect(stale.status).toBe(410);
    expect((stale.body["error"] as Body)["code"]).toBe("SyncStateNotFound");
  });
});

describe("fake Graph recurring events", () => {
  const weekly = {
    subject: "Standup",
    ...nine("2026-12-14"),
    recurrence: {
      pattern: { type: "weekly", interval: 1, daysOfWeek: ["monday", "wednesday"] },
      range: { type: "numbered", startDate: "2026-12-14", numberOfOccurrences: 4 },
    },
  };

  it("keeps the master as seriesMaster and emits occurrences and exceptions in the window", async () => {
    const token = newToken();
    const master = await createEvent(token, weekly);
    expect(master).toMatchObject({ type: "seriesMaster", seriesMasterId: null });
    expect(master["recurrence"]).toMatchObject({ pattern: { type: "weekly" }, range: { type: "numbered" } });

    const initial = await readDelta(token, `${GRAPH}/me/calendarView/delta?${WINDOW}`);
    expect(initial.items.map((item) => item["type"])).toEqual(["occurrence", "occurrence", "occurrence", "occurrence"]);
    expect(initial.items.map((item) => String((item["start"] as Body)["dateTime"]).slice(0, 10))).toEqual(["2026-12-14", "2026-12-16", "2026-12-21", "2026-12-23"]);
    for (const item of initial.items) expect(item).toMatchObject({ seriesMasterId: master["id"], recurrence: null });

    const second = initial.items[1]!;
    const hydrated = await graph(token, "GET", `/me/events/${second["id"]}`);
    expect(hydrated.body).toMatchObject({ type: "occurrence", originalStart: "2026-12-16T09:00:00Z" });

    const moved = await graph(token, "PATCH", `/me/events/${second["id"]}`, { subject: "Standup (late)", start: { dateTime: "2026-12-16T13:00:00", timeZone: "UTC" }, end: { dateTime: "2026-12-16T14:00:00", timeZone: "UTC" } });
    expect(moved.body).toMatchObject({ type: "exception", seriesMasterId: master["id"], originalStart: "2026-12-16T09:00:00Z", subject: "Standup (late)" });

    const changes = await readDelta(token, initial.deltaLink);
    expect(changes.items).toEqual([expect.objectContaining({ id: second["id"], type: "exception", start: { dateTime: "2026-12-16T13:00:00.0000000", timeZone: "UTC" } })]);

    const fresh = await readDelta(token, `${GRAPH}/me/calendarView/delta?${WINDOW}`);
    expect(fresh.items.map((item) => item["type"]).sort()).toEqual(["exception", "occurrence", "occurrence", "occurrence"]);
  });

  it("removes a deleted occurrence from later deltas", async () => {
    const token = newToken();
    await createEvent(token, weekly);
    const initial = await readDelta(token, `${GRAPH}/me/calendarView/delta?${WINDOW}`);
    const [first, second] = initial.items;
    await graph(token, "DELETE", `/me/events/${first!["id"]}`);
    expect((await readDelta(token, initial.deltaLink)).items).toEqual([{ id: first!["id"], "@removed": { reason: "deleted" } }]);
    expect(((await readDelta(token, `${GRAPH}/me/calendarView/delta?${WINDOW}`)).items.map((item) => item["id"]))).not.toContain(first!["id"]);
    expect((await graph(token, "GET", `/me/events/${second!["id"]}`)).status).toBe(200);
  });

  it("rejects recurrence types the fake does not model", async () => {
    const token = newToken();
    const monthly = await graph(token, "POST", "/me/events", { ...nine("2026-12-14"), recurrence: { pattern: { type: "absoluteMonthly", interval: 1 }, range: { type: "noEnd" } } });
    expect((monthly.body["error"] as Body)["code"]).toBe("ErrorInvalidRecurrence");
  });
});

describe("fake Graph subscriptions", () => {
  const future = (minutes: number) => new Date(Date.now() + minutes * 60_000).toISOString();
  const subscription = (token: string, overrides: Body = {}) =>
    graph(token, "POST", "/subscriptions", {
      changeType: "created,updated,deleted",
      notificationUrl: HOOK,
      resource: "me/events",
      expirationDateTime: future(60),
      clientState: "state",
      ...overrides,
    });

  it("validates the endpoint, creates, renews and deletes a subscription", async () => {
    const { handshakes } = stubHook();
    const token = newToken();
    const created = await subscription(token);
    expect(created.status).toBe(201);
    expect(created.body).toMatchObject({ resource: "me/events", clientState: "state", changeType: "created,updated,deleted" });
    expect(handshakes).toHaveLength(1);

    const renewed = await graph(token, "PATCH", `/subscriptions/${created.body["id"]}`, { expirationDateTime: future(120) });
    expect(renewed.status).toBe(200);
    expect(Date.parse(String(renewed.body["expirationDateTime"]))).toBeGreaterThan(Date.parse(String(created.body["expirationDateTime"])));
    expect((await graph(token, "DELETE", `/subscriptions/${created.body["id"]}`)).status).toBe(204);
    expect((await graph(token, "DELETE", `/subscriptions/${created.body["id"]}`)).status).toBe(404);
    expect((await graph(token, "PATCH", `/subscriptions/${created.body["id"]}`, { expirationDateTime: future(120) })).status).toBe(404);
  });

  it("posts a notification with the clientState for each event change in the subscribed calendar", async () => {
    const { notifications } = stubHook();
    const token = newToken();
    const calendar = await defaultCalendarId(token);
    const other = (await graph(token, "POST", "/me/calendars", { name: "Other" })).body["id"] as string;
    const created = await subscription(token, { resource: `me/calendars/${calendar}/events` });

    const event = await createEvent(token, nine("2026-12-14"));
    await graph(token, "POST", `/me/calendars/${other}/events`, nine("2026-12-14"));
    await graph(token, "PATCH", `/me/events/${event["id"]}`, { subject: "x" });
    await graph(token, "DELETE", `/me/events/${event["id"]}`);

    await vi.waitFor(() => expect(notifications).toHaveLength(3));
    expect(notifications.map((notification) => notification["changeType"])).toEqual(["created", "updated", "deleted"]);
    for (const notification of notifications) {
      expect(notification).toMatchObject({ subscriptionId: created.body["id"], clientState: "state", resourceData: { id: event["id"] } });
    }
  });

  it("refuses an expiry beyond the event limit, an oversized clientState and an endpoint that fails the handshake", async () => {
    stubHook();
    const token = newToken();
    const tooLong = await subscription(token, { expirationDateTime: future(4231) });
    expect((tooLong.body["error"] as Body)["message"]).toContain("4230 minutes");
    expect((await subscription(token, { clientState: "x".repeat(129) })).status).toBe(400);
    const unreachable = await subscription(token, { notificationUrl: "https://hook.test/missing" });
    expect(unreachable.status).toBe(400);
    expect((unreachable.body["error"] as Body)["code"]).toBe("ValidationError");
  });
});
