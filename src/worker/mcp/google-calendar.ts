import { z } from "zod";
import { Email, LocalTime } from "../core/protocol";
import type { UserDO } from "../core/user-durable-object";
import { Zone } from "../core/zone";
import { COLOR_NAMES, COLORS } from "./colors";
import { sameEmail, segment, type Account } from "./google";
import { McpTools, type Tool } from "./mcp-tools";
import { RepeatRules } from "./repeat-rules";

const DEFAULT_LENGTH = { hours: 1 };
const DEFAULT_DAYS = { days: 1 };
const FIELD_DEFAULTS = {
  summary: "",
  description: null,
  location: null,
  reminders: { useDefault: true, overrides: null },
  colorId: null,
  transparency: "opaque",
  visibility: "default",
  guestsCanModify: false,
  guestsCanInviteOthers: true,
  guestsCanSeeOtherGuests: true,
  attachments: [],
  source: null,
};
const COPIED_FIELDS = Object.keys(FIELD_DEFAULTS);
const ANSWERS = { yes: "accepted", no: "declined", maybe: "tentative" } as const;

const Moment = z.union([z.object({ date: z.string() }), z.object({ dateTime: z.string(), timeZone: z.string().optional() })]);
const GoogleEvent = z.looseObject({
  id: z.string(),
  status: z.string(),
  htmlLink: z.string().optional(),
  hangoutLink: z.string().optional(),
  summary: z.string().optional(),
  description: z.string().optional(),
  location: z.string().optional(),
  start: Moment,
  end: Moment,
  originalStartTime: Moment.optional(),
  iCalUID: z.string().optional(),
  recurringEventId: z.string().optional(),
  colorId: z.string().optional(),
  transparency: z.string().optional(),
  visibility: z.string().optional(),
  reminders: z.object({ useDefault: z.boolean(), overrides: z.array(z.object({ method: z.string(), minutes: z.number() })).nullish() }).optional(),
  guestsCanModify: z.boolean().optional(),
  guestsCanInviteOthers: z.boolean().optional(),
  guestsCanSeeOtherGuests: z.boolean().optional(),
  recurrence: z.array(z.string()).optional(),
  attendees: z.array(z.looseObject({ email: z.string(), responseStatus: z.string().optional(), self: z.boolean().optional(), comment: z.string().optional() })).optional(),
  extendedProperties: z.object({ shared: z.record(z.string(), z.string()).optional() }).optional(),
});
const Exception = z.looseObject({ id: z.string(), status: z.string(), recurringEventId: z.string().optional(), originalStartTime: Moment.optional() });
const LiveEvents = z.array(z.looseObject({ status: z.string() })).transform((items) => items.filter(({ status }) => status !== "cancelled")).pipe(z.array(GoogleEvent));
const EventPage = z.object({ items: LiveEvents, nextPageToken: z.string().optional() });
const CalendarPage = z.object({
  items: z.array(
    z.object({
      id: z.string(),
      summary: z.string(),
      summaryOverride: z.string().optional(),
      accessRole: z.string(),
      primary: z.boolean().optional(),
      selected: z.boolean().optional(),
      timeZone: z.string().optional(),
    }),
  ),
});
const Setting = z.object({ value: z.string() });
const FreeBusy = z.object({
  calendars: z.record(z.string(), z.object({ busy: z.array(z.object({ start: z.string(), end: z.string() })), errors: z.array(z.unknown()).optional() })),
});

