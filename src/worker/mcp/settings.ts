import { z } from "zod";
import type { Patch } from "../core/protocol";
import type { UserDO } from "../core/user-durable-object";
import { McpTools, type Tool } from "./mcp-tools";

const WEEKDAYS = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"] as const;

const TimeZoneId = z.string().transform((id, context) => {
  try {
    if (/^[A-Z]/i.test(id)) return Temporal.Now.instant().toZonedDateTimeISO(id).timeZoneId;
  } catch {}
  context.addIssue("not an IANA time zone");
  return z.NEVER;
});

const HEALTH_KINDS = ["workouts", "sleep"] as const;
const ALL_DAY_REMINDERS = "allDayAlerts";
const AllDayReminders = z.record(z.string(), z.array(z.int()));

const ShownEvents = z.object({ declined: z.boolean(), unanswered: z.boolean(), fromGmail: z.boolean() });
const MinuteOfDay = z.int().min(0).max(1439);
export const WorkingHours = z.object({
  start: MinuteOfDay.describe("Minutes after midnight."),
  end: MinuteOfDay.describe("Minutes after midnight, later than start."),
  days: z.array(z.int().min(1).max(7)).min(1).transform((days) => [...new Set(days)].sort()).describe("1 is Sunday and 7 is Saturday."),
}).refine(({ start, end }) => start < end, "the working hours must end after they start");
const MeetingLink = z.url({ protocol: /^https$/ }).max(1000);
const DynamicIsland = z.object({
  kind: z.enum(["all", "calls", "none"]).describe("Every event, only events with a call, or nothing."),
  minutesBefore: z.int().min(0).max(60),
  showsTitle: z.boolean(),
  tapJoins: z.boolean().describe("A tap opens the call instead of the event."),
  hidden: z.array(z.string()).describe("The ids of the calendars to leave out."),
});
const Values = z.object({
  defaultCalendar: z.string().nullable().describe("The id of the calendar for new events in the app. null in the answer means the main calendar."),
  theme: z.enum(["system", "light", "dark"]),
  timeZone: TimeZoneId.nullable().describe("The time zone the app shows. null follows the phone."),
  firstDayOfWeek: z.enum(WEEKDAYS),
  secondTimeZone: TimeZoneId.nullable(),
  customViewDays: z.int().min(2).max(6),
  workingHours: WorkingHours.describe("When the user can meet: used to find times, to share free times and for the booking page."),
  weekends: z.boolean(),
  weekNumbers: z.boolean(),
  secondCalendarSystem: z.enum(["none", "chinese", "hebrew", "islamic", "indian", "persian"]),
  fadePastEvents: z.boolean(),
  largerShortEvents: z.boolean(),
  finishedTodosOnCalendar: z.boolean(),
  shownEvents: ShownEvents,
  newEventMinutes: z.int().min(5).max(1440),
  endEventsEarly: z.boolean().describe("New events in the app end 5 or 10 minutes early."),
  addMeetWithGuests: z.boolean().describe("New events with guests get a call: the meetingLink if there is one, otherwise Google Meet."),
  meetingLink: MeetingLink.nullable().describe("The user's own video call link, such as a personal Zoom room. null means Google Meet."),
  guestsCanModify: z.boolean(),
  guestsCanInviteOthers: z.boolean(),
  guestsCanSeeOtherGuests: z.boolean(),
  groupTodosByDate: z.boolean().describe("The All tab sorts to-dos by their due date first."),
  alerts: z.boolean().describe("Whether the app alerts the user before events."),
  alertSound: z.boolean(),
  alertsOnlyForAnswered: z.boolean().describe("No alerts for invitations without a yes or a maybe."),
  snoozeMinutes: z.literal([5, 10, 15, 30]),
  healthOnCalendar: z.array(z.enum(HEALTH_KINDS)).transform((kinds) => HEALTH_KINDS.filter((kind) => kinds.includes(kind))).describe("What the calendar shows from Apple Health. The data stays on the phone."),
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
  theme: "appearance",
  timeZone: "zone",
  firstDayOfWeek: "weekStart",
  secondTimeZone: "secondZone",
  customViewDays: "customDays",
  workingHours: "workingHours",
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
  meetingLink: "meetingLink",
  guestsCanModify: "guestsCanChange",
  guestsCanInviteOthers: "guestsCanInvite",
  guestsCanSeeOtherGuests: "guestsCanSeeOthers",
  groupTodosByDate: "todosByDate",
  alerts: "alerts",
  alertSound: "alertSound",
  alertsOnlyForAnswered: "alertsAnsweredOnly",
  snoozeMinutes: "snoozeMinutes",
  healthOnCalendar: "health",
  dynamicIsland: "live",
};
const NAMES = Object.keys(KEYS) as Name[];
const USUAL: Values = {
  defaultCalendar: null,
  theme: "system",
  timeZone: null,
  firstDayOfWeek: "monday",
  secondTimeZone: null,
  customViewDays: 3,
  workingHours: { start: 540, end: 1020, days: [2, 3, 4, 5, 6] },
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
  meetingLink: null,
  guestsCanModify: false,
  guestsCanInviteOthers: true,
  guestsCanSeeOtherGuests: true,
  groupTodosByDate: true,
  alerts: true,
  alertSound: true,
  alertsOnlyForAnswered: false,
  snoozeMinutes: 5,
  healthOnCalendar: [],
  dynamicIsland: { kind: "all", minutesBefore: 15, showsTitle: false, tapJoins: false, hidden: [] },
};

function json(text: string): unknown {
  try {
    return JSON.parse(text);
  } catch {
    return undefined;
  }
}

const isPlainText = (name: Name) => name === "defaultCalendar" || name === "theme";

function encoded(name: Name, value: unknown): string {
  if (isPlainText(name)) return String(value);
  if (name === "firstDayOfWeek") return String(WEEKDAYS.findIndex((day) => day === value) + 1);
  return JSON.stringify(value);
}

function decoded(name: Name, text: string): unknown {
  if (isPlainText(name)) return text;
  if (name === "firstDayOfWeek") return WEEKDAYS[Number(text) - 1];
  return json(text);
}

const patch = (id: string, value: string): Patch => ({ patchId: crypto.randomUUID(), kind: "setting", id, set: { value } });

export class Settings {
  readonly tools: Tool[] = [
    McpTools.tool({
      name: "list_settings",
      title: "List settings",
      description: "Lists the app's settings, which all the user's devices share. The settings of one calendar are in list_calendars.",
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
    const saved = this.saved();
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
    this.user.records.write(NAMES.filter((name) => encoded(name, next[name]) !== encoded(name, old[name])).map((name) => patch(KEYS[name], encoded(name, next[name]))));
    return next;
  }

  allDayReminders(): z.output<typeof AllDayReminders> {
    return AllDayReminders.safeParse(this.stored(ALL_DAY_REMINDERS)).data ?? {};
  }

  stored(id: string): unknown {
    return json(this.saved().get(id) ?? "");
  }

  setAllDayReminders(calendar: string, minutes: number[]): void {
    const { [calendar]: _old, ...others } = this.allDayReminders();
    this.user.records.write([patch(ALL_DAY_REMINDERS, JSON.stringify(minutes.length === 0 ? others : { ...others, [calendar]: minutes }))]);
  }

  private saved(): Map<string, string> {
    return new Map(this.user.records.live("setting").flatMap(({ id, body }) => ("value" in body && body.value !== undefined ? [[id, body.value] as const] : [])));
  }
}
