import { createExecutionContext, runInDurableObject } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import {
  authorizationState,
  callback,
  codeExchange,
  confirmAccount,
  finishAuthorization,
  grantFor,
  holdAccount,
  linkAccount,
  linkStart,
  openSession,
  signIn,
  signInStart,
} from "../support/accounts";
import worker from "../../../src/worker/core/worker";
import { encodeBase64Url, newPkce, sealState } from "../support/crypto";
import { ORIGIN, RETURN_URL, TOKEN_ENDPOINT } from "../support/endpoints";
import { authed, locationOf, me, mint, send } from "../support/http";
import { fakeProviders, formOf } from "../support/providers";
import { execIn, makeJobsDue, rowsIn, runDueJobs, userObject } from "../support/storage";

const CHALLENGE = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM";
const STATE_LIFETIME_MS = 10 * 60 * 1000;
const CODE_LIFETIME_MS = 60 * 1000;
const OTHER_VAULT_KEY = btoa("a-different-vault-key-32-bytes!!");
const GOOGLE_SCOPE =
  "openid email https://www.googleapis.com/auth/calendar https://www.googleapis.com/auth/contacts.readonly https://www.googleapis.com/auth/contacts.other.readonly https://www.googleapis.com/auth/directory.readonly";

const startGoogleSignIn = (returnUrl = RETURN_URL) => send(signInStart("google", CHALLENGE, returnUrl));

async function sha256Base64Url(text: string): Promise<string> {
  return encodeBase64Url(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text)));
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
    expect((await startGoogleSignIn(returnUrl)).status).toBe(400);
  });

  it("rejects a missing return URL, an unknown intent, an unknown provider, a removed one and sign-in with Zoom", async () => {
    const start = (provider: string, params: Record<string, string>) => send(`/v1/oauth/${provider}/start?${new URLSearchParams(params)}`);
    expect((await start("google", { intent: "signin", challenge: CHALLENGE })).status).toBe(400);
    expect((await start("google", { intent: "delete", return: RETURN_URL })).status).toBe(400);
    expect((await send(signInStart("dropbox", CHALLENGE))).status).toBe(404);
    expect((await send(signInStart("github", CHALLENGE))).status).toBe(404);
    expect((await send(signInStart("zoom", CHALLENGE))).status).toBe(400);
  });

  it.each([
    ["a missing challenge", {}],
    ["a short challenge", { challenge: "abc" }],
    ["a challenge with padding", { challenge: `${CHALLENGE.slice(0, 42)}=` }],
  ])("refuses sign-in with %s", async (_name, challenge) => {
    const response = await send(`/v1/oauth/google/start?${new URLSearchParams({ intent: "signin", return: RETURN_URL, ...challenge })}`);
    expect(response.status).toBe(400);
    expect(await response.json()).toEqual({ error: "sign-in needs a challenge" });
  });

  it.each(["moneta://auth/callback", "http://127.0.0.1:9999/cb", "http://localhost:9999/cb"])("accepts the return URL %s", async (returnUrl) => {
    expect((await startGoogleSignIn(returnUrl)).status).toBe(302);
  });

  it("redirects Google to the authorize URL with PKCE, offline access and the calendar scope", async () => {
    const response = await startGoogleSignIn();
    expect(response.headers.get("cache-control")).toBe("no-store");
    const authorizeUrl = locationOf(response);
    const { searchParams } = authorizeUrl;
    expect(`${authorizeUrl.origin}${authorizeUrl.pathname}`).toBe("https://accounts.google.com/o/oauth2/v2/auth");
    expect(Object.fromEntries(searchParams)).toMatchObject({
      response_type: "code",
      client_id: env.GOOGLE_CLIENT_ID,
      code_challenge_method: "S256",
      scope: GOOGLE_SCOPE,
      access_type: "offline",
      prompt: "select_account consent",
      redirect_uri: `${ORIGIN}/v1/oauth/google/callback`,
    });
    expect(searchParams.get("code_challenge")).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(searchParams.get("state")).not.toContain("127.0.0.1");
  });

  it("suggests the account that needs a new sign-in", async () => {
    const { searchParams } = locationOf(await send(await linkStart(await signIn(), "google", "me@example.com")));
    expect(searchParams.get("login_hint")).toBe("me@example.com");
    expect(searchParams.get("prompt")).toBe("consent");
  });

  it("asks Microsoft for offline access and calendar scopes", async () => {
    const { searchParams } = locationOf(await send(signInStart("microsoft", CHALLENGE)));
    expect(searchParams.get("scope")).toBe("openid email profile offline_access Calendars.ReadWrite User.Read");
  });
});