const Place = z.object({
  account: Email.optional().describe("The email of a Google account. Default: the account the user signed in with."),
  timeZone: z.string().optional().describe("An IANA time zone for all times in this call. Default: the user's Google Calendar time zone."),
});
const OnCalendar = Place.extend({ calendar: z.string().default("primary").describe("A calendar id from list_calendars.") });
const EventFields = z.object({
  title: z.string().trim().min(1).max(1024),
  start: LocalTime,
  end: LocalTime.describe("For an all-day event, the day after the last day."),
  recurrence: z.array(z.string().regex(/^(RRULE:|(EXDATE|RDATE)[;:])/)).describe("RFC 5545 lines, such as RRULE:FREQ=WEEKLY;BYDAY=MO. UNTIL or COUNT ends the repeat. An empty list stops it."),
  location: z.string(),
  description: z.string(),
  meet: z.boolean().describe("true adds a Google Meet link. false removes it."),
  reminders: z.array(z.int().min(0).max(40320)).max(5).nullable().describe("Popup reminders, in minutes before the start. An empty list means none. null uses the calendar's own reminders."),
  startTimeZone: z.string().describe("The IANA time zone that the event starts in, when it is not timeZone. start is a wall-clock time there."),
  endTimeZone: z.string().describe("The IANA time zone that the event ends in, such as for a flight. end is a wall-clock time there. Default: the one of the start."),
  busy: z.boolean().describe("Whether the event blocks the time. Default: true, and false for an all-day event."),
  visibility: z.enum(["default", "public", "private"]),
  color: z.enum(COLOR_NAMES).nullable().describe("null uses the calendar's color."),
  guestsCanModify: z.boolean(),
  guestsCanInviteOthers: z.boolean(),
  guestsCanSeeOtherGuests: z.boolean(),
  notifyGuests: z.boolean().describe("true emails the guests about the change. Default: false."),
});
const NewEvent = OnCalendar.extend(EventFields.partial().required({ title: true, start: true, end: true }).shape).extend({ guests: z.array(Email).optional() });
const EventId = OnCalendar.extend({ id: z.string() });
const OneEvent = EventId.extend({
  scope: z.enum(["this", "following", "all"]).default("this").describe("For an occurrence of a repeating event: this occurrence, this and the following ones, or the whole series."),
  notifyGuests: z.boolean().optional(),
});
const EventChange = OneEvent.extend(EventFields.partial().shape).extend({
  addGuests: z.array(Email).optional(),
  removeGuests: z.array(Email).optional(),
  moveTo: z.string().optional().describe("The id of another calendar of the same account to move the event to."),
});
const Answer = EventId.extend({
  answer: z.enum(["yes", "no", "maybe"]),
  note: z.string().max(1000).optional().describe("A note that everyone invited can see."),
  scope: z.enum(["this", "all"]).default("this").describe("For an occurrence of a repeating event: this occurrence, or the whole series."),
});
const Copy = EventId.extend({
  start: LocalTime.optional().describe("Default: the same time. The copy keeps the length."),
  to: z.string().optional().describe("The id of the calendar for the copy. Default: the same one."),
});
const Range = Place.extend({ from: LocalTime, to: LocalTime });

type GoogleEvent = z.infer<typeof GoogleEvent>;
type Moment = z.infer<typeof Moment>;
type Change = z.output<typeof EventChange>;
type Fields = { [Name in keyof z.output<typeof EventFields>]?: z.output<typeof EventFields>[Name] | undefined };
type Exception = z.infer<typeof Exception>;
type Written = { date?: string | null; dateTime?: string | null; timeZone?: string | null | undefined };
type Zones = { start: Zone; end: Zone };
type CalendarEvent = ReturnType<GoogleCalendar["shown"]>;

const eventsPath = (calendar: string) => `calendars/${segment(calendar)}/events`;
const eventPath = (calendar: string, id: string) => `${eventsPath(calendar)}/${segment(id)}`;
const writeQuery = (notifyGuests: boolean | undefined) => ({ conferenceDataVersion: "1", sendUpdates: notifyGuests ? "all" : "none" });
const newMeet = () => ({ createRequest: { requestId: crypto.randomUUID(), conferenceSolutionKey: { type: "hangoutsMeet" } } });
const popups = (minutes: number[]) => ({ useDefault: false, overrides: minutes.map((before) => ({ method: "popup", minutes: before })) });
const remindersOf = (minutes: number[] | null | undefined) => (minutes === null ? { useDefault: true, overrides: null } : minutes && popups(minutes));
const isRepeating = ({ recurrence }: GoogleEvent) => recurrence !== undefined && recurrence.length > 0;
const membership = (guests: GoogleEvent["attendees"]) => guests?.map(({ email, optional, displayName }) => ({ email, optional, displayName }));
const defined = (fields: Record<string, unknown>) => Object.fromEntries(Object.entries(fields).filter(([, value]) => value !== undefined));
const picked = (event: Record<string, unknown>, fields: string[]) => Object.fromEntries(fields.flatMap((field) => (event[field] === undefined ? [] : [[field, event[field]]])));
const isWritable = ({ accessRole }: { accessRole: string }) => accessRole === "owner" || accessRole === "writer";
const byStart = (a: { start: LocalTime }, b: { start: LocalTime }) => a.start.localeCompare(b.start);

