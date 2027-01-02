import { escape } from "../auth/consent-page";
import { page } from "./page";

const UPDATED = "January 2, 2027";

const PRIVACY: [heading: string, text: string][] = [
  ["On our server", "Your account ID and email address, the accounts you connect and the keys that give access to them, your to-dos and settings, and a code that lets us send updates to your iPhone. To-dos, settings and account keys are encrypted."],
  ["Your calendar events", "We don't store your events on our server. The app reads them from Google or Microsoft and keeps a copy on your iPhone. Events and Google contacts pass through our server only when you use a booking page or connect an AI app."],
  ["On your iPhone", "We don't send your iPhone calendars, Apple Reminders, iPhone contacts, workouts or sleep to our server. Changes you make to iPhone calendars and reminders are saved on your iPhone, which may sync them with accounts you set up there, such as iCloud. If you invite someone, their email address goes to Google or Microsoft with the event."],
  ["Booking pages", "When someone books a time, their name, email address and note go into your calendar."],
  ["AI apps", "An AI app gets access only if you allow it. It can then read and change your calendars, events, to-dos and settings, and find your contacts. You can disconnect it in Settings."],
  ["Who else handles data", "Cloudflare runs our server. Google, Microsoft, Zoom and Apple handle data for the accounts you connect. We don't sell data, show ads or track you."],
  ["Google data", "Moneta's use and transfer of information received from Google APIs follows the Google API Services User Data Policy, including the Limited Use requirements."],
  ["Deleting your data", "In Moneta, open Settings, then Accounts, then Delete account. This removes your data from our server and ends our access to your connected accounts. Events stay in your calendars."],
];

const contact = (email: string) => `<div class="links"><a class="button" href="mailto:${escape(email)}">${escape(email)}</a></div>`;

export function privacyPage(email: string): Response {
  const sections = PRIVACY.map(([heading, text]) => `<h2>${heading}</h2><p>${text}</p>`).join("\n");
  return page("Privacy at Moneta", `<h1>Privacy at Moneta</h1><p>Updated ${UPDATED}</p>\n${sections}\n<h2>Questions</h2>${contact(email)}`);
}

export function supportPage(email: string): Response {
  return page("Moneta support", `<h1>Moneta support</h1><p>Write to us if something is wrong or missing. It helps to say what you tapped and what happened.</p>${contact(email)}
<div class="links"><a class="button" href="/privacy">Privacy</a></div>`);
}
