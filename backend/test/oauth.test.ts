import { env, exports } from "cloudflare:workers";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { encodeBase64Url } from "../src/base64url";
import { authorizationUrl } from "../src/oauth";

const ORIGIN = "https://moneta.test";
const RETURN_URL = "http://127.0.0.1:9999/cb";
const MINUTE = 60 * 1000;

interface Account {
  id: string;
  kind: string;
  email: string;
}

interface Me {
  userKey: string;
  identity: string;
  accounts: Account[];
}

interface TokenRequest {
  provider: string;
  form: URLSearchParams;
}

function send(url: string | Request, init: RequestInit = {}): Promise<Response> {
  return exports.default.fetch(url, { redirect: "manual", ...init });
}

const hex = (text: string) => Array.from(new TextEncoder().encode(text), (byte) => byte.toString(16).padStart(2, "0")).join("");
const jwt = (claims: object) => `e30.${encodeBase64Url(new TextEncoder().encode(JSON.stringify(claims)))}.`;

function stubProviders(): TokenRequest[] {
  const tokenRequests: TokenRequest[] = [];
  vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
    const request = new Request(input, init);
    const { host, pathname } = new URL(request.url);
    if (host === "api.github.com") return Response.json([{ email: bearerEmail(request), primary: true, verified: true }]);
    if (host === "api.linear.app" && pathname === "/graphql") return Response.json({ data: { viewer: { email: bearerEmail(request) } } });
    const form = new URLSearchParams(await request.text());
    const provider = host.split(".")[host.startsWith("login") ? 1 : 0] ?? "";
    tokenRequests.push({ provider, form });
    if (form.get("grant_type") === "refresh_token") return Response.json({ access_token: "access-1", expires_in: 3600 });
    const code = form.get("code") ?? "";
    if (!code.startsWith("fake-")) return Response.json({ error: "invalid_grant" }, { status: 400 });
    const email = code.slice("fake-".length);
    const claims = { email, email_verified: true, sub: hex(email), oid: hex(email) };
    return Response.json({ access_token: `access:${email}`, refresh_token: `refresh-${email}`, expires_in: 3600, id_token: jwt(claims) });
  });
  return tokenRequests;
}

function bearerEmail(request: Request): string {
  return (request.headers.get("authorization") ?? "").replace("Bearer access:", "");
}

function startUrl(provider: string, params: Record<string, string>): string {
  return `${ORIGIN}/v1/oauth/${provider}/start?${new URLSearchParams(params)}`;
}

function locationOf(response: Response): URL {
  expect(response.status).toBe(302);
  return new URL(response.headers.get("location") ?? "");
}

function authorize(authorizeUrl: URL): URL {
  const callback = new URL(authorizeUrl.searchParams.get("redirect_uri") ?? "");
  callback.searchParams.set("code", `fake-${authorizeUrl.searchParams.get("login_hint")}`);
  callback.searchParams.set("state", authorizeUrl.searchParams.get("state") ?? "");
  return callback;
}

async function signInRedirect(provider: string, email: string): Promise<URL> {
  const start = await send(startUrl(provider, { intent: "signin", return: RETURN_URL, login_hint: email }));
  const callback = authorize(locationOf(start));
  return locationOf(await send(callback.href));
}

async function signIn(provider: string, email: string): Promise<string> {
  const final = await signInRedirect(provider, email);
  const session = final.searchParams.get("session");
  expect(session).toMatch(/^mt_[0-9a-f]{64}\./);
  return session ?? "";
}

function authed(session: string, path: string, init: RequestInit = {}): Promise<Response> {
  return send(`${ORIGIN}${path}`, { ...init, headers: { authorization: `Bearer ${session}` } });
}

async function meOf(session: string): Promise<Me> {
  return (await (await authed(session, "/v1/me")).json()) as Me;
}

async function linkTicketUrl(session: string, provider: string): Promise<string> {
  const response = await authed(session, `/v1/oauth/${provider}/link-ticket`, { method: "POST", body: JSON.stringify({ return: RETURN_URL }) });
  expect(response.status).toBe(200);
  return ((await response.json()) as { url: string }).url;
}

async function linkAccount(session: string, provider: string, email: string): Promise<URL> {
  const url = await linkTicketUrl(session, provider);
  const start = await send(`${url}&login_hint=${encodeURIComponent(email)}`);
  const callback = authorize(locationOf(start));
  return locationOf(await send(callback.href));
}

beforeEach(() => {
  stubProviders();
});

afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
});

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
    const response = await send(startUrl("google", { intent: "signin", return: returnUrl }));
    expect(response.status).toBe(400);
  });

  it("rejects a missing return URL, an unknown intent and an unknown provider", async () => {
    expect((await send(startUrl("google", { intent: "signin" }))).status).toBe(400);
    expect((await send(startUrl("google", { intent: "delete", return: RETURN_URL }))).status).toBe(400);
    expect((await send(startUrl("dropbox", { intent: "signin", return: RETURN_URL }))).status).toBe(404);
  });

  it.each([["moneta://auth/callback"], ["http://127.0.0.1:9999/cb"], ["http://localhost:9999/cb"]])("accepts the return URL %s", async (returnUrl) => {
    const response = await send(startUrl("google", { intent: "signin", return: returnUrl }));
    expect(response.status).toBe(302);
  });

  it("redirects Google to the authorize URL with PKCE, offline access and the calendar scope", async () => {
    const authorizeUrl = locationOf(await send(startUrl("google", { intent: "signin", return: RETURN_URL })));
    const { searchParams } = authorizeUrl;
    expect(`${authorizeUrl.origin}${authorizeUrl.pathname}`).toBe("https://accounts.google.com/o/oauth2/v2/auth");
    expect(searchParams.get("code_challenge_method")).toBe("S256");
    expect(searchParams.get("code_challenge")).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(searchParams.get("scope")).toBe("openid email https://www.googleapis.com/auth/calendar https://www.googleapis.com/auth/contacts.readonly https://www.googleapis.com/auth/contacts.other.readonly https://www.googleapis.com/auth/directory.readonly");
    expect(searchParams.get("access_type")).toBe("offline");
    expect(searchParams.get("prompt")).toBe("consent");
    expect(searchParams.get("redirect_uri")).toBe(`${ORIGIN}/v1/oauth/google/callback`);
    expect(searchParams.get("state")).not.toContain(RETURN_URL);
  });

  it("asks Microsoft for offline access and calendar scopes", async () => {
    const { searchParams } = locationOf(await send(startUrl("microsoft", { intent: "signin", return: RETURN_URL })));
    expect(searchParams.get("scope")).toBe("openid email offline_access Calendars.ReadWrite User.Read");
  });

  it("refuses to sign in with GitHub or Linear", async () => {
    for (const provider of ["github", "linear"]) {
      const response = await send(startUrl(provider, { intent: "signin", return: RETURN_URL }));
      expect(response.status).toBe(400);
    }
  });
});

describe("signing in", () => {
  it("creates a user with a working session and the signed-in Google account", async () => {
    const tokenRequests = stubProviders();
    const start = await send(startUrl("google", { intent: "signin", return: RETURN_URL, login_hint: "alice@example.test" }));
    const challenge = locationOf(start).searchParams.get("code_challenge");
    const callback = authorize(locationOf(start));
    const final = locationOf(await send(callback.href));

    expect(`${final.origin}${final.pathname}`).toBe(RETURN_URL);
    const session = final.searchParams.get("session") ?? "";
    const me = await meOf(session);
    expect(me.identity).toMatch(/^google:[0-9a-f]+$/);
    expect(me.accounts).toMatchObject([{ kind: "google", email: "alice@example.test", status: "active" }]);

    const [exchange] = tokenRequests;
    const verifier = exchange?.form.get("code_verifier") ?? "";
    const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier));
    expect(btoa(String.fromCharCode(...new Uint8Array(digest))).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "")).toBe(challenge);
    expect(exchange?.form.get("client_secret")).toBe("dev-google-secret");
  });

  it("stores a grant that can mint access tokens", async () => {
    const session = await signIn("google", "grace@example.test");
    const [account] = (await meOf(session)).accounts;
    const minted = await authed(session, `/v1/accounts/${account?.id}/token`, { method: "POST" });
    expect(minted.status).toBe(200);
  });

  it("signs a Microsoft identity in as a separate user", async () => {
    const google = await meOf(await signIn("google", "bob@example.test"));
    const microsoft = await meOf(await signIn("microsoft", "bob@example.test"));
    expect(microsoft.identity).toMatch(/^microsoft:[0-9a-f]+$/);
    expect(microsoft.userKey).not.toBe(google.userKey);
    expect(microsoft.accounts).toMatchObject([{ kind: "microsoft", email: "bob@example.test" }]);
  });

  it("reaches the same user on a second sign-in with the same identity", async () => {
    const first = await signIn("google", "carol@example.test");
    const second = await signIn("google", "carol@example.test");
    expect(second).not.toBe(first);
    const [firstMe, secondMe] = [await meOf(first), await meOf(second)];
    expect(secondMe).toEqual(firstMe);
    expect(secondMe.accounts).toHaveLength(1);
  });

  it("reports a provider denial through the return URL", async () => {
    const start = await send(startUrl("google", { intent: "signin", return: RETURN_URL }));
    const state = locationOf(start).searchParams.get("state") ?? "";
    const denied = locationOf(await send(`${ORIGIN}/v1/oauth/google/callback?error=access_denied&state=${state}`));
    expect(denied.searchParams.get("error")).toBe("access_denied");
    expect(denied.searchParams.has("session")).toBe(false);
  });

  it("reports a failed code exchange through the return URL", async () => {
    const start = await send(startUrl("google", { intent: "signin", return: RETURN_URL }));
    const state = locationOf(start).searchParams.get("state") ?? "";
    const failed = locationOf(await send(`${ORIGIN}/v1/oauth/google/callback?code=not-a-fake-code&state=${state}`));
    expect(failed.searchParams.get("error")).toBe("exchange_failed");
  });
});

