import { env, exports } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import worker from "../src/worker";

type Body = { [key: string]: unknown };

interface Reply {
  status: number;
  body: Body;
}

interface Listing {
  items: Body[];
  ids: unknown[];
  nextSyncToken: string | undefined;
  nextPageToken: string | undefined;
}

const ROOT = "https://moneta.test/fake/google";
const EVENTS = "/calendars/primary/events";
const NEW_YORK = "America/New_York";

function timed(startLocal: string, endLocal: string, offset = "-05:00") {
  return { start: { dateTime: `${startLocal}${offset}`, timeZone: NEW_YORK }, end: { dateTime: `${endLocal}${offset}`, timeZone: NEW_YORK } };
}

const MONDAY = timed("2026-12-14T09:00:00", "2026-12-14T10:00:00");

class Account {
  readonly token = `acct-${crypto.randomUUID()}`;

  async send(method: string, path: string, body?: unknown, target: { fetch: typeof fetch } = exports.default): Promise<Reply> {
    const headers = { authorization: `Bearer ${this.token}` };
    const init: RequestInit = { method, headers, ...(body === undefined ? {} : { body: JSON.stringify(body) }) };
    const response = await target.fetch(`${ROOT}/calendar/v3${path}`, init);
    const text = await response.text();
    return { status: response.status, body: text === "" ? {} : (JSON.parse(text) as Body) };
  }

  get = (path: string) => this.send("GET", path);
  post = (path: string, body?: unknown) => this.send("POST", path, body ?? {});
  patch = (path: string, body: unknown) => this.send("PATCH", path, body);
  put = (path: string, body: unknown) => this.send("PUT", path, body);
  delete = (path: string) => this.send("DELETE", path);

  async insert(id: string, fields: Body = MONDAY, query = "", calendar = "primary"): Promise<Reply> {
    return this.post(`/calendars/${calendar}/events${query}`, { id, summary: id, ...fields });
  }

  async list(query = "", calendar = "primary"): Promise<Listing> {
    const { body } = await this.get(`/calendars/${calendar}/events${query}`);
    const items = body["items"] as Body[];
    return {
      items,
      ids: items.map((item) => item["id"]),
      nextSyncToken: body["nextSyncToken"] as string | undefined,
      nextPageToken: body["nextPageToken"] as string | undefined,
    };
  }

  async syncToken(calendar = "primary"): Promise<string> {
    return (await this.list("", calendar)).nextSyncToken!;
  }

  async instances(masterId: string, query = ""): Promise<Body[]> {
    return ((await this.get(`${EVENTS}/${masterId}/instances${query}`)).body["items"] as Body[]);
  }
}

function errorOf(reply: Reply): { code: unknown; reason: unknown } {
  const error = reply.body["error"] as { code: unknown; errors: { reason: unknown; domain: unknown; message: unknown }[] };
  expect(error.errors[0]?.domain).toBe("global");
  expect(typeof error.errors[0]?.message).toBe("string");
  return { code: error.code, reason: error.errors[0]?.reason };
}

describe("authorization and environments", () => {
  it("rejects a request without a bearer token in Google's error shape", async () => {
    const response = await exports.default.fetch(`${ROOT}/calendar/v3/users/me/calendarList`);
    expect(response.status).toBe(401);
    expect(errorOf({ status: 401, body: (await response.json()) as Body })).toEqual({ code: 401, reason: "authError" });
  });

  it("gives every token its own account", async () => {
    const [first, second] = [new Account(), new Account()];
    await first.insert("aaaaa1");
    expect((await first.list()).ids).toEqual(["aaaaa1"]);
    expect((await second.list()).ids).toEqual([]);
  });

  it.each(["production", "unknown"])("answers 404 for the calendar API and the control route in %s", async (deployment) => {
    const locked = { ...env, MONETA_ENV: deployment } as unknown as typeof env;
    const account = new Account();
    const calendar = await account.send("GET", "/users/me/calendarList", undefined, { fetch: (url, init) => worker.fetch(new Request(url as string, init), locked) });
    expect(calendar.status).toBe(404);
    const control = await worker.fetch(
      new Request(`${ROOT}/_control/fail-next`, { method: "POST", headers: { authorization: `Bearer ${account.token}` }, body: JSON.stringify({ status: 500 }) }),
      locked,
    );
    expect(control.status).toBe(404);
  });

  it("serves the calendar API but not the control route in staging", async () => {
    const staging = { ...env, MONETA_ENV: "staging" } as typeof env;
    const headers = { authorization: "Bearer staging-token" };
    expect((await worker.fetch(new Request(`${ROOT}/calendar/v3/users/me/calendarList`, { headers }), staging)).status).toBe(200);
    const control = new Request(`${ROOT}/_control/fail-next`, { method: "POST", headers, body: JSON.stringify({ status: 500 }) });
    expect((await worker.fetch(control, staging)).status).toBe(404);
  });

  it("points the dev config at the fake", () => {
    expect(env.GOOGLE_CALENDAR_API_BASE).toMatch(/\/fake\/google\/calendar\/v3$/);
  });
});