function checkSpan(start: LocalTime, end: LocalTime): void {
  if (Zone.isDay(start) !== Zone.isDay(end)) throw new Error("start and end must both be days or both be moments");
  if (end <= start) throw new Error("the end must come after the start");
}

function options(fields: Fields) {
  return {
    summary: fields.title,
    location: fields.location,
    description: fields.description,
    reminders: remindersOf(fields.reminders),
    transparency: fields.busy === undefined ? undefined : fields.busy ? "opaque" : "transparent",
    visibility: fields.visibility,
    colorId: fields.color && COLORS[fields.color].eventColor,
    guestsCanModify: fields.guestsCanModify,
    guestsCanInviteOthers: fields.guestsCanInviteOthers,
    guestsCanSeeOtherGuests: fields.guestsCanSeeOtherGuests,
  };
}

function refuseWholeSeries(event: GoogleEvent): void {
  if (isRepeating(event)) throw new Error("this id is the whole series: use scope all, or the id of one occurrence from list_events");
}

export class GoogleCalendar {
  readonly tools: Tool[] = [
    McpTools.tool({
      name: "list_calendars",
      title: "List calendars",
      description: "Lists the calendars of every Google account in Moneta.",
      input: z.object({}),
      annotations: { readOnlyHint: true },
      run: () => this.calendars(),
    }),
    McpTools.tool({
      name: "list_events",
      title: "List events",
      description: "Lists events between two times, with each occurrence of a repeating event. Default calendars: the ones the user shows. If more is true, ask for a smaller range.",
      input: Range.extend({ calendars: z.array(z.string()).max(50).optional(), query: z.string().optional().describe("Free text to match.") }),
      annotations: { readOnlyHint: true },
      run: (input) => this.events(input),
    }),
    McpTools.tool({
      name: "find_free_time",
      title: "Find free time",
      description: "Finds the free gaps of at least the given length between two times. To find a time that suits guests, add their emails to calendars.",
      input: Range.extend({ calendars: z.array(z.string()).max(50).default(["primary"]), minutes: z.int().min(1).default(30) }),
      annotations: { readOnlyHint: true },
      run: (input) => this.freeTime(input),
    }),
    McpTools.tool({
      name: "create_event",
      title: "Create event",
      description: "Creates an event. Day start and end make an all-day event.",
      input: NewEvent,
      annotations: { destructiveHint: false },
      run: (input) => this.create(input),
    }),
    McpTools.tool({
      name: "update_event",
      title: "Update event",
      description:
        "Changes only the given fields of an event. With scope all, a new start moves the whole series by the same shift, but does not change its weekdays: give a new recurrence for that. The same goes for scope following, which splits the series in two.",
      input: EventChange,
      annotations: { destructiveHint: true },
      run: (input) => this.update(input),
    }),
    McpTools.tool({
      name: "delete_event",
      title: "Delete event",
      description: "Deletes an event. scope following ends the series before this occurrence, and all deletes the whole series.",
      input: OneEvent,
      annotations: { destructiveHint: true },
      run: (input) => this.delete(input),
    }),
    McpTools.tool({
      name: "restore_event",
      title: "Restore event",
      description: "Brings back an event that delete_event deleted, by the id it answered. It cannot undo scope following.",
      input: EventId,
      annotations: { destructiveHint: false },
      run: (input) => this.restore(input),
    }),
    McpTools.tool({
      name: "duplicate_event",
      title: "Duplicate event",
      description: "Copies an event as a single event, without its guests and its repeat.",
      input: Copy,
      annotations: { destructiveHint: false },
      run: (input) => this.duplicate(input),
    }),
    McpTools.tool({
      name: "answer_invitation",
      title: "Answer invitation",
      description: "Answers an invitation for the user. Google tells the organizer.",
      input: Answer,
      annotations: { destructiveHint: true },
      run: (input) => this.answer(input),
    }),
  ];

  constructor(private readonly user: UserDO) {}

  private get google() {
    return this.user.google;
  }

  async zone(timeZone?: string, account?: string): Promise<Zone> {
    if (timeZone !== undefined) return new Zone(timeZone);
    return new Zone(Setting.parse(await this.google.call(this.google.account(account), "GET", "users/me/settings/timezone")).value);
  }

