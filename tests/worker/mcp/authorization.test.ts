import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import { callback, codeExchange, finishAuthorization, grantFor, signIn } from "../support/accounts";
import { AGENT_REDIRECT, allow, authorizePath, connectAgent, decide, MCP_URL, openConsent, registerClient, type Consent } from "../support/agent";
import { newPkce } from "../support/crypto";
import { ORIGIN } from "../support/endpoints";
import { authed, locationOf, postPatches, send, todo } from "../support/http";
import { fakeProviders } from "../support/providers";

const TOOLS = ["list_calendars", "list_events", "find_free_time", "create_event", "update_event", "delete_event", "list_todos", "add_todo", "update_todo", "complete_todo", "delete_todo", "schedule_todo", "list_categories", "create_category", "update_category", "delete_category", "reorder_todo", "duplicate_todo", "unschedule_todo", "restore_event", "duplicate_event", "answer_invitation", "create_calendar", "update_calendar", "delete_calendar", "subscribe_calendar", "unsubscribe_calendar", "list_calendar_sharing", "share_calendar", "find_contacts", "list_settings", "update_settings", "list_issues", "list_accounts", "remove_account"];

async function consentFor(clientName = "test agent"): Promise<Consent> {
  const clientId = await registerClient(AGENT_REDIRECT, clientName);
  return openConsent(authorizePath(clientId, (await newPkce()).challenge));
}

async function googleRedirect(): Promise<URL> {
  return locationOf(await decide(await consentFor(), "approve"));
}

