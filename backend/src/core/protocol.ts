import { encodeBase64Url } from "./base64url";

type Brand<T, B extends string> = T & { readonly __brand: B };
export type UserKey = Brand<string, "UserKey">;
export type IdentityProvider = "dev" | "google" | "microsoft";
export type Identity = Brand<`${IdentityProvider}:${string}`, "Identity">;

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
const DEV_IDENTITY_PATTERN = /^dev:[A-Za-z0-9._-]{1,64}$/;
const SECRET_BYTES = 32;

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