  async create(event: z.output<typeof NewEvent>, properties?: Record<string, string>): Promise<CalendarEvent> {
    const account = this.google.account(event.account);
    const zone = await this.zone(event.timeZone, event.account);
    const zones = this.zonesOf(event, { start: zone, end: zone });
    const [start, end] = [this.moved(event.start, zones.start, zone), this.moved(event.end, zones.end, zone)];
    checkSpan(start, end);
    const body = {
      ...options({ ...event, busy: event.busy ?? (Zone.isDay(event.start) ? false : undefined) }),
      start: this.when(start, zone, zones.start),
      end: this.when(end, zone, zones.end),
      recurrence: event.recurrence,
      attendees: event.guests?.map((email) => ({ email })),
      conferenceData: event.meet ? newMeet() : undefined,
      extendedProperties: properties && { shared: properties },
    };
    const created = await this.google.call(account, "POST", eventsPath(event.calendar), writeQuery(event.notifyGuests), body);
    return this.shown(GoogleEvent.parse(created), account, event.calendar, zone);
  }

  async update(change: Change, properties?: Record<string, string | null>): Promise<CalendarEvent> {
    const account = this.google.account(change.account);
    const zone = await this.zone(change.timeZone, change.account);
    const event = await this.read(account, change.calendar, change.id);
    if (event.status === "cancelled") throw new Error("the event is deleted");
    const { scope, series } = await this.reach(account, change, event);
    const isOccurrence = event.recurringEventId !== undefined;
    if (scope === "this" && isOccurrence && change.recurrence !== undefined) throw new Error("a repeat change needs scope all or following");
    if (scope === "this" && isOccurrence && change.moveTo !== undefined) throw new Error("a repeating event moves to another calendar with scope all or following");
    if (scope === "following" && series !== undefined) return this.splitOff(account, change, { event, series, zone }, properties);
    const target = scope === "all" && series !== undefined ? series : event;
    const body = this.changes(change, { event, target, zone }, properties);
    const patched = GoogleEvent.parse(await this.google.call(account, "PATCH", eventPath(change.calendar, target.id), writeQuery(change.notifyGuests), body));
    if (change.moveTo === undefined || change.moveTo === change.calendar) return this.shown(patched, account, change.calendar, zone);
    const move = { destination: change.moveTo, sendUpdates: change.notifyGuests ? "all" : "none" };
    const moved = await this.google.call(account, "POST", `${eventPath(change.calendar, target.id)}/move`, move).catch((error: unknown) => {
      throw new Error(`the other changes are saved, but the event did not move: ${error instanceof Error ? error.message : String(error)}`);
    });
    return this.shown(GoogleEvent.parse(moved), account, change.moveTo, zone);
  }

  async delete(target: z.output<typeof OneEvent>): Promise<{ deleted: string }> {
    const account = this.google.account(target.account);
    const event = await this.read(account, target.calendar, target.id);
    const { scope, series } = await this.reach(account, target, event);
    if (scope === "following" && series !== undefined) {
      const rules = this.rulesOf(series);
      await this.google.call(account, "PATCH", eventPath(target.calendar, series.id), writeQuery(target.notifyGuests), { recurrence: rules.before(this.slotOf(event, rules.zone)) });
      return { deleted: event.id };
    }
    const { id } = scope === "all" && series !== undefined ? series : event;
    await this.google.call(account, "DELETE", eventPath(target.calendar, id), writeQuery(target.notifyGuests));
    return { deleted: id };
  }

  async blocks(todoId: string): Promise<CalendarEvent[]> {
    const found = await Promise.all(
      this.google.accounts().filter(({ status }) => status === "active").map(async (account) => {
        const [zone, calendars] = await Promise.all([this.zone(undefined, account.email), this.calendarList(account)]);
        const writable = calendars.filter(isWritable);
        const pages = await Promise.all(
          writable.map(async ({ id }) => {
            const page = EventPage.parse(await this.google.call(account, "GET", eventsPath(id), { sharedExtendedProperty: `monetaTodo=${todoId}` }));
            const series = new Set(page.items.map((event) => event.id));
            return page.items.filter(({ recurringEventId }) => recurringEventId === undefined || !series.has(recurringEventId)).map((event) => this.shown(event, account, id, zone));
          }),
        );
        return pages.flat();
      }),
    );
    return found.flat();
  }

  private async restore(target: z.output<typeof EventId>): Promise<CalendarEvent> {
    const account = this.google.account(target.account);
    const zone = await this.zone(target.timeZone, target.account);
    const restored = await this.google.call(account, "PATCH", eventPath(target.calendar, target.id), writeQuery(false), { status: "confirmed" });
    return this.shown(GoogleEvent.parse(restored), account, target.calendar, zone);
  }

