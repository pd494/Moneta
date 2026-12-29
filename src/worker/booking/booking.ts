import { z } from "zod";
import { sameText } from "../core/crypto";
import { logError } from "../core/log";
import { BOOKING_ENDING, Email, LocalTime } from "../core/protocol";
import type { UserDO } from "../core/user-durable-object";
import { Zone } from "../core/zone";
import { FreeBusy } from "../mcp/google-calendar";
import { WorkingHours } from "../mcp/settings";

const SETTING = "booking";
const DAILY_LIMIT = 20;
const FRESH_MS = 30_000;
const SETTLING_MS = 120_000;
const ATTEMPTS_PER_MINUTE = 60;
const ATTEMPTS_PER_VISITOR = 6;
const MINUTE_MS = 60_000;
const LONGEST_STEP = 30;
const MOST_CALENDARS = 50;

const Link = z.object({
  secret: z.string().regex(BOOKING_ENDING),
  on: z.boolean(),
  title: z.string().trim().min(1).max(200),
  host: z.string().trim().min(1).max(200),
  minutes: z.int().min(15).max(480),
  noticeHours: z.int().min(0).max(336),
  daysAhead: z.int().min(1).max(60),
  meet: z.boolean(),
  hours: WorkingHours.optional(),
});
const plain = (longest: number) => z.string().trim().max(longest).transform((text) => text.replace(/[\u0000-\u0009\u000b-\u001f\u007f]/g, ""));
export const BookingRequest = z.object({
  start: z.iso.datetime(),
  zone: z.string().max(64).default("UTC"),
  name: plain(100).transform((name) => name.replaceAll("\n", " ")).pipe(z.string().min(1)),
  email: Email,
  note: plain(1000).default(""),
});

type Link = z.infer<typeof Link>;
export type BookingRequest = z.infer<typeof BookingRequest>;
export type BookingOffer = Pick<Link, "title" | "host" | "minutes"> & { call: "meet" | "own" | undefined; zone: string; starts: string[] };
export type Booked = Pick<Link, "title" | "host"> & { start: string; end: string; callLink: string | undefined };
type Span = { start: number; end: number };
export type BookingRefusal = "closed" | "taken" | "full" | "unavailable";

const escaped = (text: string) => text.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;");
const step = (minutes: number) => Math.min(minutes, LONGEST_STEP);

export class Booking {
  private fresh: { at: number; key: string; offer: Promise<BookingOffer | BookingRefusal> } | undefined;
  private recent: (Span & { until: number })[] = [];
  private attempts: { at: number; visitor: string }[] = [];
  private last: Promise<unknown> = Promise.resolve();

  constructor(private readonly user: UserDO) {}

  async offer(secret: string): Promise<BookingOffer | BookingRefusal> {
    const link = this.link(secret);
    if (link === undefined) return "closed";
    const { workingHours, meetingLink, timeZone } = this.user.settings.all();
    const key = JSON.stringify([link, workingHours, meetingLink, timeZone]);
    if (this.fresh?.key !== key || Date.now() - this.fresh.at >= FRESH_MS) this.fresh = { at: Date.now(), key, offer: this.read(link) };
    const offer = await this.fresh.offer;
    if (offer === "unavailable") this.fresh = undefined;
    return offer;
  }

  book(secret: string, request: BookingRequest, visitor: string): Promise<Booked | BookingRefusal> {
    const turn = this.last.then(() => this.save(secret, request, visitor));
    this.last = turn.catch(() => undefined);
    return turn;
  }

  private async save(secret: string, request: BookingRequest, visitor: string): Promise<Booked | BookingRefusal> {
    const link = this.link(secret);
    if (link === undefined) return "closed";
    if (this.bookedToday() >= DAILY_LIMIT) return "full";
    if (!this.allowsAttempt(visitor)) return "unavailable";
    const offer = await this.read(link);
    if (typeof offer === "string") return offer;
    const start = Temporal.Instant.from(request.start);
    if (!offer.starts.includes(start.toString())) return "taken";
    const zone = new Zone(offer.zone);
    const local = zone.local(start.toString());
    const end = start.add({ minutes: link.minutes }).toString();
    const { meetingLink } = this.user.settings.all();
    const own = link.meet && meetingLink !== null ? meetingLink : undefined;
    try {
      const event = await this.user.calendar.create({
        calendar: "primary",
        title: `${link.title} with ${request.name}`,
        start: local,
        end: zone.local(end),
        description: escaped([request.email, request.note].filter((line) => line !== "").join("\n\n")),
        timeZone: offer.zone,
        visibility: "private",
        location: own,
        meet: link.meet && own === undefined,
      });
      this.countBooking();
      this.recent.push({ start: start.epochMilliseconds, end: Date.parse(end), until: Date.now() + SETTLING_MS });
      this.fresh = undefined;
      return { title: link.title, host: link.host, start: start.toString(), end, callLink: own ?? event.meetLink };
    } catch (error) {
      logError("saving a booking failed", {}, error);
      return "unavailable";
    }
  }