describe("failure injection", () => {
  it("fails exactly the next calendar request with the chosen status", async () => {
    const account = new Account();
    const queued = await exports.default.fetch(`${ROOT}/_control/fail-next`, {
      method: "POST",
      headers: { authorization: `Bearer ${account.token}` },
      body: JSON.stringify({ status: 503 }),
    });
    expect(queued.status).toBe(200);
    const failed = await account.get("/users/me/calendarList");
    expect(errorOf(failed)).toEqual({ code: 503, reason: "backendError" });
    expect((await account.get("/users/me/calendarList")).status).toBe(200);
  });

  it("rejects a status outside 400 to 599", async () => {
    const response = await exports.default.fetch(`${ROOT}/_control/fail-next`, {
      method: "POST",
      headers: { authorization: "Bearer any" },
      body: JSON.stringify({ status: 200 }),
    });
    expect(response.status).toBe(400);
  });
});

describe("events", () => {
  it("honors a client id and refuses a repeated or invalid one", async () => {
    const account = new Account();
    const created = await account.insert("abcde12345");
    expect(created.status).toBe(200);
    expect(created.body).toMatchObject({ kind: "calendar#event", id: "abcde12345", status: "confirmed", iCalUID: "abcde12345@google.com" });

    const repeated = await account.insert("abcde12345");
    expect(repeated.status).toBe(409);
    expect(errorOf(repeated)).toEqual({ code: 409, reason: "duplicate" });
    expect(errorOf(await account.insert("BAD"))).toEqual({ code: 400, reason: "invalid" });
  });

  it("keeps a deleted id taken", async () => {
    const account = new Account();
    await account.insert("gone01");
    expect((await account.delete(`${EVENTS}/gone01`)).status).toBe(204);
    expect((await account.insert("gone01")).status).toBe(409);
    expect(errorOf(await account.delete(`${EVENTS}/gone01`))).toEqual({ code: 410, reason: "deleted" });
  });

  it("generates an id when the client sends none", async () => {
    const created = await new Account().post(EVENTS, { summary: "x", ...MONDAY });
    expect(created.body["id"]).toMatch(/^[a-v0-9]{26}$/);
  });

  it("rejects bad times", async () => {
    const account = new Account();
    expect(errorOf(await account.post(EVENTS, { summary: "x", start: MONDAY.start }))).toEqual({ code: 400, reason: "required" });
    const mixed = { start: { date: "2026-12-14" }, end: MONDAY.end };
    expect(errorOf(await account.post(EVENTS, mixed)).code).toBe(400);
    const backwards = timed("2026-12-14T10:00:00", "2026-12-14T09:00:00");
    expect(errorOf(await account.post(EVENTS, backwards))).toEqual({ code: 400, reason: "timeRangeEmpty" });
  });

  it("merges a patch and replaces on update", async () => {
    const account = new Account();
    await account.insert("patch01", { ...MONDAY, location: "Zurich", description: "d" });
    const patched = await account.patch(`${EVENTS}/patch01`, { summary: "renamed", location: null });
    expect(patched.body).toMatchObject({ summary: "renamed", description: "d", sequence: 1 });
    expect(patched.body["location"]).toBeUndefined();

    const replaced = await account.put(`${EVENTS}/patch01`, { summary: "only", ...MONDAY });
    expect(replaced.body).toMatchObject({ id: "patch01", summary: "only", created: patched.body["created"] });
    expect(replaced.body["description"]).toBeUndefined();
    expect((await account.get(`${EVENTS}/patch01`)).body).toEqual(replaced.body);
  });

  it("answers 404 for an unknown event", async () => {
    expect(errorOf(await new Account().get(`${EVENTS}/missing1`))).toEqual({ code: 404, reason: "notFound" });
  });
});

