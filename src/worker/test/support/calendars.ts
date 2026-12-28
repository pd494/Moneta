import { GOOGLE_CALENDAR, GRAPH, TOKEN_ENDPOINT } from "./endpoints";
import { ACCESS_LIFETIME_SECONDS } from "./accounts";
import { authed } from "./http";
import { jsonOf, type ProviderCall, type ProviderReplies, type ProviderReply } from "./providers";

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

export const TIME_ZONE = "America/New_York";
export const CALENDAR_LIST = `GET ${GOOGLE_CALENDAR}/users/me/calendarList`;
export const TIME_ZONE_SETTING = `GET ${GOOGLE_CALENDAR}/users/me/settings/timezone`;
export const FREE_BUSY = `POST ${GOOGLE_CALENDAR}/freeBusy`;

export function events(method: string, calendar = "primary", id?: string): string {
  const path = `${GOOGLE_CALENDAR}/calendars/${encodeURIComponent(calendar)}/events`;
  return `${method} ${id === undefined ? path : `${path}/${encodeURIComponent(id)}`}`;
}

export function googleCalendar(calendars = [{ id: "primary", summary: "Me", accessRole: "owner", primary: true, selected: true }]): ProviderReplies {
  return {
    ...accessReply("google"),
    [TIME_ZONE_SETTING]: () => Response.json({ value: TIME_ZONE }),
    [CALENDAR_LIST]: () => Response.json({ items: calendars }),
    ...Object.fromEntries(calendars.map(({ id }) => [events("GET", id), () => Response.json({ items: [] })])),
  };
}

export type StoredEvent = Record<string, unknown> & { id: string };

const isRecord = (value: unknown): value is Record<string, unknown> => typeof value === "object" && value !== null && !Array.isArray(value);

function patchedLikeGoogle(old: Record<string, unknown>, change: Record<string, unknown>): Record<string, unknown> {
  const result = { ...old };
  for (const [field, value] of Object.entries(change)) {
    const before = old[field];
    if (value === null) delete result[field];
    else result[field] = isRecord(before) && isRecord(value) ? patchedLikeGoogle(before, value) : value;
  }
  return result;
}

function withOffset(moment: unknown): unknown {
  if (!isRecord(moment) || typeof moment.dateTime !== "string" || typeof moment.timeZone !== "string") return moment;
  return { dateTime: Temporal.PlainDateTime.from(moment.dateTime).toZonedDateTime(moment.timeZone).toString({ timeZoneName: "never" }), timeZone: moment.timeZone };
}

function todoOf(event: StoredEvent): unknown {
  const properties = event.extendedProperties;
  return isRecord(properties) && isRecord(properties.shared) ? properties.shared.monetaTodo : undefined;
}

function merged(old: StoredEvent, change: Record<string, unknown>): StoredEvent {
  const event = patchedLikeGoogle(old, change);
  return { ...event, id: old.id, start: withOffset(event.start), end: withOffset(event.end) };
}

export function eventStore(ids: string[], seeded: StoredEvent[] = []): { stored: Map<string, StoredEvent>; replies: ProviderReplies } {
  const stored = new Map(seeded.map((event) => [event.id, event]));
  const fresh = [...ids];
  const save = (event: StoredEvent) => {
    stored.set(event.id, event);
    return Response.json(event);
  };
  const each = [...ids, ...seeded.map((event) => event.id)].flatMap((id): [string, ProviderReply][] => [
    [events("GET", "primary", id), () => Response.json(stored.get(id))],
    [events("PATCH", "primary", id), (call) => save(merged(stored.get(id) ?? { id }, jsonOf(call)))],
    [
      events("DELETE", "primary", id),
      () => {
        stored.delete(id);
        return noContent();
      },
    ],
  ]);
  const listed = (call: ProviderCall) => {
    const [, todoId] = (call.url.searchParams.get("sharedExtendedProperty") ?? "").split("=");
    return [...stored.values()].filter((event) => todoId === undefined || todoOf(event) === todoId);
  };
  return {
    stored,
    replies: {
      ...Object.fromEntries(each),
      [events("GET")]: (call) => Response.json({ items: listed(call) }),
      [events("POST")]: (call) => save(merged({ id: fresh.shift() ?? "no-id-left", status: "confirmed" }, jsonOf(call))),
    },
  };
}
