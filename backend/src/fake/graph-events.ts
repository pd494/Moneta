import { wallToInstant } from "./google-recurrence";
import { isRecord, omit, pick, randomId, type JsonObject } from "./google-wire";
import { invalidRequest } from "./graph-wire";

const DAY_MS = 86_400_000;
const MAX_SCANNED_DAYS = 20_000;
const WEEKDAYS = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"];
const WRITABLE = [
  "subject",
  "body",
  "location",
  "isAllDay",
  "attendees",
  "categories",
  "showAs",
  "importance",
  "sensitivity",
  "isReminderOn",
  "reminderMinutesBeforeStart",
  "singleValueExtendedProperties",
];
const OCCURRENCE_ID = /^(.+)_(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})Z$/;

export interface Span {
  startMs: number;
  endMs: number;
}

export const newEventId = () => `AAMk${randomId(40)}`;

function utcTime(ms: number): JsonObject {
  return { dateTime: new Date(ms).toISOString().replace("Z", "0000"), timeZone: "UTC" };
}

function readInstant(value: unknown, name: string): { ms: number; zone: string } {
  if (!isRecord(value) || typeof value["dateTime"] !== "string" || typeof value["timeZone"] !== "string") {
    throw invalidRequest(`${name} must hold dateTime and timeZone.`, "ErrorInvalidProperty");
  }
  const zone = value["timeZone"];
  try {
    new Intl.DateTimeFormat("en-US", { timeZone: zone });
  } catch {
    throw invalidRequest("The time zone specified is invalid.", "ErrorInvalidTimeZone");
  }
  const wall = Date.parse(`${value["dateTime"].slice(0, 19)}Z`);
  if (Number.isNaN(wall)) throw invalidRequest(`${name}.dateTime is invalid.`, "ErrorInvalidProperty");
  return { ms: wallToInstant(wall, zone), zone };
}

export function spanOf(body: JsonObject): Span {
  const read = (field: string) => Date.parse(`${String((body[field] as JsonObject)["dateTime"]).slice(0, 19)}Z`);
  return { startMs: read("start"), endMs: read("end") };
}

export const overlaps = (span: Span, window: Span): boolean => span.startMs < window.endMs && span.endMs > window.startMs;

function checkedRecurrence(value: unknown): JsonObject {
  const pattern = isRecord(value) ? value["pattern"] : undefined;
  const range = isRecord(value) ? value["range"] : undefined;
  if (!isRecord(pattern) || !isRecord(range)) throw invalidRequest("recurrence needs a pattern and a range.", "ErrorInvalidRecurrence");
  const { type, interval, daysOfWeek } = pattern;
  if (type !== "daily" && type !== "weekly") throw invalidRequest("The fake supports daily and weekly patterns.", "ErrorInvalidRecurrence");
  if (!Number.isInteger(interval) || (interval as number) < 1) throw invalidRequest("pattern.interval must be a positive integer.", "ErrorInvalidRecurrence");
  if (type === "weekly" && (!Array.isArray(daysOfWeek) || daysOfWeek.length === 0 || !daysOfWeek.every((day) => WEEKDAYS.includes(String(day))))) {
    throw invalidRequest("weekly patterns need daysOfWeek.", "ErrorInvalidRecurrence");
  }
  const { type: rangeType, endDate, numberOfOccurrences } = range;
  const endOk = rangeType === "endDate" && typeof endDate === "string" && !Number.isNaN(Date.parse(endDate));
  const countOk = rangeType === "numbered" && Number.isInteger(numberOfOccurrences) && (numberOfOccurrences as number) > 0;
  if (rangeType !== "noEnd" && !endOk && !countOk) throw invalidRequest("range is invalid.", "ErrorInvalidRecurrence");
  return { pattern: pick(pattern, ["type", "interval", "daysOfWeek"]), range: pick(range, ["type", "startDate", "endDate", "numberOfOccurrences"]) };
}

export function newEventBody(id: string, owner: string, transactionId: string | null, now: string): JsonObject {
  return {
    id,
    createdDateTime: now,
    iCalUId: randomId(32),
    transactionId,
    type: "singleInstance",
    seriesMasterId: null,
    subject: "",
    body: { contentType: "text", content: "" },
    isAllDay: false,
    isCancelled: false,
    isOrganizer: true,
    showAs: "busy",
    importance: "normal",
    sensitivity: "normal",
    categories: [],
    attendees: [],
    location: { displayName: "" },
    recurrence: null,
    organizer: { emailAddress: { name: owner, address: owner } },
    webLink: `https://outlook.fake.moneta.test/calendar/item/${id}`,
  };
}

