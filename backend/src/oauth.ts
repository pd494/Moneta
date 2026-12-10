import { outboundFetch } from "./outbound";
import { decodeBase64Url, encodeBase64Url } from "./base64url";
import {
  isEmailAddress,
  userKeyFromDigest,
  type AccountKind,
  type Identity,
  type ParseResult,
  type StartRequest,
  type UserKey,
} from "./protocol";
import { decrypt, encrypt, importVaultKey, providerApps, type Sealed } from "./vault";
import type { Env } from "./worker";

const STATE_LIFETIME_MS = 10 * 60 * 1000;
const STATE_SIGNING_PREFIX = "oauth-state:";
const VERIFIER_BYTES = 32;
const NONCE_BYTES = 16;
const USER_KEY_PATTERN = /^[0-9a-f]{64}$/;

export type StateIntent = { tag: "signin" } | { tag: "link"; userKey: UserKey };

export interface AuthorizationState {
  provider: AccountKind;
  intent: StateIntent;
  returnUrl: string;
  verifier: string;
}

export interface ProviderAccount {
  email: string;
  subject: string | null;
}

export type ExchangeFailure = "exchange_failed" | "account_unreadable" | "no_refresh_token";

export type Exchange = { ok: true; account: ProviderAccount; grant: string } | { ok: false; error: ExchangeFailure };

interface TokenSet {
  accessToken: string;
  refreshToken: string | null;
  idToken: string | null;
}

interface Endpoints {
  authorizeUrl: string;
  tokenUrl: string;
  clientId: string;
  clientSecret: string;
}

interface ProviderSpec {
  scope: string;
  authorizeParams: Readonly<Record<string, string>>;
  grantFrom(tokens: TokenSet): string | null;
  readAccount(env: Env, tokens: TokenSet): Promise<ProviderAccount | null>;
}

const refreshTokenOnly = (tokens: TokenSet): string | null => tokens.refreshToken;

const providers: Readonly<Record<AccountKind, ProviderSpec>> = {
  google: {
    scope: "openid email https://www.googleapis.com/auth/calendar https://www.googleapis.com/auth/contacts.readonly https://www.googleapis.com/auth/contacts.other.readonly https://www.googleapis.com/auth/directory.readonly",
    authorizeParams: { access_type: "offline", prompt: "consent" },
    grantFrom: refreshTokenOnly,
    readAccount: async (_env, tokens) => readIdTokenAccount(tokens, "sub", ["email"], (claims) => claims["email_verified"] !== false),
  },
  microsoft: {
    scope: "openid email offline_access Calendars.ReadWrite User.Read",
    authorizeParams: {},
    grantFrom: refreshTokenOnly,
    readAccount: async (_env, tokens) => readIdTokenAccount(tokens, "oid", ["email", "preferred_username"], () => true),
  },
  github: {
    scope: "repo read:user user:email",
    authorizeParams: {},
    grantFrom: refreshTokenOnly,
    readAccount: readGithubAccount,
  },
  linear: {
    scope: "read,write",
    authorizeParams: {},
    grantFrom: refreshTokenOnly,
    readAccount: readLinearAccount,
  },
};

function endpointsFor(env: Env, provider: AccountKind): Endpoints {
  const apps = providerApps(env);
  switch (provider) {
    case "google":
      return { authorizeUrl: env.GOOGLE_AUTHORIZE_URL, ...apps.google };
    case "microsoft":
      return { authorizeUrl: env.MICROSOFT_AUTHORIZE_URL, ...apps.microsoft };
    case "github":
      return { authorizeUrl: env.GITHUB_AUTHORIZE_URL, tokenUrl: env.GITHUB_TOKEN_URL, clientId: env.GITHUB_CLIENT_ID, clientSecret: env.GITHUB_CLIENT_SECRET };
    case "linear":
      return { authorizeUrl: env.LINEAR_AUTHORIZE_URL, tokenUrl: env.LINEAR_TOKEN_URL, clientId: env.LINEAR_CLIENT_ID, clientSecret: env.LINEAR_CLIENT_SECRET };
  }
}

function callbackUrl(origin: string, provider: AccountKind): string {
  return `${origin}/v1/oauth/${provider}/callback`;
}

async function routingKey(env: Env, usage: "sign" | "verify"): Promise<CryptoKey> {
  return crypto.subtle.importKey("raw", new TextEncoder().encode(env.ROUTING_KEY), { name: "HMAC", hash: "SHA-256" }, false, [usage]);
}