describe("MCP authorization", () => {
  it("publishes both discovery documents and asks for a token at /mcp", async () => {
    const server = await send("/.well-known/oauth-authorization-server");
    expect(server.status).toBe(200);
    expect(await server.json()).toMatchObject({ authorization_endpoint: `${ORIGIN}/authorize`, token_endpoint: `${ORIGIN}/token`, registration_endpoint: `${ORIGIN}/register` });
    const resource = await send("/.well-known/oauth-protected-resource/mcp");
    expect(resource.status).toBe(200);
    expect(await resource.json()).toMatchObject({ resource: MCP_URL });
    const unauthorized = await send("/mcp", { method: "POST", body: "{}" });
    expect(unauthorized.status).toBe(401);
    expect(unauthorized.headers.get("www-authenticate")).toContain("resource_metadata");
  });

  it("gives a connected agent every tool, each with a title and one hint", async () => {
    const { tools } = await (await connectAgent()).tools();
    expect(tools.map((tool) => tool.name).sort()).toEqual([...TOOLS].sort());
    for (const tool of tools) {
      expect(tool.title).toBeTruthy();
      expect(Object.keys(tool.annotations ?? {})).toHaveLength(1);
    }
  });

  it("answers a 2025-era client without the new protocol envelope", async () => {
    const { accessToken } = await connectAgent();
    const initialize = { jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "old agent", version: "1" } } };
    const response = await send("/mcp", {
      method: "POST",
      headers: { authorization: `Bearer ${accessToken}`, "content-type": "application/json", accept: "application/json, text/event-stream" },
      body: JSON.stringify(initialize),
    });
    expect(response.status).toBe(200);
    expect(await response.text()).toContain('"instructions"');
  });

  it("asks the user first, naming the client safely and where access goes", async () => {
    const { page } = await consentFor("<script>alert(1)</script>");
    expect(page).toContain("&#60;script&#62;alert(1)&#60;/script&#62;");
    expect(page).not.toContain("<script>");
    expect(page).toContain("agent.example");
  });

  it("sends a cancelled consent back to the client as access_denied", async () => {
    const returned = locationOf(await decide(await consentFor(), "deny"));
    expect(`${returned.origin}${returned.pathname}`).toBe(AGENT_REDIRECT);
    expect(returned.searchParams.get("error")).toBe("access_denied");
    expect(returned.searchParams.get("state")).toBe("client-state");
    expect(returned.searchParams.has("code")).toBe(false);
  });

  it("refuses an approval posted without the consent cookie", async () => {
    const consent = await consentFor();
    expect((await decide(consent, "approve", {})).status).toBe(400);
    expect((await decide(consent, "approve")).status).toBe(302);
  });

  it("sends the user to Google with the calendar scope and the Moneta callback", async () => {
    const google = await googleRedirect();
    expect(`${google.origin}${google.pathname}`).toBe("https://accounts.google.com/o/oauth2/v2/auth");
    expect(google.searchParams.get("scope")).toContain("https://www.googleapis.com/auth/calendar");
    expect(google.searchParams.get("redirect_uri")).toBe(`${ORIGIN}/v1/oauth/google/callback`);
  });

  it("reaches the same user as the app when the Google subject is the same", async () => {
    const grant = grantFor();
    const session = await signIn(grant);
    expect((await postPatches(session, [todo("p-1", { title: "from the app", listId: "inbox", orderKey: "5" })])).status).toBe(200);
    const agent = await connectAgent(grant);
    const listed = await agent.result<{ todos: { id: string; title: string }[] }>("list_todos", { timeZone: "UTC" });
    expect(listed.todos).toEqual([expect.objectContaining({ id: "t-1", title: "from the app" })]);
  });

  it("refuses a Google account that has never signed in to Moneta", async () => {
    const { state, browser } = await allow(await consentFor());
    const outcome = await finishAuthorization("google", state, codeExchange("google", grantFor()), browser);
    expect(Object.fromEntries(outcome)).toMatchObject({ error: "access_denied", error_description: "open Moneta and sign in with this Google account first" });
    expect(outcome.has("code")).toBe(false);
  });

  it("returns a denied Google consent to the agent with its state and no code", async () => {
    const { state, browser } = await allow(await consentFor());
    const returned = locationOf(await callback("google", { error: "access_denied", state }, browser));
    expect(`${returned.origin}${returned.pathname}`).toBe(AGENT_REDIRECT);
    expect(Object.fromEntries(returned.searchParams)).toEqual({ state: "client-state", error: "access_denied", iss: ORIGIN });
  });

  it("refuses a Google callback in a browser that did not allow access", async () => {
    const { state } = await allow(await consentFor());
    const otherBrowser = (await allow(await consentFor())).browser;
    expect((await callback("google", { code: "victim-code", state }, otherBrowser)).status).toBe(400);
    expect((await callback("google", { code: "victim-code", state })).status).toBe(400);
  });

  it("revokes the agent's access when the user signs out everywhere", async () => {
    const grant = grantFor();
    const session = await signIn(grant);
    const { accessToken } = await connectAgent(grant);
    expect((await authed(session, "/v1/sessions", "DELETE")).status).toBe(204);
    const listTools = { jsonrpc: "2.0", id: 1, method: "tools/list" };
    const response = await send("/mcp", { method: "POST", headers: { authorization: `Bearer ${accessToken}`, "content-type": "application/json" }, body: JSON.stringify(listTools) });
    expect(response.status).toBe(401);
  });

  it.each([
    ["signing out everywhere", "/v1/sessions"],
    ["deleting the account and signing in again", "/v1/me"],
  ])("keeps an agent out after %s, even when the store still answers its old token", async (_name, path) => {
    const grant = grantFor();
    const session = await signIn(grant);
    const { accessToken, refreshToken, clientId } = await connectAgent(grant);
    const { keys } = await env.OAUTH_KV.list();
    const kept = await Promise.all(keys.map(async ({ name }) => ({ name, value: (await env.OAUTH_KV.get(name)) ?? "" })));
    fakeProviders({ "POST https://oauth2.googleapis.com/revoke": () => new Response() });
    expect((await authed(session, path, "DELETE")).status).toBe(204);
    await signIn(grant);
    await Promise.all(kept.map(({ name, value }) => env.OAUTH_KV.put(name, value)));
    const listTools = { jsonrpc: "2.0", id: 1, method: "tools/list" };
    const response = await send("/mcp", { method: "POST", headers: { authorization: `Bearer ${accessToken}`, "content-type": "application/json" }, body: JSON.stringify(listTools) });
    expect(response.status).toBe(401);
    expect(response.headers.get("www-authenticate")).toContain("resource_metadata");
    const refreshed = await send("/token", { method: "POST", body: new URLSearchParams({ grant_type: "refresh_token", refresh_token: refreshToken, client_id: clientId, resource: MCP_URL }) });
    expect(await refreshed.json()).toMatchObject({ error: "invalid_grant" });
    expect((await (await connectAgent(grant)).tools()).tools.length).toBeGreaterThan(0);
  });

  it("refuses an unknown client and an unregistered redirect URI without a redirect", async () => {
    const { challenge } = await newPkce();
    expect((await send(authorizePath("unknown-client", challenge))).status).toBe(400);
    const clientId = await registerClient();
    expect((await send(authorizePath(clientId, challenge, "https://evil.example/callback"))).status).toBe(400);
  });
});