  private async duplicate(copy: z.output<typeof Copy>): Promise<CalendarEvent> {
    const account = this.google.account(copy.account);
    const zone = await this.zone(copy.timeZone, copy.account);
    const event = await this.read(account, copy.calendar, copy.id);
    const times = copy.start === undefined ? { start: event.start, end: event.end } : this.times({ start: copy.start }, { event, target: event, zone });
    const body = { ...picked(event, COPIED_FIELDS), ...times, ...(event.hangoutLink !== undefined && { conferenceData: newMeet() }) };
    const calendar = copy.to ?? copy.calendar;
    const created = await this.google.call(account, "POST", eventsPath(calendar), { ...writeQuery(false), supportsAttachments: "true" }, body);
    return this.shown(GoogleEvent.parse(created), account, calendar, zone);
  }

  private async answer(input: z.output<typeof Answer>): Promise<CalendarEvent> {
    const account = this.google.account(input.account);
    const zone = await this.zone(input.timeZone, input.account);
    const event = await this.read(account, input.calendar, input.id);
    const { scope, series } = await this.reach(account, input, event);
    const target = scope === "all" && series !== undefined ? series : event;
    const mine = target.attendees?.find((guest) => guest.self === true);
    if (mine === undefined) throw new Error("the user is not a guest of this event");
    const attendees = [{ ...mine, responseStatus: ANSWERS[input.answer], ...(input.note !== undefined && { comment: input.note }) }];
    const answered = await this.google.call(account, "PATCH", eventPath(input.calendar, target.id), writeQuery(true), { attendeesOmitted: true, attendees });
    return this.shown(GoogleEvent.parse(answered), account, input.calendar, zone);
  }

  private async reach(account: Account, { scope, calendar }: { scope: "this" | "following" | "all"; calendar: string }, event: GoogleEvent) {
    if (scope !== "all") refuseWholeSeries(event);
    if (event.recurringEventId === undefined || scope === "this") return { scope: "this" as const, series: undefined };
    const series = await this.read(account, calendar, event.recurringEventId);
    const isFirst = this.epoch(event.originalStartTime ?? event.start, "UTC") <= this.epoch(series.start, "UTC");
    return { scope: scope === "following" && isFirst ? ("all" as const) : scope, series };
  }

  private changes(change: Change, { event, target, zone }: { event: GoogleEvent; target: GoogleEvent; zone: Zone }, properties?: Record<string, string | null>) {
    const guests = () => {
      const kept = (target.attendees ?? []).filter((guest) => !change.removeGuests?.some((email) => sameEmail(email, guest.email)));
      const added = (change.addGuests ?? []).filter((email) => !kept.some((guest) => sameEmail(guest.email, email)));
      return [...kept, ...added.map((email) => ({ email }))];
    };
    const retimed = [change.start, change.end, change.startTimeZone, change.endTimeZone].some((value) => value !== undefined);
    return {
      ...(retimed ? this.times(change, { event, target, zone }) : {}),
      ...defined(options(change)),
      ...(change.recurrence && { recurrence: change.recurrence }),
      conferenceData: change.meet === false ? null : change.meet && target.hangoutLink === undefined ? newMeet() : undefined,
      attendees: change.addGuests || change.removeGuests ? guests() : undefined,
      extendedProperties: properties && { shared: properties },
    };
  }

  private times(change: Pick<Change, "start" | "end" | "startTimeZone" | "endTimeZone" | "reminders">, { event, target, zone }: { event: GoogleEvent; target: GoogleEvent; zone: Zone }) {
    const own = (moment: Moment) => ("dateTime" in moment && moment.timeZone !== undefined ? new Zone(moment.timeZone) : zone);
    const zones = this.zonesOf(change, { start: own(target.start), end: own(target.end) });
    const local = (moment: Moment) => this.local(moment, zone);
    const start = local(event.start);
    const newStart = change.start === undefined ? start : this.moved(change.start, change.startTimeZone === undefined ? zone : zones.start, zone);
    const allDay = Zone.isDay(newStart);
    const switched = Zone.isDay(start) !== allDay;
    const switchedLength = allDay ? DEFAULT_DAYS : DEFAULT_LENGTH;
    const length = switched ? switchedLength : Zone.between(start, local(event.end));
    const newEnd = change.end === undefined ? Zone.plus(newStart, length) : this.moved(change.end, change.endTimeZone === undefined && change.startTimeZone === undefined ? zone : zones.end, zone);
    checkSpan(newStart, newEnd);
    const seriesStart = local(target.start);
    if (target !== event && allDay !== Zone.isDay(seriesStart)) throw new Error("a series cannot change between all-day and timed, so delete it and create a new one");
    const slot = local(event.originalStartTime ?? event.start);
    const movedStart = target === event ? newStart : change.start === undefined ? seriesStart : Zone.plus(seriesStart, Zone.between(slot, newStart));
    return {
      start: this.when(movedStart, zone, zones.start),
      end: this.when(Zone.plus(movedStart, Zone.between(newStart, newEnd)), zone, zones.end),
      ...(isRepeating(target) && { recurrence: this.rulesOf(target).untilEndOfDay() }),
      ...(switched && { transparency: allDay ? "transparent" : "opaque" }),
      ...(switched && !allDay && change.reminders === undefined && { reminders: { useDefault: true, overrides: null } }),
    };
  }

