import { z } from "zod";

export const ACCOUNT_KINDS = ["google", "microsoft", "github", "linear"] as const;
export const SIGN_IN_KINDS: readonly AccountKind[] = ["google", "microsoft"];
export const ACCOUNT_STATUSES = ["active", "needsReauth"] as const;
export const DEVICE_ENVIRONMENTS = ["sandbox", "production"] as const;
const MAX_NOTIFICATIONS = 1000;

const HMAC_HEX = "[0-9a-f]{64}";
const SECRET = "[A-Za-z0-9_-]{43}";
const TICKET = `${HMAC_HEX}\\.${SECRET}`;
const AUTHORIZATION_PATTERN = new RegExp(`^(\\S+) mt_(${TICKET})$`);
const TICKET_PATTERN = new RegExp(`^${TICKET}$`);
const PROOF_PATTERN = new RegExp(`^${SECRET}$`);
const CHANNEL_TOKEN_PATTERN = new RegExp(`^${HMAC_HEX}\\.${HMAC_HEX}$`);
const LOOPBACK_HOSTS: readonly string[] = ["127.0.0.1", "localhost"];
const BEARER_SCHEME = "bearer";
const SIGN_IN_NEEDS_A_CHALLENGE = "sign-in needs a challenge";
const MAX_PATCHES = 200;
const MAX_WATCHED_CALENDARS = 200;
const MAX_CALENDAR_ID_LENGTH = 1024;
const MINUTES_PER_DAY = 1440;

export type AccountKind = (typeof ACCOUNT_KINDS)[number];
export type Token = { accessToken: string; expiresAt: number };
export type Refusal = "notFound" | "notCalendar" | "needsReauth" | "providerUnavailable";
export type Ticket = { userKey: string; secret: string };
export type StoredRecord = { kind: RecordKind; id: string; body: Record<string, unknown>; seq: number; deletedAt: number | null };
export type SocketMessage =
  | { type: "hello"; seq: number }
  | { type: "records"; seq: number; records: StoredRecord[] }
  | { type: "calendarsDirty"; accountId: string; calendars: string[] | "list" }
  | { type: "accountNeedsReauth"; accountId: string };

export function formatTicket(userKey: string, secret: string): string {
  return `${userKey}.${secret}`;
}

export function parseTicket(text: string): Ticket {
  const [userKey = "", secret = ""] = text.split(".");
  return { userKey, secret };
}

export function sessionToken(header: string | undefined): Ticket | undefined {
  const [, scheme, ticket] = AUTHORIZATION_PATTERN.exec(header ?? "") ?? [];
  if (scheme?.toLowerCase() !== BEARER_SCHEME || ticket === undefined) return undefined;
  return parseTicket(ticket);
}

function isReturnUrl(raw: string): boolean {
  const url = URL.parse(raw);
  if (url === null || url.username !== "" || url.password !== "") return false;
  const isApp = url.protocol === "moneta:" && url.host !== "";
  const isLoopback = url.protocol === "http:" && LOOPBACK_HOSTS.includes(url.hostname) && url.port !== "";
  return isApp || isLoopback;
}

export const Provider = z.enum(ACCOUNT_KINDS);
export const AccountId = z.string().regex(/^[0-9a-f]{32}$/, "malformed account id");
export const Email = z.string().regex(/^[^\s@]{1,64}@[^\s@]{1,255}$/);
export const Since = z.string().regex(/^\d{1,15}$/, "since must be a non-negative integer").transform(Number);
export const DeviceToken = z.string().toLowerCase().regex(/^[0-9a-f]{32,200}$/, "token must be 32 to 200 hex characters");

const Proof = z.string().regex(PROOF_PATTERN);
const Challenge = z.string(SIGN_IN_NEEDS_A_CHALLENGE).regex(PROOF_PATTERN, SIGN_IN_NEEDS_A_CHALLENGE);
const ReturnUrl = z.string().refine(isReturnUrl, "return must be a moneta:// or loopback http URL").transform((raw) => new URL(raw).href);
const TicketText = z.string().regex(TICKET_PATTERN, "malformed code").transform(parseTicket);