export async function userKeyFor(identity: Identity, env: Env): Promise<UserKey> {
  return userKeyFromDigest(await crypto.subtle.sign("HMAC", await routingKey(env, "sign"), new TextEncoder().encode(identity)));
}

interface StatePayload {
  p: AccountKind;
  i: string;
  r: string;
  v: string;
  iv: string;
  n: string;
  e: number;
}

async function sealState(env: Env, state: AuthorizationState): Promise<string> {
  const nonce = encodeBase64Url(crypto.getRandomValues(new Uint8Array(NONCE_BYTES)));
  const sealed = await encrypt(await importVaultKey(env.VAULT_KEY), nonce, state.verifier);
  const payload: StatePayload = {
    p: state.provider,
    i: state.intent.tag === "signin" ? "signin" : state.intent.userKey,
    r: state.returnUrl,
    v: encodeBase64Url(sealed.ciphertext),
    iv: encodeBase64Url(sealed.iv),
    n: nonce,
    e: Date.now() + STATE_LIFETIME_MS,
  };
  const body = encodeBase64Url(new TextEncoder().encode(JSON.stringify(payload)));
  const signature = await crypto.subtle.sign("HMAC", await routingKey(env, "sign"), new TextEncoder().encode(STATE_SIGNING_PREFIX + body));
  return `${body}.${encodeBase64Url(signature)}`;
}

function parseStatePayload(candidate: unknown): StatePayload | null {
  if (typeof candidate !== "object" || candidate === null) return null;
  const { p, i, r, v, iv, n, e } = candidate as Record<string, unknown>;
  const stringsOk = [p, i, r, v, iv, n].every((field) => typeof field === "string");
  if (!stringsOk || typeof e !== "number") return null;
  return { p, i, r, v, iv, n, e } as StatePayload;
}

export async function readState(env: Env, provider: AccountKind, raw: string | null): Promise<ParseResult<AuthorizationState>> {
  const invalid: ParseResult<AuthorizationState> = { ok: false, error: "invalid state" };
  const [body, signature, ...rest] = raw?.split(".") ?? [];
  const signatureBytes = signature === undefined ? null : decodeBase64Url(signature);
  const bodyBytes = body === undefined ? null : decodeBase64Url(body);
  if (body === undefined || rest.length > 0 || signatureBytes === null || bodyBytes === null) return invalid;
  const signed = await crypto.subtle.verify("HMAC", await routingKey(env, "verify"), signatureBytes, new TextEncoder().encode(STATE_SIGNING_PREFIX + body));
  if (!signed) return invalid;
  const payload = parseStatePayload(JSON.parse(new TextDecoder().decode(bodyBytes)));
  if (payload === null || payload.p !== provider || payload.e <= Date.now()) return invalid;
  const intent = payload.i === "signin" ? ({ tag: "signin" } as const) : USER_KEY_PATTERN.test(payload.i) ? ({ tag: "link", userKey: payload.i as UserKey } as const) : null;
  const sealed = sealedFrom(payload);
  if (intent === null || sealed === null) return invalid;
  const verifier = await decrypt(await importVaultKey(env.VAULT_KEY), payload.n, sealed);
  return { ok: true, value: { provider, intent, returnUrl: payload.r, verifier } };
}

function sealedFrom(payload: StatePayload): Sealed | null {
  const ciphertext = decodeBase64Url(payload.v);
  const iv = decodeBase64Url(payload.iv);
  return ciphertext === null || iv === null ? null : { ciphertext: ciphertext.buffer, iv: iv.buffer };
}

export async function authorizationUrl(env: Env, origin: string, provider: AccountKind, start: StartRequest): Promise<string> {
  const spec = providers[provider];
  const endpoints = endpointsFor(env, provider);
  const verifier = encodeBase64Url(crypto.getRandomValues(new Uint8Array(VERIFIER_BYTES)));
  const challenge = encodeBase64Url(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier)));
  const intent: StateIntent = start.intent.tag === "signin" ? { tag: "signin" } : { tag: "link", userKey: start.intent.ticket.userKey };
  const state = await sealState(env, { provider, intent, returnUrl: start.returnUrl, verifier });
  const url = new URL(endpoints.authorizeUrl);
  const params: Record<string, string> = {
    response_type: "code",
    client_id: endpoints.clientId,
    redirect_uri: callbackUrl(origin, provider),
    scope: spec.scope,
    state,
    code_challenge: challenge,
    code_challenge_method: "S256",
    ...spec.authorizeParams,
    ...(start.loginHint === null ? {} : { login_hint: start.loginHint }),
  };
  for (const [name, value] of Object.entries(params)) url.searchParams.set(name, value);
  return url.href;
}

