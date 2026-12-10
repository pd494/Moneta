import { encodeBase64Url } from "./base64url";
import { isCivilDay, recordSchemas } from "./records";

export type Brand<T, B extends string> = T & { readonly __brand: B };
export type UserKey = Brand<string, "UserKey">;
export type IdentityProvider = "dev" | "google" | "microsoft";
export type Identity = Brand<`${IdentityProvider}:${string}`, "Identity">;

export type PatchId = Brand<string, "PatchId">;
export type Seq = Brand<number, "Seq">;
export type AccountKind = "google" | "microsoft" | "github" | "linear";
export type MintableKind = "google" | "microsoft";
export type SignInKind = MintableKind;
export type IssueKind = "github" | "linear";
export type AccountStatus = "active" | "needsReauth";
export type Json = null | boolean | number | string | Json[] | { [key: string]: Json };
export type RecordKind = "todo" | "list" | "todoOccurrence" | "settings";

export type RecordPatch =
  | { patchId: PatchId; kind: RecordKind; id: string; set: Record<string, Json> }
  | { patchId: PatchId; kind: RecordKind; id: string; delete: true };

export interface StoredRecord {
  kind: RecordKind;
  id: string;
  body: Record<string, Json>;
  seq: Seq;
  deletedAt: number | null;
}

export interface PatchAck {
  patchId: PatchId;
  seq: Seq;
}

export type RecordChanges = { seq: Seq; records: StoredRecord[] };
export type ChangesResponse = RecordChanges | { resync: true };

export type AccountId = Brand<string, "AccountId">;
export type RemoteCalendarId = Brand<string, "RemoteCalendarId">;
export type ChannelId = Brand<string, "ChannelId">;
export type DeviceToken = Brand<string, "DeviceToken">;
export type DevicePlatform = "ios" | "macos";
export type ApnsEnvironment = "sandbox" | "production";

export interface Device {
  token: DeviceToken;
  platform: DevicePlatform;
  environment: ApnsEnvironment;
  bundleId: string;
}
export type SubscriptionId = Brand<string, "SubscriptionId">;

export type ChannelTarget = { kind: "list" } | { kind: "events"; calendar: RemoteCalendarId };

export interface ChannelToken {
  userKey: UserKey;
  mac: string;
}

export interface GoogleHook {
  channelId: ChannelId;
  token: ChannelToken;
  state: "sync" | "changed";
}

export type GraphEvent = "changed" | "reauthorizationRequired" | "subscriptionRemoved" | "missed";

export interface GraphNotification {
  subscriptionId: SubscriptionId;
  clientState: string;
  event: GraphEvent;
}

export interface WatchedSubscription {
  id: SubscriptionId;
  expiresAt: number;
}

export interface WatchedChannel {
  resourceId: string;
  expiresAt: number;
}

export type WatchResult = { ok: true } | { ok: false; reason: "notFound" | "notCalendar" | "needsReauth" | "providerUnavailable" };

export type SocketMessage =
  | { type: "hello"; seq: Seq }
  | ({ type: "records" } & RecordChanges)
  | { type: "calendarsDirty"; accountId: AccountId; calendars: RemoteCalendarId[] | "list" }
  | { type: "resync" }
  | { type: "accountNeedsReauth"; accountId: AccountId };

export type IssueRef = Brand<string, "IssueRef">;
export type IssueState = "open" | "closed";

export interface IssueSnapshot {
  ref: IssueRef;
  url: string;
  title: string;
  state: IssueState;
}

export type Outcome<T> = { tag: "ok"; value: T } | { tag: "unauthorized" } | { tag: "notFound" } | { tag: "unavailable" };

export interface RefreshTarget {
  ref: IssueRef;
  etag: string | null;
}

export interface Refreshed {
  ref: IssueRef;
  etag: string | null;
  snapshot: IssueSnapshot;
}

export interface IssueSource {
  search(token: string, query: string): Promise<Outcome<IssueSnapshot[]>>;
  find(token: string, ref: IssueRef): Promise<Outcome<IssueSnapshot>>;
  refresh(token: string, targets: readonly RefreshTarget[]): Promise<Outcome<Refreshed[]>>;
  close(token: string, ref: IssueRef): Promise<Outcome<null>>;
}

export interface IssueSearchRequest {
  account: AccountId;
  query: string;
}

export interface IssueImportRequest {
  account: AccountId;
  ref: string;
  listId: string;
}

export type ParseResult<T> = { ok: true; value: T } | { ok: false; error: string };

export interface SessionToken {
  userKey: UserKey;
  secret: string;
}