export function writeEvent(base: JsonObject, input: JsonObject): JsonObject {
  const merged: JsonObject = { ...base, ...pick(input, WRITABLE) };
  for (const field of ["start", "end"] as const) {
    if (input[field] === undefined) continue;
    const { ms, zone } = readInstant(input[field], field);
    merged[field] = utcTime(ms);
    merged[field === "start" ? "originalStartTimeZone" : "originalEndTimeZone"] = zone;
  }
  if (!isRecord(merged["start"]) || !isRecord(merged["end"])) throw invalidRequest("start and end are required.", "ErrorInvalidProperty");
  const { startMs, endMs } = spanOf(merged);
  if (endMs < startMs) throw invalidRequest("The end time must not be before the start time.", "ErrorInvalidProperty");
  if (input["recurrence"] === null) merged["recurrence"] = null;
  else if (input["recurrence"] !== undefined) merged["recurrence"] = checkedRecurrence(input["recurrence"]);
  if (merged["type"] === "singleInstance" || merged["type"] === "seriesMaster") merged["type"] = merged["recurrence"] === null ? "singleInstance" : "seriesMaster";
  const properties = merged["singleValueExtendedProperties"];
  const wellFormed = (property: unknown) => isRecord(property) && typeof property["id"] === "string" && typeof property["value"] === "string";
  if (properties !== undefined && (!Array.isArray(properties) || !properties.every(wellFormed))) {
    throw invalidRequest("singleValueExtendedProperties is invalid.", "ErrorInvalidProperty");
  }
  return merged;
}

function matchesDay(pattern: JsonObject, firstDay: number, day: number): boolean {
  const interval = pattern["interval"] as number;
  if (pattern["type"] === "daily") return (day - firstDay) % interval === 0;
  const weekStart = (value: number) => value - ((value + 4) % 7);
  const days = (pattern["daysOfWeek"] as string[]).map((name) => WEEKDAYS.indexOf(name));
  return ((weekStart(day) - weekStart(firstDay)) / 7) % interval === 0 && days.includes((day + 4) % 7);
}

export function occurrenceSpans(master: JsonObject, beforeMs: number): Span[] {
  const { pattern, range } = master["recurrence"] as { pattern: JsonObject; range: JsonObject };
  const { startMs, endMs } = spanOf(master);
  const firstDay = Math.floor(startMs / DAY_MS);
  const timeOfDay = startMs - firstDay * DAY_MS;
  const lastDay = range["type"] === "endDate" ? Math.floor(Date.parse(String(range["endDate"])) / DAY_MS) : Infinity;
  const limit = range["type"] === "numbered" ? Number(range["numberOfOccurrences"]) : Infinity;
  const spans: Span[] = [];
  for (let day = firstDay; day < firstDay + MAX_SCANNED_DAYS && day <= lastDay && spans.length < limit; day += 1) {
    const occurrenceStart = day * DAY_MS + timeOfDay;
    if (occurrenceStart >= beforeMs) break;
    if (matchesDay(pattern, firstDay, day)) spans.push({ startMs: occurrenceStart, endMs: occurrenceStart + (endMs - startMs) });
  }
  return spans;
}

export function occurrenceId(masterId: string, startMs: number): string {
  return `${masterId}_${new Date(startMs).toISOString().replace(/[-:]|\.\d{3}/g, "")}`;
}

export function parseOccurrenceId(id: string): { masterId: string; originalStartMs: number } | undefined {
  const match = OCCURRENCE_ID.exec(id);
  if (match === null) return undefined;
  const [, masterId, year, month, day, hour, minute, second] = match;
  return { masterId: masterId!, originalStartMs: Date.parse(`${year}-${month}-${day}T${hour}:${minute}:${second}Z`) };
}

export function occurrenceBody(master: JsonObject, span: Span): JsonObject {
  return {
    ...omit(master, ["singleValueExtendedProperties", "transactionId"]),
    id: occurrenceId(String(master["id"]), span.startMs),
    type: "occurrence",
    seriesMasterId: master["id"],
    recurrence: null,
    originalStart: new Date(span.startMs).toISOString().replace(".000Z", "Z"),
    start: utcTime(span.startMs),
    end: utcTime(span.endMs),
  };
}
