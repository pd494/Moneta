import type { JsonObject } from "./google-wire";

const EVENT_COLORS = ["#a4bdfc", "#7ae7bf", "#dbadff", "#ff887c", "#fbd75b", "#ffb878", "#46d6db", "#e1e1e1", "#5484ed", "#51b749", "#dc2127"];

const CALENDAR_COLORS = [
  "#ac725e", "#d06b64", "#f83a22", "#fa573c", "#ff7537", "#ffad46", "#42d692", "#16a765", "#7bd148", "#b3dc6c", "#fbe983", "#fad165",
  "#92e1c0", "#9fe1e7", "#9fc6e7", "#4986e7", "#9a9cff", "#b99aff", "#c2c2c2", "#cabdbf", "#cca6ac", "#f691b2", "#cd74e6", "#a47ae2",
];

function palette(backgrounds: readonly string[]): JsonObject {
  return Object.fromEntries(backgrounds.map((background, index) => [String(index + 1), { background, foreground: "#1d1d1d" }]));
}

export const COLORS = {
  kind: "calendar#colors",
  updated: "2026-01-01T00:00:00.000Z",
  calendar: palette(CALENDAR_COLORS),
  event: palette(EVENT_COLORS),
};

export const EVENT_COLOR_IDS: ReadonlySet<string> = new Set(Object.keys(COLORS.event));
export const DEFAULT_CALENDAR_COLOR_ID = "14";

export const SETTINGS: Readonly<Record<string, string>> = {
  autoAddHangouts: "false",
  dateFieldOrder: "MDY",
  defaultEventLength: "60",
  format24HourTime: "false",
  hideInvitations: "false",
  hideWeekends: "false",
  locale: "en",
  remindOnRespondedEventsOnly: "false",
  showDeclinedEvents: "true",
  timezone: "Etc/GMT",
  useKeyboardShortcuts: "true",
  weekStart: "0",
};
