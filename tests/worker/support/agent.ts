import { Client, StreamableHTTPClientTransport } from "@modelcontextprotocol/client";
import { exports } from "cloudflare:workers";
import { expect } from "vitest";
import { codeExchange, finishAuthorization, grantFor, signIn, type Grant } from "./accounts";
import { newPkce } from "./crypto";
import { ORIGIN } from "./endpoints";
import { locationOf, send } from "./http";

export const AGENT_REDIRECT = "https://agent.example/callback";
export const MCP_URL = `${ORIGIN}/mcp`;
const CLIENT_STATE = "client-state";

export type ToolReply = { isError: boolean; text: string };
export type Agent = {
  accessToken: string;
  refreshToken: string;
  clientId: string;
  call(name: string, args?: Record<string, unknown>): Promise<ToolReply>;
  result<T>(name: string, args?: Record<string, unknown>): Promise<T>;
  tools(): ReturnType<Client["listTools"]>;
};

export async function registerClient(redirectUri = AGENT_REDIRECT, clientName = "test agent"): Promise<string> {
  const response = await send("/register", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ redirect_uris: [redirectUri], client_name: clientName, token_endpoint_auth_method: "none" }),
  });
  expect(response.status).toBe(201);
  return (await response.json<{ client_id: string }>()).client_id;
}

export type Consent = { page: string; handle: string; cookie: string };

export async function openConsent(path: string): Promise<Consent> {
  const response = await send(path);
  expect(response.status).toBe(200);
  const page = await response.text();
  const handle = page.match(/name="handle" value="([^"]+)"/)?.[1] ?? "";
  const cookie = (response.headers.get("set-cookie") ?? "").split(";")[0] ?? "";
  return { page, handle, cookie };
}

export function decide({ handle, cookie }: Consent, decision: "approve" | "deny", headers: Record<string, string> = { cookie }): Promise<Response> {
  return send("/authorize", { method: "POST", headers, body: new URLSearchParams({ handle, decision }) });
}

export async function allow(consent: Consent): Promise<{ state: string; browser: Record<string, string> }> {
  const response = await decide(consent, "approve");
  const state = locationOf(response).searchParams.get("state") ?? "";
  const cookie = response.headers.getSetCookie().find((header) => header.startsWith("__Host-moneta-mcp="));
  return { state, browser: { cookie: cookie?.split(";")[0] ?? "" } };
}

export function authorizePath(clientId: string, challenge: string, redirectUri = AGENT_REDIRECT): string {
  const params = { response_type: "code", client_id: clientId, redirect_uri: redirectUri, state: CLIENT_STATE, code_challenge: challenge, code_challenge_method: "S256", resource: MCP_URL };
  return `/authorize?${new URLSearchParams(params)}`;
}

export async function connectAgent(known?: Grant): Promise<Agent> {
  const grant = known ?? grantFor();
  if (known === undefined) await signIn(grant);
  const clientId = await registerClient();
  const { verifier, challenge } = await newPkce();
  const consent = await openConsent(authorizePath(clientId, challenge));
  const { state, browser } = await allow(consent);
  const outcome = await finishAuthorization("google", state, codeExchange("google", grant), browser);
  expect(outcome.get("state")).toBe(CLIENT_STATE);
  const form = { grant_type: "authorization_code", code: outcome.get("code") ?? "", redirect_uri: AGENT_REDIRECT, client_id: clientId, code_verifier: verifier, resource: MCP_URL };
  const tokens = await send("/token", { method: "POST", body: new URLSearchParams(form) });
  expect(tokens.status).toBe(200);
  const { access_token: accessToken, refresh_token: refreshToken } = await tokens.json<{ access_token: string; refresh_token: string }>();
  const transport = new StreamableHTTPClientTransport(new URL(MCP_URL), {
    fetch: (url, init) => exports.default.fetch(new Request(url, init)),
    requestInit: { headers: { authorization: `Bearer ${accessToken}` } },
  });
  const client = new Client({ name: "test agent", version: "1" });
  await client.connect(transport);
  const call = async (name: string, args: Record<string, unknown> = {}): Promise<ToolReply> => {
    const reply = await client.callTool({ name, arguments: args });
    const [content] = reply.content;
    return { isError: reply.isError === true, text: content?.type === "text" ? content.text : "" };
  };
  return {
    accessToken,
    refreshToken,
    clientId,
    call,
    async result<T>(name: string, args: Record<string, unknown> = {}): Promise<T> {
      const reply = await call(name, args);
      expect(reply.isError, reply.text).toBe(false);
      const parsed: T = JSON.parse(reply.text);
      return parsed;
    },
    tools: () => client.listTools(),
  };
}