  private async splitOff(
    account: Account,
    change: Change,
    { event, series, zone }: { event: GoogleEvent; series: GoogleEvent; zone: Zone },
    properties?: Record<string, string | null>,
  ): Promise<CalendarEvent> {
    const rules = this.rulesOf(series);
    const slot = this.slotOf(event, rules.zone);
    const exceptions = await this.exceptions(account, change.calendar, series);
    const body = this.changes(change, { event, target: event, zone }, properties);
    const times = this.times(change, { event, target: event, zone });
    const start = this.epoch(times.start, rules.zone);
    const later = exceptions.map((exception) => ({ ...exception, slot: this.slotOf(exception, rules.zone) })).filter((exception) => exception.slot > slot);
    const isMoved = start !== slot;
    const skipped = rules.counts ? await this.countBefore(account, change.calendar, { event, series, exceptions }) : 0;
    const following = () =>
      rules.from(slot, {
        skipped,
        cancelled: later.filter(({ status }) => status === "cancelled").map((exception) => exception.slot),
        moved: (epoch) => epoch + start - slot,
      });
    const clone = {
      ...picked(event, [...COPIED_FIELDS, "extendedProperties"]),
      conferenceData: event.hangoutLink === undefined ? undefined : isMoved ? newMeet() : event.conferenceData,
      ...times,
      ...defined(body),
      attendees: membership(body.attendees ?? event.attendees),
      recurrence: change.recurrence ?? (isMoved ? this.rulesOf({ ...series, recurrence: following() }).untilEndOfDay() : following()),
    };
    const calendar = change.moveTo ?? change.calendar;
    const query = writeQuery(change.notifyGuests);
    const created = GoogleEvent.parse(await this.google.call(account, "POST", eventsPath(calendar), { ...query, supportsAttachments: "true" }, clone));
    try {
      if (!isMoved && change.recurrence === undefined) {
        const changed = new Set(Object.keys(defined(body)));
        for (const exception of later.filter(({ status }) => status !== "cancelled")) await this.keepException(account, calendar, { exception, series, created, changed });
      }
      await this.google.call(account, "PATCH", eventPath(change.calendar, series.id), query, { recurrence: rules.before(slot) });
    } catch (error) {
      await Promise.allSettled([
        this.google.call(account, "PATCH", eventPath(change.calendar, series.id), writeQuery(false), { recurrence: series.recurrence }),
        this.google.call(account, "DELETE", eventPath(calendar, created.id), writeQuery(false)),
      ]);
      throw error;
    }
    return this.shown(created, account, calendar, zone);
  }

  private async keepException(account: Account, calendar: string, { exception, series, created, changed }: { exception: Exception & { slot: number }; series: GoogleEvent; created: GoogleEvent; changed: Set<string> }): Promise<void> {
    const original = exception.originalStartTime;
    if (original === undefined) return;
    const old = GoogleEvent.parse(exception);
    const differs = (field: string) => JSON.stringify(old[field]) !== JSON.stringify(series[field]);
    const fields = Object.entries(FIELD_DEFAULTS).filter(([field]) => !changed.has(field) && differs(field));
    const zone = this.rulesOf(series).zone;
    const length = (event: GoogleEvent) => this.epoch(event.end, zone) - this.epoch(event.start, zone);
    const isMoved = this.epoch(old.start, zone) !== exception.slot;
    const guests = JSON.stringify(membership(old.attendees)) !== JSON.stringify(membership(series.attendees));
    const body = {
      ...Object.fromEntries(fields.map(([field, usual]) => [field, old[field] ?? usual])),
      ...((isMoved || (!changed.has("end") && length(old) !== length(series))) && { start: old.start, end: old.end }),
      ...(guests && !changed.has("attendees") && { attendees: membership(old.attendees) ?? [] }),
    };
    if (Object.keys(body).length === 0) return;
    const originalStart = "date" in original ? original.date : original.dateTime;
    const [instance] = await this.google.list(account, `${eventPath(calendar, created.id)}/instances`, { originalStart }, Exception);
    if (instance === undefined) throw new Error(`the changed occurrence of ${originalStart} could not be kept, so nothing changed`);
    await this.google.call(account, "PATCH", eventPath(calendar, instance.id), writeQuery(false), body);
  }

