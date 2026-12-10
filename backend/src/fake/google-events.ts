import { parseRule, parseTime } from "./google-recurrence";
import { badRequest, isRecord, omit, pick, type JsonObject } from "./google-wire";

const READ_ONLY_FIELDS = ["kind", "etag", "htmlLink", "created", "updated", "creator", "organizer", "recurringEventId", "originalStartTime", "id"];
const PRESERVED_FIELDS = ["kind", "id", "htmlLink", "created", "creator", "organizer", "iCalUID", "eventType", "recurringEventId", "originalStartTime"];
const REPLACED_FIELDS = new Set(["start", "end", "recurrence", "attendees", "attachments", "reminders"]);
const EVENT_STATUSES = ["confirmed", "tentative", "cancelled"];

export interface CalendarIdentity {
  id: string;
  email: string;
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
}

function compose(kept: JsonObject, input: JsonObject): JsonObject {
  const merged = mergePatch(kept, omit(input, READ_ONLY_FIELDS));
  validate(merged);
  return merged;
}

export function newEvent(id: string, calendar: CalendarIdentity, input: JsonObject, now: string): JsonObject {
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
  return compose(defaults, input);
}

export function patchEvent(existing: JsonObject, input: JsonObject): JsonObject {
  return compose(existing, input);
}

export function replaceEvent(existing: JsonObject, input: JsonObject): JsonObject {
  return compose({ ...pick(existing, PRESERVED_FIELDS), status: "confirmed", reminders: { useDefault: true } }, input);
}
