import { z } from "zod";
import { Email } from "../core/protocol";
import type { UserDO } from "../core/user-durable-object";
import { popups, ReminderMinutes, sameEmail, segment, type Account } from "./google";
import { McpTools, type Tool } from "./mcp-tools";

const CALENDAR_COLORS = {
  cocoa: "#ac725e",
  flamingo: "#d06b64",
  tomato: "#f83a22",
  tangerine: "#fa573c",
  pumpkin: "#ff7537",
  mango: "#ffad46",
  eucalyptus: "#42d692",
  basil: "#16a765",
  pistachio: "#7bd148",
  avocado: "#b3dc6c",
  citron: "#fbe983",
  banana: "#fad165",
  sage: "#92e1c0",
  peacock: "#9fe1e7",
  cobalt: "#9fc6e7",
  blueberry: "#4986e7",
  lavender: "#9a9cff",
  wisteria: "#b99aff",
  graphite: "#c2c2c2",
  birch: "#cabdbf",
  radicchio: "#cca6ac",
  "cherry blossom": "#f691b2",
  grape: "#cd74e6",
  amethyst: "#a47ae2",
} as const;
type CalendarColor = keyof typeof CALENDAR_COLORS;
const COLOR_NAMES = Object.keys(CALENDAR_COLORS) as CalendarColor[];
const EMAIL_KINDS = { created: "eventCreation", changed: "eventChange", canceled: "eventCancellation", answered: "eventResponse", agenda: "agenda" } as const;
const ACCESS = { busy: "freeBusyReader", details: "reader", editPublic: "writerWithoutPrivateAccess", edit: "writer", manage: "owner" } as const;
type EmailKind = keyof typeof EMAIL_KINDS;
type Access = keyof typeof ACCESS;
const EMAIL_NAMES = Object.keys(EMAIL_KINDS) as EmailKind[];
const ALL_DAY_REMINDERS = { sameDay9am: -540, dayBefore5pm: 420, dayBefore9am: 900, twoDaysBefore9am: 2340, weekBefore9am: 9540 } as const;
const ALL_DAY_NAMES = Object.keys(ALL_DAY_REMINDERS) as (keyof typeof ALL_DAY_REMINDERS)[];
const ACCESS_NAMES = Object.keys(ACCESS) as Access[];
const EVERYONE = "everyone";

const Entry = z.object({
  id: z.string(),
  summary: z.string().default(""),
  summaryOverride: z.string().optional(),
  description: z.string().optional(),
  accessRole: z.string(),
  primary: z.boolean().optional(),
  selected: z.boolean().optional(),
  timeZone: z.string().optional(),
  backgroundColor: z.string().optional(),
  defaultReminders: z.array(z.object({ minutes: z.number() })).optional(),
  notificationSettings: z.object({ notifications: z.array(z.object({ type: z.string() })).optional() }).optional(),
  dataOwner: z.string().optional(),
});
const Rule = z.object({ role: z.string(), scope: z.object({ type: z.enum(["default", "user", "group", "domain"]), value: z.string().optional() }) });

const OnAccount = z.object({ account: Email.optional().describe("The email of a Google account. Default: the account the user signed in with.") });
const OneCalendar = OnAccount.extend({ calendar: z.string().describe("A calendar id from list_calendars.") });
const Details = z.object({
  description: z.string().optional(),
  timeZone: z.string().optional().describe("An IANA time zone."),
  color: z.enum(COLOR_NAMES).optional(),
});
const Name = z.string().trim().min(1).max(254);
const Changes = Details.extend(OneCalendar.shape).extend({
  name: Name.optional().describe("For a calendar of someone else, only the user sees the new name."),
  shown: z.boolean().optional().describe("Whether the app shows its events."),
  reminders: ReminderMinutes.optional().describe("The reminders of its timed events, in minutes before the start."),
  allDayReminders: z.array(z.enum(ALL_DAY_NAMES)).optional().describe("When the app alerts the user about its all-day events."),
  emails: z.array(z.enum(EMAIL_NAMES)).optional().describe("When Google emails the user about this calendar."),
});
const People = z.string().describe('An email, "group:" and the email of a group, "domain:" and a domain, or "everyone".');

type Entry = z.infer<typeof Entry>;
type Scope = z.infer<typeof Rule>["scope"];

const listPath = (id: string) => `users/me/calendarList/${segment(id)}`;
const calendarPath = (id: string) => `calendars/${segment(id)}`;
export const isWritable = ({ accessRole }: Pick<Entry, "accessRole">) => ["owner", "writer", "writerWithoutPrivateAccess"].includes(accessRole);

function scopeOf(people: string): Scope {
  if (people === EVERYONE) return { type: "default" };
  const [, type, value] = people.match(/^(group|domain):(.+)$/) ?? [];
  if (type !== undefined && value !== undefined) return Rule.shape.scope.parse({ type, value });
  return { type: "user", value: Email.parse(people).toLowerCase() };
}