  private async read(link: Link): Promise<BookingOffer | BookingRefusal> {
    try {
      const { zone, busy } = await this.busy(link);
      return { title: link.title, host: link.host, minutes: link.minutes, call: this.call(link), zone: zone.id, starts: this.starts(link, zone, busy) };
    } catch (error) {
      logError("reading the free times failed", {}, error);
      return "unavailable";
    }
  }

  private call(link: Link): BookingOffer["call"] {
    if (!link.meet) return undefined;
    return this.user.settings.all().meetingLink === null ? "meet" : "own";
  }

  private allowsAttempt(visitor: string): boolean {
    const now = Date.now();
    this.attempts = this.attempts.filter(({ at }) => now - at < MINUTE_MS);
    const own = this.attempts.filter((attempt) => attempt.visitor === visitor);
    if (own.length >= ATTEMPTS_PER_VISITOR || this.attempts.length >= ATTEMPTS_PER_MINUTE) return false;
    this.attempts.push({ at: now, visitor });
    return true;
  }

  private async busy(link: Link): Promise<{ zone: Zone; busy: Span[] }> {
    const { google, calendar, calendars, settings } = this.user;
    const now = Temporal.Now.instant();
    const range = { timeMin: now.toString(), timeMax: now.add({ hours: 24 * (link.daysAhead + 2) }).toString() };
    const [zone, replies] = await Promise.all([
      calendar.zone(settings.all().timeZone ?? undefined),
      Promise.all(
        google.accounts().filter(({ status }) => status === "active").map(async (account) => {
          const ids = (await calendars.list(account)).filter(({ accessRole }) => accessRole === "owner").map(({ id }) => id);
          const items = ids.slice(0, MOST_CALENDARS).map((id) => ({ id }));
          return FreeBusy.parse(await google.call(account, "POST", "freeBusy", {}, { ...range, items }));
        }),
      ),
    ]);
    const read = replies.flatMap((reply) => Object.values(reply.calendars));
    if (read.length === 0 || read.some(({ errors }) => errors !== undefined)) throw new Error("a calendar could not be read");
    this.recent = this.recent.filter(({ until }) => until > Date.now());
    return { zone, busy: [...this.recent, ...read.flatMap((entry) => entry.busy).map(({ start, end }) => ({ start: Date.parse(start), end: Date.parse(end) }))] };
  }

  private starts(link: Link, zone: Zone, busy: Span[]): string[] {
    const { start: opens, end: closes, days } = link.hours ?? this.user.settings.all().workingHours;
    const earliest = Date.now() + link.noticeHours * 60 * MINUTE_MS;
    const today = LocalTime.parse(zone.now().slice(0, 10));
    const starts: string[] = [];
    for (let ahead = 0; ahead <= link.daysAhead; ahead += 1) {
      const day = Zone.plus(today, { days: ahead });
      if (!days.includes((Temporal.PlainDate.from(day).dayOfWeek % 7) + 1)) continue;
      for (let minute = opens; minute + link.minutes <= closes; minute += step(link.minutes)) {
        const instant = zone.instant(Zone.plus(day, { minutes: minute }));
        const start = Date.parse(instant);
        const end = start + link.minutes * MINUTE_MS;
        if (start >= earliest && !busy.some((block) => block.start < end && start < block.end)) starts.push(instant);
      }
    }
    return [...new Set(starts)];
  }

  private link(secret: string): Link | undefined {
    const link = Link.safeParse(this.user.settings.stored(SETTING)).data;
    return link?.on && sameText(secret.toLowerCase(), link.secret.toLowerCase()) ? link : undefined;
  }

  private bookedToday(): number {
    const saved = this.user.storage.kv.get<{ day: string; count: number }>(SETTING);
    return saved?.day === this.day() ? saved.count : 0;
  }

  private countBooking(): void {
    this.user.storage.kv.put(SETTING, { day: this.day(), count: this.bookedToday() + 1 });
  }

  private day(): string {
    return new Date().toISOString().slice(0, 10);
  }
}
