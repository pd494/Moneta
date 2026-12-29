import { expect } from "vitest";
import { GITHUB_EMAILS, LINEAR_VIEWER, RETURN_URL, TOKEN_ENDPOINT, ZOOM_USER, type AccountKind } from "./endpoints";
import { newPkce, unsignedJwt } from "./crypto";
import { authed, locationOf, send } from "./http";
import { withProviders, type ProviderReplies } from "./providers";

export type SignInKind = "google" | "microsoft";
export type Grant = { subject: string; email: string; refreshToken: string };
export type SignInOptions = Partial<Grant> & { kind?: SignInKind };

export const ACCESS_LIFETIME_SECONDS = 3600;
const AUTHORIZATION_CODE = "provider-code";

export function identityClaims(kind: AccountKind, { subject, email }: Grant): Record<string, unknown> {
  if (kind === "microsoft") return { tid: "tenant", oid: subject, email };
  return { sub: subject, email, email_verified: true };
}

function accountReader(kind: AccountKind, email: string): ProviderReplies {
  switch (kind) {
    case "github":
      return { [GITHUB_EMAILS]: () => Response.json([{ email, primary: true, verified: true }]) };
    case "linear":
      return { [LINEAR_VIEWER]: () => Response.json({ data: { viewer: { email } } }) };
    case "zoom":
      return { [ZOOM_USER]: () => Response.json({ email }) };
    case "google":
    case "microsoft":
      return {};
    default:
      return kind satisfies never;
  }
}

export function codeExchange(kind: AccountKind, grant: Grant, idClaims = identityClaims(kind, grant)): ProviderReplies {
  const tokens = { access_token: "code-access", refresh_token: grant.refreshToken, expires_in: ACCESS_LIFETIME_SECONDS, id_token: unsignedJwt(idClaims) };
  return { [TOKEN_ENDPOINT[kind]]: () => Response.json(tokens), ...accountReader(kind, grant.email) };
}

export function signInStart(kind: string, challenge: string, returnUrl = RETURN_URL): string {
  return `/v1/oauth/${kind}/start?${new URLSearchParams({ intent: "signin", challenge, return: returnUrl })}`;
}

export async function authorizationState(startPath: string): Promise<string> {
  return locationOf(await send(startPath)).searchParams.get("state") ?? "";
}

export function callback(kind: string, params: Record<string, string>, headers: Record<string, string> = {}): Promise<Response> {
  return send(`/v1/oauth/${kind}/callback?${new URLSearchParams(params)}`, { headers });
}

export async function finishAuthorization(kind: AccountKind, state: string, replies: ProviderReplies, headers: Record<string, string> = {}): Promise<URLSearchParams> {
  const response = await withProviders(replies, () => callback(kind, { code: AUTHORIZATION_CODE, state }, headers));
  return locationOf(response).searchParams;
}

export function grantFor({ subject = crypto.randomUUID(), email = `${subject}@example.com`, refreshToken = `refresh-${subject}` }: Partial<Grant> = {}): Grant {
  return { subject, email, refreshToken };
}

export async function signInCode({ kind = "google", ...grant }: SignInOptions = {}): Promise<{ code: string; verifier: string }> {
  const { verifier, challenge } = await newPkce();
  const state = await authorizationState(signInStart(kind, challenge));
  const outcome = await finishAuthorization(kind, state, codeExchange(kind, grantFor(grant)));
  return { code: outcome.get("code") ?? "", verifier };
}

export function openSession(body: unknown): Promise<Response> {
  return send("/v1/session", { method: "POST", body: JSON.stringify(body) });
}

export async function signIn(options: SignInOptions = {}): Promise<string> {
  const response = await openSession(await signInCode(options));
  expect(response.status).toBe(200);
  return (await response.json<{ session: string }>()).session;
}

export async function linkStart(session: string, kind: AccountKind, email?: string): Promise<string> {
  const response = await authed(session, `/v1/oauth/${kind}/link-ticket`, "POST", { return: RETURN_URL, email });
  const url = new URL((await response.json<{ url: string }>()).url);
  return `${url.pathname}${url.search}`;
}

export async function holdAccount(session: string, kind: AccountKind, grant: Partial<Grant> = {}): Promise<{ account: string; code: string }> {
  const state = await authorizationState(await linkStart(session, kind));
  const outcome = await finishAuthorization(kind, state, codeExchange(kind, grantFor(grant)));
  return { account: outcome.get("account") ?? "", code: outcome.get("code") ?? "" };
}

export function confirmAccount(session: string, account: string, code: string): Promise<Response> {
  return authed(session, `/v1/accounts/${account}/confirm`, "POST", { code });
}

export async function linkAccount(session: string, kind: AccountKind, grant: Partial<Grant> = {}): Promise<string> {
  const { account, code } = await holdAccount(session, kind, grant);
  expect((await confirmAccount(session, account, code)).status).toBe(204);
  return account;
}
