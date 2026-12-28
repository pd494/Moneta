import type { AuthRequest } from "@cloudflare/workers-oauth-provider";
import { z } from "zod";
import type { records } from "./schema";

export const OAUTH_KINDS = ["google", "microsoft", "github", "linear"] as const;
export const ACCOUNT_KINDS = [...OAUTH_KINDS, "apple"] as const;
export const SIGN_IN_KINDS: readonly OAuthKind[] = ["google", "microsoft"];
export const ACCOUNT_STATUSES = ["active", "needsReauth"] as const;
export const DEVICE_ENVIRONMENTS = ["sandbox", "production"] as const;
const MAX_NOTIFICATIONS = 1000;

const HMAC_HEX = "[0-9a-f]{64}";
const SECRET = "[A-Za-z0-9_-]{43}";
const PROOF_PATTERN = new RegExp(`^${SECRET}$`);
const LOOPBACK_HOSTS: readonly string[] = ["127.0.0.1", "localhost"];
const SIGN_IN_NEEDS_A_CHALLENGE = "sign-in needs a challenge";
const MAX_PATCHES = 200;
const MAX_WATCHED_CALENDARS = 200;
const MAX_APPLE_CODE_LENGTH = 1024;
const MAX_CALENDAR_ID_LENGTH = 1024;
const MINUTES_PER_DAY = 1440;
const MAX_LOCKED_LENGTH = 8192;
const MAX_LOCKED_NOTES_LENGTH = 163_840;

export type OAuthKind = (typeof OAUTH_KINDS)[number];
export type AccountKind = (typeof ACCOUNT_KINDS)[number];
export type Token = { accessToken: string; expiresAt: number };
export type Grant = { kind: AccountKind; email: string; refreshToken: string };
export type Refusal = "notFound" | "signsIn" | "notCalendar" | "needsReauth" | "providerUnavailable";
export type StoredRecord = typeof records.$inferSelect;
export type SocketMessage =
  | { type: "hello"; seq: number }
  | { type: "records"; seq: number; records: StoredRecord[] }
  | { type: "calendarsDirty"; accountId: AccountId; calendars: string[] | "list" }
  | { type: "accountNeedsReauth"; accountId: AccountId };

export function formatTicket(userKey: UserKey, secret: string): string {
  return `${userKey}.${secret}`;
}

export function sessionToken(header: string | null | undefined): Ticket | undefined {
  const match = header?.match(/^(\S+) mt_(\S+)$/);
  if (match?.[1]?.toLowerCase() !== "bearer") return undefined;
  return Ticket.safeParse(match[2]).data;
}

function isReturnUrl(raw: string): boolean {
  const url = URL.parse(raw);
  if (url === null || url.username !== "" || url.password !== "") return false;
  const isApp = url.protocol === "moneta:" && url.host !== "";
  const isLoopback = url.protocol === "http:" && LOOPBACK_HOSTS.includes(url.hostname) && url.port !== "";
  return isApp || isLoopback;
}

function isRealTime(time: string): boolean {
  try {
    Temporal.PlainDateTime.from(time);
    return true;
  } catch {
    return false;
  }
}

export const Provider = z.enum(OAUTH_KINDS);
export const UserKey = z.string().regex(new RegExp(`^${HMAC_HEX}$`)).brand<"UserKey">();
export const SessionId = z.uuid().brand<"SessionId">();
export const AccountId = z.string().regex(/^[0-9a-f]{32}$/, "malformed account id").brand<"AccountId">();
export const ChannelId = z.string().regex(/^[A-Za-z0-9_+/=-]{1,64}$/).brand<"ChannelId">();
export const SubscriptionId = z.string().regex(/^[A-Za-z0-9_-]{1,128}$/).brand<"SubscriptionId">();
export const Email = z.string().regex(/^[^\s@]{1,64}@[^\s@]{1,255}$/);
export const Since = z.string().regex(/^\d{1,15}$/, "since must be a non-negative integer").transform(Number);
export const DeviceToken = z.string().toLowerCase().regex(/^[0-9a-f]{32,200}$/, "token must be 32 to 200 hex characters").brand<"DeviceToken">();

const Proof = z.string().regex(PROOF_PATTERN);
const Challenge = z.string(SIGN_IN_NEEDS_A_CHALLENGE).regex(PROOF_PATTERN, SIGN_IN_NEEDS_A_CHALLENGE);
const ReturnUrl = z.string().refine(isReturnUrl, "return must be a moneta:// or loopback http URL").transform((raw) => new URL(raw).href);
const ticketOf = (text: z.ZodString) =>
  text
    .transform((value) => value.split("."))
    .pipe(z.tuple([UserKey, z.string()]))
    .transform(([userKey, secret]) => ({ userKey, secret }));
const Ticket = ticketOf(z.string().regex(new RegExp(`^${HMAC_HEX}\\.${SECRET}$`), "malformed code"));

export const Start = z.discriminatedUnion("intent", [
  z.object({ intent: z.literal("signin"), return: ReturnUrl, challenge: Challenge }),
  z.object({ intent: z.literal("link"), return: ReturnUrl, ticket: Ticket, email: Email.optional() }),
]);
export const LinkTicketRequest = z.object({ return: ReturnUrl, email: Email.optional() });
export const AppleSignIn = z.object({ code: z.string().min(1).max(MAX_APPLE_CODE_LENGTH), challenge: Challenge });
export const SessionRequest = z.object({ code: Ticket, verifier: Proof });
export const Confirm = z.object({ code: Ticket });
export const MintRequest = z.object({ rejected: z.string().optional() });
export const WatchRequest = z.object({
  calendars: z.array(z.string().min(1).max(MAX_CALENDAR_ID_LENGTH)).max(MAX_WATCHED_CALENDARS).transform((ids) => [...new Set(ids)]),
});
export const Device = z.object({ token: DeviceToken, environment: z.enum(DEVICE_ENVIRONMENTS), bundleId: z.string() });

