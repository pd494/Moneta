import { z } from "zod";
import type { Patch } from "../core/protocol";
import type { UserDO } from "../core/user-durable-object";
import { McpTools, type Tool } from "./mcp-tools";

const WEEKDAYS = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"] as const;

function isZone(id: string): boolean {
  try {
    Temporal.Now.instant().toZonedDateTimeISO(id);
    return true;
  } catch {
    return false;
  }
}

const ShownEvents = z.object({ declined: z.boolean(), unanswered: z.boolean(), fromGmail: z.boolean() });
const DynamicIsland = z.object({
  kind: z.enum(["all", "calls", "none"]).describe("Every event, only events with a call, or nothing."),
  minutesBefore: z.int().min(0).max(60),
  showsTitle: z.boolean(),
  tapJoins: z.boolean().describe("A tap opens the call instead of the event."),
  hidden: z.array(z.string()).describe("The ids of the calendars to leave out."),
});
const Values = z.object({
  defaultCalendar: z.string().nullable().describe("The id of the calendar for new events in the app. null in the answer means the main calendar."),
  firstDayOfWeek: z.enum(WEEKDAYS),
  secondTimeZone: z.string().refine(isZone, "not an IANA time zone").nullable(),
  customViewDays: z.int().min(2).max(6),
  weekends: z.boolean(),
  weekNumbers: z.boolean(),
  secondCalendarSystem: z.enum(["none", "chinese", "hebrew", "islamic", "indian", "persian"]),
  fadePastEvents: z.boolean(),
  largerShortEvents: z.boolean(),
  finishedTodosOnCalendar: z.boolean(),
  shownEvents: ShownEvents,
  newEventMinutes: z.int().min(5).max(1440),
  endEventsEarly: z.boolean().describe("New events in the app end 5 or 10 minutes early."),
  addMeetWithGuests: z.boolean(),
  guestsCanModify: z.boolean(),
  guestsCanInviteOthers: z.boolean(),
  guestsCanSeeOtherGuests: z.boolean(),
  groupTodosByDate: z.boolean().describe("The All tab sorts to-dos by their due date first."),
  dynamicIsland: DynamicIsland,
});
const Changes = Values.partial().extend({
  defaultCalendar: z.string().optional().describe("The id of a writable calendar for new events in the app."),
  shownEvents: ShownEvents.partial().optional(),
  dynamicIsland: DynamicIsland.partial().optional(),
});

type Values = z.infer<typeof Values>;
type Name = keyof Values;

const KEYS: Record<Name, string> = {
  defaultCalendar: "defaultCalendar",
  firstDayOfWeek: "weekStart",
  secondTimeZone: "secondZone",
  customViewDays: "customDays",
  weekends: "weekends",
  weekNumbers: "weekNumbers",
  secondCalendarSystem: "otherCalendar",
  fadePastEvents: "fadesPast",
  largerShortEvents: "roomyShortEvents",
  finishedTodosOnCalendar: "finishedTodos",
  shownEvents: "events",
  newEventMinutes: "eventMinutes",
  endEventsEarly: "endsEarly",
  addMeetWithGuests: "addsMeet",
  guestsCanModify: "guestsCanChange",
  guestsCanInviteOthers: "guestsCanInvite",
  guestsCanSeeOtherGuests: "guestsCanSeeOthers",
  groupTodosByDate: "todosByDate",
  dynamicIsland: "live",
};
const NAMES = Object.keys(KEYS) as Name[];
const USUAL: Values = {
  defaultCalendar: null,
  firstDayOfWeek: "monday",
  secondTimeZone: null,
  customViewDays: 3,
  weekends: true,
  weekNumbers: false,
  secondCalendarSystem: "none",
  fadePastEvents: true,
  largerShortEvents: false,
  finishedTodosOnCalendar: true,
  shownEvents: { declined: true, unanswered: true, fromGmail: true },
  newEventMinutes: 60,
  endEventsEarly: false,
  addMeetWithGuests: false,
  guestsCanModify: false,
  guestsCanInviteOthers: true,
  guestsCanSeeOtherGuests: true,
  groupTodosByDate: true,
  dynamicIsland: { kind: "all", minutesBefore: 15, showsTitle: false, tapJoins: false, hidden: [] },
};

function encoded(name: Name, value: unknown): string {
  if (name === "defaultCalendar") return String(value);
  if (name === "firstDayOfWeek") return String(WEEKDAYS.findIndex((day) => day === value) + 1);
  return JSON.stringify(value);
}

function decoded(name: Name, text: string): unknown {
  if (name === "defaultCalendar") return text;
  if (name === "firstDayOfWeek") return WEEKDAYS[Number(text) - 1];
  try {
    return JSON.parse(text);
  } catch {
    return undefined;
  }
}

export class Settings {
  readonly tools: Tool[] = [
    McpTools.tool({
      name: "list_settings",
      title: "List settings",
      description: "Lists the app's settings that the user's devices share. The theme, the alerts and the time zone belong to each phone and are not here.",
      input: z.object({}),
      annotations: { readOnlyHint: true },
      run: async () => this.all(),
    }),
    McpTools.tool({
      name: "update_settings",
      title: "Update settings",
      description: "Changes only the given settings of the app. guestsCanModify true also turns on the two other guest settings.",
      input: Changes,
      annotations: { destructiveHint: true },
      run: async (input) => this.update(input),
    }),
  ];

  constructor(private readonly user: UserDO) {}

  all(): Values {
    const saved = new Map(this.user.records.live("setting").flatMap(({ id, body }) => ("value" in body && body.value !== undefined ? [[id, body.value] as const] : [])));
    const read = NAMES.flatMap((name) => {
      const text = saved.get(KEYS[name]);
      const value = Values.shape[name].safeParse(text === undefined ? undefined : decoded(name, text));
      return value.success ? [[name, value.data]] : [];
    });
    return { ...USUAL, ...Object.fromEntries(read) };
  }

  private update(changes: z.output<typeof Changes>): Values {
    const old = this.all();
    const next: Values = Values.parse({
      ...old,
      ...changes,
      ...(changes.guestsCanModify && { guestsCanInviteOthers: true, guestsCanSeeOtherGuests: true }),
      shownEvents: { ...old.shownEvents, ...changes.shownEvents },
      dynamicIsland: { ...old.dynamicIsland, ...changes.dynamicIsland },
    });
    const patches = NAMES.filter((name) => encoded(name, next[name]) !== encoded(name, old[name])).map(
      (name): Patch => ({ patchId: crypto.randomUUID(), kind: "setting", id: KEYS[name], set: { value: encoded(name, next[name]) } }),
    );
    this.user.records.write(patches);
    return next;
  }
}