describe("a provider without a client id", () => {
  it("returns to the app with an error instead of the provider's own page", async () => {
    const response = await worker.fetch(new Request(`${ORIGIN}${signInStart("microsoft", CHALLENGE)}`), { ...env, MICROSOFT_CLIENT_ID: "" }, createExecutionContext());
    const target = locationOf(response);
    expect(`${target.origin}${target.pathname}`).toBe(RETURN_URL);
    expect(target.searchParams.get("error")).toBe("unavailable");
  });
});

describe("state protection", () => {
  const freshState = () => authorizationState(signInStart("google", CHALLENGE));
  const denied = (state: string, provider = "google", error = "access_denied") => callback(provider, { error, state });
  const signInState = (expiresAt: number) => ({ intent: "signin", challenge: CHALLENGE, returnUrl: RETURN_URL, verifier: CHALLENGE, expiresAt });

  it("accepts an untouched state and reports a denial through the return URL", async () => {
    const final = locationOf(await denied(await freshState()));
    expect(`${final.origin}${final.pathname}`).toBe(RETURN_URL);
    expect(final.searchParams.get("error")).toBe("access_denied");
  });

  it("reports any other provider error as a provider error", async () => {
    expect(locationOf(await denied(await freshState(), "google", "invalid_scope")).searchParams.get("error")).toBe("provider_error");
  });

  it("accepts a state sealed under the vault key in the documented format", async () => {
    const state = await sealState(env.VAULT_KEY, "google", signInState(Date.now() + STATE_LIFETIME_MS));
    expect(locationOf(await denied(state)).searchParams.get("error")).toBe("access_denied");
  });

  it("rejects a state with one changed character", async () => {
    const state = await freshState();
    const dot = state.indexOf(".") + 1;
    const flipped = `${state.slice(0, dot)}${state[dot] === "A" ? "B" : "A"}${state.slice(dot + 1)}`;
    expect((await denied(flipped)).status).toBe(400);
  });

  it.each([["a missing state", ""], ["a garbage state", "abc"], ["a state with extra parts", "a.b.c"]])("rejects %s", async (_name, state) => {
    expect((await denied(state)).status).toBe(400);
  });

  it("rejects a state sealed with another vault key, an expired state and a state replayed on another provider", async () => {
    expect((await denied(await sealState(OTHER_VAULT_KEY, "google", signInState(Date.now() + STATE_LIFETIME_MS)))).status).toBe(400);
    expect((await denied(await sealState(env.VAULT_KEY, "google", signInState(Date.now() - 1)))).status).toBe(400);
    expect((await denied(await freshState(), "microsoft")).status).toBe(400);
  });
});