function parseTokenSet(payload: unknown): TokenSet | null {
  if (typeof payload !== "object" || payload === null) return null;
  const { access_token, refresh_token, id_token } = payload as Record<string, unknown>;
  if (typeof access_token !== "string" || access_token === "") return null;
  return {
    accessToken: access_token,
    refreshToken: typeof refresh_token === "string" && refresh_token !== "" ? refresh_token : null,
    idToken: typeof id_token === "string" && id_token !== "" ? id_token : null,
  };
}

async function requestTokens(env: Env, origin: string, provider: AccountKind, code: string, verifier: string): Promise<TokenSet | null> {
  const endpoints = endpointsFor(env, provider);
  const body = new URLSearchParams({
    grant_type: "authorization_code",
    code,
    redirect_uri: callbackUrl(origin, provider),
    client_id: endpoints.clientId,
    client_secret: endpoints.clientSecret,
    code_verifier: verifier,
  });
  try {
    const response = await outboundFetch(env)(endpoints.tokenUrl, { method: "POST", body, headers: { accept: "application/json" } });
    return response.ok ? parseTokenSet(await response.json().catch(() => undefined)) : null;
  } catch {
    return null;
  }
}

export async function exchangeCode(env: Env, origin: string, provider: AccountKind, code: string, verifier: string): Promise<Exchange> {
  const tokens = await requestTokens(env, origin, provider, code, verifier);
  if (tokens === null) return { ok: false, error: "exchange_failed" };
  const spec = providers[provider];
  const grant = spec.grantFrom(tokens);
  if (grant === null) return { ok: false, error: "no_refresh_token" };
  const account = await spec.readAccount(env, tokens).catch(() => null);
  return account === null ? { ok: false, error: "account_unreadable" } : { ok: true, account, grant };
}

function readIdTokenAccount(
  tokens: TokenSet,
  subjectClaim: "sub" | "oid",
  emailClaims: readonly string[],
  accept: (claims: Record<string, unknown>) => boolean,
): ProviderAccount | null {
  const part = tokens.idToken?.split(".")[1];
  const bytes = part === undefined ? null : decodeBase64Url(part);
  const claims: unknown = bytes === null ? null : JSON.parse(new TextDecoder().decode(bytes));
  if (typeof claims !== "object" || claims === null || !accept(claims as Record<string, unknown>)) return null;
  const record = claims as Record<string, unknown>;
  const subject = record[subjectClaim];
  const email = emailClaims.map((claim) => record[claim]).find(isEmailAddress);
  return typeof subject === "string" && email !== undefined ? { email, subject } : null;
}

async function readGithubAccount(env: Env, tokens: TokenSet): Promise<ProviderAccount | null> {
  const response = await outboundFetch(env)(`${env.GITHUB_API_BASE}/user/emails`, {
    headers: { authorization: `Bearer ${tokens.accessToken}`, accept: "application/vnd.github+json", "user-agent": "moneta" },
  });
  const entries: unknown = response.ok ? await response.json() : null;
  if (!Array.isArray(entries)) return null;
  const verified = entries.filter((entry): entry is { email: string; primary?: unknown } => isRecordWith(entry, "email") && entry["verified"] === true && isEmailAddress(entry["email"]));
  const chosen = verified.find((entry) => entry.primary === true) ?? verified[0];
  return chosen === undefined ? null : { email: chosen.email, subject: null };
}

async function readLinearAccount(env: Env, tokens: TokenSet): Promise<ProviderAccount | null> {
  const response = await outboundFetch(env)(env.LINEAR_API_URL, {
    method: "POST",
    headers: { authorization: `Bearer ${tokens.accessToken}`, "content-type": "application/json" },
    body: JSON.stringify({ query: "query { viewer { email } }" }),
  });
  const payload: unknown = response.ok ? await response.json() : null;
  const viewer = isRecordWith(payload, "data") && isRecordWith(payload["data"], "viewer") ? payload["data"]["viewer"] : null;
  const email = isRecordWith(viewer, "email") ? viewer["email"] : null;
  return isEmailAddress(email) ? { email, subject: null } : null;
}

function isRecordWith<K extends string>(value: unknown, key: K): value is Record<K, unknown> & Record<string, unknown> {
  return typeof value === "object" && value !== null && key in value;
}
