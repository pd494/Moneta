import { badRequest, isRecord, omit, type JsonObject } from "./google-wire";

const DAY_MS = 86_400_000;
const HOUR_MS = 3_600_000;
const MAX_OCCURRENCES = 730;
const MAX_SCANNED_DAYS = 20_000;
const WEEKDAY_CODES = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"];
const FREQUENCIES = ["DAILY", "WEEKLY", "MONTHLY", "YEARLY"] as const;
const OFFSET_SUFFIX = /(Z|[+-]\d\d:?\d\d)$/i;

type Frequency = (typeof FREQUENCIES)[number];

interface Rule {
  frequency: Frequency;
  interval: number;
  weekdays: number[];
  count: number | undefined;
  untilMs: number | undefined;
}

interface Series {
  zone: string;
  zoned: boolean;
  allDay: boolean;
  startWall: number;
  durationMs: number;
  rule: Rule;
}

export interface Occurrence {
  id: string;
  start: JsonObject;
  end: JsonObject;
  startMs: number;
  endMs: number;
}

export interface TimeWindow {
  minMs: number | undefined;
  maxMs: number | undefined;
}

const formatters = new Map<string, Intl.DateTimeFormat>();

function offsetMs(zone: string, instantMs: number): number {
  let formatter = formatters.get(zone);
  if (formatter === undefined) {
    formatter = new Intl.DateTimeFormat("en-US", {
      timeZone: zone,
      hourCycle: "h23",
      year: "numeric",
      month: "numeric",
      day: "numeric",
      hour: "numeric",
      minute: "numeric",
      second: "numeric",
    });
    formatters.set(zone, formatter);
  }
  const fields = Object.fromEntries(formatter.formatToParts(new Date(instantMs)).map((part) => [part.type, Number(part.value)]));
  const wall = Date.UTC(fields["year"]!, fields["month"]! - 1, fields["day"]!, fields["hour"]!, fields["minute"]!, fields["second"]!);
  return wall - Math.floor(instantMs / 1000) * 1000;
}

export function wallToInstant(wallMs: number, zone: string): number {
  const guess = wallMs - offsetMs(zone, wallMs);
  return wallMs - offsetMs(zone, guess);
}

function checkedZone(timeZone: unknown): string {
  if (timeZone === undefined) return "UTC";
  try {
    if (typeof timeZone === "string") {
      offsetMs(timeZone, 0);
      return timeZone;
    }
  } catch {
    throw badRequest("Invalid time zone definition.");
  }
  throw badRequest("Invalid time zone definition.");
}

export function parseTime(value: unknown): { ms: number; allDay: boolean } {
  if (!isRecord(value)) throw badRequest("Missing time.", "required");
  const { date, dateTime, timeZone } = value;
  if (typeof date === "string" && dateTime === undefined) {
    const ms = /^\d{4}-\d{2}-\d{2}$/.test(date) ? Date.parse(`${date}T00:00:00Z`) : Number.NaN;
    if (Number.isNaN(ms)) throw badRequest("Invalid value for: date");
    return { ms, allDay: true };
  }
  if (typeof dateTime === "string" && date === undefined) {
    const zone = checkedZone(timeZone);
    const ms = OFFSET_SUFFIX.test(dateTime) ? Date.parse(dateTime) : wallToInstant(Date.parse(`${dateTime}Z`), zone);
    if (Number.isNaN(ms)) throw badRequest("Invalid value for: dateTime");
    return { ms, allDay: false };
  }
  throw badRequest("Set exactly one of date or dateTime.");
}

export function eventSpan(body: JsonObject): { startMs: number; endMs: number } | undefined {
  if (!isRecord(body["start"]) || !isRecord(body["end"])) return undefined;
  const startMs = parseTime(body["start"]).ms;
  return { startMs, endMs: body["recurrence"] === undefined ? parseTime(body["end"]).ms : Number.POSITIVE_INFINITY };
}

export function overlaps(span: { startMs: number; endMs: number }, window: TimeWindow): boolean {
  return (window.minMs === undefined || span.endMs > window.minMs) && (window.maxMs === undefined || span.startMs < window.maxMs);
}

function parseUntil(text: string): number {
  const match = /^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})Z?)?$/.exec(text);
  if (match === null) throw badRequest("Invalid recurrence rule.");
  const [year, month, day, hour, minute, second] = match.slice(1).map((part) => (part === undefined ? undefined : Number(part)));
  const midnight = Date.UTC(year!, month! - 1, day!);
  return hour === undefined ? midnight + DAY_MS - 1 : midnight + hour * HOUR_MS + minute! * 60_000 + second! * 1000;
}

function positiveInteger(text: string): number {
  const value = Number(text);
  if (!Number.isInteger(value) || value < 1) throw badRequest("Invalid recurrence rule.");
  return value;
}

