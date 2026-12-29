import { beforeEach, describe, expect, it } from "vitest";
import { signIn } from "../support/accounts";
import { events, FREE_BUSY, googleCalendar } from "../support/calendars";
import { postPatches, send, userKeyOf } from "../support/http";
import { callsTo, fakeProviders, jsonOf, type ProviderReplies } from "../support/providers";

const SECRET = "s".repeat(43);
const EVERY_DAY = { start: 540, end: 660, days: [1, 2, 3, 4, 5, 6, 7] };
const LINK = { secret: SECRET, on: true, title: "Coffee", host: "Sam <Lee>", minutes: 60, noticeHours: 0, daysAhead: 3, meet: false };
const VISITOR = { name: "Jo", email: "jo@example.com", note: "About <b>plans</b>", zone: "Europe/Paris" };

let session: string;
let path: string;

const setting = (id: string, value: unknown) => ({ patchId: crypto.randomUUID(), kind: "setting", id, set: { value: JSON.stringify(value) } });
const open = (link: object = {}) => postPatches(session, [setting("booking", { ...LINK, ...link }), setting("workingHours", EVERY_DAY)]);
const book = (fields: Record<string, string>, visitor: string = crypto.randomUUID()) =>
  send(path, { method: "POST", body: new URLSearchParams(fields), headers: { "cf-connecting-ip": visitor } });

type Moment = { dateTime: string; timeZone: string };
type NewEvent = { start: Moment; end: Moment };

const instant = ({ dateTime, timeZone }: Moment) => Temporal.PlainDateTime.from(dateTime).toZonedDateTime(timeZone).toInstant().toString();
const saved = (event: NewEvent) =>
  Response.json({ ...event, start: { dateTime: instant(event.start) }, end: { dateTime: instant(event.end) }, id: "booked", status: "confirmed" });

function calendar(busy: { start: string; end: string }[] = [], more: ProviderReplies = {}) {
  return fakeProviders({
    ...googleCalendar(),
    [FREE_BUSY]: () => Response.json({ calendars: { primary: { busy } } }),
    [events("POST")]: (call) => saved(jsonOf(call)),
    ...more,
  });
}

async function starts(): Promise<string[]> {
  const html = await (await send(path)).text();
  return JSON.parse(/id="data">(.*?)<\/script>/.exec(html)?.[1] ?? '{"starts":[]}').starts;
}

beforeEach(async () => {
  session = await signIn();
  path = `/book/${userKeyOf(session)}.${SECRET}`;
});

