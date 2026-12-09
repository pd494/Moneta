export type Brand<T, B extends string> = T & { readonly __brand: B };
export type UserKey = Brand<string, "UserKey">;
export type IdentityProvider = "dev";
export type Identity = Brand<`${IdentityProvider}:${string}`, "Identity">;

export type ParseResult<T> = { ok: true; value: T } | { ok: false; error: string };

export interface SessionToken {
  userKey: UserKey;
  secret: string;
}

export interface ClientConfig {
  providers: { google: { calendarApi: string }; microsoft: { graphApi: string } };
}

export interface MeResponse {
  userKey: UserKey;
  identity: Identity;
}

const SESSION_SECRET_BYTES = 32;
const USER_KEY_PATTERN = /^[0-9a-f]{64}$/;
const BEARER_TOKEN_PATTERN = /^Bearer mt_([0-9a-f]{64})\.([A-Za-z0-9_-]{43})$/;
const DEV_IDENTITY_PATTERN = /^dev:[A-Za-z0-9._-]{1,64}$/;

export function userKeyFromDigest(digest: ArrayBuffer): UserKey {
  const hex = Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, "0")).join("");
  return hex as UserKey;
}

export function newSessionSecret(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(SESSION_SECRET_BYTES));
  return btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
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

export function parseStoredUser(row: { user_key: string; identity: string }): ParseResult<MeResponse> {
  if (!USER_KEY_PATTERN.test(row.user_key)) return { ok: false, error: "stored user key is malformed" };
  if (!DEV_IDENTITY_PATTERN.test(row.identity)) return { ok: false, error: "stored identity is malformed" };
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
