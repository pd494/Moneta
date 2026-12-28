import { z } from "zod";
import { fetchWithTimeout } from "../core/outbound";
import { Email, LocalTime, type AccountId } from "../core/protocol";
import type { UserDO } from "../core/user-durable-object";
import { Zone } from "../core/zone";
import { McpTools, type Tool } from "./mcp-tools";

const GOOGLE_CALENDAR_API = "https://www.googleapis.com/calendar/v3";
const DEFAULT_LENGTH = { hours: 1 };
const DEFAULT_DAYS = { days: 1 };
const REFUSALS = {
  notFound: "the Google account is gone",
  needsReauth: "the Google account needs a new sign-in in Moneta",
  providerUnavailable: "Google is unavailable",
} as const;

const Moment = z.union([z.object({ date: z.string() }), z.object({ dateTime: z.string() })]);
const GoogleEvent = z.object({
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
  recurringEventId: z.string().optional(),
  recurrence: z.array(z.string()).optional(),
  attendees: z.array(z.looseObject({ email: z.string(), responseStatus: z.string().optional() })).optional(),
  extendedProperties: z.object({ shared: z.record(z.string(), z.string()).optional() }).optional(),
});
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
  recurrence: z.array(z.string().regex(/^(RRULE|EXDATE|RDATE):/)).describe("RFC 5545 lines, such as RRULE:FREQ=WEEKLY;BYDAY=MO."),
  location: z.string(),
  description: z.string(),
  meet: z.boolean().describe("true adds a Google Meet link. false removes it."),
  reminders: z.array(z.int().min(0).max(40320)).max(5).describe("Popup reminders, in minutes before the start."),
  notifyGuests: z.boolean().describe("true emails the guests about the change. Default: false."),
});
const NewEvent = OnCalendar.extend(EventFields.partial().required({ title: true, start: true, end: true }).shape).extend({ guests: z.array(Email).optional() });
const OneEvent = OnCalendar.extend({
  id: z.string(),
  scope: z.enum(["this", "all"]).default("this").describe("For an occurrence of a repeating event: this occurrence, or the whole series."),
  notifyGuests: z.boolean().optional(),
});
const EventChange = OneEvent.extend(EventFields.partial().shape).extend({ addGuests: z.array(Email).optional(), removeGuests: z.array(Email).optional() });
const Range = Place.extend({ from: LocalTime, to: LocalTime });

type Account = { id: AccountId; email: string; status: string };
type CalendarEvent = ReturnType<GoogleCalendar["shown"]>;

const eventsPath = (calendar: string) => `calendars/${segment(calendar)}/events`;
const eventPath = (calendar: string, id: string) => `${eventsPath(calendar)}/${segment(id)}`;
const writeQuery = (notifyGuests: boolean | undefined) => ({ conferenceDataVersion: "1", sendUpdates: notifyGuests ? "all" : "none" });
const newMeet = () => ({ createRequest: { requestId: crypto.randomUUID(), conferenceSolutionKey: { type: "hangoutsMeet" } } });
const popups = (minutes: number[]) => ({ useDefault: false, overrides: minutes.map((before) => ({ method: "popup", minutes: before })) });
const isWritable = ({ accessRole }: { accessRole: string }) => accessRole === "owner" || accessRole === "writer";
const byStart = (a: { start: LocalTime }, b: { start: LocalTime }) => a.start.localeCompare(b.start);
const sameEmail = (a: string, b: string) => a.toLowerCase() === b.toLowerCase();

function segment(id: string): string {
  if (id === "." || id === "..") throw new Error(`"${id}" is not a calendar or event id`);
  return encodeURIComponent(id);
}

function checkSpan(start: LocalTime, end: LocalTime): void {
  if (Zone.isDay(start) !== Zone.isDay(end)) throw new Error("start and end must both be days or both be moments");
  if (end <= start) throw new Error("the end must come after the start");
}

