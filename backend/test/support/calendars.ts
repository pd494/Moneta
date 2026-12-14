import { GOOGLE_CALENDAR, GRAPH, TOKEN_ENDPOINT } from "./endpoints";
import { ACCESS_LIFETIME_SECONDS } from "./accounts";
import { authed } from "./http";
import { jsonOf, type ProviderCall, type ProviderReplies } from "./providers";

const DAY_MS = 24 * 60 * 60 * 1000;
export const CHANNEL_LIFETIME_MS = 7 * DAY_MS;
export const SUBSCRIPTION_LIFETIME_MS = 2 * DAY_MS;
export const CALENDAR_ACCESS_TOKEN = "calendar-access";

export const STOP_CHANNEL = `POST ${GOOGLE_CALENDAR}/channels/stop`;
export const CREATE_SUBSCRIPTION = `POST ${GRAPH}/subscriptions`;

export type ChannelRequest = { id: string; type: string; address: string; token: string; params: { ttl: string } };
export type SubscriptionRequest = {
  changeType: string;
  notificationUrl: string;
  lifecycleNotificationUrl: string;
  resource: string;
  expirationDateTime: string;
  clientState: string;
};

export function channelWatch(calendar: string | null): string {
  if (calendar === null) return `POST ${GOOGLE_CALENDAR}/users/me/calendarList/watch`;
  return `POST ${GOOGLE_CALENDAR}/calendars/${encodeURIComponent(calendar)}/events/watch`;
}

export function subscription(method: "PATCH" | "DELETE", id: string): string {
  return `${method} ${GRAPH}/subscriptions/${id}`;
}

export function accessReply(kind: "google" | "microsoft", lifetimeSeconds = ACCESS_LIFETIME_SECONDS): ProviderReplies {
  return { [TOKEN_ENDPOINT[kind]]: () => Response.json({ access_token: CALENDAR_ACCESS_TOKEN, expires_in: lifetimeSeconds }) };
}

export function openChannel(call: ProviderCall): Response {
  return Response.json({ resourceId: `resource-${jsonOf<ChannelRequest>(call).id}`, expiration: String(Date.now() + CHANNEL_LIFETIME_MS) });
}

export function unwatchable(): Response {
  return Response.json({ error: { errors: [{ reason: "pushNotSupportedForRequestedResource" }] } }, { status: 400 });
}

export function noContent(): Response {
  return new Response(null, { status: 204 });
}

export function subscriptionId(calendar: string): string {
  return `sub-${calendar}`;
}

export function calendarOfSubscription(call: ProviderCall): string {
  return decodeURIComponent(jsonOf<SubscriptionRequest>(call).resource.split("/")[2] ?? "");
}

export function openSubscription(call: ProviderCall): Response {
  return Response.json({ id: subscriptionId(calendarOfSubscription(call)), expirationDateTime: new Date(Date.now() + SUBSCRIPTION_LIFETIME_MS).toISOString() });
}

export function watch(session: string, account: string, calendars: unknown): Promise<Response> {
  return authed(session, `/v1/accounts/${account}/watch`, "POST", { calendars });
}

export type OpenedChannel = ChannelRequest & { calendar: string | null };

function calendarOfWatch(key: string): string | null {
  if (key === channelWatch(null)) return null;
  return decodeURIComponent(key.slice(`POST ${GOOGLE_CALENDAR}/calendars/`.length, -"/events/watch".length));
}

export function channelsOpened(calls: readonly ProviderCall[]): OpenedChannel[] {
  return calls.filter((call) => call.key.endsWith("/watch")).map((call) => ({ ...jsonOf<ChannelRequest>(call), calendar: calendarOfWatch(call.key) }));
}

export function channelOpened(calls: readonly ProviderCall[], calendar: string | null, nth = 0): OpenedChannel {
  const channel = channelsOpened(calls).filter((opened) => opened.calendar === calendar)[nth];
  if (channel === undefined) throw new Error(`no channel was opened for ${calendar ?? "the calendar list"}`);
  return channel;
}
