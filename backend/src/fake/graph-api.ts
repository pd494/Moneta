import { decodeBase64Url, encodeBase64Url } from "../base64url";
import { isRecord, omit, randomId, type JsonObject } from "./google-wire";
import { newEventBody, newEventId, occurrenceBody, occurrenceSpans, overlaps, parseOccurrenceId, spanOf, writeEvent, type Span } from "./graph-events";
import type { FakeSubscriptions, ChangeType, Notification, Touch } from "./graph-subscriptions";
import type { GraphStore, StoredEvent } from "./graph-store";
import { GraphError, errorResponse, invalidRequest, itemNotFound, syncStateNotFound } from "./graph-wire";

interface Call {
  params: Record<string, string>;
  query: URLSearchParams;
  body: JsonObject;
  request: Request;
  path: string;
}

interface Route {
  method: string;
  segments: string[];
  handler: (call: Call) => Response | Promise<Response>;
}

interface DeltaState extends Span {
  calendarId: string;
  since: number;
  upTo: number;
  offset: number;
}

interface Target {
  id: string;
  calendarId: string;
  masterId: string | undefined;
}

const DEFAULT_PAGE_SIZE = 100;
const BODY_METHODS = new Set(["POST", "PATCH"]);
const RESOURCE = /^\/?me\/calendars\/([^/]+)\/events$/;
const DEFAULT_RESOURCE = /^\/?me\/events$/;
const PAGE_SIZE_PREFERENCE = /odata\.maxpagesize=(\d+)/;
const EXPANDED_PROPERTY = /id eq '([^']+)'/g;

const json = (body: unknown, status = 200) => Response.json(body, { status });
const empty = () => new Response(null, { status: 204 });

function route(method: string, pattern: string, handler: Route["handler"]): Route {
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

const param = (call: Call, name: string): string => call.params[name] ?? "";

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
  if (!isRecord(parsed)) throw invalidRequest("Invalid JSON body.", "BadRequest");
  return parsed;
}

function renderEvent(body: JsonObject, query: URLSearchParams): JsonObject {
  const rest = omit(body, ["singleValueExtendedProperties"]);
  const expand = query.get("$expand") ?? "";
  const properties = Array.isArray(body["singleValueExtendedProperties"]) ? (body["singleValueExtendedProperties"] as JsonObject[]) : [];
  if (!expand.startsWith("singleValueExtendedProperties")) return rest;
  const wanted = [...expand.matchAll(EXPANDED_PROPERTY)].map((match) => match[1]);
  const kept = properties.filter((property) => wanted.length === 0 || wanted.includes(String(property["id"])));
  return kept.length === 0 ? rest : { ...rest, singleValueExtendedProperties: kept };
}

function readDeltaToken(token: string): DeltaState {
  const bytes = decodeBase64Url(token);
  const state: unknown = (() => {
    try {
      return bytes === null ? undefined : JSON.parse(new TextDecoder().decode(bytes));
    } catch {
      return undefined;
    }
  })();
  const numbers = isRecord(state) ? ["startMs", "endMs", "since", "upTo", "offset"].every((key) => Number.isInteger(state[key])) : false;
  if (!isRecord(state) || !numbers || typeof state["calendarId"] !== "string") throw syncStateNotFound();
  return state as unknown as DeltaState;
}

const writeDeltaToken = (state: DeltaState): string => encodeBase64Url(new TextEncoder().encode(JSON.stringify(state)));

export class GraphApi {
  private readonly routes: Route[];
  private touches: Touch[] = [];

  constructor(
    private readonly store: GraphStore,
    private readonly subscriptions: FakeSubscriptions,
    private readonly apiBase: string,
    private readonly fetcher: typeof fetch,
  ) {
    const events = "me/calendars/:calendarId/events";
    this.routes = [
      route("GET", "me/calendars", () => json({ "@odata.context": `${apiBase}/$metadata#me/calendars`, value: this.store.calendars() })),
      route("POST", "me/calendars", (call) => this.createCalendar(call)),
      route("GET", "me/calendars/:calendarId", (call) => json(this.requireCalendar(param(call, "calendarId")))),
      route("GET", events, (call) => this.listEvents(call)),
      route("POST", events, (call) => this.createEvent(call, param(call, "calendarId"))),
      route("POST", "me/events", (call) => this.createEvent(call, this.store.defaultCalendar())),
      route("GET", `${events}/:eventId`, (call) => this.getEvent(call)),
      route("GET", "me/events/:eventId", (call) => this.getEvent(call)),
      route("PATCH", `${events}/:eventId`, (call) => this.patchEvent(call)),
      route("PATCH", "me/events/:eventId", (call) => this.patchEvent(call)),
      route("DELETE", `${events}/:eventId`, (call) => this.deleteEvent(call)),
      route("DELETE", "me/events/:eventId", (call) => this.deleteEvent(call)),
      route("GET", "me/calendarView/delta", (call) => this.delta(call, this.store.defaultCalendar())),
      route("GET", "me/calendars/:calendarId/calendarView/delta", (call) => this.delta(call, this.requireCalendarId(param(call, "calendarId")))),
      route("POST", "subscriptions", async (call) => json(await this.subscriptions.create(call.body, this.calendarOfResource(call.body["resource"])), 201)),
      route("PATCH", "subscriptions/:subscriptionId", (call) => json(this.subscriptions.renew(param(call, "subscriptionId"), call.body))),
      route("DELETE", "subscriptions/:subscriptionId", (call) => {
        this.subscriptions.remove(param(call, "subscriptionId"));
        return empty();
      }),
    ];
  }

