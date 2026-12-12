import { encodeBase64Url } from "./base64url";

type Brand<T, B extends string> = T & { readonly __brand: B };
export type UserKey = Brand<string, "UserKey">;
export type IdentityProvider = "dev" | "google" | "microsoft";
export type Identity = Brand<`${IdentityProvider}:${string}`, "Identity">;

export type Seq = Brand<number, "Seq">;
export type AccountKind = "google" | "microsoft" | "github" | "linear";
export type AccountStatus = "active" | "needsReauth";
export type Json = null | boolean | number | string | Json[] | { [key: string]: Json };
export type RecordKind = keyof typeof RECORD_SCHEMAS;
export type RecordPatch = { patchId: string; kind: RecordKind; id: string } & ({ set: Record<string, Json> } | { delete: true });
export type PatchAck = { patchId: string; seq: Seq };
export type StoredRecord = { kind: RecordKind; id: string; body: Record<string, Json>; seq: Seq; deletedAt: number | null };
export type ChangesResponse = { seq: Seq; records: StoredRecord[]; more: boolean };
export type SocketMessage =
  | { type: "hello"; seq: Seq }
  | { type: "records"; seq: Seq; records: StoredRecord[] }
  | { type: "calendarsDirty"; accountId: AccountId; calendars: RemoteCalendarId[] | "list" }
  | { type: "accountNeedsReauth"; accountId: AccountId };

export type AccountId = Brand<string, "AccountId">;
export type RemoteCalendarId = Brand<string, "RemoteCalendarId">;
export type ChannelId = Brand<string, "ChannelId">;
export type SubscriptionId = Brand<string, "SubscriptionId">;
export type DeviceToken = Brand<string, "DeviceToken">;

export interface Device {
  token: DeviceToken;
  environment: "sandbox" | "production";
  bundleId: string;
}

export interface GoogleHook {
  channelId: ChannelId;
  userKey: UserKey;
  token: string;
  state: "sync" | "changed";
}

export type GraphEvent = "changed" | "reauthorizationRequired" | "subscriptionRemoved" | "missed";

export interface GraphNotification {
  subscriptionId: SubscriptionId;
  clientState: string;
  event: GraphEvent;
}

export type WatchResult = { ok: true; calendars: RemoteCalendarId[] } | { ok: false; reason: "notFound" | "notCalendar" | "needsReauth" | "providerUnavailable" };

export type ParseResult<T> = { ok: true; value: T } | { ok: false; error: string };

export interface SessionToken {
  userKey: UserKey;
  secret: string;
}

export interface UserProfile {
  userKey: UserKey;
  identity: Identity;
}

export interface AccountSummary {
  id: AccountId;
  kind: AccountKind;
  email: string;
  status: AccountStatus;
}

export type MintResult = { ok: true; token: { accessToken: string; expiresAt: number } } | { ok: false; reason: "notFound" | "needsReauth" | "providerUnavailable" };

export type StartRequest = { returnUrl: string } & ({ intent: "signin"; challenge: string } | { intent: "link"; ticket: SessionToken });

export interface SessionRequest {
  code: SessionToken;
  verifier: string;
}

const BEARER_SCHEME = "bearer";
const AUTHORIZATION_PATTERN = /^(\S+) mt_([0-9a-f]{64})\.([A-Za-z0-9_-]{43})$/;
const DEVICE_TOKEN_PATTERN = /^[0-9a-f]{32,200}$/;
const RECORD_ID_PATTERN = /^[A-Za-z0-9_.-]{1,128}$/;
const DEV_IDENTITY_PATTERN = /^dev:[A-Za-z0-9._-]{1,64}$/;
const LINK_TICKET_PATTERN = /^([0-9a-f]{64})\.([A-Za-z0-9_-]{43})$/;
const SIGN_IN_PROOF_PATTERN = /^[A-Za-z0-9_-]{43}$/;
const LOOPBACK_HOSTS: readonly string[] = ["127.0.0.1", "localhost"];
const ACCOUNT_ID_PATTERN = /^[0-9a-f]{32}$/;
const EMAIL_PATTERN = /^[^\s@]{1,64}@[^\s@]{1,255}$/;
const CHANNEL_TOKEN_PATTERN = /^([0-9a-f]{64})\.[0-9a-f]{64}$/;
const CHANNEL_ID_PATTERN = /^[A-Za-z0-9_+/=-]{1,64}$/;
const SUBSCRIPTION_ID_PATTERN = /^[A-Za-z0-9_-]{1,128}$/;
const LIFECYCLE_EVENTS: readonly GraphEvent[] = ["reauthorizationRequired", "subscriptionRemoved", "missed"];
const MAX_WATCHED_CALENDARS = 200;
const MAX_CALENDAR_ID_LENGTH = 1024;
const ACCOUNT_KINDS: readonly AccountKind[] = ["google", "microsoft", "github", "linear"];
const SECRET_BYTES = 32;
export const MAX_PATCHES_PER_REQUEST = 200;

