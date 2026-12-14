import { z } from "zod";
import { decodeBase64Url, encodeBase64Url, hmacHex, open, pkceChallenge, randomSecret, seal } from "../core/crypto";
import { Email, type AccountKind } from "../core/protocol";
import type { Env } from "../core/worker";

const STATE_LIFETIME_MS = 10 * 60 * 1000;
const ACCESS_DENIED = "access_denied";
const GITHUB_API_BASE = "https://api.github.com";
const LINEAR_API_URL = "https://api.linear.app/graphql";

const GOOGLE_SCOPE =
  "openid email https://www.googleapis.com/auth/calendar https://www.googleapis.com/auth/contacts.readonly https://www.googleapis.com/auth/contacts.other.readonly https://www.googleapis.com/auth/directory.readonly";

const PROVIDERS = {
  google: {
    authorizeUrl: "https://accounts.google.com/o/oauth2/v2/auth",
    tokenUrl: "https://oauth2.googleapis.com/token",
    client: "GOOGLE",
    params: { scope: GOOGLE_SCOPE, access_type: "offline", prompt: "consent" },
  },
  microsoft: {
    authorizeUrl: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize",
    tokenUrl: "https://login.microsoftonline.com/common/oauth2/v2.0/token",
    client: "MICROSOFT",
    params: { scope: "openid email profile offline_access Calendars.ReadWrite User.Read" },
  },
  github: {
    authorizeUrl: "https://github.com/login/oauth/authorize",
    tokenUrl: "https://github.com/login/oauth/access_token",
    client: "GITHUB",
    params: { scope: "repo read:user user:email" },
  },
  linear: {
    authorizeUrl: "https://linear.app/oauth/authorize",
    tokenUrl: "https://api.linear.app/oauth/token",
    client: "LINEAR",
    params: { scope: "read,write" },
  },
} as const satisfies Record<AccountKind, { authorizeUrl: string; tokenUrl: string; client: Uppercase<AccountKind>; params: Record<string, string> }>;

const TokenReply = z.object({
  access_token: z.string().optional(),
  refresh_token: z.string().optional(),
  id_token: z.string().optional(),
  expires_in: z.number().optional(),
  error: z.string().optional(),
});
const IdClaims = z.object({ sub: z.string().optional(), oid: z.string().optional(), email: Email, email_verified: z.boolean().optional() });
const GithubEmails = z.array(z.object({ email: z.unknown(), primary: z.boolean(), verified: z.boolean() }));
const LinearViewer = z.object({ data: z.object({ viewer: z.object({ email: Email }) }) });

const stateFields = { returnUrl: z.string(), verifier: z.string(), expiresAt: z.number() };
const AuthorizationState = z.discriminatedUnion("intent", [
  z.object({ intent: z.literal("signin"), challenge: z.string(), ...stateFields }),
  z.object({ intent: z.literal("link"), userKey: z.string(), ...stateFields }),
]);

type AuthorizationState = z.infer<typeof AuthorizationState>;
export type AuthorizationFlow = { intent: "signin"; challenge: string } | { intent: "link"; userKey: string };
type ProviderAccount = { email: string; subject: string | null };

export async function requestToken(env: Env, kind: AccountKind, grant: Record<string, string>): Promise<z.infer<typeof TokenReply> & { ok: boolean }> {
  const provider = PROVIDERS[kind];
  const body = new URLSearchParams({ ...grant, client_id: env[`${provider.client}_CLIENT_ID`], client_secret: env[`${provider.client}_CLIENT_SECRET`] });
  const response = await fetch(provider.tokenUrl, { method: "POST", body, headers: { accept: "application/json" } });
  return { ...TokenReply.parse(await response.json()), ok: response.ok };
}

function callbackUrl(origin: string, kind: AccountKind): string {
  return `${origin}/v1/oauth/${kind}/callback`;
}

