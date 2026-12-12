import { env, exports } from "cloudflare:workers";
import { runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { describe, expect, it } from "vitest";
import { authorizationUrl } from "../../src/auth/oauth";

const ORIGIN = "https://moneta.test";
const RETURN_URL = "http://127.0.0.1:9999/cb";
const CHALLENGE = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM";

function send(url: string, init: RequestInit = {}): Promise<Response> {
  return exports.default.fetch(url, { redirect: "manual", ...init });
}

function startUrl(provider: string, params: Record<string, string>): string {
  return `${ORIGIN}/v1/oauth/${provider}/start?${new URLSearchParams(params)}`;
}

function locationOf(response: Response): URL {
  expect(response.status).toBe(302);
  return new URL(response.headers.get("location") ?? "");
}

async function devSession(identity: string): Promise<string> {
  const response = await send(`${ORIGIN}/v1/dev/session`, { method: "POST", body: JSON.stringify({ identity }) });
  return ((await response.json()) as { session: string }).session;
}

async function linkTicketUrl(session: string, provider: string, returnUrl = RETURN_URL): Promise<Response> {
  return send(`${ORIGIN}/v1/oauth/${provider}/link-ticket`, { method: "POST", headers: { authorization: `Bearer ${session}` }, body: JSON.stringify({ return: returnUrl }) });
}

async function ticketStart(session: string, provider: string): Promise<string> {
  return ((await (await linkTicketUrl(session, provider)).json()) as { url: string }).url;
}

describe("starting an authorization", () => {
  it.each([
    ["an https return URL", "https://evil.example/cb"],
    ["a loopback URL without a port", "http://127.0.0.1/cb"],
    ["a non-loopback http URL", "http://192.168.0.1:9999/cb"],
    ["a loopback lookalike host", "http://127.0.0.1.evil.example:9999/cb"],
    ["a URL with credentials", "http://user:pass@127.0.0.1:9999/cb"],
    ["a javascript URL", "javascript:alert(1)"],
    ["an unparseable URL", "not a url"],
  ])("rejects %s", async (_name, returnUrl) => {
    expect((await send(startUrl("google", { intent: "signin", challenge: CHALLENGE, return: returnUrl }))).status).toBe(400);
  });

  it("rejects a missing return URL, an unknown intent, an unknown provider and sign-in with GitHub or Linear", async () => {
    expect((await send(startUrl("google", { intent: "signin", challenge: CHALLENGE }))).status).toBe(400);
    expect((await send(startUrl("google", { intent: "delete", return: RETURN_URL }))).status).toBe(400);
    expect((await send(startUrl("dropbox", { intent: "signin", challenge: CHALLENGE, return: RETURN_URL }))).status).toBe(404);
    expect((await send(startUrl("github", { intent: "signin", challenge: CHALLENGE, return: RETURN_URL }))).status).toBe(400);
    expect((await send(startUrl("linear", { intent: "signin", challenge: CHALLENGE, return: RETURN_URL }))).status).toBe(400);
  });

  it.each([
    ["a missing challenge", {}],
    ["a short challenge", { challenge: "abc" }],
    ["a challenge with padding", { challenge: `${CHALLENGE.slice(0, 42)}=` }],
  ])("refuses sign-in with %s", async (_name, challenge) => {
    const response = await send(startUrl("google", { intent: "signin", return: RETURN_URL, ...challenge }));
    expect(response.status).toBe(400);
    expect(await response.json()).toEqual({ error: "sign-in needs a challenge" });
  });

  it.each([["moneta://auth/callback"], ["http://127.0.0.1:9999/cb"], ["http://localhost:9999/cb"]])("accepts the return URL %s", async (returnUrl) => {
    expect((await send(startUrl("google", { intent: "signin", challenge: CHALLENGE, return: returnUrl }))).status).toBe(302);
  });

  it("redirects Google to the authorize URL with PKCE, offline access and the calendar scope", async () => {
    const authorizeUrl = locationOf(await send(startUrl("google", { intent: "signin", challenge: CHALLENGE, return: RETURN_URL })));
    const { searchParams } = authorizeUrl;
    expect(`${authorizeUrl.origin}${authorizeUrl.pathname}`).toBe("https://accounts.google.com/o/oauth2/v2/auth");
    expect(searchParams.get("code_challenge_method")).toBe("S256");
    expect(searchParams.get("code_challenge")).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(searchParams.get("scope")).toBe("openid email https://www.googleapis.com/auth/calendar https://www.googleapis.com/auth/contacts.readonly https://www.googleapis.com/auth/contacts.other.readonly https://www.googleapis.com/auth/directory.readonly");
    expect(searchParams.get("access_type")).toBe("offline");
    expect(searchParams.get("prompt")).toBe("consent");
    expect(searchParams.get("redirect_uri")).toBe(`${ORIGIN}/v1/oauth/google/callback`);
    expect(searchParams.get("state")).not.toContain("127.0.0.1");
  });

  it("asks Microsoft for offline access and calendar scopes", async () => {
    const { searchParams } = locationOf(await send(startUrl("microsoft", { intent: "signin", challenge: CHALLENGE, return: RETURN_URL })));
    expect(searchParams.get("scope")).toBe("openid email profile offline_access Calendars.ReadWrite User.Read");
  });
});

describe("state protection", () => {
  async function freshState(): Promise<string> {
    return locationOf(await send(startUrl("google", { intent: "signin", challenge: CHALLENGE, return: RETURN_URL }))).searchParams.get("state") ?? "";
  }

  function callbackWith(state: string, provider = "google", error = "access_denied"): Promise<Response> {
    return send(`${ORIGIN}/v1/oauth/${provider}/callback?error=${error}&state=${encodeURIComponent(state)}`);
  }

  it("reports any other provider error as a provider error", async () => {
    const final = locationOf(await callbackWith(await freshState(), "google", "invalid_scope"));
    expect(final.searchParams.get("error")).toBe("provider_error");
  });

  it("accepts an untouched state and reports a denial through the return URL", async () => {
    const final = locationOf(await callbackWith(await freshState()));
    expect(`${final.origin}${final.pathname}`).toBe(RETURN_URL);
    expect(final.searchParams.get("error")).toBe("access_denied");
  });

  it("rejects a state with one changed character", async () => {
    const state = await freshState();
    const dot = state.indexOf(".") + 1;
    const flipped = `${state.slice(0, dot)}${state[dot] === "A" ? "B" : "A"}${state.slice(dot + 1)}`;
    expect((await callbackWith(flipped)).status).toBe(400);
  });

  it.each([["a missing state", ""], ["a garbage state", "abc"], ["a state with extra parts", "a.b.c"]])("rejects %s", async (_name, state) => {
    expect((await callbackWith(state)).status).toBe(400);
  });

  it("rejects a state sealed with another vault key", async () => {
    const url = await authorizationUrl({ ...env, VAULT_KEY: btoa("a-different-vault-key-32-bytes!!") }, ORIGIN, "google", RETURN_URL, { intent: "signin", challenge: CHALLENGE });
    expect((await callbackWith(new URL(url).searchParams.get("state") ?? "")).status).toBe(400);
  });

  it("rejects a state replayed on another provider's callback", async () => {
    expect((await callbackWith(await freshState(), "microsoft")).status).toBe(400);
  });
});

describe("link tickets", () => {
  it("are refused without a session or a valid return URL", async () => {
    const anonymous = await send(`${ORIGIN}/v1/oauth/github/link-ticket`, { method: "POST", body: JSON.stringify({ return: RETURN_URL }) });
    expect(anonymous.status).toBe(401);
    expect((await linkTicketUrl(await devSession("dev:link-return"), "github", "https://evil.example/")).status).toBe(400);
  });

  it("start a link authorization once", async () => {
    const url = await ticketStart(await devSession("dev:link-once"), "github");
    const authorizeUrl = locationOf(await send(url));
    expect(`${authorizeUrl.origin}${authorizeUrl.pathname}`).toBe("https://github.com/login/oauth/authorize");
    expect(authorizeUrl.searchParams.get("scope")).toBe("repo read:user user:email");
    expect((await send(url)).status).toBe(401);
  });

  it("are refused for another provider", async () => {
    const url = await ticketStart(await devSession("dev:link-provider"), "github");
    expect((await send(url.replace("/github/", "/linear/"))).status).toBe(401);
  });

  it("are refused when malformed", async () => {
    expect((await send(startUrl("github", { intent: "link", return: RETURN_URL, ticket: "nope" }))).status).toBe(400);
  });
});

describe("pending accounts", () => {
  it("are deleted by the daily cleanup once their code expires", async () => {
    const session = await devSession("dev:pending-cleanup");
    const stub = env.USER.getByName(session.slice("mt_".length).split(".")[0] ?? "");
    await runInDurableObject(stub, (instance) => instance.holdGrant("github", "gil-old@example.test", "old"));
    await runInDurableObject(stub, (instance) => instance.holdGrant("github", "gil-new@example.test", "new"));
    await runInDurableObject(stub, (_instance, state) => {
      state.storage.sql.exec("UPDATE pending_accounts SET created_at = 1 WHERE email = 'gil-old@example.test'");
      state.storage.sql.exec("UPDATE jobs SET run_at = 1 WHERE kind = 'dailyCleanup'");
    });
    await runDurableObjectAlarm(stub);
    const remaining = await runInDurableObject(stub, (_instance, state) => state.storage.sql.exec<{ email: string }>("SELECT email FROM pending_accounts").toArray());
    expect(remaining.map((row) => row.email)).toEqual(["gil-new@example.test"]);
  });
});