function peopleOf({ type, value = "" }: Scope): string {
  if (type === "default") return EVERYONE;
  return type === "user" ? value : `${type}:${value}`;
}

export class Calendars {
  readonly tools: Tool[] = [
    McpTools.tool({
      name: "list_calendars",
      title: "List calendars",
      description: "Lists the calendars of every Google account in Moneta, with their settings.",
      input: z.object({}),
      annotations: { readOnlyHint: true },
      run: () => this.everywhere(),
    }),
    McpTools.tool({
      name: "create_calendar",
      title: "Create calendar",
      description: "Creates a calendar that the user owns.",
      input: Details.extend(OnAccount.shape).extend({ name: Name }),
      annotations: { destructiveHint: false },
      run: (input) => this.create(input),
    }),
    McpTools.tool({
      name: "update_calendar",
      title: "Update calendar",
      description: "Changes only the given settings of a calendar. shown true or false shows or hides its events in the app.",
      input: Changes,
      annotations: { destructiveHint: true },
      run: (input) => this.update(input),
    }),
    McpTools.tool({
      name: "delete_calendar",
      title: "Delete calendar",
      description: "Deletes a calendar that the user owns, with all its events, for everyone. It cannot be undone, so ask the user first.",
      input: OneCalendar,
      annotations: { destructiveHint: true },
      run: (input) => this.delete(input),
    }),
    McpTools.tool({
      name: "subscribe_calendar",
      title: "Subscribe to calendar",
      description: "Adds a calendar of someone else, or a public one such as holidays, by its id.",
      input: OneCalendar.extend({ calendar: z.string().describe("The id of the calendar, often an email.") }),
      annotations: { destructiveHint: false },
      run: (input) => this.subscribe(input),
    }),
    McpTools.tool({
      name: "unsubscribe_calendar",
      title: "Unsubscribe from calendar",
      description: "Takes a calendar out of the user's list. The calendar and its events stay for everyone else.",
      input: OneCalendar,
      annotations: { destructiveHint: true },
      run: (input) => this.unsubscribe(input),
    }),
    McpTools.tool({
      name: "list_calendar_sharing",
      title: "List calendar sharing",
      description: "Lists who can see or change a calendar that the user owns.",
      input: OneCalendar,
      annotations: { readOnlyHint: true },
      run: (input) => this.sharing(input),
    }),
    McpTools.tool({
      name: "share_calendar",
      title: "Share calendar",
      description: "Shares a calendar, changes what someone can do with it, or stops sharing with access none. No email is sent. Share only with people the user named.",
      input: OneCalendar.extend({
        with: People,
        access: z.enum([...ACCESS_NAMES, "none"]).describe("busy: see busy times. details: see details. editPublic: make changes, but see private events only as busy. edit: make changes. manage: make changes and manage sharing."),
      }),
      annotations: { destructiveHint: true },
      run: (input) => this.share(input),
    }),
  ];

  constructor(private readonly user: UserDO) {}

  private get google() {
    return this.user.google;
  }

  list(account: Account): Promise<Entry[]> {
    return this.google.list(account, "users/me/calendarList", { maxResults: "250", showHidden: "true" }, Entry);
  }

  private async everywhere() {
    const lists = await Promise.all(this.google.accounts().map(async (account) => ({ account, calendars: await this.list(account) })));
    const allDay = this.user.settings.allDayReminders();
    return lists.flatMap(({ account, calendars }) => calendars.map((calendar) => this.shown(calendar, account, allDay)));
  }

  private async create({ name, description, timeZone, color, ...input }: z.output<typeof Details> & z.output<typeof OnAccount> & { name: string }) {
    const account = this.google.account(input.account);
    const zone = timeZone ?? (await this.user.calendar.zone(undefined, input.account)).id;
    const { id } = z.object({ id: z.string() }).parse(await this.google.call(account, "POST", "calendars", {}, { summary: name, description, timeZone: zone }));
    if (color === undefined) return this.shown(await this.entry(account, id), account);
    return this.update({ account: input.account, calendar: id, color }).catch((error: unknown) => {
      throw new Error(`the calendar ${id} exists now, but it did not get its color: ${error instanceof Error ? error.message : String(error)}`);
    });
  }

