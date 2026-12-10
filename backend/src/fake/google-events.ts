import { EVENT_COLOR_IDS } from "./google-reference";
import { parseRule, parseTime } from "./google-recurrence";
import { badRequest, isRecord, omit, pick, type JsonObject } from "./google-wire";

const MAX_REMINDER_OVERRIDES = 5;
const MAX_REMINDER_MINUTES = 40_320;
const MAX_ATTACHMENTS = 25;
const READ_ONLY_FIELDS = ["kind", "etag", "htmlLink", "created", "updated", "creator", "organizer", "recurringEventId", "originalStartTime", "id"];
const PRESERVED_FIELDS = ["kind", "id", "htmlLink", "created", "creator", "organizer", "iCalUID", "eventType", "recurringEventId", "originalStartTime"];
const REPLACED_FIELDS = new Set(["start", "end", "recurrence", "attendees", "attachments", "reminders"]);
const EVENT_STATUSES = ["confirmed", "tentative", "cancelled"];
const MEET_ICON = "https://fonts.gstatic.com/s/i/productlogos/meet_2020q4/v6/web-512dp/logo_meet_2020q4_color_2x_web_512dp.png";

export interface WriteOptions {
  supportsAttachments: boolean;
  conferenceDataVersion: 0 | 1;
  eventLabelVersion: 0 | 1;
}

export interface CalendarIdentity {
  id: string;
  email: string;
}

function version(query: URLSearchParams, name: string): 0 | 1 {
  const value = query.get(name);
  if (value === null || value === "0") return 0;
  if (value === "1") return 1;
  throw badRequest(`Invalid value for: ${name}`);
}

export function writeOptions(query: URLSearchParams): WriteOptions {
  return {
    supportsAttachments: query.get("supportsAttachments") === "true",
    conferenceDataVersion: version(query, "conferenceDataVersion"),
    eventLabelVersion: version(query, "eventLabelVersion"),
  };
}

function ignoredFields(options: WriteOptions): string[] {
  return [
    ...(options.supportsAttachments ? [] : ["attachments"]),
    ...(options.conferenceDataVersion === 1 ? [] : ["conferenceData"]),
    ...(options.eventLabelVersion === 1 ? ["colorId"] : ["eventLabelId"]),
  ];
}

function mergePatch(target: JsonObject, patch: JsonObject): JsonObject {
  const result = { ...target };
  for (const [key, value] of Object.entries(patch)) {
    const current = result[key];
    if (value === null) delete result[key];
    else if (isRecord(value) && isRecord(current) && !REPLACED_FIELDS.has(key)) result[key] = mergePatch(current, value);
    else result[key] = value;
  }
  return result;
}

function meetCode(): string {
  const letters = Array.from(crypto.getRandomValues(new Uint8Array(10)), (byte) => String.fromCharCode(97 + (byte % 26)));
  return `${letters.slice(0, 3).join("")}-${letters.slice(3, 7).join("")}-${letters.slice(7).join("")}`;
}

function createMeet(request: JsonObject): JsonObject {
  const solution = isRecord(request["conferenceSolutionKey"]) ? request["conferenceSolutionKey"]["type"] : "hangoutsMeet";
  if (solution !== "hangoutsMeet") throw badRequest("Invalid conference type value.");
  const code = meetCode();
  return {
    createRequest: { requestId: request["requestId"], conferenceSolutionKey: { type: "hangoutsMeet" }, status: { statusCode: "success" } },
    conferenceSolution: { key: { type: "hangoutsMeet" }, name: "Google Meet", iconUri: MEET_ICON },
    entryPoints: [{ entryPointType: "video", uri: `https://meet.google.com/${code}`, label: `meet.google.com/${code}` }],
    conferenceId: code,
  };
}

function resolveConference(requested: unknown, existing: unknown): unknown {
  if (!isRecord(requested) || !isRecord(requested["createRequest"])) return requested;
  const request = requested["createRequest"];
  const alreadyCreated = isRecord(existing) && isRecord(existing["createRequest"]) && existing["createRequest"]["requestId"] === request["requestId"];
  return alreadyCreated ? existing : createMeet(request);
}