export function parseRule(recurrence: unknown): Rule | undefined {
  if (recurrence === undefined) return undefined;
  const lines = Array.isArray(recurrence) ? recurrence.filter((line): line is string => typeof line === "string") : [];
  if (!Array.isArray(recurrence) || lines.length !== recurrence.length) throw badRequest("Invalid recurrence rule.");
  const line = lines.find((candidate) => candidate.startsWith("RRULE:"));
  if (line === undefined) return undefined;
  const parts = new Map(line.slice("RRULE:".length).split(";").map((part) => part.split("=") as [string, string]));
  const frequency = FREQUENCIES.find((candidate) => candidate === parts.get("FREQ"));
  if (frequency === undefined) throw badRequest("Invalid recurrence rule.");
  if (parts.has("COUNT") && parts.has("UNTIL")) throw badRequest("COUNT and UNTIL must not both appear in one rule.");
  const weekdays = (parts.get("BYDAY")?.split(",") ?? []).map((day) => WEEKDAY_CODES.indexOf(day.slice(-2)));
  if (weekdays.includes(-1)) throw badRequest("Invalid recurrence rule.");
  const count = parts.get("COUNT");
  const until = parts.get("UNTIL");
  return {
    frequency,
    interval: positiveInteger(parts.get("INTERVAL") ?? "1"),
    weekdays,
    count: count === undefined ? undefined : positiveInteger(count),
    untilMs: until === undefined ? undefined : parseUntil(until),
  };
}

function* wallStarts(startWall: number, rule: Rule): Generator<number> {
  const startDay = Math.floor(startWall / DAY_MS) * DAY_MS;
  const timeOfDay = startWall - startDay;
  const weekdayOf = (day: number) => new Date(day).getUTCDay();
  if (rule.frequency === "DAILY") {
    for (let step = 0; step < MAX_SCANNED_DAYS; step++) {
      const day = startDay + step * rule.interval * DAY_MS;
      if (rule.weekdays.length === 0 || rule.weekdays.includes(weekdayOf(day))) yield day + timeOfDay;
    }
    return;
  }
  if (rule.frequency === "WEEKLY") {
    const mondayBased = (rule.weekdays.length === 0 ? [weekdayOf(startDay)] : rule.weekdays).map((day) => (day + 6) % 7).sort((a, b) => a - b);
    const weekStart = startDay - ((weekdayOf(startDay) + 6) % 7) * DAY_MS;
    for (let week = 0; week < MAX_SCANNED_DAYS; week++) {
      for (const offset of mondayBased) {
        const day = weekStart + (week * rule.interval * 7 + offset) * DAY_MS;
        if (day >= startDay) yield day + timeOfDay;
      }
    }
    return;
  }
  const monthsPerStep = rule.frequency === "YEARLY" ? 12 : 1;
  const start = new Date(startWall);
  for (let step = 0; step < MAX_SCANNED_DAYS; step++) {
    const candidate = new Date(startWall);
    candidate.setUTCMonth(start.getUTCMonth() + step * rule.interval * monthsPerStep);
    if (candidate.getUTCDate() === start.getUTCDate()) yield candidate.getTime();
  }
}

function seriesOf(master: JsonObject): Series | undefined {
  const rule = parseRule(master["recurrence"]);
  if (rule === undefined) return undefined;
  const start = parseTime(master["start"]);
  const end = parseTime(master["end"]);
  const timeZone = isRecord(master["start"]) ? master["start"]["timeZone"] : undefined;
  const zone = start.allDay ? "UTC" : checkedZone(timeZone);
  return {
    zone,
    zoned: timeZone !== undefined,
    allDay: start.allDay,
    startWall: start.ms + offsetMs(zone, start.ms),
    durationMs: end.ms - start.ms,
    rule,
  };
}

function wireTime(ms: number, series: Series): JsonObject {
  if (series.allDay) return { date: new Date(ms).toISOString().slice(0, 10) };
  const offset = offsetMs(series.zone, ms);
  const minutes = Math.abs(offset) / 60_000;
  const clock = `${String(Math.floor(minutes / 60)).padStart(2, "0")}:${String(minutes % 60).padStart(2, "0")}`;
  const dateTime = `${new Date(ms + offset).toISOString().slice(0, 19)}${offset === 0 ? "Z" : `${offset < 0 ? "-" : "+"}${clock}`}`;
  return series.zoned ? { dateTime, timeZone: series.zone } : { dateTime };
}

export function occurrenceId(masterId: unknown, startMs: number, allDay: boolean): string {
  const compact = new Date(startMs).toISOString().replace(/[-:]/g, "").replace(/\.\d{3}/, "");
  return `${String(masterId)}_${allDay ? compact.slice(0, 8) : compact}`;
}

export function expand(master: JsonObject): Occurrence[] {
  const series = seriesOf(master);
  if (series === undefined) return [];
  const limit = Math.min(series.rule.count ?? MAX_OCCURRENCES, MAX_OCCURRENCES);
  const occurrences: Occurrence[] = [];
  for (const wall of wallStarts(series.startWall, series.rule)) {
    const startMs = series.allDay ? wall : wallToInstant(wall, series.zone);
    if (occurrences.length >= limit || (series.rule.untilMs !== undefined && startMs > series.rule.untilMs)) break;
    const endMs = startMs + series.durationMs;
    occurrences.push({
      id: occurrenceId(master["id"], startMs, series.allDay),
      start: wireTime(startMs, series),
      end: wireTime(endMs, series),
      startMs,
      endMs,
    });
  }
  return occurrences;
}

export function instanceBody(master: JsonObject, occurrence: Occurrence): JsonObject {
  return {
    ...omit(master, ["recurrence"]),
    id: occurrence.id,
    recurringEventId: master["id"],
    originalStartTime: occurrence.start,
    start: occurrence.start,
    end: occurrence.end,
  };
}
