import { newEvent, patchEvent, replaceEvent } from "./google-events";
import { expand, eventSpan, instanceBody, overlaps, type TimeWindow } from "./google-recurrence";
import type { CalendarStore, StoredCalendar } from "./google-store";
import {
  EVENT_ID_PATTERN,
  GoogleError,
  badRequest,
  deleted,
  duplicate,
  errorResponse,
  fullSyncRequired,
  isRecord,
  notFound,
  omit,
  pick,
  randomId,
  type JsonObject,
} from "./google-wire";

interface Call {
  params: Record<string, string>;
  query: URLSearchParams;
  body: JsonObject;
}

type Handler = (call: Call) => Response;

interface Route {
  method: string;
  segments: string[];
  handler: Handler;
}

const DEFAULT_PAGE_SIZE = 250;
const MAX_PAGE_SIZE = 2500;
const DEFAULT_CALENDAR_COLOR_ID = "14";
const INSTANCE_ID = /^([a-v0-9]+)_\d{8}(T\d{6}Z)?$/;
const SYNC_TOKEN = /^fake-sync-(\d+)-(\d+)$/;
const PAGE_TOKEN = /^fake-page-(\d+)-(\d+)$/;
const RFC3339_OFFSET = /(Z|[+-]\d\d:\d\d)$/i;
const CALENDAR_WRITABLE = ["summary", "description", "location", "timeZone"];
const BODY_METHODS = new Set(["POST", "PUT", "PATCH"]);

const json = (body: unknown, status = 200) => Response.json(body, { status });
const empty = () => new Response(null, { status: 204 });
const etagOf = (version: number) => `"${version}"`;

function param(call: Call, name: string): string {
  const value = call.params[name];
  if (value === undefined) throw notFound();
  return value;
}

function route(method: string, pattern: string, handler: Handler): Route {
  return { method, segments: pattern.split("/"), handler };
}

function matchRoute(candidate: Route, method: string, segments: string[]): Record<string, string> | undefined {
  if (candidate.method !== method || candidate.segments.length !== segments.length) return undefined;
  const params: Record<string, string> = {};
  for (const [index, expected] of candidate.segments.entries()) {
    const actual = segments[index]!;
    if (expected.startsWith(":")) params[expected.slice(1)] = actual;
    else if (expected !== actual) return undefined;
  }
  return params;
}

async function readBody(request: Request): Promise<JsonObject> {
  const text = await request.text();
  if (text.trim() === "") return {};
  const parsed: unknown = (() => {
    try {
      return JSON.parse(text);
    } catch {
      return undefined;
    }
  })();
  if (!isRecord(parsed)) throw new GoogleError(400, "parseError", "Parse Error");
  return parsed;
}

function pageSize(query: URLSearchParams): number {
  const raw = query.get("maxResults");
  if (raw === null) return DEFAULT_PAGE_SIZE;
  const value = Number(raw);
  if (!Number.isInteger(value) || value < 1) throw badRequest("Invalid value for: maxResults");
  return Math.min(value, MAX_PAGE_SIZE);
}

function parsePageToken(token: string | null): { offset: number; snapshot: number | undefined } {
  if (token === null) return { offset: 0, snapshot: undefined };
  const match = PAGE_TOKEN.exec(token);
  if (match === null) throw badRequest("Invalid value for: pageToken");
  return { offset: Number(match[1]), snapshot: Number(match[2]) };
}

function timeWindow(query: URLSearchParams): TimeWindow {
  const read = (name: string): number | undefined => {
    const raw = query.get(name);
    if (raw === null) return undefined;
    const ms = Date.parse(raw);
    if (Number.isNaN(ms) || !RFC3339_OFFSET.test(raw)) throw badRequest(`Invalid value for: ${name}`);
    return ms;
  };
  const window = { minMs: read("timeMin"), maxMs: read("timeMax") };
  if (window.minMs !== undefined && window.maxMs !== undefined && window.minMs >= window.maxMs) {
    throw badRequest("The specified time range is empty.", "timeRangeEmpty");
  }
  return window;
}

function inWindow(body: JsonObject, window: TimeWindow): boolean {
  const span = eventSpan(body);
  return span === undefined || overlaps(span, window);
}

function startOf(body: JsonObject): number {
  return eventSpan(body)?.startMs ?? 0;
}

function bareCancelled(body: JsonObject, version: number): JsonObject {
  return {
    kind: "calendar#event",
    etag: etagOf(version),
    id: body["id"],
    status: "cancelled",
    ...pick(body, ["recurringEventId", "originalStartTime"]),
  };
}

export class GoogleCalendarApi {
  private readonly routes: Route[];