function refuseWholeSeries(event: z.infer<typeof GoogleEvent>): void {
  if (event.recurrence !== undefined) throw new Error("this id is the whole series: use scope all, or the id of one occurrence from list_events");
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
      description: "Finds the free gaps of at least the given length between two times.",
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
        "Changes only the given fields of an event. With scope all, a new start moves the whole series by the same shift, but does not change its weekdays: give a new recurrence for that.",
      input: EventChange,
      annotations: { destructiveHint: true },
      run: (input) => this.update(input),
    }),
    McpTools.tool({
      name: "delete_event",
      title: "Delete event",
      description: "Deletes an event, or with scope all the whole series.",
      input: OneEvent,
      annotations: { destructiveHint: true },
      run: (input) => this.delete(input),
    }),
  ];

  constructor(private readonly user: UserDO) {}

  async zone(timeZone?: string, account?: string): Promise<Zone> {
    if (timeZone !== undefined) return new Zone(timeZone);
    return new Zone(Setting.parse(await this.call(this.account(account), "GET", "users/me/settings/timezone")).value);
  }

  async create(event: z.output<typeof NewEvent>, properties?: Record<string, string>): Promise<CalendarEvent> {
    checkSpan(event.start, event.end);
    const account = this.account(event.account);
    const zone = await this.zone(event.timeZone, event.account);
    const body = {
      summary: event.title,
      location: event.location,
      description: event.description,
      start: this.when(event.start, zone),
      end: this.when(event.end, zone),
      recurrence: event.recurrence,
      attendees: event.guests?.map((email) => ({ email })),
      conferenceData: event.meet ? newMeet() : undefined,
      reminders: event.reminders && popups(event.reminders),
      transparency: Zone.isDay(event.start) ? "transparent" : undefined,
      extendedProperties: properties && { shared: properties },
    };
    const created = await this.call(account, "POST", eventsPath(event.calendar), writeQuery(event.notifyGuests), body);
    return this.shown(GoogleEvent.parse(created), account, event.calendar, zone);
  }

  async update(change: z.output<typeof EventChange>, properties?: Record<string, string | null>): Promise<CalendarEvent> {
    const account = this.account(change.account);
    const zone = await this.zone(change.timeZone, change.account);
    const event = await this.read(account, change.calendar, change.id);
    if (event.status === "cancelled") throw new Error("the event is deleted");
    if (change.scope === "this" && event.recurringEventId !== undefined && change.recurrence !== undefined) throw new Error("a repeat change needs scope all");
    if (change.scope === "this") refuseWholeSeries(event);
    const target = change.scope === "all" && event.recurringEventId !== undefined ? await this.read(account, change.calendar, event.recurringEventId) : event;
    const local = (moment: z.infer<typeof Moment>) => this.local(moment, zone);
    const times = () => {
      const start = local(event.start);
      const newStart = change.start ?? start;
      const allDay = Zone.isDay(newStart);
      const switched = Zone.isDay(start) !== allDay;
      const switchedLength = allDay ? DEFAULT_DAYS : DEFAULT_LENGTH;
      const length = switched ? switchedLength : Zone.between(start, local(event.end));
      const newEnd = change.end ?? Zone.plus(newStart, length);
      checkSpan(newStart, newEnd);
      const seriesStart = local(target.start);
      if (target !== event && allDay !== Zone.isDay(seriesStart)) throw new Error("a series cannot change between all-day and timed, so delete it and create a new one");
      const slot = local(event.originalStartTime ?? event.start);
      const movedStart = target === event ? newStart : change.start === undefined ? seriesStart : Zone.plus(seriesStart, Zone.between(slot, newStart));
      return {
        start: this.when(movedStart, zone),
        end: this.when(Zone.plus(movedStart, Zone.between(newStart, newEnd)), zone),
        ...(switched && { transparency: allDay ? "transparent" : "opaque" }),
        ...(switched && !allDay && change.reminders === undefined && { reminders: { useDefault: true, overrides: null } }),
      };
    };
    const guests = () => {
      const kept = (target.attendees ?? []).filter((guest) => !change.removeGuests?.some((email) => sameEmail(email, guest.email)));
      const added = (change.addGuests ?? []).filter((email) => !kept.some((guest) => sameEmail(guest.email, email)));
      return [...kept, ...added.map((email) => ({ email }))];
    };
    const body = {
      summary: change.title,
      location: change.location,
      description: change.description,
      recurrence: change.recurrence,
      reminders: change.reminders && popups(change.reminders),
      conferenceData: change.meet === false ? null : change.meet && target.hangoutLink === undefined ? newMeet() : undefined,
      attendees: change.addGuests || change.removeGuests ? guests() : undefined,
      extendedProperties: properties && { shared: properties },
      ...(change.start !== undefined || change.end !== undefined ? times() : {}),
    };
    const patched = await this.call(account, "PATCH", eventPath(change.calendar, target.id), writeQuery(change.notifyGuests), body);
    return this.shown(GoogleEvent.parse(patched), account, change.calendar, zone);
  }

  async delete(target: z.output<typeof OneEvent>): Promise<{ deleted: string }> {
    const account = this.account(target.account);
    const event = await this.read(account, target.calendar, target.id);
    if (target.scope === "this") refuseWholeSeries(event);
    const id = target.scope === "all" ? (event.recurringEventId ?? event.id) : event.id;
    await this.call(account, "DELETE", eventPath(target.calendar, id), writeQuery(target.notifyGuests));
    return { deleted: id };
  }

  async blocks(todoId: string): Promise<CalendarEvent[]> {
    const found = await Promise.all(
      this.accounts().filter(({ status }) => status === "active").map(async (account) => {
        const [zone, calendars] = await Promise.all([this.zone(undefined, account.email), this.calendarList(account)]);
        const writable = calendars.filter(isWritable);
        const pages = await Promise.all(
          writable.map(async ({ id }) => {
            const page = EventPage.parse(await this.call(account, "GET", eventsPath(id), { sharedExtendedProperty: `monetaTodo=${todoId}` }));
            const series = new Set(page.items.map((event) => event.id));
            return page.items.filter(({ recurringEventId }) => recurringEventId === undefined || !series.has(recurringEventId)).map((event) => this.shown(event, account, id, zone));
          }),
        );
        return pages.flat();
      }),
    );
    return found.flat();
  }

  private async calendars() {
    const lists = await Promise.all(this.accounts().map(async (account) => ({ account, calendars: await this.calendarList(account) })));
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
    const account = this.account(input.account);
    const zone = await this.zone(input.timeZone, input.account);
    const ids = input.calendars ?? (await this.calendarList(account)).filter((calendar) => calendar.selected === true).map((calendar) => calendar.id);
    const query = { singleEvents: "true", orderBy: "startTime", maxResults: "250", timeMin: zone.instant(input.from), timeMax: zone.instant(input.to), ...(input.query && { q: input.query }) };
    const pages = await Promise.all(ids.map(async (calendar) => ({ calendar, page: EventPage.parse(await this.call(account, "GET", eventsPath(calendar), query)) })));
    const events = pages.flatMap(({ calendar, page }) => page.items.map((event) => this.shown(event, account, calendar, zone)));
    return { timeZone: zone.id, events: events.sort(byStart), more: pages.some(({ page }) => page.nextPageToken !== undefined) };
  }

  private async freeTime(input: z.output<typeof Range> & { calendars: string[]; minutes: number }): Promise<{ timeZone: string; free: { start: LocalTime; end: LocalTime }[] }> {
    const zone = await this.zone(input.timeZone, input.account);
    const request = { timeMin: zone.instant(input.from), timeMax: zone.instant(input.to), timeZone: zone.id, items: input.calendars.map((id) => ({ id })) };
    const reply = FreeBusy.parse(await this.call(this.account(input.account), "POST", "freeBusy", {}, request));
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
    return GoogleEvent.parse(await this.call(account, "GET", eventPath(calendar, id)));
  }

  private accounts(): Account[] {
    return this.user.vault.list().filter((account) => account.kind === "google");
  }

  private account(email?: string): Account {
    const accounts = this.accounts();
    const account = email === undefined ? accounts[0] : accounts.find((candidate) => sameEmail(candidate.email, email));
    if (account === undefined) throw new Error(email === undefined ? "no Google account is in Moneta" : `no Google account ${email} is in Moneta`);
    return account;
  }

  private async calendarList(account: Account) {
    return CalendarPage.parse(await this.call(account, "GET", "users/me/calendarList", { maxResults: "250" })).items;
  }

  private async call(account: Account, method: string, path: string, query: Record<string, string> = {}, body?: unknown): Promise<unknown> {
    const url = new URL(`${GOOGLE_CALENDAR_API}/${path}`);
    url.search = new URLSearchParams(query).toString();
    const send = async (rejected?: string) => {
      const token = await this.user.vault.mint(account.id, rejected);
      if (typeof token === "string") throw new Error(REFUSALS[token]);
      const headers = { authorization: `Bearer ${token.accessToken}`, "content-type": "application/json" };
      return { token: token.accessToken, response: await fetchWithTimeout(url.href, { method, headers, ...(body !== undefined && { body: JSON.stringify(body) }) }) };
    };
    const first = await send();
    const { response } = first.response.status === 401 ? await send(first.token) : first;
    if (!response.ok) throw new Error(`Google Calendar answered ${response.status}: ${await response.text()}`);
    return response.status === 204 ? null : response.json();
  }

  private shown(raw: z.infer<typeof GoogleEvent>, account: Account, calendar: string, zone: Zone) {
    const local = (moment: z.infer<typeof Moment>) => this.local(moment, zone);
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
      guests: (raw.attendees ?? []).map((guest) => ({ email: guest.email, response: guest.responseStatus })),
      meetLink: raw.hangoutLink,
      link: raw.htmlLink,
      recurrence: raw.recurrence,
      seriesId: raw.recurringEventId,
      todoId: shared?.monetaTodo,
      done: shared?.monetaDone === "true",
    };
  }

  private local(moment: z.infer<typeof Moment>, zone: Zone): LocalTime {
    return "date" in moment ? LocalTime.parse(moment.date) : zone.local(moment.dateTime);
  }

  private when(time: LocalTime, zone: Zone) {
    return Zone.isDay(time) ? { date: time, dateTime: null, timeZone: null } : { dateTime: `${time}:00`, timeZone: zone.id, date: null };
  }
}