export const GoogleHook = z
  .object({
    "x-goog-channel-id": ChannelId,
    "x-goog-channel-token": ticketOf(z.string().regex(new RegExp(`^${HMAC_HEX}\\.${HMAC_HEX}$`))),
    "x-goog-resource-state": z.string().optional(),
  })
  .transform((headers) => {
    const state: "sync" | "changed" = headers["x-goog-resource-state"] === "sync" ? "sync" : "changed";
    return { channelId: headers["x-goog-channel-id"], ticket: headers["x-goog-channel-token"], state };
  });

const GraphNotification = z.object({
  subscriptionId: SubscriptionId,
  clientState: ticketOf(z.string()),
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
export const DEFAULT_LIST = "inbox";
const look = z.strictObject({ tone: z.string().regex(/^#[0-9A-Fa-f]{6}$/), emoji: z.string().max(32).optional() });
const LIST_FIELDS = { name: z.string().max(200), orderKey, look: look.optional() };
const SETTING_FIELDS = { value: z.string().max(4000) };

const locked = (longest: number) => z.strictObject({ locked: z.base64().min(1).max(longest) });
const lockable = <Plain extends z.ZodType>(plain: Plain, longest = MAX_LOCKED_LENGTH) => z.union([plain, locked(longest)]);
const LOCKABLE_TODO_FIELDS = {
  title: lockable(TODO_FIELDS.title),
  notes: lockable(TODO_FIELDS.notes, MAX_LOCKED_NOTES_LENGTH),
  due: lockable(TODO_FIELDS.due),
  deadline: lockable(TODO_FIELDS.deadline),
  estimateMinutes: lockable(TODO_FIELDS.estimateMinutes),
  priority: lockable(TODO_FIELDS.priority),
  completedAt: lockable(TODO_FIELDS.completedAt),
  repeat: lockable(TODO_FIELDS.repeat),
  source: lockable(TODO_FIELDS.source),
};
const LOCKABLE_LIST_FIELDS = { name: lockable(LIST_FIELDS.name), look: lockable(look).optional() };
export const LOCKABLE: Record<RecordKind, readonly string[]> = { todo: Object.keys(LOCKABLE_TODO_FIELDS), list: Object.keys(LOCKABLE_LIST_FIELDS), setting: [] };
export const isLocked = (value: unknown): boolean => typeof value === "object" && value !== null && "locked" in value;

function patchOf<const Kind extends string, Fields extends z.ZodRawShape>(kind: Kind, fields: Fields) {
  const envelope = { patchId: reference, kind: z.literal(kind), id: reference };
  const set = z
    .strictObject(fields)
    .partial()
    .refine((value) => Object.keys(value).length > 0, "set must hold at least one field");
  return z.discriminatedUnion("delete", [z.object({ ...envelope, set, convert: z.literal(true).optional(), delete: z.undefined().optional() }), z.object({ ...envelope, delete: z.literal(true), set: z.never().optional() })]);
}

const Patch = z.discriminatedUnion("kind", [patchOf("todo", { ...TODO_FIELDS, ...LOCKABLE_TODO_FIELDS }), patchOf("list", { ...LIST_FIELDS, ...LOCKABLE_LIST_FIELDS }), patchOf("setting", SETTING_FIELDS)]);
export const TodoBody = z.strictObject(TODO_FIELDS).partial().required({ title: true, listId: true, orderKey: true });
export const ListBody = z.strictObject(LIST_FIELDS);
export const LocalTime = z
  .string()
  .regex(/^\d{4}-\d{2}-\d{2}(T\d{2}:\d{2})?$/, "times are YYYY-MM-DD or YYYY-MM-DDTHH:MM")
  .refine(isRealTime, "the date or time does not exist")
  .brand<"LocalTime">();
export const McpProps = z.object({ userKey: UserKey });
export const McpAuthRequest = z.custom<AuthRequest>((value) => typeof value === "object" && value !== null);
export const TodoKeyId = z.string().regex(/^[0-9a-f]{32}$/, "malformed key id").brand<"TodoKeyId">();
export const TodoKeyChoice = z.object({ id: TodoKeyId });
export const Patches = z.object({
  key: TodoKeyId.nullable().default(null),
  patches: z
    .array(Patch.refine((patch) => !(patch.kind === "list" && patch.delete && patch.id === DEFAULT_LIST), "the default list cannot be deleted"))
    .min(1)
    .max(MAX_PATCHES),
});

export type RecordKind = Patch["kind"];
export type Patch = z.infer<typeof Patch>;
export type RecordBody = Exclude<Patch, { delete: true }>["set"];
export type Due = NonNullable<z.infer<typeof due>>;
export type LocalTime = z.infer<typeof LocalTime>;
export type Ticket = z.infer<typeof Ticket>;
export type TodoKeyId = z.infer<typeof TodoKeyId>;
export type UserKey = z.infer<typeof UserKey>;
export type SessionId = z.infer<typeof SessionId>;
export type AccountId = z.infer<typeof AccountId>;
export type ChannelId = z.infer<typeof ChannelId>;
export type SubscriptionId = z.infer<typeof SubscriptionId>;
export type DeviceToken = z.infer<typeof DeviceToken>;
export type Device = z.infer<typeof Device>;
export type GraphNotification = z.infer<typeof GraphNotification>;