  private async exceptions(account: Account, calendar: string, series: GoogleEvent): Promise<Exception[]> {
    if (series.iCalUID === undefined) return [];
    const events = await this.google.list(account, eventsPath(calendar), { iCalUID: series.iCalUID, showDeleted: "true", maxResults: "2500" }, Exception);
    return events.filter((event) => event.recurringEventId === series.id && event.originalStartTime !== undefined);
  }

  private async countBefore(account: Account, calendar: string, { event, series, exceptions }: { event: GoogleEvent; series: GoogleEvent; exceptions: Exception[] }): Promise<number> {
    const rules = this.rulesOf(series);
    const slot = this.slotOf(event, rules.zone);
    const query = { showDeleted: "true", maxResults: "2500", timeMax: Temporal.Instant.fromEpochMilliseconds(slot).toString() };
    const instances = await this.google.list(account, `${eventPath(calendar, series.id)}/instances`, query, Exception);
    const slots = [...instances, ...exceptions].map((instance) => this.slotOf(instance, rules.zone));
    return new Set([...slots, ...rules.excluded()].filter((epoch) => epoch < slot)).size;
  }

  private rulesOf(series: GoogleEvent): RepeatRules {
    if ("date" in series.start) return new RepeatRules(series.recurrence ?? [], "UTC", true);
    return new RepeatRules(series.recurrence ?? [], series.start.timeZone ?? "UTC", false);
  }

  private slotOf(event: Exception | GoogleEvent, zone: string): number {
    const slot = event.originalStartTime ?? event.start;
    if (slot === undefined) throw new Error("Google left out the time of an occurrence");
    return this.epoch(Moment.parse(slot), zone);
  }

  private epoch({ date, dateTime, timeZone }: Written, zone: string): number {
    if (date) return Temporal.PlainDate.from(date).toZonedDateTime(zone).epochMilliseconds;
    const time = dateTime ?? "";
    if (/(Z|[+-]\d{2}:\d{2})$/.test(time)) return Temporal.Instant.from(time).epochMilliseconds;
    return Temporal.PlainDateTime.from(time).toZonedDateTime(timeZone ?? zone).epochMilliseconds;
  }

  private zonesOf(given: { startTimeZone?: string | undefined; endTimeZone?: string | undefined }, usual: Zones): Zones {
    const start = given.startTimeZone === undefined ? usual.start : new Zone(given.startTimeZone);
    const end = given.endTimeZone ?? given.startTimeZone;
    return { start, end: end === undefined ? usual.end : new Zone(end) };
  }

  private moved(time: LocalTime, from: Zone, to: Zone): LocalTime {
    return Zone.isDay(time) || from.id === to.id ? time : to.local(from.instant(time));
  }

  private async calendars() {
    const lists = await Promise.all(this.google.accounts().map(async (account) => ({ account, calendars: await this.calendarList(account) })));
    return lists.flatMap(({ account, calendars }) =>
      calendars.map((calendar) => ({
        account: account.email,
        id: calendar.id,
        name: calendar.summaryOverride ?? calendar.summary,
        primary: calendar.primary === true,
        selected: calendar.selected === true,
        writable: isWritable(calendar),
        timeZone: calendar.timeZone,
      })),
    );
  }

