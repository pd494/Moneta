import { encodeBase64Url } from "../base64url";
import { isEmailAddress, isAccountKind, type AccountKind } from "../protocol";

const ACCESS_TOKEN_SECONDS = 3600;
const DEAD_REFRESH_TOKEN_PREFIX = "dead";
export const FAKE_CODE_PREFIX = "fake-";
export const FAKE_ACCESS_TOKEN_PREFIX = "fake-access:";

function oauthError(error: string, status: number): Response {
  return Response.json({ error }, { status });
}

async function fakeSubject(email: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(email));
  return Array.from(new Uint8Array(digest).slice(0, 10), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

async function unsignedIdToken(provider: "google" | "microsoft", email: string, clientId: string): Promise<string> {
  const encode = (value: unknown) => encodeBase64Url(new TextEncoder().encode(JSON.stringify(value)));
  const subject = await fakeSubject(email);
  const claims = { iss: `https://fake.${provider}.test`, aud: clientId, email, email_verified: true, ...(provider === "google" ? { sub: subject } : { oid: subject }) };
  return `${encode({ alg: "none", typ: "JWT" })}.${encode(claims)}.`;
}

async function authorizationCodeGrant(provider: AccountKind, form: FormData): Promise<Response> {
  const code = form.get("code");
  const verifier = form.get("code_verifier");
  const clientId = form.get("client_id");
  const email = typeof code === "string" && code.startsWith(FAKE_CODE_PREFIX) ? code.slice(FAKE_CODE_PREFIX.length) : null;
  if (!isEmailAddress(email) || typeof verifier !== "string" || verifier === "" || typeof clientId !== "string") return oauthError("invalid_grant", 400);
  const idToken = provider === "google" || provider === "microsoft" ? { id_token: await unsignedIdToken(provider, email, clientId) } : {};
  return Response.json({
    access_token: `${FAKE_ACCESS_TOKEN_PREFIX}${email}`,
    token_type: "Bearer",
    expires_in: ACCESS_TOKEN_SECONDS,
    ...(provider === "github" || provider === "linear" ? {} : { refresh_token: `fake-refresh-${provider}-${crypto.randomUUID()}` }),
    ...idToken,
  });
}

function refreshTokenGrant(provider: AccountKind, form: FormData): Response {
  if (provider !== "google" && provider !== "microsoft") return oauthError("unsupported_grant_type", 400);
  const refreshToken = form.get("refresh_token");
  if (typeof refreshToken !== "string" || refreshToken === "") return oauthError("invalid_request", 400);
  if (refreshToken.startsWith(DEAD_REFRESH_TOKEN_PREFIX)) return oauthError("invalid_grant", 400);
  return Response.json({
    access_token: `fake-access-${provider}-${crypto.randomUUID()}`,
    token_type: "Bearer",
    expires_in: ACCESS_TOKEN_SECONDS,
    ...(provider === "microsoft" ? { refresh_token: `fake-rotated-${crypto.randomUUID()}` } : {}),
  });
}

export async function fakeTokenEndpoint(provider: string, request: Request): Promise<Response> {
  if (!isAccountKind(provider)) return Response.json({ error: "not found" }, { status: 404 });
  const form = await request.formData().catch(() => undefined);
  if (form === undefined) return oauthError("invalid_request", 400);
  const grantType = form.get("grant_type");
  if (grantType === "authorization_code") return authorizationCodeGrant(provider, form);
  if (grantType === "refresh_token") return refreshTokenGrant(provider, form);
  return oauthError("unsupported_grant_type", 400);
}
