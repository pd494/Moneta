import { exports } from "cloudflare:workers";
import { expect } from "vitest";
import { ORIGIN } from "./endpoints";

export function send(path: string, init: RequestInit = {}): Promise<Response> {
  return exports.default.fetch(`${ORIGIN}${path}`, { redirect: "manual", ...init });
}

export function bearer(session: string): Record<string, string> {
  return { authorization: `Bearer ${session}` };
}

export function authed(session: string, path: string, method = "GET", body?: unknown): Promise<Response> {
  return send(path, { method, headers: bearer(session), ...(body === undefined ? {} : { body: JSON.stringify(body) }) });
}

export function userKeyOf(session: string): string {
  return session.slice("mt_".length, session.indexOf("."));
}

export function locationOf(response: Response): URL {
  expect(response.status).toBe(302);
  return new URL(response.headers.get("location") ?? "");
}

export function postPatches(session: string, patches: unknown[]): Promise<Response> {
  return authed(session, "/v1/records/patches", "POST", { patches });
}

export function todo(patchId: string, set: Record<string, unknown>, id = "t-1") {
  return { patchId, kind: "todo", id, set };
}

export function mint(session: string, account: string, rejected?: string): Promise<Response> {
  return authed(session, `/v1/accounts/${account}/token`, "POST", rejected === undefined ? undefined : { rejected });
}

export type Me = { userKey: string; identity: string; accounts: { id: string; kind: string; email: string; status: string }[] };

export async function me(session: string): Promise<Me> {
  const response = await authed(session, "/v1/me");
  expect(response.status).toBe(200);
  return response.json<Me>();
}