  constructor(private readonly store: CalendarStore) {
    const events = "calendars/:calendarId/events";
    this.routes = [
      route("GET", "users/me/calendarList", () => this.listCalendarList()),
      route("GET", "users/me/calendarList/:calendarId", (call) => json(this.requireCalendar(param(call, "calendarId")).entry)),
      route("POST", "calendars", (call) => this.insertCalendar(call)),
      route("GET", "calendars/:calendarId", (call) => json(this.requireCalendar(param(call, "calendarId")).calendar)),
      route("GET", `${events}`, (call) => this.listEvents(call)),
      route("POST", `${events}`, (call) => this.insertEvent(call)),
      route("GET", `${events}/:eventId`, (call) => json(this.resolveEvent(this.requireCalendar(param(call, "calendarId")).id, param(call, "eventId")).body)),
      route("PATCH", `${events}/:eventId`, (call) => this.writeExisting(call, patchEvent)),
      route("PUT", `${events}/:eventId`, (call) => this.writeExisting(call, replaceEvent)),
      route("DELETE", `${events}/:eventId`, (call) => this.deleteEvent(call)),
      route("GET", `${events}/:eventId/instances`, (call) => this.listInstances(call)),
    ];
  }

  seed(email: string): void {
    if (this.store.isSeeded()) return;
    this.store.seed(email);
    this.createCalendar(email, { summary: email, timeZone: "UTC" }, true);
  }

  async handle(request: Request, path: string): Promise<Response> {
    try {
      const segments = path.split("/").map(decodeURIComponent);
      for (const candidate of this.routes) {
        const params = matchRoute(candidate, request.method, segments);
        if (params === undefined) continue;
        const body = BODY_METHODS.has(request.method) ? await readBody(request) : {};
        return candidate.handler({ params, query: new URL(request.url).searchParams, body });
      }
      throw notFound();
    } catch (error) {
      if (error instanceof GoogleError) return errorResponse(error);
      throw error;
    }
  }

  private requireCalendar(idOrAlias: string): StoredCalendar {
    const calendar = this.store.calendar(idOrAlias);
    if (calendar === undefined) throw notFound();
    return calendar;
  }

  private createCalendar(id: string, fields: JsonObject, primary: boolean): StoredCalendar {
    const epoch = this.store.bump();
    const writable = pick(fields, CALENDAR_WRITABLE);
    const calendar = { kind: "calendar#calendar", etag: etagOf(epoch), id, timeZone: "UTC", ...writable };
    const entry: JsonObject = {
      ...omit(calendar, ["kind"]),
      kind: "calendar#calendarListEntry",
      colorId: DEFAULT_CALENDAR_COLOR_ID,
      backgroundColor: "#9fc6e7",
      foregroundColor: "#000000",
      selected: true,
      accessRole: "owner",
      defaultReminders: [],
      conferenceProperties: { allowedConferenceSolutionTypes: ["hangoutsMeet"] },
      ...(primary ? { primary: true } : {}),
    };
    const stored = { id, calendar, entry, epoch };
    this.store.saveCalendar(stored);
    return stored;
  }

  private listCalendarList(): Response {
    const items = this.store.calendars().map((stored) => stored.entry);
    return json({ kind: "calendar#calendarList", etag: etagOf(this.store.cursor()), items });
  }

  private insertCalendar(call: Call): Response {
    if (typeof call.body["summary"] !== "string" || call.body["summary"] === "") throw badRequest("Missing summary.", "required");
    const created = this.createCalendar(`${randomId(26)}@group.calendar.google.com`, call.body, false);
    return json(created.calendar);
  }

  private resolveEvent(calendarId: string, id: string): { body: JsonObject; stored: boolean } {
    const stored = this.store.event(calendarId, id);
    if (stored !== undefined) return { body: stored, stored: true };
    const masterId = INSTANCE_ID.exec(id)?.[1];
    const master = masterId === undefined ? undefined : this.store.event(calendarId, masterId);
    const occurrence = master === undefined || master["status"] === "cancelled" ? undefined : expand(master).find((candidate) => candidate.id === id);
    if (master === undefined || occurrence === undefined) throw notFound();
    return { body: instanceBody(master, occurrence), stored: false };
  }

  private commit(calendarId: string, body: JsonObject): JsonObject {
    const version = this.store.bump();
    const stored = { ...body, etag: etagOf(version), updated: new Date().toISOString(), sequence: Number(body["sequence"] ?? -1) + 1 };
    this.store.saveEvent(calendarId, stored, version);
    return stored;
  }

  private insertEvent(call: Call): Response {
    const calendar = this.requireCalendar(param(call, "calendarId"));
    const supplied = call.body["id"];
    if (supplied !== undefined && !(typeof supplied === "string" && EVENT_ID_PATTERN.test(supplied))) throw badRequest("Invalid resource id value.");
    const id = typeof supplied === "string" ? supplied : randomId();
    if (this.store.event(calendar.id, id) !== undefined) throw duplicate();
    if (call.body["eventType"] === "fromGmail") throw badRequest("Events of type fromGmail cannot be created.");
    const identity = { id: calendar.id, email: this.store.primaryId() };
    const body = newEvent(id, identity, call.body, new Date().toISOString());
    return json(this.commit(calendar.id, body));
  }