export async function authorizationUrl(env: Env, origin: string, kind: AccountKind, returnUrl: string, flow: AuthorizationFlow): Promise<string> {
  const verifier = randomSecret();
  const state: AuthorizationState = { ...flow, returnUrl, verifier, expiresAt: Date.now() + STATE_LIFETIME_MS };
  const sealed = await seal(env.VAULT_KEY, `oauth-state:${kind}`, JSON.stringify(state));
  const provider = PROVIDERS[kind];
  const url = new URL(provider.authorizeUrl);
  url.search = new URLSearchParams({
    ...provider.params,
    response_type: "code",
    client_id: env[`${provider.client}_CLIENT_ID`],
    redirect_uri: callbackUrl(origin, kind),
    state: `${encodeBase64Url(sealed.iv)}.${encodeBase64Url(sealed.ciphertext)}`,
    code_challenge: await pkceChallenge(verifier),
    code_challenge_method: "S256",
  }).toString();
  return url.href;
}

export async function readState(env: Env, kind: AccountKind, raw: string): Promise<AuthorizationState | null> {
  const [iv = "", ciphertext = ""] = raw.split(".");
  try {
    const sealed = { iv: decodeBase64Url(iv).buffer, ciphertext: decodeBase64Url(ciphertext).buffer };
    const state = AuthorizationState.parse(JSON.parse(await open(env.VAULT_KEY, `oauth-state:${kind}`, sealed)));
    return state.expiresAt > Date.now() ? state : null;
  } catch {
    return null;
  }
}

export async function completeAuthorization(env: Env, origin: string, kind: AccountKind, params: URLSearchParams, state: AuthorizationState): Promise<Record<string, string>> {
  const providerError = params.get("error");
  if (providerError !== null) return { error: providerError === ACCESS_DENIED ? ACCESS_DENIED : "provider_error" };
  const code = params.get("code");
  if (!code) return { error: "invalid_request" };
  const exchange = await exchangeCode(env, origin, kind, code, state.verifier);
  if (typeof exchange === "string") return { error: exchange };
  const { account, grant } = exchange;
  if (state.intent === "link") {
    const held = await env.USER.getByName(state.userKey).holdGrant(kind, account.email, grant);
    return { account: held.id, code: held.code };
  }
  if (account.subject === null) return { error: "account_unreadable" };
  const identity = `${kind}:${account.subject}`;
  const userKey = await hmacHex(env.ROUTING_KEY, identity);
  return { code: await env.USER.getByName(userKey).signInCode(userKey, identity, kind, account.email, grant, state.challenge) };
}

async function exchangeCode(env: Env, origin: string, kind: AccountKind, code: string, verifier: string): Promise<{ account: ProviderAccount; grant: string } | string> {
  const grant = { grant_type: "authorization_code", code, redirect_uri: callbackUrl(origin, kind), code_verifier: verifier };
  const tokens = await requestToken(env, kind, grant).catch(() => null);
  if (!tokens?.ok || !tokens.access_token) return "exchange_failed";
  if (!tokens.refresh_token) return "no_refresh_token";
  try {
    return { account: await readAccount(kind, tokens.access_token, tokens.id_token ?? ""), grant: tokens.refresh_token };
  } catch {
    return "account_unreadable";
  }
}

async function readAccount(kind: AccountKind, accessToken: string, idToken: string): Promise<ProviderAccount> {
  if (kind === "github") return { email: await readGithubEmail(accessToken), subject: null };
  if (kind === "linear") return { email: await readLinearEmail(accessToken), subject: null };
  const payload = decodeBase64Url(idToken.split(".")[1] ?? "");
  const claims = IdClaims.parse(JSON.parse(new TextDecoder().decode(payload)));
  if (kind === "google" && claims.email_verified === false) throw new Error("google email is not verified");
  const subject = kind === "google" ? claims.sub : claims.oid;
  if (subject === undefined) throw new Error("id token has no subject");
  return { email: claims.email, subject };
}

async function readGithubEmail(accessToken: string): Promise<string> {
  const headers = { authorization: `Bearer ${accessToken}`, accept: "application/vnd.github+json", "user-agent": "moneta" };
  const response = await fetch(`${GITHUB_API_BASE}/user/emails`, { headers });
  const primary = GithubEmails.parse(await response.json()).find((entry) => entry.primary && entry.verified);
  return Email.parse(primary?.email);
}

async function readLinearEmail(accessToken: string): Promise<string> {
  const response = await fetch(LINEAR_API_URL, {
    method: "POST",
    headers: { authorization: `Bearer ${accessToken}`, "content-type": "application/json" },
    body: JSON.stringify({ query: "query { viewer { email } }" }),
  });
  return LinearViewer.parse(await response.json()).data.viewer.email;
}