export const Start = z.discriminatedUnion("intent", [
  z.object({ intent: z.literal("signin"), return: ReturnUrl, challenge: Challenge }),
  z.object({ intent: z.literal("link"), return: ReturnUrl, ticket: TicketText }),
]);
export const LinkTicketRequest = z.object({ return: ReturnUrl });
export const SessionRequest = z.object({ code: TicketText, verifier: Proof });
export const Confirm = z.object({ code: TicketText });
export const WatchRequest = z.object({
  calendars: z.array(z.string().min(1).max(MAX_CALENDAR_ID_LENGTH)).max(MAX_WATCHED_CALENDARS).transform((ids) => [...new Set(ids)]),
});
export const Device = z.object({ token: DeviceToken, environment: z.enum(DEVICE_ENVIRONMENTS), bundleId: z.string() });

export const GoogleHook = z
  .object({
    "x-goog-channel-id": z.string().regex(/^[A-Za-z0-9_+/=-]{1,64}$/),
    "x-goog-channel-token": z.string().regex(CHANNEL_TOKEN_PATTERN),
    "x-goog-resource-state": z.string().optional(),
  })
  .transform((headers) => {
    const token = headers["x-goog-channel-token"];
    const state: "sync" | "changed" = headers["x-goog-resource-state"] === "sync" ? "sync" : "changed";
    return { channelId: headers["x-goog-channel-id"], token, userKey: parseTicket(token).userKey, state };
  });

const GraphNotification = z.object({
  subscriptionId: z.string().regex(/^[A-Za-z0-9_-]{1,128}$/),
  clientState: z.string(),
  lifecycleEvent: z.enum(["reauthorizationRequired", "subscriptionRemoved", "missed"]).optional(),
});
export const GraphHook = z
  .object({ value: z.array(z.unknown()) })
  .transform(({ value }) => value.flatMap((entry) => GraphNotification.safeParse(entry).data ?? []))
  .refine((notifications) => notifications.length <= MAX_NOTIFICATIONS, "too many notifications");

const reference = z.string().regex(/^[A-Za-z0-9_.-]{1,128}$/);
const orderKey = z.string().regex(/^[0-9A-Za-z]{1,64}$/);
const epochMilliseconds = z.int().min(0);
const due = z.union([z.strictObject({ day: z.iso.date() }), z.strictObject({ at: epochMilliseconds })]).nullable();

const TODO_FIELDS = {
  title: z.string().max(500),
  notes: z.string().max(20000),
  listId: reference,
  orderKey,
  due,
  deadline: due,
  estimateMinutes: z.int().min(1).max(MINUTES_PER_DAY).nullable(),
  priority: z.enum(["low", "medium", "high"]).nullable(),
  parentId: reference.nullable(),
  completedAt: epochMilliseconds.nullable(),
  repeat: z.strictObject({ kind: z.literal("schedule"), rule: z.string().max(1000) }).nullable(),
  source: z
    .strictObject({ provider: z.enum(["github", "linear"]), ref: z.string().max(256), url: z.string().max(2048), title: z.string().max(500), state: z.enum(["open", "closed"]) })
    .nullable(),
};
const LIST_FIELDS = { name: z.string().max(200), orderKey };

function patchOf<const Kind extends string, Fields extends z.ZodRawShape>(kind: Kind, fields: Fields) {
  const envelope = { patchId: reference, kind: z.literal(kind), id: reference };
  const set = z
    .strictObject(fields)
    .partial()
    .refine((value) => Object.keys(value).length > 0, "set must hold at least one field");
  return z.discriminatedUnion("delete", [z.object({ ...envelope, set, delete: z.undefined().optional() }), z.object({ ...envelope, delete: z.literal(true), set: z.never().optional() })]);
}

const Patch = z.discriminatedUnion("kind", [patchOf("todo", TODO_FIELDS), patchOf("list", LIST_FIELDS)]);
export const Patches = z.object({ patches: z.array(Patch).min(1).max(MAX_PATCHES) });

export type RecordKind = Patch["kind"];
export type Patch = z.infer<typeof Patch>;
export type Device = z.infer<typeof Device>;
export type GraphNotification = z.infer<typeof GraphNotification>;