  private async update(change: z.output<typeof Changes>) {
    const account = this.google.account(change.account);
    const old = await this.entry(account, change.calendar);
    const isOwner = old.accessRole === "owner";
    if (!isOwner && (change.description !== undefined || change.timeZone !== undefined)) throw new Error("only an owner can change the description or the time zone");
    const everyones = { summary: isOwner ? change.name : undefined, description: change.description, timeZone: change.timeZone };
    const own = {
      summaryOverride: change.name === undefined ? undefined : isOwner ? null : change.name,
      colorId: change.color && String(COLOR_NAMES.indexOf(change.color) + 1),
      selected: change.shown,
      defaultReminders: change.reminders && popups(change.reminders),
      notificationSettings: change.emails && { notifications: change.emails.map((kind) => ({ type: EMAIL_KINDS[kind], method: "email" })) },
    };
    const has = (fields: object) => Object.values(fields).some((value) => value !== undefined);
    if (has(everyones)) await this.google.call(account, "PATCH", calendarPath(old.id), {}, everyones);
    if (has(own)) await this.google.call(account, "PATCH", listPath(old.id), {}, own);
    const allDay = change.allDayReminders;
    if (allDay) this.user.settings.setAllDayReminders(old.id, ALL_DAY_NAMES.filter((name) => allDay.includes(name)).map((name) => ALL_DAY_REMINDERS[name]));
    return this.shown(await this.entry(account, old.id), account);
  }

  private async delete(input: z.output<typeof OneCalendar>) {
    const account = this.google.account(input.account);
    const calendar = await this.entry(account, input.calendar);
    if (calendar.primary) throw new Error("the main calendar of an account cannot be deleted");
    if (!this.isDeletable(calendar, account)) throw new Error("the user does not own this calendar: use unsubscribe_calendar");
    await this.google.call(account, "DELETE", calendarPath(calendar.id));
    return { deleted: calendar.id };
  }

  private async subscribe(input: z.output<typeof OneCalendar>) {
    const account = this.google.account(input.account);
    const added = Entry.parse(await this.google.call(account, "POST", "users/me/calendarList", {}, { id: input.calendar, selected: true }));
    return this.shown(added, account);
  }

  private async unsubscribe(input: z.output<typeof OneCalendar>) {
    const account = this.google.account(input.account);
    const calendar = await this.entry(account, input.calendar);
    if (calendar.primary) throw new Error("the main calendar of an account always stays in the list");
    if (this.isDeletable(calendar, account)) throw new Error("the user owns this calendar: hide it with update_calendar, or use delete_calendar");
    await this.google.call(account, "DELETE", listPath(calendar.id));
    return { unsubscribed: calendar.id };
  }

  private async sharing(input: z.output<typeof OneCalendar>) {
    const rules = await this.google.list(this.google.account(input.account), `${calendarPath(input.calendar)}/acl`, {}, Rule);
    return rules.flatMap(({ role, scope }) => {
      const access = ACCESS_NAMES.find((name) => ACCESS[name] === role);
      return access === undefined ? [] : [{ with: peopleOf(scope), access }];
    });
  }

  private async share(input: z.output<typeof OneCalendar> & { with: string; access: Access | "none" }) {
    const account = this.google.account(input.account);
    const scope = scopeOf(input.with);
    const rules = `${calendarPath(input.calendar)}/acl`;
    const quietly = { sendNotifications: "false" };
    if (input.access === "none") {
      const rule = scope.value === undefined ? scope.type : `${scope.type}:${scope.value}`;
      await this.google.call(account, "DELETE", `${rules}/${segment(rule)}`, quietly);
    } else {
      const isOpen = scope.type === "default" || scope.type === "domain";
      if (isOpen && !["busy", "details"].includes(input.access)) throw new Error("everyone and a whole domain can only see busy times or details");
      await this.google.call(account, "POST", rules, quietly, { role: ACCESS[input.access], scope });
    }
    return this.sharing(input);
  }

  private async entry(account: Account, id: string): Promise<Entry> {
    return Entry.parse(await this.google.call(account, "GET", listPath(id)));
  }

  private isDeletable(calendar: Entry, account: Account): boolean {
    if (calendar.accessRole !== "owner") return false;
    return calendar.dataOwner === undefined ? calendar.id.endsWith("@group.calendar.google.com") : sameEmail(calendar.dataOwner, account.email);
  }

  private shown(calendar: Entry, account: Account, allDay = this.user.settings.allDayReminders()) {
    const emails = calendar.notificationSettings?.notifications?.map(({ type }) => type) ?? [];
    return {
      account: account.email,
      id: calendar.id,
      name: calendar.summaryOverride ?? calendar.summary,
      description: calendar.description,
      primary: calendar.primary === true,
      shown: calendar.selected === true,
      writable: isWritable(calendar),
      owned: calendar.accessRole === "owner",
      timeZone: calendar.timeZone,
      color: COLOR_NAMES.find((name) => CALENDAR_COLORS[name] === calendar.backgroundColor?.toLowerCase()) ?? calendar.backgroundColor,
      reminders: calendar.defaultReminders?.map(({ minutes }) => minutes) ?? [],
      allDayReminders: ALL_DAY_NAMES.filter((name) => allDay[calendar.id]?.includes(ALL_DAY_REMINDERS[name])),
      emails: EMAIL_NAMES.filter((name) => emails.includes(EMAIL_KINDS[name])),
    };
  }
}