describe("the booking page", () => {
  it("offers only free times in the working hours", async () => {
    calendar();
    await open();
    const free = await starts();
    const zoned = free.map((start) => Temporal.Instant.from(start).toZonedDateTimeISO("America/New_York"));
    expect(free.length).toBeGreaterThanOrEqual(9);
    expect(new Set(zoned.map((time) => time.toPlainTime().toString()))).toEqual(new Set(["09:00:00", "09:30:00", "10:00:00"]));
    const [first = ""] = free;
    calendar([{ start: first, end: Temporal.Instant.from(first).add({ minutes: 1 }).toString() }]);
    await open({ title: "Tea" });
    expect(await starts()).not.toContain(first);
  });

  it("keeps the notice and escapes the names", async () => {
    calendar();
    await open({ noticeHours: 336 });
    const response = await send(path);
    const html = await response.text();
    expect(html).toContain("Sam &#60;Lee&#62;");
    expect(html).toContain("No free times");
    expect(response.headers.get("content-security-policy")).toContain("default-src 'none'");
  });

  it("books a time as a private event without any guests or emails", async () => {
    const calls = calendar();
    await open();
    const [start = ""] = await starts();
    const response = await book({ ...VISITOR, start });
    expect(response.status).toBe(200);
    expect(await response.text()).toContain("You're booked");
    const [created] = callsTo(calls, events("POST"));
    expect(created?.url.searchParams.get("sendUpdates")).toBe("none");
    const event = jsonOf<Record<string, unknown>>(created);
    expect(event).toMatchObject({ summary: "Coffee with Jo", visibility: "private", description: "jo@example.com\n\nAbout &lt;b&gt;plans&lt;/b&gt;" });
    expect(event).not.toHaveProperty("attendees");
  });

  it("does not book a time that was taken in the meantime or never offered", async () => {
    calendar();
    await open();
    const [start = ""] = await starts();
    const calls = calendar([{ start, end: Temporal.Instant.from(start).add({ hours: 1 }).toString() }]);
    expect((await book({ ...VISITOR, start })).status).toBe(409);
    expect((await book({ ...VISITOR, start: "2030-01-01T03:00:00Z" })).status).toBe(409);
    expect((await book({ ...VISITOR, start, email: "nobody" })).status).toBe(400);
    expect(callsTo(calls, events("POST"))).toEqual([]);
  });

  it("books one of two people who want the same time", async () => {
    const busy: { start: string; end: string }[] = [];
    calendar(busy, {
      [events("POST")]: (call) => {
        const event = jsonOf<NewEvent>(call);
        busy.push({ start: instant(event.start), end: instant(event.end) });
        return saved(event);
      },
    });
    await open();
    const [start = ""] = await starts();
    const answers = await Promise.all([book({ ...VISITOR, start }), book({ ...VISITOR, start, name: "Kim" })]);
    expect(answers.map(({ status }) => status).sort()).toEqual([200, 409]);
  });

  it("is closed when it is off, for a wrong link and when a calendar cannot be read", async () => {
    calendar();
    expect((await send(path)).status).toBe(404);
    await open({ on: false });
    expect((await send(path)).status).toBe(404);
    await open();
    expect((await send(path.replace("ss", "tt"))).status).toBe(404);
    expect((await send("/book/nothing")).status).toBe(404);
    calendar([], { [FREE_BUSY]: () => Response.json({ calendars: { primary: { busy: [], errors: [{ reason: "notFound" }] } } }) });
    await open({ title: "Tea" });
    expect((await send(path)).status).toBe(503);
  });

  it("puts the owner's own link on the event and shows it only after booking", async () => {
    const calls = calendar();
    await open({ secret: "coffee", meet: true, hours: { ...EVERY_DAY, start: 720, end: 780 } });
    await postPatches(session, [setting("meetingLink", "https://zoom.us/j/1")]);
    path = `/book/${userKeyOf(session)}.coffee`;
    const html = await (await send(path)).text();
    expect(html).toContain("on a video call");
    expect(html).not.toContain("zoom.us");
    const [start = ""] = await starts();
    expect(Temporal.Instant.from(start).toZonedDateTimeISO("America/New_York").hour).toBe(12);
    expect(await (await book({ ...VISITOR, start })).text()).toContain('href="https://zoom.us/j/1"');
    const event = jsonOf<Record<string, unknown>>(callsTo(calls, events("POST"))[0]);
    expect(event).toMatchObject({ location: "https://zoom.us/j/1" });
    expect(event).not.toHaveProperty("conferenceData");
  });

  it("keeps a booked time taken before Google shows it, and refuses other bodies", async () => {
    calendar();
    await open();
    const [start = ""] = await starts();
    expect((await book({ ...VISITOR, start, name: "Jo\nLee" })).status).toBe(200);
    expect((await book({ ...VISITOR, start })).status).toBe(409);
    expect((await send(path, { method: "POST", body: "{}" })).status).toBe(400);
  });

  it("slows down one visitor without stopping the others", async () => {
    calendar();
    await open();
    const [start = ""] = await starts();
    const never = { ...VISITOR, start: "2020-01-01T00:00:00Z" };
    for (let attempt = 0; attempt < 6; attempt += 1) expect((await book(never, "one")).status).toBe(409);
    expect((await book({ ...VISITOR, start }, "one")).status).toBe(503);
    expect((await book({ ...VISITOR, start }, "two")).status).toBe(200);
  });

  it("stops after 20 bookings in a day", async () => {
    calendar();
    await open({ minutes: 15, daysAhead: 10 });
    const free = await starts();
    for (const start of free.slice(0, 20)) expect((await book({ ...VISITOR, start })).status).toBe(200);
    expect((await book({ ...VISITOR, start: free[20] ?? "" })).status).toBe(429);
  });
});
