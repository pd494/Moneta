import { decodeBase64Url, encodeBase64Url } from "../core/base64url";
import { hashSecret, isEmailAddress, newSessionSecret, type AccountKind, type UserKey } from "../core/protocol";
import { decrypt, encrypt, importVaultKey, providerApp, requestToken } from "./token-vault";
import type { Env } from "../core/worker";

const STATE_LIFETIME_MS = 10 * 60 * 1000;

const authorizeParams: Record<AccountKind, Record<string, string>> = {
  google: {
    scope: "openid email https://www.googleapis.com/auth/calendar https://www.googleapis.com/auth/contacts.readonly https://www.googleapis.com/auth/contacts.other.readonly https://www.googleapis.com/auth/directory.readonly",
    access_type: "offline",
    prompt: "consent",
  },
  microsoft: { scope: "openid email profile offline_access Calendars.ReadWrite User.Read" },
  github: { scope: "repo read:user user:email" },
  linear: { scope: "read,write" },
};

export type AuthorizationFlow = { intent: "signin"; challenge: string } | { intent: "link"; userKey: UserKey };
export type AuthorizationState = AuthorizationFlow & { returnUrl: string; verifier: string; expiresAt: number };

export interface ProviderAccount {
  email: string;
  subject: string | null;
}

export type ExchangeError = "exchange_failed" | "no_refresh_token" | "account_unreadable";

function callbackUrl(origin: string, provider: AccountKind): string {
  return `${origin}/v1/oauth/${provider}/callback`;
}

export async function authorizationUrl(env: Env, origin: string, provider: AccountKind, returnUrl: string, flow: AuthorizationFlow): Promise<string> {
  const verifier = newSessionSecret();
  const state: AuthorizationState = { ...flow, returnUrl, verifier, expiresAt: Date.now() + STATE_LIFETIME_MS };
  const sealed = await encrypt(await importVaultKey(env.VAULT_KEY), `oauth-state:${provider}`, JSON.stringify(state));
  const app = providerApp(env, provider);
  const url = new URL(app.authorizeUrl);
  url.search = new URLSearchParams({
    ...authorizeParams[provider],
    response_type: "code",
    client_id: app.clientId,
    redirect_uri: callbackUrl(origin, provider),
    state: `${encodeBase64Url(sealed.iv)}.${encodeBase64Url(sealed.ciphertext)}`,
    code_challenge: encodeBase64Url(await hashSecret(verifier)),
    code_challenge_method: "S256",
  }).toString();
  return url.href;
}

export async function readState(env: Env, provider: AccountKind, raw: string): Promise<AuthorizationState | null> {
  const [iv = "", ciphertext = ""] = raw.split(".");
  try {
    const sealed = { iv: decodeBase64Url(iv).buffer, ciphertext: decodeBase64Url(ciphertext).buffer };
    const state = JSON.parse(await decrypt(await importVaultKey(env.VAULT_KEY), `oauth-state:${provider}`, sealed)) as AuthorizationState;
    return state.expiresAt > Date.now() ? state : null;
  } catch {
    return null;
  }
}

export async function exchangeCode(
  env: Env,
  origin: string,
  provider: AccountKind,
  code: string,
  verifier: string,
): Promise<{ account: ProviderAccount; grant: string } | ExchangeError> {
  const grant = { grant_type: "authorization_code", code, redirect_uri: callbackUrl(origin, provider), code_verifier: verifier };
  const tokens = await requestToken(env, provider, grant).catch(() => null);
  if (!tokens?.ok || !tokens.access_token) return "exchange_failed";
  if (!tokens.refresh_token) return "no_refresh_token";
  try {
    const account = await readAccount(env, provider, tokens.access_token, tokens.id_token ?? "");
    return { account, grant: tokens.refresh_token };
  } catch {
    return "account_unreadable";
  }
}

async function readAccount(env: Env, provider: AccountKind, accessToken: string, idToken: string): Promise<ProviderAccount> {
  if (provider === "github") return readGithubAccount(env, accessToken);
  if (provider === "linear") return readLinearAccount(env, accessToken);
  return readIdToken(provider, idToken);
}

function readIdToken(provider: "google" | "microsoft", idToken: string): ProviderAccount {
  const payload = idToken.split(".")[1] ?? "";
  const claims: Record<string, unknown> = JSON.parse(new TextDecoder().decode(decodeBase64Url(payload)));
  if (provider === "google" && claims["email_verified"] === false) throw new Error("google email is not verified");
  const subject = provider === "google" ? claims["sub"] : claims["oid"];
  const email = claims["email"];
  if (typeof subject !== "string" || !isEmailAddress(email)) throw new Error("id token has no subject or email");
  return { email, subject };
}

async function readGithubAccount(env: Env, accessToken: string): Promise<ProviderAccount> {
  const response = await fetch(`${env.GITHUB_API_BASE}/user/emails`, {
    headers: { authorization: `Bearer ${accessToken}`, accept: "application/vnd.github+json", "user-agent": "moneta" },
  });
  const entries = await response.json<{ email: unknown; primary: boolean; verified: boolean }[]>();
  const primary = entries.find((entry) => entry.primary && entry.verified);
  if (primary === undefined || !isEmailAddress(primary.email)) throw new Error("github account has no verified primary email");
  return { email: primary.email, subject: null };
}

async function readLinearAccount(env: Env, accessToken: string): Promise<ProviderAccount> {
  const response = await fetch(env.LINEAR_API_URL, {
    method: "POST",
    headers: { authorization: `Bearer ${accessToken}`, "content-type": "application/json" },
    body: JSON.stringify({ query: "query { viewer { email } }" }),
  });
  const reply = await response.json<{ data?: { viewer?: { email?: unknown } } }>();
  const email = reply.data?.viewer?.email;
  if (!isEmailAddress(email)) throw new Error("linear account has no email");
  return { email, subject: null };
}