export interface ClientConfig {
  providers: { google: { calendarApi: string }; microsoft: { graphApi: string } };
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

export interface MeResponse extends UserProfile {
  accounts: AccountSummary[];
}

export interface AccessToken {
  accessToken: string;
  expiresAt: number;
}

export type MintResult = { ok: true; token: AccessToken } | { ok: false; reason: "notFound" | "notMintable" | "needsReauth" | "providerUnavailable" };

export interface LinkTicket {
  userKey: UserKey;
  secret: string;
}

export type StartIntent = { tag: "signin" } | { tag: "link"; ticket: LinkTicket };

export interface StartRequest {
  intent: StartIntent;
  returnUrl: string;
  loginHint: string | null;
}

export interface GrantRequest {
  kind: AccountKind;
  email: string;
  refreshToken: string;
}

const SESSION_SECRET_BYTES = 32;
const USER_KEY_PATTERN = /^[0-9a-f]{64}$/;
const BEARER_TOKEN_PATTERN = /^Bearer mt_([0-9a-f]{64})\.([A-Za-z0-9_-]{43})$/;
const MAX_PATCHES_PER_REQUEST = 200;
const RECORD_KINDS: readonly RecordKind[] = ["todo", "list", "todoOccurrence", "settings"];
const DEVICE_TOKEN_PATTERN = /^[0-9a-f]{32,200}$/;
const BUNDLE_ID_PATTERN = /^[A-Za-z0-9.-]{1,155}$/;
const RECORD_ID_PATTERN = /^[A-Za-z0-9_.-]{1,128}$/;
const OCCURRENCE_ID_PATTERN = /^[A-Za-z0-9_.-]{1,128}:(\d{4}-\d{2}-\d{2})$/;
const SETTINGS_ID = "user";
const SINCE_PATTERN = /^\d{1,15}$/;
const DEV_IDENTITY_PATTERN = /^dev:[A-Za-z0-9._-]{1,64}$/;
const IDENTITY_PATTERN = /^(dev|google|microsoft):[A-Za-z0-9._-]{1,64}$/;
const SUBJECT_PATTERN = /^[A-Za-z0-9._-]{1,64}$/;
const LINK_TICKET_PATTERN = /^([0-9a-f]{64})\.([A-Za-z0-9_-]{43})$/;
const LOOPBACK_HOSTS: readonly string[] = ["127.0.0.1", "localhost"];
const ACCOUNT_ID_PATTERN = /^[0-9a-f]{32}$/;
const EMAIL_PATTERN = /^[^\s@]{1,64}@[^\s@]{1,255}$/;
const MAX_REFRESH_TOKEN_LENGTH = 4096;
const CHANNEL_TOKEN_PATTERN = /^([0-9a-f]{64})\.([0-9a-f]{64})$/;
const CHANNEL_ID_PATTERN = /^[A-Za-z0-9_+/=-]{1,64}$/;
const SUBSCRIPTION_ID_PATTERN = /^[A-Za-z0-9_-]{1,128}$/;
const LIFECYCLE_EVENTS: readonly GraphEvent[] = ["reauthorizationRequired", "subscriptionRemoved", "missed"];
const MAX_WATCHED_CALENDARS = 200;
const MAX_ISSUE_QUERY_LENGTH = 256;
export const MAX_ISSUE_TITLE_LENGTH = 500;
const DEFAULT_IMPORT_LIST = "inbox";
const GITHUB_REF_PATTERN = /^[A-Za-z0-9_.-]{1,100}\/[A-Za-z0-9_.-]{1,100}#[1-9]\d{0,9}$/;
const LINEAR_REF_PATTERN = /^[A-Za-z][A-Za-z0-9]{0,14}-[1-9]\d{0,9}$/;
const MAX_CALENDAR_ID_LENGTH = 1024;
const ACCOUNT_KINDS: readonly AccountKind[] = ["google", "microsoft", "github", "linear"];
const ACCOUNT_STATUSES: readonly AccountStatus[] = ["active", "needsReauth"];

export function userKeyFromDigest(digest: ArrayBuffer): UserKey {
  const hex = Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, "0")).join("");
  return hex as UserKey;
}

export function newSessionSecret(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(SESSION_SECRET_BYTES));
  return encodeBase64Url(bytes);
}

export function formatSessionToken(token: SessionToken): string {
  return `mt_${token.userKey}.${token.secret}`;
}