describe("sync tokens", () => {
  it("returns only changes since the token, including deletions", async () => {
    const account = new Account();
    await account.insert("aaaaa1");
    const first = await account.list();
    expect(first.ids).toEqual(["aaaaa1"]);

    await account.insert("bbbbb1");
    const second = await account.list(`?syncToken=${first.nextSyncToken}`);
    expect(second.ids).toEqual(["bbbbb1"]);

    await account.patch(`${EVENTS}/aaaaa1`, { summary: "changed" });
    const third = await account.list(`?syncToken=${second.nextSyncToken}`);
    expect(third.items).toMatchObject([{ id: "aaaaa1", summary: "changed" }]);

    await account.delete(`${EVENTS}/aaaaa1`);
    const fourth = await account.list(`?syncToken=${third.nextSyncToken}`);
    expect(fourth.items).toMatchObject([{ id: "aaaaa1", status: "cancelled" }]);
    expect((await account.list(`?syncToken=${fourth.nextSyncToken}`)).items).toEqual([]);
  });

  it("hides cancelled events from a full list unless showDeleted is set", async () => {
    const account = new Account();
    await account.insert("keep01");
    await account.insert("drop01");
    await account.delete(`${EVENTS}/drop01`);
    expect((await account.list()).ids).toEqual(["keep01"]);
    expect((await account.list("?showDeleted=true")).ids).toEqual(["keep01", "drop01"]);
  });

  it("answers 410 fullSyncRequired for unknown, foreign and future tokens", async () => {
    const account = new Account();
    const other = (await account.post("/calendars", { summary: "Other" })).body["id"] as string;
    const foreign = await account.syncToken(other);
    for (const token of ["garbage", foreign, "fake-sync-1-9999"]) {
      const reply = await account.get(`${EVENTS}?syncToken=${token}`);
      expect(reply.status).toBe(410);
      expect(errorOf(reply)).toEqual({ code: 410, reason: "fullSyncRequired" });
    }
  });

  it("pages with maxResults and gives the sync token only on the last page", async () => {
    const account = new Account();
    for (const id of ["page01", "page02", "page03", "page04", "page05"]) await account.insert(id);
    const first = await account.list("?maxResults=2");
    expect(first.ids).toEqual(["page01", "page02"]);
    expect(first.nextSyncToken).toBeUndefined();

    await account.insert("late01");
    const second = await account.list(`?maxResults=2&pageToken=${first.nextPageToken}`);
    const third = await account.list(`?maxResults=2&pageToken=${second.nextPageToken}`);
    expect([...second.ids, ...third.ids]).toEqual(["page03", "page04", "page05"]);
    expect(third.nextPageToken).toBeUndefined();
    expect((await account.list(`?syncToken=${third.nextSyncToken}`)).ids).toEqual(["late01"]);
  });
});