  private writeExisting(call: Call, write: typeof patchEvent): Response {
    const calendar = this.requireCalendar(param(call, "calendarId"));
    const existing = this.resolveEvent(calendar.id, param(call, "eventId"));
    return json(this.commit(calendar.id, write(existing.body, call.body)));
  }

  private deleteEvent(call: Call): Response {
    const calendar = this.requireCalendar(param(call, "calendarId"));
    const { body } = this.resolveEvent(calendar.id, param(call, "eventId"));
    if (body["status"] === "cancelled") throw deleted();
    const version = this.store.bump();
    this.store.saveEvent(calendar.id, bareCancelled(body, version), version);
    return empty();
  }

  private instances(calendarId: string, master: JsonObject, window: TimeWindow, showDeleted: boolean): JsonObject[] {
    const exceptions = new Map(this.store.exceptionsOf(calendarId, String(master["id"])).map((exception) => [exception["id"], exception]));
    return expand(master).flatMap((occurrence) => {
      const body = exceptions.get(occurrence.id) ?? instanceBody(master, occurrence);
      const visible = showDeleted || body["status"] !== "cancelled";
      return visible && overlaps(eventSpan(body) ?? occurrence, window) ? [body] : [];
    });
  }

  private expandedEvents(calendarId: string, window: TimeWindow, showDeleted: boolean, snapshot: number): JsonObject[] {
    const rows = this.store.eventsBetween(calendarId, 0, snapshot);
    const singles = rows.filter((body) => body["recurrence"] === undefined && body["recurringEventId"] === undefined);
    const masters = rows.filter((body) => body["recurrence"] !== undefined && body["status"] !== "cancelled");
    const visibleSingles = singles.filter((body) => (showDeleted || body["status"] !== "cancelled") && inWindow(body, window));
    const instances = masters.flatMap((master) => this.instances(calendarId, master, window, showDeleted));
    return [...visibleSingles, ...instances].sort((a, b) => startOf(a) - startOf(b));
  }

  private eventsResponse(calendar: StoredCalendar, items: JsonObject[], extra: JsonObject): Response {
    return json({
      kind: "calendar#events",
      etag: etagOf(this.store.cursor()),
      summary: calendar.calendar["summary"],
      updated: new Date().toISOString(),
      timeZone: calendar.calendar["timeZone"],
      accessRole: "owner",
      defaultReminders: [],
      ...extra,
      items,
    });
  }

  private syncCursor(token: string, calendar: StoredCalendar): number {
    const match = SYNC_TOKEN.exec(token);
    if (match === null || Number(match[1]) !== calendar.epoch || Number(match[2]) > this.store.cursor()) throw fullSyncRequired();
    return Number(match[2]);
  }

  private listEvents(call: Call): Response {
    const calendar = this.requireCalendar(param(call, "calendarId"));
    const { query } = call;
    const syncToken = query.get("syncToken");
    const singleEvents = query.get("singleEvents") === "true";
    if (syncToken !== null && singleEvents) throw badRequest("syncToken cannot be combined with singleEvents.");
    const showDeleted = query.get("showDeleted") === "true" || syncToken !== null;
    const window = syncToken === null ? timeWindow(query) : { minMs: undefined, maxMs: undefined };
    const page = parsePageToken(query.get("pageToken"));
    const snapshot = page.snapshot ?? this.store.cursor();
    const after = syncToken === null ? 0 : this.syncCursor(syncToken, calendar);
    const items = singleEvents
      ? this.expandedEvents(calendar.id, window, showDeleted, snapshot)
      : this.store
          .eventsBetween(calendar.id, after, snapshot)
          .filter((body) => (showDeleted || body["status"] !== "cancelled") && inWindow(body, window));
    const size = pageSize(query);
    const end = page.offset + size;
    const last = end >= items.length;
    const extra: JsonObject = last
      ? singleEvents
        ? {}
        : { nextSyncToken: `fake-sync-${calendar.epoch}-${snapshot}` }
      : { nextPageToken: `fake-page-${end}-${snapshot}` };
    return this.eventsResponse(calendar, items.slice(page.offset, end), extra);
  }

  private listInstances(call: Call): Response {
    const calendar = this.requireCalendar(param(call, "calendarId"));
    const master = this.store.event(calendar.id, param(call, "eventId"));
    if (master === undefined) throw notFound();
    if (master["recurrence"] === undefined) throw badRequest("Not a recurring event.");
    const items = this.instances(calendar.id, master, timeWindow(call.query), call.query.get("showDeleted") === "true");
    const page = parsePageToken(call.query.get("pageToken"));
    const end = page.offset + pageSize(call.query);
    return this.eventsResponse(calendar, items.slice(page.offset, end), end >= items.length ? {} : { nextPageToken: `fake-page-${end}-0` });
  }
}
