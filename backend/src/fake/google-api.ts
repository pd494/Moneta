import { newEvent, patchEvent, replaceEvent, writeOptions } from "./google-events";
import { expand, eventSpan, instanceBody, overlaps, parseTime, type TimeWindow } from "./google-recurrence";
import { COLORS, DEFAULT_CALENDAR_COLOR_ID, SETTINGS } from "./google-reference";
import type { FakeChannels } from "./google-channels";
import { LIST_TARGET, eventsTarget, type CalendarStore, type StoredCalendar } from "./google-store";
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
const HOUR_MS = 3_600_000;
const INSTANCE_ID = /^([a-v0-9]+)_\d{8}(T\d{6}Z)?$/;
const SYNC_TOKEN = /^fake-sync-(\d+)-(\d+)$/;
const PAGE_TOKEN = /^fake-page-(\d+)-(\d+)$/;
const RFC3339_OFFSET = /(Z|[+-]\d\d:\d\d)$/i;
const ACL_ROLES = ["none", "freeBusyReader", "reader", "writerWithoutPrivateAccess", "writer", "owner"];
const ACL_SCOPE_TYPES = ["default", "user", "group", "domain"];
const CALENDAR_WRITABLE = ["summary", "description", "location", "timeZone"];
const ENTRY_WRITABLE = ["summaryOverride", "colorId", "backgroundColor", "foregroundColor", "hidden", "selected", "defaultReminders", "notificationSettings"];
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

  constructor(
    private readonly store: CalendarStore,
    private readonly channels: FakeChannels,
  ) {
    const events = "calendars/:calendarId/events";
    this.routes = [
      route("GET", "colors", () => json(COLORS)),
      route("GET", "users/me/settings", () => this.listSettings()),
      route("GET", "users/me/settings/:setting", (call) => this.getSetting(call)),
      route("GET", "users/me/calendarList", (call) => this.listCalendarList(call)),
      route("POST", "users/me/calendarList", (call) => this.insertCalendarListEntry(call)),
      route("GET", "users/me/calendarList/:calendarId", (call) => json(this.requireEntry(param(call, "calendarId")))),
      route("PATCH", "users/me/calendarList/:calendarId", (call) => this.patchCalendarListEntry(call)),
      route("DELETE", "users/me/calendarList/:calendarId", (call) => this.deleteCalendarListEntry(call)),
      route("POST", "calendars", (call) => this.insertCalendar(call)),
      route("GET", "calendars/:calendarId", (call) => json(this.requireCalendar(param(call, "calendarId")).calendar)),
      route("PATCH", "calendars/:calendarId", (call) => this.patchCalendar(call)),
      route("DELETE", "calendars/:calendarId", (call) => this.deleteCalendar(call)),
      route("GET", `${events}`, (call) => this.listEvents(call)),
      route("POST", `${events}`, (call) => this.insertEvent(call)),
      route("POST", `${events}/watch`, (call) => json(this.channels.watch(eventsTarget(this.requireCalendar(param(call, "calendarId")).id), call.body))),
      route("POST", "users/me/calendarList/watch", (call) => json(this.channels.watch(LIST_TARGET, call.body))),
      route("POST", "channels/stop", (call) => {
        this.channels.stop(call.body);
        return empty();
      }),
      route("POST", `${events}/quickAdd`, (call) => this.quickAdd(call)),
      route("GET", `${events}/:eventId`, (call) => json(this.resolveEvent(this.requireCalendar(param(call, "calendarId")).id, param(call, "eventId")).body)),
      route("PATCH", `${events}/:eventId`, (call) => this.writeExisting(call, patchEvent)),
      route("PUT", `${events}/:eventId`, (call) => this.writeExisting(call, replaceEvent)),
      route("DELETE", `${events}/:eventId`, (call) => this.deleteEvent(call)),
      route("POST", `${events}/:eventId/move`, (call) => this.moveEvent(call)),
      route("GET", `${events}/:eventId/instances`, (call) => this.listInstances(call)),
      route("POST", "freeBusy", (call) => this.freeBusy(call)),
      route("GET", "calendars/:calendarId/acl", (call) => this.listAcl(call)),
      route("POST", "calendars/:calendarId/acl", (call) => this.insertAclRule(call)),
      route("GET", "calendars/:calendarId/acl/:ruleId", (call) => json(this.requireAclRule(call))),
      route("PATCH", "calendars/:calendarId/acl/:ruleId", (call) => this.patchAclRule(call)),
      route("DELETE", "calendars/:calendarId/acl/:ruleId", (call) => this.deleteAclRule(call)),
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

  private requireEntry(idOrAlias: string): JsonObject {
    const entry = this.requireCalendar(idOrAlias).entry;
    if (entry === undefined) throw notFound();
    return entry;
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
    const owner = this.store.primaryId();
    const scope = { type: "user", value: owner };
    this.store.saveAclRule(id, { kind: "calendar#aclRule", etag: etagOf(epoch), id: `user:${owner}`, scope, role: "owner" });
    return stored;
  }

  private listSettings(): Response {
    const items = Object.keys(SETTINGS).map((id) => this.settingResource(id));
    return json({ kind: "calendar#settings", etag: etagOf(0), items });
  }

  private settingResource(id: string): JsonObject {
    return { kind: "calendar#setting", etag: etagOf(0), id, value: SETTINGS[id] };
  }

  private getSetting(call: Call): Response {
    const id = param(call, "setting");
    if (!(id in SETTINGS)) throw notFound();
    return json(this.settingResource(id));
  }

  private listCalendarList(call: Call): Response {
    const showHidden = call.query.get("showHidden") === "true";
    const items = this.store
      .calendars()
      .flatMap((stored) => (stored.entry === undefined || (stored.entry["hidden"] === true && !showHidden) ? [] : [stored.entry]));
    return json({ kind: "calendar#calendarList", etag: etagOf(this.store.cursor()), items });
  }

  private insertCalendarListEntry(call: Call): Response {
    const id = call.body["id"];
    if (typeof id !== "string") throw badRequest("Missing calendar id.", "required");
    const stored = this.requireCalendar(id);
    if (stored.entry !== undefined) throw duplicate();
    const entry = this.listEntryFor(stored, call.body);
    this.store.saveCalendar({ ...stored, entry });
    return json(entry);
  }

  private listEntryFor(stored: StoredCalendar, patch: JsonObject): JsonObject {
    return {
      ...omit(stored.calendar, ["kind"]),
      kind: "calendar#calendarListEntry",
      colorId: DEFAULT_CALENDAR_COLOR_ID,
      backgroundColor: "#9fc6e7",
      foregroundColor: "#000000",
      selected: true,
      accessRole: "owner",
      defaultReminders: [],
      ...stored.entry,
      ...pick(patch, ENTRY_WRITABLE),
    };
  }

  private patchCalendarListEntry(call: Call): Response {
    const stored = this.requireCalendar(param(call, "calendarId"));
    if (stored.entry === undefined) throw notFound();
    const entry = { ...this.listEntryFor(stored, call.body), etag: etagOf(this.store.bump()) };
    this.store.saveCalendar({ ...stored, entry });
    return json(entry);
  }

  private deleteCalendarListEntry(call: Call): Response {
    const stored = this.requireCalendar(param(call, "calendarId"));
    if (stored.id === this.store.primaryId()) throw badRequest("Cannot remove primary calendar.", "cannotDeletePrimaryCalendar");
    this.store.saveCalendar({ ...stored, entry: undefined });
    return empty();
  }

  private insertCalendar(call: Call): Response {
    if (typeof call.body["summary"] !== "string" || call.body["summary"] === "") throw badRequest("Missing summary.", "required");
    const created = this.createCalendar(`${randomId(26)}@group.calendar.google.com`, call.body, false);
    return json(created.calendar);
  }

  private patchCalendar(call: Call): Response {
    const stored = this.requireCalendar(param(call, "calendarId"));
    const calendar = { ...stored.calendar, ...pick(call.body, CALENDAR_WRITABLE), etag: etagOf(this.store.bump()) };
    const entry = stored.entry === undefined ? undefined : { ...stored.entry, ...pick(calendar, CALENDAR_WRITABLE) };
    this.store.saveCalendar({ ...stored, calendar, entry });
    return json(calendar);
  }

  private deleteCalendar(call: Call): Response {
    const stored = this.requireCalendar(param(call, "calendarId"));
    if (stored.id === this.store.primaryId()) throw badRequest("Cannot delete primary calendar.", "cannotDeletePrimaryCalendar");
    this.store.deleteCalendar(stored.id);
    return empty();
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
    const body = newEvent(id, identity, call.body, writeOptions(call.query), new Date().toISOString());
    return json(this.commit(calendar.id, body));
  }

  private quickAdd(call: Call): Response {
    const text = call.query.get("text");
    if (text === null || text === "") throw badRequest("Missing text.", "required");
    const calendar = this.requireCalendar(param(call, "calendarId"));
    const startMs = Math.ceil(Date.now() / HOUR_MS) * HOUR_MS;
    const input = { summary: text, start: { dateTime: new Date(startMs).toISOString() }, end: { dateTime: new Date(startMs + HOUR_MS).toISOString() } };
    const identity = { id: calendar.id, email: this.store.primaryId() };
    const body = newEvent(randomId(), identity, input, writeOptions(new URLSearchParams()), new Date().toISOString());
    return json(this.commit(calendar.id, body));
  }

  private writeExisting(call: Call, write: typeof patchEvent): Response {
    const calendar = this.requireCalendar(param(call, "calendarId"));
    const existing = this.resolveEvent(calendar.id, param(call, "eventId"));
    return json(this.commit(calendar.id, write(existing.body, call.body, writeOptions(call.query))));
  }

  private deleteEvent(call: Call): Response {
    const calendar = this.requireCalendar(param(call, "calendarId"));
    const { body } = this.resolveEvent(calendar.id, param(call, "eventId"));
    if (body["status"] === "cancelled") throw deleted();
    const version = this.store.bump();
    this.store.saveEvent(calendar.id, bareCancelled(body, version), version);
    return empty();
  }

  private moveEvent(call: Call): Response {
    const source = this.requireCalendar(param(call, "calendarId"));
    const { body } = this.resolveEvent(source.id, param(call, "eventId"));
    const destinationId = call.query.get("destination");
    if (destinationId === null) throw badRequest("Missing destination calendar.", "required");
    if (body["recurringEventId"] !== undefined) throw badRequest("Instances of a recurring event cannot be moved.");
    if ((body["eventType"] ?? "default") !== "default") throw badRequest("Only events of type default can be moved.");
    const destination = this.requireCalendar(destinationId);
    if (destination.id === source.id) return json(body);
    const id = String(body["id"]);
    if (this.store.event(destination.id, id) !== undefined) throw duplicate();
    const version = this.store.bump();
    const organizer = { email: destination.id, self: true };
    for (const moving of [body, ...this.store.exceptionsOf(source.id, id)]) {
      this.store.saveEvent(destination.id, { ...moving, organizer, etag: etagOf(version), updated: new Date().toISOString() }, version);
      this.store.saveEvent(source.id, bareCancelled(moving, version), version);
    }
    return json(this.store.event(destination.id, id));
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

  private busyBlocks(calendarId: string, window: TimeWindow): JsonObject[] {
    const spans = this.expandedEvents(calendarId, window, false, this.store.cursor())
      .filter((body) => body["transparency"] !== "transparent")
      .map((body) => ({ startMs: parseTime(body["start"]).ms, endMs: parseTime(body["end"]).ms }));
    const merged: { startMs: number; endMs: number }[] = [];
    for (const span of spans.sort((a, b) => a.startMs - b.startMs)) {
      const previous = merged.at(-1);
      if (previous !== undefined && span.startMs <= previous.endMs) previous.endMs = Math.max(previous.endMs, span.endMs);
      else merged.push({ ...span });
    }
    return merged.map((span) => ({ start: new Date(span.startMs).toISOString(), end: new Date(span.endMs).toISOString() }));
  }

  private freeBusy(call: Call): Response {
    const { timeMin, timeMax, items } = call.body;
    if (typeof timeMin !== "string" || typeof timeMax !== "string") throw badRequest("Missing timeMin or timeMax.", "required");
    const window = timeWindow(new URLSearchParams({ timeMin, timeMax }));
    const ids = (Array.isArray(items) ? items : []).flatMap((item) => (isRecord(item) && typeof item["id"] === "string" ? [item["id"]] : []));
    const calendars = Object.fromEntries(
      ids.map((id) => {
        const stored = this.store.calendar(id);
        return [id, stored === undefined ? { errors: [{ domain: "global", reason: "notFound" }], busy: [] } : { busy: this.busyBlocks(stored.id, window) }];
      }),
    );
    return json({ kind: "calendar#freeBusy", timeMin, timeMax, calendars, groups: {} });
  }

  private listAcl(call: Call): Response {
    const calendar = this.requireCalendar(param(call, "calendarId"));
    return json({ kind: "calendar#acl", etag: etagOf(this.store.cursor()), items: this.store.aclRules(calendar.id) });
  }

  private requireAclRule(call: Call): JsonObject {
    const calendar = this.requireCalendar(param(call, "calendarId"));
    const rule = this.store.aclRule(calendar.id, param(call, "ruleId"));
    if (rule === undefined) throw notFound();
    return rule;
  }

  private insertAclRule(call: Call): Response {
    const calendar = this.requireCalendar(param(call, "calendarId"));
    const { role, scope } = call.body;
    if (typeof role !== "string" || !ACL_ROLES.includes(role)) throw badRequest("Invalid role.");
    if (!isRecord(scope) || typeof scope["type"] !== "string" || !ACL_SCOPE_TYPES.includes(scope["type"])) throw badRequest("Invalid scope.");
    if (scope["type"] !== "default" && typeof scope["value"] !== "string") throw badRequest("Missing scope value.", "required");
    const id = scope["type"] === "default" ? "default" : `${scope["type"]}:${String(scope["value"])}`;
    if (this.store.aclRule(calendar.id, id) !== undefined) throw duplicate();
    const rule = { kind: "calendar#aclRule", etag: etagOf(this.store.bump()), id, scope, role };
    this.store.saveAclRule(calendar.id, rule);
    return json(rule);
  }

  private patchAclRule(call: Call): Response {
    const rule = this.requireAclRule(call);
    const role = call.body["role"] ?? rule["role"];
    if (typeof role !== "string" || !ACL_ROLES.includes(role)) throw badRequest("Invalid role.");
    const patched = { ...rule, role, etag: etagOf(this.store.bump()) };
    this.store.saveAclRule(this.requireCalendar(param(call, "calendarId")).id, patched);
    return json(patched);
  }

  private deleteAclRule(call: Call): Response {
    const rule = this.requireAclRule(call);
    this.store.deleteAclRule(this.requireCalendar(param(call, "calendarId")).id, String(rule["id"]));
    return empty();
  }
}
