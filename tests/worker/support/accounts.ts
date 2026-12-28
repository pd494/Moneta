import { env } from "cloudflare:workers";
import { expect } from "vitest";
import { userOf } from "../../../src/worker/auth/oauth";
import { newPkce } from "./crypto";
import { RETURN_URL, type AccountKind } from "./endpoints";
import { authed, locationOf, send, userKeyOf } from "./http";

export type SignInKind = "google" | "microsoft" | "apple";
export type Grant = { email: string; refreshToken: string };
export type SignInOptions = Partial<Grant> & { kind?: SignInKind; subject?: string };

export function signInStart(kind: string, challenge: string, returnUrl = RETURN_URL): string {
  return `/v1/oauth/${kind}/start?${new URLSearchParams({ intent: "signin", challenge, return: returnUrl })}`;
}

export async function authorizationState(startPath: string): Promise<string> {
  return locationOf(await send(startPath)).searchParams.get("state") ?? "";
}

export function callback(kind: string, params: Record<string, string>, headers: Record<string, string> = {}): Promise<Response> {
  return send(`/v1/oauth/${kind}/callback?${new URLSearchParams(params)}`, { headers });
}

function grantOf<Kind extends string>(kind: Kind, { email = `${crypto.randomUUID()}@example.com`, refreshToken = "refresh" }: Partial<Grant>) {
  return { kind, email, refreshToken };
}

export async function signInCode({ kind = "google", subject = crypto.randomUUID(), ...grant }: SignInOptions = {}): Promise<{ code: string; verifier: string }> {
  const { verifier, challenge } = await newPkce();
  const { identity, userKey, user } = await userOf(env, { kind, subject });
  const code = await user.signInCode({ userKey, identity, grant: grantOf(kind, { email: `${subject}@example.com`, ...grant }), challenge });
  return { code, verifier };
}

export function openSession(body: unknown): Promise<Response> {
  return send("/v1/session", { method: "POST", body: JSON.stringify(body) });
}

export async function signIn(options: SignInOptions = {}): Promise<string> {
  const response = await openSession(await signInCode(options));
  expect(response.status).toBe(200);
  return (await response.json<{ session: string }>()).session;
}

export async function sessionsOfOneUser(count: number): Promise<string[]> {
  const subject = crypto.randomUUID();
  const sessions: string[] = [];
  for (let index = 0; index < count; index += 1) sessions.push(await signIn({ subject }));
  return sessions;
}

export async function linkStart(session: string, kind: AccountKind, email?: string): Promise<string> {
  const response = await authed(session, `/v1/oauth/${kind}/link-ticket`, "POST", { return: RETURN_URL, email });
  const url = new URL((await response.json<{ url: string }>()).url);
  return `${url.pathname}${url.search}`;
}

export async function holdAccount(session: string, kind: AccountKind, grant: Partial<Grant> = {}): Promise<{ account: string; code: string }> {
  const held = await env.USER.getByName(userKeyOf(session)).holdGrant(grantOf(kind, grant));
  if (held === null) throw new Error("the user is not registered");
  return { account: held.id, code: held.code };
}

export function confirmAccount(session: string, account: string, code: string): Promise<Response> {
  return authed(session, `/v1/accounts/${account}/confirm`, "POST", { code });
}

export async function linkAccount(session: string, kind: AccountKind, grant: Partial<Grant> = {}): Promise<string> {
  const { account, code } = await holdAccount(session, kind, grant);
  expect((await confirmAccount(session, account, code)).status).toBe(204);
  return account;
}
