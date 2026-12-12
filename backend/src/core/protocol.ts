import { encodeBase64Url } from "./base64url";

type Brand<T, B extends string> = T & { readonly __brand: B };
export type UserKey = Brand<string, "UserKey">;
export type IdentityProvider = "dev" | "google" | "microsoft";
export type Identity = Brand<`${IdentityProvider}:${string}`, "Identity">;

export type Seq = Brand<number, "Seq">;
export type Json = null | boolean | number | string | Json[] | { [key: string]: Json };
export type RecordKind = keyof typeof RECORD_SCHEMAS;
export type RecordPatch = { patchId: string; kind: RecordKind; id: string } & ({ set: Record<string, Json> } | { delete: true });
export type PatchAck = { patchId: string; seq: Seq };
export type StoredRecord = { kind: RecordKind; id: string; body: Record<string, Json>; seq: Seq; deletedAt: number | null };
export type ChangesResponse = { seq: Seq; records: StoredRecord[]; more: boolean };
export type SocketMessage = { type: "hello"; seq: Seq } | { type: "records"; seq: Seq; records: StoredRecord[] };

export type ParseResult<T> = { ok: true; value: T } | { ok: false; error: string };

export interface SessionToken {
  userKey: UserKey;
  secret: string;
}

export interface UserProfile {
  userKey: UserKey;
  identity: Identity;
}

const BEARER_SCHEME = "bearer";
const AUTHORIZATION_PATTERN = /^(\S+) mt_([0-9a-f]{64})\.([A-Za-z0-9_-]{43})$/;
const RECORD_ID_PATTERN = /^[A-Za-z0-9_.-]{1,128}$/;
const DEV_IDENTITY_PATTERN = /^dev:[A-Za-z0-9._-]{1,64}$/;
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