describe("sign-in callbacks", () => {
  async function signInOutcome(provider: "google" | "microsoft", replies = codeExchange(provider, grantFor())) {
    const { challenge } = await newPkce();
    return finishAuthorization(provider, await authorizationState(signInStart(provider, challenge)), replies);
  }

  it("exchange the code with the PKCE verifier and sign in the Google subject with its account", async () => {
    const { verifier, challenge } = await newPkce();
    const authorizeUrl = locationOf(await send(signInStart("google", challenge)));
    const grant = grantFor();
    const calls = fakeProviders(codeExchange("google", grant));
    const final = locationOf(await callback("google", { code: "the-code", state: authorizeUrl.searchParams.get("state") ?? "" }));
    const sent = formOf(calls[0]);
    expect(Object.fromEntries(sent)).toMatchObject({
      grant_type: "authorization_code",
      code: "the-code",
      redirect_uri: `${ORIGIN}/v1/oauth/google/callback`,
      client_id: env.GOOGLE_CLIENT_ID,
      client_secret: env.GOOGLE_CLIENT_SECRET,
    });
    expect(await sha256Base64Url(sent.get("code_verifier") ?? "")).toBe(authorizeUrl.searchParams.get("code_challenge"));

    const opened = await openSession({ code: final.searchParams.get("code"), verifier });
    const { session } = await opened.json<{ session: string }>();
    const profile = await me(session);
    expect(profile.identity).toBe(`google:${grant.subject}`);
    expect(profile.accounts).toMatchObject([{ kind: "google", email: grant.email, status: "active" }]);
  });

  it("sign in a Microsoft user by the tenant and object ids", async () => {
    const subject = crypto.randomUUID();
    const session = await signIn({ kind: "microsoft", subject });
    expect((await me(session)).identity).toBe(`microsoft:tenant:${subject}`);
  });

  it.each([
    ["an unverified Google email", "account_unreadable", codeExchange("google", grantFor(), { sub: "s", email: "a@example.com", email_verified: false })],
    ["an id token without an email", "account_unreadable", codeExchange("google", grantFor(), { sub: "s" })],
    ["no refresh token", "no_refresh_token", { [TOKEN_ENDPOINT.google]: () => Response.json({ access_token: "a", expires_in: 1 }) }],
    ["a refused code", "exchange_failed", { [TOKEN_ENDPOINT.google]: () => Response.json({ error: "invalid_grant" }, { status: 400 }) }],
    ["an unreachable provider", "exchange_failed", { [TOKEN_ENDPOINT.google]: () => Promise.reject(new Error("offline")) }],
  ])("report %s as %s", async (_name, error, replies) => {
    expect((await signInOutcome("google", replies)).get("error")).toBe(error);
  });

  it("report a callback without a code as an invalid request", async () => {
    const final = locationOf(await callback("google", { state: await authorizationState(signInStart("google", CHALLENGE)) }));
    expect(final.searchParams.get("error")).toBe("invalid_request");
  });
});

describe("linking an account", () => {
  it.each(["zoom", "google", "microsoft"] as const)("adds a confirmed %s account", async (kind) => {
    const session = await signIn();
    const email = `${crypto.randomUUID()}@example.com`;
    const account = await linkAccount(session, kind, { email });
    expect((await me(session)).accounts).toContainEqual({ id: account, kind, email, status: "active" });
  });

  it("adds a kind that is newer than the account table and keeps the saved sign-ins", async () => {
    const session = await signIn();
    await linkAccount(session, "microsoft", { email: "old@example.com" });
    const read = () => rowsIn(session, "SELECT id, kind, email, status, hex(refresh_ciphertext) AS token, hex(refresh_iv) AS iv, created_at FROM accounts ORDER BY id");
    const before = await read();
    const [table] = await rowsIn<{ sql: string }>(session, "SELECT sql FROM sqlite_master WHERE name = 'accounts'");
    await execIn(session, "ALTER TABLE accounts RENAME TO copied");
    await execIn(session, (table?.sql ?? "").replace("'zoom', ", ""));
    await execIn(session, "INSERT INTO accounts SELECT * FROM copied");
    await execIn(session, "DROP TABLE copied");
    await runInDurableObject(userObject(session), (user) => user["allowNewAccountKinds"]());
    expect(await read()).toEqual(before);
    const account = await linkAccount(session, "zoom", { email: "new@example.com" });
    expect((await me(session)).accounts).toContainEqual({ id: account, kind: "zoom", email: "new@example.com", status: "active" });
  });

  it("refuses a wrong, reused or expired confirmation code with 403", async () => {
    const session = await signIn();
    const { account, code } = await holdAccount(session, "zoom");
    const other = await holdAccount(session, "zoom");
    expect((await confirmAccount(session, account, other.code)).status).toBe(403);
    expect((await confirmAccount(session, account, code)).status).toBe(204);
    expect((await confirmAccount(session, account, code)).status).toBe(403);

    const late = await holdAccount(session, "microsoft");
    await execIn(session, "UPDATE pending_accounts SET created_at = ?", Date.now() - CODE_LIFETIME_MS - 1);
    expect((await confirmAccount(session, late.account, late.code)).status).toBe(403);
    expect((await me(session)).accounts.map((summary) => summary.kind)).toEqual(["google", "zoom"]);
  });

  it("refuses a confirmation code of another user", async () => {
    const [alice, bob] = [await signIn(), await signIn()];
    const held = await holdAccount(alice, "zoom");
    expect((await confirmAccount(bob, held.account, held.code)).status).toBe(403);
  });
});