export function parseSessionToken(authorization: string | null): ParseResult<SessionToken> {
  const match = authorization === null ? null : BEARER_TOKEN_PATTERN.exec(authorization);
  const [, userKey, secret] = match ?? [];
  if (userKey === undefined || secret === undefined) return { ok: false, error: "malformed session token" };
  return { ok: true, value: { userKey: userKey as UserKey, secret } };
}

export function parseSocketToken(authorization: string | null, tokenParameter: string | null): ParseResult<SessionToken> {
  if (authorization === null && tokenParameter !== null) return parseSessionToken(`Bearer ${tokenParameter}`);
  return parseSessionToken(authorization);
}

export function parseStoredUser(row: { user_key: string; identity: string }): ParseResult<UserProfile> {
  if (!USER_KEY_PATTERN.test(row.user_key)) return { ok: false, error: "stored user key is malformed" };
  if (!IDENTITY_PATTERN.test(row.identity)) return { ok: false, error: "stored identity is malformed" };
  return { ok: true, value: { userKey: row.user_key as UserKey, identity: row.identity as Identity } };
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

export function parseProviderIdentity(provider: SignInKind, subject: string): ParseResult<Identity> {
  if (!SUBJECT_PATTERN.test(subject)) return { ok: false, error: "provider subject is malformed" };
  return { ok: true, value: `${provider}:${subject}` as Identity };
}

export function isAccountKind(value: unknown): value is AccountKind {
  return ACCOUNT_KINDS.some((kind) => kind === value);
}

export function isAccountStatus(value: unknown): value is AccountStatus {
  return ACCOUNT_STATUSES.some((status) => status === value);
}

export function isMintable(kind: AccountKind): kind is MintableKind {
  return kind === "google" || kind === "microsoft";
}

export function isIssueKind(kind: AccountKind): kind is IssueKind {
  return kind === "github" || kind === "linear";
}

export function isSignInKind(kind: AccountKind): kind is SignInKind {
  return isMintable(kind);
}

export function isEmailAddress(value: unknown): value is string {
  return typeof value === "string" && EMAIL_PATTERN.test(value);
}

export function parseAccountKind(raw: string): ParseResult<AccountKind> {
  return isAccountKind(raw) ? { ok: true, value: raw } : { ok: false, error: "unknown provider" };
}

export function parseReturnUrl(raw: string | null): ParseResult<string> {
  const invalid: ParseResult<string> = { ok: false, error: "return must be a moneta:// or loopback http URL" };
  const url = raw === null ? null : URL.parse(raw);
  if (url === null || url.username !== "" || url.password !== "") return invalid;
  const isApp = url.protocol === "moneta:" && url.host !== "";
  const isLoopback = url.protocol === "http:" && LOOPBACK_HOSTS.includes(url.hostname) && url.port !== "";
  return isApp || isLoopback ? { ok: true, value: url.href } : invalid;
}

export function formatLinkTicket(ticket: LinkTicket): string {
  return `${ticket.userKey}.${ticket.secret}`;
}

function parseLinkTicket(raw: string | null): ParseResult<LinkTicket> {
  const [, userKey, secret] = (raw === null ? null : LINK_TICKET_PATTERN.exec(raw)) ?? [];
  if (userKey === undefined || secret === undefined) return { ok: false, error: "malformed link ticket" };
  return { ok: true, value: { userKey: userKey as UserKey, secret } };
}

export function parseStartRequest(provider: AccountKind, params: URLSearchParams): ParseResult<StartRequest> {
  const returnUrl = parseReturnUrl(params.get("return"));
  if (!returnUrl.ok) return returnUrl;
  const hint = params.get("login_hint");
  if (hint !== null && !isEmailAddress(hint)) return { ok: false, error: "login_hint must be an email address" };
  const base = { returnUrl: returnUrl.value, loginHint: hint };
  const intent = params.get("intent");
  if (intent === "signin") {
    if (!isSignInKind(provider)) return { ok: false, error: `sign-in is not available for ${provider}` };
    return { ok: true, value: { ...base, intent: { tag: "signin" } } };
  }
  if (intent === "link") {
    const ticket = parseLinkTicket(params.get("ticket"));
    return ticket.ok ? { ok: true, value: { ...base, intent: { tag: "link", ticket: ticket.value } } } : ticket;
  }
  return { ok: false, error: "intent must be signin or link" };
}

export function parseLinkTicketRequest(body: unknown): ParseResult<string> {
  if (!isJsonObject(body)) return { ok: false, error: "body must be an object with a return URL" };
  return parseReturnUrl(typeof body["return"] === "string" ? body["return"] : null);
}

export function parseAccountId(raw: string): ParseResult<AccountId> {
  if (!ACCOUNT_ID_PATTERN.test(raw)) return { ok: false, error: "malformed account id" };
  return { ok: true, value: raw as AccountId };
}

export function parseGrantRequest(body: unknown): ParseResult<GrantRequest> {
  if (!isJsonObject(body)) return { ok: false, error: "body must be an object" };
  const { kind, email, refreshToken } = body;
  if (!isAccountKind(kind)) return { ok: false, error: "kind is unknown" };
  if (typeof email !== "string" || !EMAIL_PATTERN.test(email)) return { ok: false, error: "email is malformed" };
  if (typeof refreshToken !== "string" || refreshToken.length === 0 || refreshToken.length > MAX_REFRESH_TOKEN_LENGTH) {
    return { ok: false, error: "refreshToken is malformed" };
  }
  return { ok: true, value: { kind, email, refreshToken } };
}

function isRecordKind(value: unknown): value is RecordKind {
  return RECORD_KINDS.some((kind) => kind === value);
}

function isJsonObject(value: unknown): value is Record<string, Json> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isRecordId(kind: RecordKind, id: string): boolean {
  if (kind === "settings") return id === SETTINGS_ID;
  if (kind === "todoOccurrence") {
    const match = OCCURRENCE_ID_PATTERN.exec(id);
    return match !== null && isCivilDay(match[1] ?? "");
  }
  return RECORD_ID_PATTERN.test(id);
}

function parsePatch(candidate: unknown, index: number): ParseResult<RecordPatch> {
  const fail = (error: string): ParseResult<RecordPatch> => ({ ok: false, error: `patches[${index}]: ${error}` });
  if (!isJsonObject(candidate)) return fail("must be an object");
  const { patchId, kind, id, set } = candidate;
  if (typeof patchId !== "string" || !RECORD_ID_PATTERN.test(patchId)) return fail("patchId is malformed");
  if (!isRecordKind(kind)) return fail("kind is unknown");
  if (typeof id !== "string" || !isRecordId(kind, id)) return fail(`id is not valid for ${kind}`);
  const base = { patchId: patchId as PatchId, kind, id };

  if ("delete" in candidate) {
    if (candidate["delete"] !== true || "set" in candidate) return fail("delete must be true and cannot be combined with set");
    return { ok: true, value: { ...base, delete: true } };
  }
  if (!isJsonObject(set) || Object.keys(set).length === 0) return fail("set must be an object with at least one field");
  const schema = recordSchemas[kind];
  for (const [field, value] of Object.entries(set)) {
    if (!Object.hasOwn(schema, field)) return fail(`${kind} has no field ${field}`);
    if (schema[field]?.(value) !== true) return fail(`${kind}.${field} is invalid`);
  }
  return { ok: true, value: { ...base, set } };
}

export function parsePatches(body: unknown): ParseResult<RecordPatch[]> {
  if (!isJsonObject(body) || !Array.isArray(body["patches"])) return { ok: false, error: "body must be an object with a patches array" };
  const candidates: unknown[] = body["patches"];
  if (candidates.length === 0 || candidates.length > MAX_PATCHES_PER_REQUEST) {
    return { ok: false, error: `patches must hold 1 to ${MAX_PATCHES_PER_REQUEST} entries` };
  }
  const patches: RecordPatch[] = [];
  for (const [index, candidate] of candidates.entries()) {
    const parsed = parsePatch(candidate, index);
    if (!parsed.ok) return parsed;
    patches.push(parsed.value);
  }
  return { ok: true, value: patches };
}

export function parseSince(raw: string | null): ParseResult<Seq> {
  if (raw === null) return { ok: true, value: 0 as Seq };
  if (!SINCE_PATTERN.test(raw)) return { ok: false, error: "since must be a non-negative integer" };
  return { ok: true, value: Number(raw) as Seq };
}

export function parseStoredRecord(row: { kind: string; id: string; body: string; seq: number; deleted_at: number | null }): ParseResult<StoredRecord> {
  const body: unknown = JSON.parse(row.body);
  if (!isRecordKind(row.kind)) return { ok: false, error: "stored record kind is unknown" };
  if (!isJsonObject(body)) return { ok: false, error: "stored record body is not an object" };
  return { ok: true, value: { kind: row.kind, id: row.id, body, seq: row.seq as Seq, deletedAt: row.deleted_at } };
}

export function parseGoogleHook(headers: Headers): ParseResult<GoogleHook> {
  const channelId = headers.get("x-goog-channel-id");
  const match = CHANNEL_TOKEN_PATTERN.exec(headers.get("x-goog-channel-token") ?? "");
  if (channelId === null || !CHANNEL_ID_PATTERN.test(channelId)) return { ok: false, error: "malformed channel id" };
  if (match === null) return { ok: false, error: "malformed channel token" };
  const state = headers.get("x-goog-resource-state") === "sync" ? "sync" : "changed";
  return { ok: true, value: { channelId: channelId as ChannelId, token: { userKey: match[1] as UserKey, mac: match[2] ?? "" }, state } };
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

export function parseWatchedChannel(payload: unknown): ParseResult<WatchedChannel> {
  if (!isJsonObject(payload)) return { ok: false, error: "watch reply is not an object" };
  const { resourceId, expiration } = payload;
  const expiresAt = Number(expiration);
  if (typeof resourceId !== "string" || resourceId === "") return { ok: false, error: "watch reply has no resourceId" };
  if (!Number.isFinite(expiresAt) || expiresAt <= 0) return { ok: false, error: "watch reply has no expiration" };
  return { ok: true, value: { resourceId, expiresAt } };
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
  const notifications: unknown[] = batch;
  return { ok: true, value: notifications.flatMap((candidate) => parseGraphNotification(candidate) ?? []) };
}

export function parseWatchedSubscription(payload: unknown): ParseResult<WatchedSubscription> {
  if (!isJsonObject(payload)) return { ok: false, error: "subscription reply is not an object" };
  const { id, expirationDateTime } = payload;
  const expiresAt = typeof expirationDateTime === "string" ? Date.parse(expirationDateTime) : Number.NaN;
  if (typeof id !== "string" || !SUBSCRIPTION_ID_PATTERN.test(id)) return { ok: false, error: "subscription reply has no id" };
  if (Number.isNaN(expiresAt)) return { ok: false, error: "subscription reply has no expirationDateTime" };
  return { ok: true, value: { id: id as SubscriptionId, expiresAt } };
}

export function parseIssueRef(kind: IssueKind, raw: string): ParseResult<IssueRef> {
  if (kind === "github") {
    return GITHUB_REF_PATTERN.test(raw) ? { ok: true, value: raw.toLowerCase() as IssueRef } : { ok: false, error: "ref must look like owner/repo#123" };
  }
  return LINEAR_REF_PATTERN.test(raw) ? { ok: true, value: raw.toUpperCase() as IssueRef } : { ok: false, error: "ref must look like ENG-42" };
}

export function parseIssueSearch(params: URLSearchParams): ParseResult<IssueSearchRequest> {
  const account = parseAccountId(params.get("account") ?? "");
  const query = params.get("q") ?? "";
  if (!account.ok) return account;
  if (query.length > MAX_ISSUE_QUERY_LENGTH) return { ok: false, error: `q must be at most ${MAX_ISSUE_QUERY_LENGTH} characters` };
  return { ok: true, value: { account: account.value, query } };
}

export function parseIssueImport(body: unknown): ParseResult<IssueImportRequest> {
  if (!isJsonObject(body)) return { ok: false, error: "body must be an object" };
  const account = parseAccountId(typeof body["account"] === "string" ? body["account"] : "");
  const listId = body["listId"] ?? DEFAULT_IMPORT_LIST;
  if (!account.ok) return account;
  if (typeof body["ref"] !== "string") return { ok: false, error: "ref is required" };
  if (typeof listId !== "string" || !RECORD_ID_PATTERN.test(listId)) return { ok: false, error: "listId is malformed" };
  return { ok: true, value: { account: account.value, ref: body["ref"], listId } };
}

export function parseDeviceToken(raw: string): ParseResult<DeviceToken> {
  const token = raw.toLowerCase();
  if (!DEVICE_TOKEN_PATTERN.test(token)) return { ok: false, error: "token must be 32 to 200 hex characters" };
  return { ok: true, value: token as DeviceToken };
}

export function parseDevice(body: unknown): ParseResult<Device> {
  if (!isJsonObject(body)) return { ok: false, error: "body must be an object" };
  const { platform, environment, bundleId } = body;
  const token = parseDeviceToken(typeof body["token"] === "string" ? body["token"] : "");
  if (!token.ok) return token;
  if (platform !== "ios" && platform !== "macos") return { ok: false, error: "platform must be ios or macos" };
  if (environment !== "sandbox" && environment !== "production") return { ok: false, error: "environment must be sandbox or production" };
  if (typeof bundleId !== "string" || !BUNDLE_ID_PATTERN.test(bundleId)) return { ok: false, error: "bundleId is malformed" };
  return { ok: true, value: { token: token.value, platform, environment, bundleId } };
}