function validate(body: JsonObject): void {
  if (body["start"] === undefined) throw badRequest("Missing start time.", "required");
  if (body["end"] === undefined) throw badRequest("Missing end time.", "required");
  const start = parseTime(body["start"]);
  const end = parseTime(body["end"]);
  if (start.allDay !== end.allDay) throw badRequest("Start and end times must both be dates or both be date-times.");
  if (end.ms < start.ms || (start.allDay && end.ms === start.ms)) throw badRequest("The specified time range is empty.", "timeRangeEmpty");
  if (parseRule(body["recurrence"]) !== undefined && !start.allDay) {
    for (const side of [body["start"], body["end"]]) {
      if (!isRecord(side) || typeof side["timeZone"] !== "string") throw badRequest("Missing time zone definition for recurring event.", "required");
    }
  }
  if (body["status"] !== undefined && !EVENT_STATUSES.includes(String(body["status"]))) throw badRequest("Invalid value for: status");
  if (body["colorId"] !== undefined && !EVENT_COLOR_IDS.has(String(body["colorId"]))) throw badRequest("Invalid colorId value.");
  validateReminders(body["reminders"]);
  if (body["attachments"] !== undefined && (!Array.isArray(body["attachments"]) || body["attachments"].length > MAX_ATTACHMENTS)) {
    throw badRequest(`An event can have at most ${MAX_ATTACHMENTS} attachments.`);
  }
}

function validateReminders(reminders: unknown): void {
  if (!isRecord(reminders) || reminders["overrides"] === undefined) return;
  const overrides = reminders["overrides"];
  if (!Array.isArray(overrides) || overrides.length > MAX_REMINDER_OVERRIDES) {
    throw badRequest(`An event can have at most ${MAX_REMINDER_OVERRIDES} reminder overrides.`);
  }
  for (const override of overrides) {
    const valid =
      isRecord(override) &&
      (override["method"] === "email" || override["method"] === "popup") &&
      Number.isInteger(override["minutes"]) &&
      (override["minutes"] as number) >= 0 &&
      (override["minutes"] as number) <= MAX_REMINDER_MINUTES;
    if (!valid) throw badRequest(`Reminder minutes must be between 0 and ${MAX_REMINDER_MINUTES}.`);
  }
}

function compose(kept: JsonObject, input: JsonObject, options: WriteOptions, existing: JsonObject | undefined): JsonObject {
  const merged = mergePatch(kept, omit(input, [...READ_ONLY_FIELDS, ...ignoredFields(options)]));
  if (options.conferenceDataVersion === 1 && input["conferenceData"] !== undefined) {
    merged["conferenceData"] = resolveConference(input["conferenceData"], existing?.["conferenceData"]);
  }
  if (merged["eventLabelId"] === "") delete merged["eventLabelId"];
  validate(merged);
  return merged;
}

export function newEvent(id: string, calendar: CalendarIdentity, input: JsonObject, options: WriteOptions, now: string): JsonObject {
  const defaults: JsonObject = {
    kind: "calendar#event",
    id,
    status: "confirmed",
    htmlLink: `https://www.google.com/calendar/event?eid=${id}`,
    created: now,
    creator: { email: calendar.email, self: true },
    organizer: { email: calendar.id, self: true },
    iCalUID: `${id}@google.com`,
    eventType: "default",
    reminders: { useDefault: true },
  };
  return compose(defaults, input, options, undefined);
}

export function patchEvent(existing: JsonObject, input: JsonObject, options: WriteOptions): JsonObject {
  return compose(existing, input, options, existing);
}

export function replaceEvent(existing: JsonObject, input: JsonObject, options: WriteOptions): JsonObject {
  const kept = { ...pick(existing, [...PRESERVED_FIELDS, ...ignoredFields(options)]), status: "confirmed", reminders: { useDefault: true } };
  return compose(kept, input, options, existing);
}
