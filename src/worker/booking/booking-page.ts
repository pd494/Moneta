import { escape } from "../auth/consent-page";
import { page } from "../core/page";
import type { Booked, BookingOffer, BookingRefusal } from "./booking";

const PICKER = `
const { starts, minutes } = JSON.parse(document.getElementById("data").textContent);
const zone = Intl.DateTimeFormat().resolvedOptions().timeZone;
const day = new Intl.DateTimeFormat(undefined, { weekday: "long", month: "long", day: "numeric" });
const clock = new Intl.DateTimeFormat(undefined, { hour: "numeric", minute: "2-digit" });
const list = document.getElementById("list"), form = document.getElementById("form"), chosen = document.getElementById("chosen");
document.getElementById("zone").textContent = "Times are in " + zone.replaceAll("_", " ") + ".";
form.elements.zone.value = zone;
let shown, times;
for (const start of starts) {
  const date = new Date(start), name = day.format(date);
  if (name !== shown) {
    shown = name;
    list.append(Object.assign(document.createElement("h2"), { textContent: name }));
    times = list.appendChild(Object.assign(document.createElement("div"), { className: "times" }));
  }
  const button = Object.assign(document.createElement("button"), { type: "button", textContent: clock.format(date) });
  button.addEventListener("click", () => {
    form.elements.start.value = start;
    chosen.textContent = name + ", " + clock.formatRange(date, new Date(date.getTime() + minutes * 60000));
    list.hidden = true;
    form.hidden = false;
    form.elements.name.focus();
    scrollTo(0, 0);
  });
  times.append(button);
}
document.getElementById("back").addEventListener("click", () => { form.hidden = true; list.hidden = false; });
form.addEventListener("submit", () => { form.querySelector(".main").disabled = true; });
addEventListener("pageshow", () => { form.querySelector(".main").disabled = false; });`;

const MESSAGES: Record<BookingRefusal | "invalid", { status: number; title: string; text: string; again: boolean }> = {
  closed: { status: 404, title: "This link isn't open", text: "Ask the person who sent it for a new one.", again: false },
  taken: { status: 409, title: "That time was just taken", text: "Pick another one.", again: true },
  full: { status: 429, title: "No more bookings today", text: "Try again tomorrow.", again: false },
  unavailable: { status: 503, title: "The calendar can't be read right now", text: "Try again in a minute.", again: true },
  invalid: { status: 400, title: "Something is missing", text: "Fill in your name and email.", again: true },
};

export function offerPage(offer: BookingOffer): Response {
  const heading = `<h1>${escape(offer.title)}</h1><p>${offer.minutes} min with ${escape(offer.host)}${offer.call === undefined ? "" : offer.call === "meet" ? " on Google Meet" : " on a video call"}</p>`;
  if (offer.starts.length === 0) return page(offer.title, `${heading}<h2>No free times right now</h2><p>Check again in a few days.</p>`);
  const data = JSON.stringify({ starts: offer.starts, minutes: offer.minutes }).replaceAll("<", "\\u003c");
  const body = `${heading}<p id="zone"></p>
<noscript><p>Turn on JavaScript to pick a time.</p></noscript>
<div id="list"></div>
<form id="form" method="post" hidden>
  <h2 id="chosen" aria-live="polite"></h2>
  <button class="quiet" id="back" type="button">Pick another time</button>
  <input type="hidden" name="start"><input type="hidden" name="zone">
  <label>Name<input name="name" autocomplete="name" maxlength="100" required></label>
  <label>Email<input name="email" type="email" autocomplete="email" maxlength="320" required></label>
  <label>Note, if you like<textarea name="note" maxlength="1000"></textarea></label>
  <button class="main">Book it</button>
</form>
<script type="application/json" id="data">${data}</script>`;
  return page(offer.title, body, 200, PICKER);
}

const compact = (instant: string) => instant.replace(/[-:]|\.\d+/g, "");
const line = (text: string) => text.replace(/([\\;,])/g, "\\$1").replace(/\r?\n/g, "\\n");

export function bookedPage(booked: Booked, zone: string): Response {
  const at = (zoneId: string) => new Intl.DateTimeFormat("en", { weekday: "long", month: "long", day: "numeric", hour: "numeric", minute: "2-digit", timeZone: zoneId, timeZoneName: "short" });
  let format: Intl.DateTimeFormat;
  try {
    format = at(zone);
  } catch {
    format = at("UTC");
  }
  const title = `${booked.title} with ${booked.host}`;
  const span = `${compact(booked.start)}/${compact(booked.end)}`;
  const google = new URL("https://calendar.google.com/calendar/render");
  google.search = new URLSearchParams({ action: "TEMPLATE", text: title, dates: span, ...(booked.callLink && { location: booked.callLink }) }).toString();
  const file = [
    "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Moneta//Booking//EN", "BEGIN:VEVENT", `UID:${crypto.randomUUID()}`, `DTSTAMP:${compact(new Date().toISOString())}`,
    `DTSTART:${compact(booked.start)}`, `DTEND:${compact(booked.end)}`, `SUMMARY:${line(title)}`, ...(booked.callLink ? [`LOCATION:${line(booked.callLink)}`] : []), "END:VEVENT", "END:VCALENDAR", "",
  ].join("\r\n");
  const call = booked.callLink ? `<a class="button" href="${escape(booked.callLink)}">Call link</a>` : "";
  return page(
    title,
    `<h1>You're booked</h1><p>${escape(title)}</p><h2>${escape(format.format(new Date(booked.start)))}</h2><p>No email is sent, so save it to your calendar.</p>
<div class="links"><a class="button" href="${escape(google.href)}">Google Calendar</a><a class="button" download="booking.ics" href="data:text/calendar;charset=utf-8,${encodeURIComponent(file)}">Other calendars</a>${call}</div>`,
  );
}

export function refusalPage(refusal: BookingRefusal | "invalid"): Response {
  const { status, title, text, again } = MESSAGES[refusal];
  return page(title, `<h1>${title}</h1><p>${text}</p>${again ? `<div class="links"><a class="button" href="?">Back to the times</a></div>` : ""}`, status);
}