  private async events(input: z.output<typeof Range> & { calendars?: string[] | undefined; query?: string | undefined }): Promise<{ timeZone: string; events: CalendarEvent[]; more: boolean }> {
    const account = this.google.account(input.account);
    const zone = await this.zone(input.timeZone, input.account);
    const ids = input.calendars ?? (await this.calendarList(account)).filter((calendar) => calendar.selected === true).map((calendar) => calendar.id);
    const query = { singleEvents: "true", orderBy: "startTime", maxResults: "250", timeMin: zone.instant(input.from), timeMax: zone.instant(input.to), ...(input.query && { q: input.query }) };
    const pages = await Promise.all(ids.map(async (calendar) => ({ calendar, page: EventPage.parse(await this.google.call(account, "GET", eventsPath(calendar), query)) })));
    const events = pages.flatMap(({ calendar, page }) => page.items.map((event) => this.shown(event, account, calendar, zone)));
    return { timeZone: zone.id, events: events.sort(byStart), more: pages.some(({ page }) => page.nextPageToken !== undefined) };
  }

  private async freeTime(input: z.output<typeof Range> & { calendars: string[]; minutes: number }): Promise<{ timeZone: string; free: { start: LocalTime; end: LocalTime }[] }> {
    const zone = await this.zone(input.timeZone, input.account);
    const request = { timeMin: zone.instant(input.from), timeMax: zone.instant(input.to), timeZone: zone.id, items: input.calendars.map((id) => ({ id })) };
    const reply = FreeBusy.parse(await this.google.call(this.google.account(input.account), "POST", "freeBusy", {}, request));
    for (const [id, calendar] of Object.entries(reply.calendars)) if (calendar.errors !== undefined) throw new Error(`Google could not read the calendar ${id}`);
    const busy = Object.values(reply.calendars)
      .flatMap((calendar) => calendar.busy)
      .map((block) => ({ start: zone.local(block.start), end: zone.local(block.end) }))
      .sort(byStart);
    const gaps: { start: LocalTime; end: LocalTime }[] = [];
    let cursor = zone.local(zone.instant(input.from));
    for (const block of busy) {
      if (block.start > cursor) gaps.push({ start: cursor, end: block.start });
      if (block.end > cursor) cursor = block.end;
    }
    gaps.push({ start: cursor, end: zone.local(zone.instant(input.to)) });
    return { timeZone: zone.id, free: gaps.filter((gap) => zone.minutesBetween(gap.start, gap.end) >= input.minutes) };
  }

  private async read(account: Account, calendar: string, id: string) {
    return GoogleEvent.parse(await this.google.call(account, "GET", eventPath(calendar, id)));
  }

  private async calendarList(account: Account) {
    return CalendarPage.parse(await this.google.call(account, "GET", "users/me/calendarList", { maxResults: "250" })).items;
  }

  private shown(raw: GoogleEvent, account: Account, calendar: string, zone: Zone) {
    const local = (moment: Moment) => this.local(moment, zone);
    const shared = raw.extendedProperties?.shared;
    return {
      account: account.email,
      calendar,
      id: raw.id,
      title: raw.summary,
      start: local(raw.start),
      end: local(raw.end),
      location: raw.location,
      description: raw.description,
      guests: (raw.attendees ?? []).map((guest) => ({ email: guest.email, response: guest.responseStatus, note: guest.comment, isUser: guest.self })),
      meetLink: raw.hangoutLink,
      link: raw.htmlLink,
      recurrence: raw.recurrence,
      seriesId: raw.recurringEventId,
      startTimeZone: "dateTime" in raw.start ? raw.start.timeZone : undefined,
      endTimeZone: "dateTime" in raw.end ? raw.end.timeZone : undefined,
      busy: raw.transparency !== "transparent",
      visibility: raw.visibility ?? "default",
      color: COLOR_NAMES.find((name) => COLORS[name].eventColor === raw.colorId),
      reminders: raw.reminders?.useDefault === false ? (raw.reminders.overrides ?? []).map(({ minutes }) => minutes) : null,
      guestsCanModify: raw.guestsCanModify ?? false,
      guestsCanInviteOthers: raw.guestsCanInviteOthers ?? true,
      guestsCanSeeOtherGuests: raw.guestsCanSeeOtherGuests ?? true,
      todoId: shared?.monetaTodo,
      done: shared?.monetaDone === "true",
    };
  }

  private local(moment: Moment, zone: Zone): LocalTime {
    return "date" in moment ? LocalTime.parse(moment.date) : zone.local(moment.dateTime);
  }

  private when(time: LocalTime, zone: Zone, eventZone: Zone): Written {
    if (Zone.isDay(time)) return { date: time, dateTime: null, timeZone: null };
    return { dateTime: `${this.moved(time, zone, eventZone)}:00`, timeZone: eventZone.id, date: null };
  }
}