describe("link tickets", () => {
  it("are refused without a session or a valid return URL", async () => {
    expect((await send("/v1/oauth/zoom/link-ticket", { method: "POST", body: JSON.stringify({ return: RETURN_URL }) })).status).toBe(401);
    expect((await authed(await signIn(), "/v1/oauth/zoom/link-ticket", "POST", { return: "https://evil.example/" })).status).toBe(400);
  });

  it("start a link authorization once", async () => {
    const start = await linkStart(await signIn(), "zoom");
    expect((await send(start, { method: "HEAD" })).status).toBe(404);
    const authorizeUrl = locationOf(await send(start));
    expect(`${authorizeUrl.origin}${authorizeUrl.pathname}`).toBe("https://zoom.us/oauth/authorize");
    expect((await send(start)).status).toBe(401);
  });

  it("are refused for another provider or when malformed", async () => {
    const start = await linkStart(await signIn(), "zoom");
    expect((await send(start.replace("/zoom/", "/microsoft/"))).status).toBe(401);
    expect((await send(`/v1/oauth/zoom/start?${new URLSearchParams({ intent: "link", return: RETURN_URL, ticket: "nope" })}`)).status).toBe(400);
  });
});

describe("accounts of a removed kind", () => {
  it("are deleted by the daily cleanup and the other sign-ins stay", async () => {
    const session = await signIn();
    const old = await linkAccount(session, "zoom");
    await execIn(session, "ALTER TABLE accounts RENAME TO copied");
    await execIn(session, "CREATE TABLE accounts AS SELECT * FROM copied");
    await execIn(session, "UPDATE accounts SET kind = 'github' WHERE id = ?", old);
    const kept = await rowsIn(session, "SELECT id, hex(refresh_ciphertext) AS token FROM copied WHERE id != ?", old);
    expect((await mint(session, old)).status).toBe(502);
    await makeJobsDue(session, "dailyCleanup");
    await runDueJobs(session);
    expect(await rowsIn(session, "SELECT id, hex(refresh_ciphertext) AS token FROM accounts")).toEqual(kept);
  });
});

describe("pending accounts", () => {
  it("are deleted by the daily cleanup once their code expires", async () => {
    const session = await signIn();
    await holdAccount(session, "zoom", { email: "gil-old@example.test" });
    await holdAccount(session, "zoom", { email: "gil-new@example.test" });
    await execIn(session, "UPDATE pending_accounts SET created_at = 1 WHERE email = 'gil-old@example.test'");
    await makeJobsDue(session, "dailyCleanup");
    await runDueJobs(session);
    const remaining = await rowsIn<{ email: string }>(session, "SELECT email FROM pending_accounts");
    expect(remaining.map((row) => row.email)).toEqual(["gil-new@example.test"]);
  });
});