  seed(email: string): void {
    if (this.store.isSeeded()) return;
    const id = `AAMk${randomId(40)}`;
    this.store.seed(email, id);
    this.store.saveCalendar(this.calendarBody(id, "Calendar", true));
  }

  async handle(request: Request, path: string): Promise<Response> {
    try {
      const segments = path.split("/").map(decodeURIComponent);
      for (const candidate of this.routes) {
        const params = matchRoute(candidate, request.method, segments);
        if (params === undefined) continue;
        const body = BODY_METHODS.has(request.method) ? await readBody(request) : {};
        return await candidate.handler({ params, query: new URL(request.url).searchParams, body, request, path });
      }
      throw itemNotFound();
    } catch (error) {
      if (error instanceof GraphError) return errorResponse(error);
      throw error;
    }
  }

  flush(): Promise<unknown> {
    const touched = this.touches;
    this.touches = [];
    const notifications: Notification[] = this.subscriptions.notificationsFor(touched);
    return Promise.allSettled(
      notifications.map(({ address, body }) => this.fetcher(address, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) })),
    );
  }

  private calendarBody(id: string, name: string, isDefault: boolean): JsonObject {
    const owner = this.store.owner();
    return {
      id,
      name,
      color: "auto",
      hexColor: "",
      isDefaultCalendar: isDefault,
      changeKey: randomId(12),
      canShare: true,
      canViewPrivateItems: true,
      canEdit: true,
      isRemovable: !isDefault,
      owner: { name: owner, address: owner },
    };
  }

  private createCalendar(call: Call): Response {
    const { name } = call.body;
    if (typeof name !== "string" || name === "") throw invalidRequest("name is required.", "ErrorInvalidProperty");
    const calendar = this.calendarBody(`AAMk${randomId(40)}`, name, false);
    this.store.saveCalendar(calendar);
    return json(calendar, 201);
  }

  private requireCalendar(id: string): JsonObject {
    const calendar = this.store.calendar(id);
    if (calendar === undefined) throw itemNotFound();
    return calendar;
  }

  private requireCalendarId(id: string): string {
    return String(this.requireCalendar(id)["id"]);
  }

  private calendarOfResource(resource: unknown): string {
    const text = typeof resource === "string" ? resource : "";
    const named = RESOURCE.exec(text)?.[1];
    if (named !== undefined) return this.requireCalendarId(named);
    if (DEFAULT_RESOURCE.test(text)) return this.store.defaultCalendar();
    throw invalidRequest("The resource is not supported by the fake.", "ValidationError");
  }

  private listEvents(call: Call): Response {
    const calendarId = this.requireCalendarId(param(call, "calendarId"));
    const rows = this.store.eventsChanged(calendarId, 0, this.store.cursor()).filter((row) => !row.deleted && row.masterId === undefined);
    return json({ "@odata.context": `${this.apiBase}/$metadata#me/calendars('${calendarId}')/events`, value: rows.map((row) => renderEvent(row.body, call.query)) });
  }

  private resolve(id: string): StoredEvent {
    const stored = this.store.event(id);
    if (stored !== undefined) {
      if (stored.deleted) throw itemNotFound();
      return stored;
    }
    const parsed = parseOccurrenceId(id);
    const master = parsed === undefined ? undefined : this.store.event(parsed.masterId);
    if (parsed === undefined || master === undefined || master.deleted || master.body["type"] !== "seriesMaster") throw itemNotFound();
    const span = occurrenceSpans(master.body, parsed.originalStartMs + 1).find((candidate) => candidate.startMs === parsed.originalStartMs);
    if (span === undefined) throw itemNotFound();
    return { id, calendarId: master.calendarId, body: occurrenceBody(master.body, span), version: master.version, deleted: false, masterId: master.id };
  }

  private resolveIn(call: Call): StoredEvent {
    const stored = this.resolve(param(call, "eventId"));
    const calendar = call.params["calendarId"];
    if (calendar !== undefined && calendar !== stored.calendarId) throw itemNotFound();
    return stored;
  }

  private commit(target: Target, body: JsonObject, changeType: ChangeType): StoredEvent {
    const version = this.store.bump();
    const stamped = { ...body, changeKey: String(version), "@odata.etag": `W/"${version}"`, lastModifiedDateTime: new Date().toISOString() };
    const stored = { ...target, body: stamped, version, deleted: changeType === "deleted" };
    this.store.saveEvent(stored);
    this.touches.push({ calendarId: target.calendarId, eventId: target.id, changeType });
    return stored;
  }

  private createEvent(call: Call, calendarId: string): Response {
    const resolvedCalendar = this.requireCalendarId(calendarId);
    const transactionId = call.body["transactionId"];
    if (transactionId !== undefined && typeof transactionId !== "string") throw invalidRequest("transactionId must be a string.", "ErrorInvalidProperty");
    const existing = transactionId === undefined ? undefined : this.store.eventByTransaction(transactionId);
    if (existing !== undefined) return json(renderEvent(existing.body, call.query), 201);
    const id = newEventId();
    const body = writeEvent(newEventBody(id, this.store.owner(), transactionId ?? null, new Date().toISOString()), call.body);
    const stored = this.commit({ id, calendarId: resolvedCalendar, masterId: undefined }, body, "created");
    return json(renderEvent(stored.body, call.query), 201);
  }

  private getEvent(call: Call): Response {
    return json(renderEvent(this.resolveIn(call).body, call.query));
  }

  private patchEvent(call: Call): Response {
    const current = this.resolveIn(call);
    const becomesException = current.masterId !== undefined && this.store.event(current.id) === undefined;
    const body = writeEvent(becomesException ? { ...current.body, type: "exception" } : current.body, call.body);
    return json(renderEvent(this.commit(current, body, "updated").body, call.query));
  }

  private deleteEvent(call: Call): Response {
    const current = this.resolveIn(call);
    if (current.body["type"] === "seriesMaster") {
      for (const exception of this.store.exceptionsOf(current.id)) this.commit(exception, exception.body, "deleted");
    }
    this.commit(current, current.body, "deleted");
    return empty();
  }

  private deltaState(call: Call, calendarId: string): DeltaState {
    const skip = call.query.get("$skiptoken");
    if (skip !== null) return readDeltaToken(skip);
    const delta = call.query.get("$deltatoken");
    if (delta !== null) return { ...readDeltaToken(delta), upTo: this.store.cursor(), offset: 0 };
    const startMs = Date.parse(call.query.get("startDateTime") ?? "");
    const endMs = Date.parse(call.query.get("endDateTime") ?? "");
    if (Number.isNaN(startMs) || Number.isNaN(endMs) || startMs >= endMs) {
      throw invalidRequest("startDateTime and endDateTime must form a valid range.", "ErrorInvalidParameter");
    }
    return { calendarId, startMs, endMs, since: 0, upTo: this.store.cursor(), offset: 0 };
  }

  private deltaItems(state: DeltaState): JsonObject[] {
    return this.store.eventsChanged(state.calendarId, state.since, state.upTo).flatMap((row): JsonObject[] => {
      if (row.deleted) return state.since > 0 ? [{ id: row.id, "@removed": { reason: "deleted" } }] : [];
      if (row.body["type"] !== "seriesMaster") return overlaps(spanOf(row.body), state) ? [omit(row.body, ["singleValueExtendedProperties"])] : [];
      return occurrenceSpans(row.body, state.endMs)
        .filter((span) => span.endMs > state.startMs)
        .map((span) => occurrenceBody(row.body, span))
        .filter((occurrence) => this.store.event(String(occurrence["id"])) === undefined);
    });
  }

  private delta(call: Call, calendarId: string): Response {
    const state = this.deltaState(call, calendarId);
    const pageSize = Number(PAGE_SIZE_PREFERENCE.exec(call.request.headers.get("prefer") ?? "")?.[1] ?? DEFAULT_PAGE_SIZE);
    const items = this.deltaItems(state);
    const next = state.offset + pageSize;
    const link = `${this.apiBase}/${call.path}`;
    const tail =
      next < items.length
        ? { "@odata.nextLink": `${link}?$skiptoken=${writeDeltaToken({ ...state, offset: next })}` }
        : { "@odata.deltaLink": `${link}?$deltatoken=${writeDeltaToken({ ...state, since: state.upTo, offset: 0 })}` };
    return json({ "@odata.context": `${this.apiBase}/$metadata#Collection(event)`, value: items.slice(state.offset, next), ...tail });
  }
}