describe("recurring events", () => {
  const series = (rule: string, id = "recur01", start = timed("2026-12-14T09:00:00", "2026-12-14T10:00:00")) =>
    ({ id, summary: id, recurrence: [rule], ...start });

  async function instanceIds(rule: string, start?: ReturnType<typeof timed>): Promise<unknown[]> {
    const account = new Account();
    expect((await account.post(EVENTS, series(rule, "recur01", start))).status).toBe(200);
    return (await account.instances("recur01")).map((instance) => instance["id"]);
  }

  it("expands DAILY with COUNT using masterId_utcStamp ids", async () => {
    expect(await instanceIds("RRULE:FREQ=DAILY;COUNT=3")).toEqual([
      "recur01_20261214T140000Z",
      "recur01_20261215T140000Z",
      "recur01_20261216T140000Z",
    ]);
  });

  it("expands INTERVAL, UNTIL and BYDAY", async () => {
    expect(await instanceIds("RRULE:FREQ=DAILY;INTERVAL=2;COUNT=3")).toEqual(["recur01_20261214T140000Z", "recur01_20261216T140000Z", "recur01_20261218T140000Z"]);
    expect(await instanceIds("RRULE:FREQ=DAILY;UNTIL=20261216T235959Z")).toHaveLength(3);
    expect(await instanceIds("RRULE:FREQ=WEEKLY;BYDAY=MO,WE;COUNT=4")).toEqual([
      "recur01_20261214T140000Z",
      "recur01_20261216T140000Z",
      "recur01_20261221T140000Z",
      "recur01_20261223T140000Z",
    ]);
  });

  it("keeps the wall-clock time across a DST change", async () => {
    const start = timed("2027-03-12T09:00:00", "2027-03-12T10:00:00");
    expect(await instanceIds("RRULE:FREQ=DAILY;COUNT=3", start)).toEqual(["recur01_20270312T140000Z", "recur01_20270313T140000Z", "recur01_20270314T130000Z"]);
  });

  it("requires a time zone on timed recurring events", async () => {
    const reply = await new Account().post(EVENTS, { id: "recur02", recurrence: ["RRULE:FREQ=DAILY"], start: { dateTime: "2026-12-14T09:00:00Z" }, end: { dateTime: "2026-12-14T10:00:00Z" } });
    expect(errorOf(reply)).toEqual({ code: 400, reason: "required" });
  });

  it("rejects COUNT together with UNTIL", async () => {
    const reply = await new Account().post(EVENTS, series("RRULE:FREQ=DAILY;COUNT=2;UNTIL=20261231"));
    expect(reply.status).toBe(400);
  });

  it("expands all-day series with date ids", async () => {
    const account = new Account();
    await account.post(EVENTS, { id: "full001", recurrence: ["RRULE:FREQ=WEEKLY;COUNT=2"], start: { date: "2026-12-14" }, end: { date: "2026-12-15" } });
    const instances = await account.instances("full001");
    expect(instances.map((instance) => instance["id"])).toEqual(["full001_20261214", "full001_20261221"]);
    expect(instances[1]).toMatchObject({ start: { date: "2026-12-21" }, end: { date: "2026-12-22" } });
  });

  it("makes an exception when an instance is patched and shows it in sync", async () => {
    const account = new Account();
    await account.post(EVENTS, series("RRULE:FREQ=DAILY;COUNT=3"));
    const token = await account.syncToken();

    const patched = await account.patch(`${EVENTS}/recur01_20261215T140000Z`, { summary: "Moved", ...timed("2026-12-15T11:00:00", "2026-12-15T12:00:00") });
    expect(patched.body).toMatchObject({
      id: "recur01_20261215T140000Z",
      recurringEventId: "recur01",
      summary: "Moved",
      originalStartTime: { dateTime: "2026-12-15T09:00:00-05:00", timeZone: NEW_YORK },
    });
    expect(patched.body["recurrence"]).toBeUndefined();

    expect((await account.list(`?syncToken=${token}`)).items).toMatchObject([{ id: "recur01_20261215T140000Z", recurringEventId: "recur01" }]);
    const instances = await account.instances("recur01");
    expect(instances.map((instance) => instance["summary"])).toEqual(["recur01", "Moved", "recur01"]);
    expect(instances[1]?.["start"]).toMatchObject({ dateTime: "2026-12-15T11:00:00-05:00" });
  });

  it("makes a bare cancelled exception when an instance is deleted", async () => {
    const account = new Account();
    await account.post(EVENTS, series("RRULE:FREQ=DAILY;COUNT=3"));
    const token = await account.syncToken();

    expect((await account.delete(`${EVENTS}/recur01_20261216T140000Z`)).status).toBe(204);
    const changes = await account.list(`?syncToken=${token}`);
    expect(changes.items).toEqual([
      {
        kind: "calendar#event",
        etag: expect.any(String),
        id: "recur01_20261216T140000Z",
        status: "cancelled",
        recurringEventId: "recur01",
        originalStartTime: { dateTime: "2026-12-16T09:00:00-05:00", timeZone: NEW_YORK },
      },
    ]);
    expect(await account.instances("recur01")).toHaveLength(2);
    expect(await account.instances("recur01", "?showDeleted=true")).toHaveLength(3);
    expect((await account.list()).ids).toEqual(["recur01"]);
  });

  it("lists expanded instances with singleEvents and omits the master", async () => {
    const account = new Account();
    await account.post(EVENTS, series("RRULE:FREQ=DAILY;COUNT=2"));
    await account.insert("solo01", timed("2026-12-14T15:00:00", "2026-12-14T16:00:00"));
    const listing = await account.list("?singleEvents=true&orderBy=startTime");
    expect(listing.ids).toEqual(["recur01_20261214T140000Z", "solo01", "recur01_20261215T140000Z"]);
    const windowed = await account.list("?singleEvents=true&timeMin=2026-12-15T00:00:00Z&timeMax=2026-12-16T00:00:00Z");
    expect(windowed.ids).toEqual(["recur01_20261215T140000Z"]);
  });

  it("answers 404 for an instance that the series does not have", async () => {
    const account = new Account();
    await account.post(EVENTS, series("RRULE:FREQ=DAILY;COUNT=2"));
    expect((await account.get(`${EVENTS}/recur01_20270101T140000Z`)).status).toBe(404);
  });
});

describe("calendars and calendarList", () => {
  it("lists the primary calendar and creates another", async () => {
    const account = new Account();
    const list = await account.get("/users/me/calendarList");
    expect(list.body["items"]).toMatchObject([{ kind: "calendar#calendarListEntry", primary: true, accessRole: "owner" }]);
    const primary = (await account.get("/calendars/primary")).body;
    expect((await account.get(`/calendars/${encodeURIComponent(primary["id"] as string)}`)).body).toEqual(primary);

    const created = await account.post("/calendars", { summary: "Trips", timeZone: "Europe/Zurich" });
    expect(created.body).toMatchObject({ kind: "calendar#calendar", summary: "Trips", timeZone: "Europe/Zurich" });
    const id = encodeURIComponent(created.body["id"] as string);
    expect((await account.get(`/users/me/calendarList/${id}`)).body).toMatchObject({ summary: "Trips", accessRole: "owner" });
    expect(((await account.get("/users/me/calendarList")).body["items"] as Body[]).length).toBe(2);
    await account.insert("trip01", MONDAY, "", id);
    expect((await account.list("", id)).ids).toEqual(["trip01"]);
    expect((await account.list()).ids).toEqual([]);
    expect((await account.post("/calendars", {})).status).toBe(400);
  });
});