export function newSessionSecret(): string {
  return encodeBase64Url(crypto.getRandomValues(new Uint8Array(SECRET_BYTES)));
}

export function hashSecret(secret: string): Promise<ArrayBuffer> {
  return crypto.subtle.digest("SHA-256", new TextEncoder().encode(secret));
}

export async function routingHmac(routingKey: string, message: string): Promise<ArrayBuffer> {
  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey("raw", encoder.encode(routingKey), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return crypto.subtle.sign("HMAC", key, encoder.encode(message));
}

export function sameText(givenText: string, wantedText: string): boolean {
  const given = new TextEncoder().encode(givenText);
  const wanted = new TextEncoder().encode(wantedText);
  return given.length === wanted.length && crypto.subtle.timingSafeEqual(given, wanted);
}

export function toHex(bytes: ArrayBuffer): string {
  return Array.from(new Uint8Array(bytes), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

export async function userKeyFor(routingKey: string, identity: Identity): Promise<UserKey> {
  return toHex(await routingHmac(routingKey, identity)) as UserKey;
}

export function formatSessionToken(token: SessionToken): string {
  return `mt_${token.userKey}.${token.secret}`;
}

export function parseSessionToken(authorization: string | null): ParseResult<SessionToken> {
  const match = authorization === null ? null : AUTHORIZATION_PATTERN.exec(authorization);
  const [, scheme, userKey, secret] = match ?? [];
  if (scheme?.toLowerCase() !== BEARER_SCHEME || userKey === undefined || secret === undefined) return { ok: false, error: "malformed session token" };
  return { ok: true, value: { userKey: userKey as UserKey, secret } };
}

export function parseDevSessionRequest(body: unknown): ParseResult<Identity> {
  if (typeof body !== "object" || body === null || !("identity" in body)) {
    return { ok: false, error: "body must be an object with an identity" };
  }
  const { identity } = body;
  if (typeof identity !== "string" || !DEV_IDENTITY_PATTERN.test(identity)) {
    return { ok: false, error: "identity must look like dev:<name>" };
  }
  return { ok: true, value: identity as Identity };
}

export function isAccountKind(value: unknown): value is AccountKind {
  return ACCOUNT_KINDS.some((kind) => kind === value);
}

export function isEmailAddress(value: unknown): value is string {
  return typeof value === "string" && EMAIL_PATTERN.test(value);
}

export function parseReturnUrl(raw: unknown): ParseResult<string> {
  const invalid: ParseResult<string> = { ok: false, error: "return must be a moneta:// or loopback http URL" };
  const url = typeof raw === "string" ? URL.parse(raw) : null;
  if (url === null || url.username !== "" || url.password !== "") return invalid;
  const isApp = url.protocol === "moneta:" && url.host !== "";
  const isLoopback = url.protocol === "http:" && LOOPBACK_HOSTS.includes(url.hostname) && url.port !== "";
  return isApp || isLoopback ? { ok: true, value: url.href } : invalid;
}

export function formatLinkTicket(ticket: SessionToken): string {
  return `${ticket.userKey}.${ticket.secret}`;
}

export function parseLinkTicket(raw: unknown): ParseResult<SessionToken> {
  const match = typeof raw === "string" ? LINK_TICKET_PATTERN.exec(raw) : null;
  const [, userKey, secret] = match ?? [];
  if (userKey === undefined || secret === undefined) return { ok: false, error: "malformed code" };
  return { ok: true, value: { userKey: userKey as UserKey, secret } };
}

export function parseStartRequest(provider: AccountKind, params: URLSearchParams): ParseResult<StartRequest> {
  const returnUrl = parseReturnUrl(params.get("return"));
  if (!returnUrl.ok) return returnUrl;
  const intent = params.get("intent");
  if (intent === "signin") {
    if (provider !== "google" && provider !== "microsoft") return { ok: false, error: `sign-in is not available for ${provider}` };
    const challenge = params.get("challenge");
    if (challenge === null || !SIGN_IN_PROOF_PATTERN.test(challenge)) return { ok: false, error: "sign-in needs a challenge" };
    return { ok: true, value: { intent, returnUrl: returnUrl.value, challenge } };
  }
  if (intent !== "link") return { ok: false, error: "intent must be signin or link" };
  const ticket = parseLinkTicket(params.get("ticket"));
  if (!ticket.ok) return ticket;
  return { ok: true, value: { intent, returnUrl: returnUrl.value, ticket: ticket.value } };
}

export function parseSessionRequest(body: unknown): ParseResult<SessionRequest> {
  if (!isJsonObject(body)) return { ok: false, error: "body must be an object" };
  const code = parseLinkTicket(body["code"]);
  if (!code.ok) return code;
  const { verifier } = body;
  if (typeof verifier !== "string" || !SIGN_IN_PROOF_PATTERN.test(verifier)) return { ok: false, error: "verifier is malformed" };
  return { ok: true, value: { code: code.value, verifier } };
}

export function parseAccountId(raw: string): ParseResult<AccountId> {
  if (!ACCOUNT_ID_PATTERN.test(raw)) return { ok: false, error: "malformed account id" };
  return { ok: true, value: raw as AccountId };
}

export function parseGrantRequest(body: unknown): ParseResult<{ kind: AccountKind; email: string; refreshToken: string }> {
  if (!isJsonObject(body)) return { ok: false, error: "body must be an object" };
  const { kind, email, refreshToken } = body;
  if (!isAccountKind(kind)) return { ok: false, error: "kind is unknown" };
  if (!isEmailAddress(email)) return { ok: false, error: "email is malformed" };
  if (typeof refreshToken !== "string" || refreshToken === "") return { ok: false, error: "refreshToken is malformed" };
  return { ok: true, value: { kind, email, refreshToken } };
}

export function isJsonObject(value: unknown): value is Record<string, Json> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

type FieldCheck = (value: Json | undefined) => boolean;

const text = (max: number): FieldCheck => (value) => typeof value === "string" && value.length <= max;
const matching = (pattern: RegExp): FieldCheck => (value) => typeof value === "string" && pattern.test(value);
const integer = (min: number, max: number): FieldCheck => (value) => Number.isInteger(value) && Number(value) >= min && Number(value) <= max;
const nullable = (check: FieldCheck): FieldCheck => (value) => value === null || check(value);

function exactly(fields: Record<string, FieldCheck>): FieldCheck {
  return (value) => {
    if (!isJsonObject(value)) return false;
    const hasOnlyKnownKeys = Object.keys(value).every((key) => Object.hasOwn(fields, key));
    const passesEveryCheck = Object.entries(fields).every(([key, check]) => check(value[key]));
    return hasOnlyKnownKeys && passesEveryCheck;
  };
}

const reference = matching(RECORD_ID_PATTERN);
const orderKey = matching(/^[0-9A-Za-z]{1,64}$/);
const epochMilliseconds = integer(0, Number.MAX_SAFE_INTEGER);
const civilDay: FieldCheck = (value) => typeof value === "string" && /^\d{4}-\d{2}-\d{2}$/.test(value) && new Date(value).toJSON()?.startsWith(value) === true;
const due = nullable((value) => exactly({ day: civilDay })(value) || exactly({ at: epochMilliseconds })(value));

const RECORD_SCHEMAS = {
  todo: {
    title: text(500),
    notes: text(20000),
    listId: reference,
    orderKey,
    due,
    deadline: due,
    estimateMinutes: nullable(integer(1, 1440)),
    priority: nullable(matching(/^(low|medium|high)$/)),
    parentId: nullable(reference),
    completedAt: nullable(epochMilliseconds),
    repeat: nullable(exactly({ kind: matching(/^schedule$/), rule: text(1000) })),
    source: nullable(
      exactly({ provider: matching(/^(github|linear)$/), ref: text(256), url: text(2048), title: text(500), state: matching(/^(open|closed)$/) }),
    ),
  },
  list: { name: text(200), orderKey },
} satisfies Record<string, Record<string, FieldCheck>>;

function parsePatch(candidate: unknown, index: number): ParseResult<RecordPatch> {
  const fail = (error: string): ParseResult<RecordPatch> => ({ ok: false, error: `patches[${index}]: ${error}` });
  if (!isJsonObject(candidate)) return fail("must be an object");
  const { patchId, kind, id, set } = candidate;
  if (typeof patchId !== "string" || !RECORD_ID_PATTERN.test(patchId)) return fail("patchId is malformed");
  if (typeof kind !== "string" || !Object.hasOwn(RECORD_SCHEMAS, kind)) return fail("kind is unknown");
  const schema: Record<string, FieldCheck> = RECORD_SCHEMAS[kind as RecordKind];
  if (typeof id !== "string" || !RECORD_ID_PATTERN.test(id)) return fail(`id is not valid for ${kind}`);
  const base = { patchId, kind: kind as RecordKind, id };

  if ("delete" in candidate) {
    if (candidate["delete"] !== true || "set" in candidate) return fail("delete must be true and cannot be combined with set");
    return { ok: true, value: { ...base, delete: true } };
  }
  if (!isJsonObject(set) || Object.keys(set).length === 0) return fail("set must be an object with at least one field");
  for (const [field, value] of Object.entries(set)) {
    if (!Object.hasOwn(schema, field)) return fail(`${kind} has no field ${field}`);
    if (schema[field]?.(value) !== true) return fail(`${kind}.${field} is invalid`);
  }
  return { ok: true, value: { ...base, set } };
}

export function parsePatches(body: unknown): ParseResult<RecordPatch[]> {
  if (!isJsonObject(body) || !Array.isArray(body["patches"])) return { ok: false, error: "body must be an object with a patches array" };
  const candidates: unknown[] = body["patches"];
  if (candidates.length === 0 || candidates.length > MAX_PATCHES_PER_REQUEST) return { ok: false, error: `patches must hold 1 to ${MAX_PATCHES_PER_REQUEST} entries` };
  const patches: RecordPatch[] = [];
  for (const [index, candidate] of candidates.entries()) {
    const patch = parsePatch(candidate, index);
    if (!patch.ok) return patch;
    patches.push(patch.value);
  }
  return { ok: true, value: patches };
}

export function parseGoogleHook(headers: Headers): ParseResult<GoogleHook> {
  const channelId = headers.get("x-goog-channel-id");
  const token = headers.get("x-goog-channel-token") ?? "";
  const userKey = CHANNEL_TOKEN_PATTERN.exec(token)?.[1];
  if (channelId === null || !CHANNEL_ID_PATTERN.test(channelId)) return { ok: false, error: "malformed channel id" };
  if (userKey === undefined) return { ok: false, error: "malformed channel token" };
  const state = headers.get("x-goog-resource-state") === "sync" ? "sync" : "changed";
  return { ok: true, value: { channelId: channelId as ChannelId, userKey: userKey as UserKey, token, state } };
}

export function parseWatchRequest(body: unknown): ParseResult<RemoteCalendarId[]> {
  const calendars = isJsonObject(body) ? body["calendars"] : undefined;
  if (!Array.isArray(calendars) || calendars.length > MAX_WATCHED_CALENDARS) {
    return { ok: false, error: `calendars must be an array of at most ${MAX_WATCHED_CALENDARS} ids` };
  }
  const ids = new Set<string>();
  for (const id of calendars) {
    if (typeof id !== "string" || id === "" || id.length > MAX_CALENDAR_ID_LENGTH) return { ok: false, error: "calendars holds a malformed id" };
    ids.add(id);
  }
  return { ok: true, value: [...ids] as RemoteCalendarId[] };
}

function parseGraphNotification(candidate: unknown): GraphNotification | undefined {
  if (!isJsonObject(candidate)) return undefined;
  const { subscriptionId, clientState, lifecycleEvent } = candidate;
  if (typeof subscriptionId !== "string" || !SUBSCRIPTION_ID_PATTERN.test(subscriptionId) || typeof clientState !== "string") return undefined;
  const event = lifecycleEvent === undefined ? "changed" : LIFECYCLE_EVENTS.find((known) => known === lifecycleEvent);
  return event === undefined ? undefined : { subscriptionId: subscriptionId as SubscriptionId, clientState, event };
}

export function parseGraphNotifications(body: unknown): ParseResult<GraphNotification[]> {
  const batch = isJsonObject(body) ? body["value"] : undefined;
  if (!Array.isArray(batch)) return { ok: false, error: "body must be an object with a value array" };
  const notifications: GraphNotification[] = [];
  for (const candidate of batch) {
    const notification = parseGraphNotification(candidate);
    if (notification !== undefined) notifications.push(notification);
  }
  return { ok: true, value: notifications };
}

export function parseDeviceToken(raw: string): ParseResult<DeviceToken> {
  const token = raw.toLowerCase();
  if (!DEVICE_TOKEN_PATTERN.test(token)) return { ok: false, error: "token must be 32 to 200 hex characters" };
  return { ok: true, value: token as DeviceToken };
}

export function parseDevice(body: unknown): ParseResult<Device> {
  if (!isJsonObject(body)) return { ok: false, error: "body must be an object" };
  const { environment, bundleId } = body;
  const token = parseDeviceToken(typeof body["token"] === "string" ? body["token"] : "");
  if (!token.ok) return token;
  if (environment !== "sandbox" && environment !== "production") return { ok: false, error: "environment must be sandbox or production" };
  if (typeof bundleId !== "string") return { ok: false, error: "bundleId must be a string" };
  return { ok: true, value: { token: token.value, environment, bundleId } };
}