describe("state protection", () => {
  async function freshState(provider = "google"): Promise<string> {
    const start = await send(startUrl(provider, { intent: "signin", return: RETURN_URL, login_hint: "dave@example.test" }));
    return locationOf(start).searchParams.get("state") ?? "";
  }

  function callbackWith(state: string, provider = "google"): Promise<Response> {
    return send(`${ORIGIN}/v1/oauth/${provider}/callback?code=fake-dave@example.test&state=${state}`);
  }

  it("accepts an untouched state", async () => {
    expect((await callbackWith(await freshState())).status).toBe(302);
  });

  it("rejects a state whose payload was changed", async () => {
    const [body = "", signature = ""] = (await freshState()).split(".");
    const forgedBody = btoa(JSON.stringify({ ...JSON.parse(atob(body.replaceAll("-", "+").replaceAll("_", "/"))), r: "http://127.0.0.1:1/steal" })).replaceAll("=", "");
    expect((await callbackWith(`${forgedBody}.${signature}`)).status).toBe(400);
  });

  it("rejects a state with a changed signature", async () => {
    const state = await freshState();
    const dot = state.lastIndexOf(".");
    const swapped = state[dot + 1] === "A" ? "B" : "A";
    const flipped = `${state.slice(0, dot + 1)}${swapped}${state.slice(dot + 2)}`;
    expect((await callbackWith(flipped)).status).toBe(400);
  });

  it.each([["a missing state", ""], ["a garbage state", "abc"], ["a state with extra parts", "a.b.c"]])("rejects %s", async (_name, state) => {
    expect((await callbackWith(state)).status).toBe(400);
  });

  it("rejects a state after ten minutes", async () => {
    vi.useFakeTimers({ toFake: ["Date"] });
    const state = await freshState();
    vi.setSystemTime(Date.now() + 11 * MINUTE);
    expect((await callbackWith(state)).status).toBe(400);
  });

  it("rejects a signed state whose verifier cannot be decrypted", async () => {
    const otherKey = btoa("a-different-vault-key-32-bytes!!");
    const url = await authorizationUrl({ ...env, VAULT_KEY: otherKey }, ORIGIN, "google", { intent: { tag: "signin" }, returnUrl: RETURN_URL, loginHint: null });
    const state = new URL(url).searchParams.get("state") ?? "";
    expect((await callbackWith(state)).status).toBe(400);
  });

  it("rejects a state replayed on another provider's callback", async () => {
    expect((await callbackWith(await freshState(), "microsoft")).status).toBe(400);
  });
});

describe("linking accounts", () => {
  it("rejects a link ticket request without a session or a valid return URL", async () => {
    const anonymous = await send(`${ORIGIN}/v1/oauth/github/link-ticket`, { method: "POST", body: JSON.stringify({ return: RETURN_URL }) });
    expect(anonymous.status).toBe(401);
    const session = await signIn("google", "erin@example.test");
    const badReturn = await authed(session, "/v1/oauth/github/link-ticket", { method: "POST", body: JSON.stringify({ return: "https://evil.example/" }) });
    expect(badReturn.status).toBe(400);
  });

  it.each([
    ["github", "erin-dev@example.test"],
    ["linear", "erin-work@example.test"],
  ])("adds a %s account to the signed-in user", async (provider, email) => {
    const session = await signIn("google", `erin-${provider}@example.test`);
    const final = await linkAccount(session, provider, email);

    expect(final.searchParams.get("error")).toBeNull();
    const accountId = final.searchParams.get("account");
    const me = await meOf(session);
    expect(me.accounts).toContainEqual({ id: accountId, kind: provider, email, status: "active" });
    expect(me.accounts).toHaveLength(2);
  });

  it("adds a second Google account to the signed-in user", async () => {
    const session = await signIn("google", "frank@example.test");
    await linkAccount(session, "google", "frank-other@example.test");
    expect((await meOf(session)).accounts.map((account) => account.email).sort()).toEqual(["frank-other@example.test", "frank@example.test"]);
  });

  it("accepts a link ticket only once", async () => {
    const session = await signIn("google", "gina@example.test");
    const url = await linkTicketUrl(session, "github");
    expect((await send(url)).status).toBe(302);
    expect((await send(url)).status).toBe(401);
  });

  it("rejects a link ticket for another provider", async () => {
    const session = await signIn("google", "hank@example.test");
    const url = await linkTicketUrl(session, "github");
    expect((await send(url.replace("/github/", "/linear/"))).status).toBe(401);
  });

  it("rejects an expired link ticket", async () => {
    vi.useFakeTimers({ toFake: ["Date"] });
    const session = await signIn("google", "ivy@example.test");
    const url = await linkTicketUrl(session, "github");
    vi.setSystemTime(Date.now() + 11 * MINUTE);
    expect((await send(url)).status).toBe(401);
  });

  it("rejects a forged link ticket", async () => {
    const forged = startUrl("github", { intent: "link", return: RETURN_URL, ticket: `${"0".repeat(64)}.${"A".repeat(43)}` });
    expect((await send(forged)).status).toBe(401);
    expect((await send(startUrl("github", { intent: "link", return: RETURN_URL, ticket: "nope" }))).status).toBe(400);
  });
});
