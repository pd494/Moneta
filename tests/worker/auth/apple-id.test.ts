import { createExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import worker from "../../../src/worker/core/worker";
import { linkAccount, openSession } from "../support/accounts";
import { newPkce, unsignedJwt, verifiedJwt } from "../support/crypto";
import { APPLE_REVOKE, APPLE_TOKEN, GOOGLE_REVOKE, ORIGIN, RETURN_URL } from "../support/endpoints";
import { authed, me, mint, postPatches, send, todo, userKeyOf } from "../support/http";
import { callsTo, fakeProviders, formOf, type ProviderReply } from "../support/providers";
import { NOTHING_STORED, storedIn } from "../support/storage";

const REFRESH = "apple-refresh";

const grantOf = (claims: Record<string, unknown>) => () => Response.json({ access_token: "apple-access", refresh_token: REFRESH, expires_in: 3600, id_token: unsignedJwt(claims) });
const askForCode = (body: unknown) => send("/v1/apple/code", { method: "POST", body: JSON.stringify(body) });

async function appleSignIn(subject: string = crypto.randomUUID()) {
  const { verifier, challenge } = await newPkce();
  const calls = fakeProviders({ [APPLE_TOKEN]: grantOf({ sub: subject, nonce: challenge }), [APPLE_REVOKE]: () => new Response(null) });
  const response = await askForCode({ code: "apple-code", challenge });
  expect(response.status).toBe(200);
  const { code } = await response.json<{ code: string }>();
  const { session } = await (await openSession({ code, verifier })).json<{ session: string }>();
  return { session, calls, code, verifier };
}

async function refused(reply: ProviderReply) {
  const { challenge } = await newPkce();
  fakeProviders({ [APPLE_TOKEN]: reply });
  return askForCode({ code: "apple-code", challenge });
}

describe("signing in with Apple", () => {
  it("trades the code with a freshly signed client secret", async () => {
    const { calls } = await appleSignIn();
    const form = formOf(calls[0]);
    expect(Object.fromEntries(form)).toEqual({ grant_type: "authorization_code", code: "apple-code", client_id: "dev.pd494.moneta", client_secret: expect.any(String) });
    const { header, claims } = await verifiedJwt(form.get("client_secret") ?? "");
    expect(header).toEqual({ alg: "ES256", kid: env.APNS_KEY_ID });
    expect(claims).toEqual({ iss: env.APNS_TEAM_ID, sub: "dev.pd494.moneta", aud: "https://appleid.apple.com", iat: expect.any(Number), exp: claims.iat + 300 });
  });

  it("stores no email and has working to-dos without a calendar", async () => {
    const subject = crypto.randomUUID();
    const { session } = await appleSignIn(subject);
    expect(await me(session)).toMatchObject({ identity: `apple:${subject}`, accounts: [{ kind: "apple", email: "", status: "active" }] });
    expect((await postPatches(session, [todo("p-1", { title: "Buy milk" })])).status).toBe(200);
  });

  it("finds the same user again and keeps one Apple account", async () => {
    const subject = crypto.randomUUID();
    const [first, second] = [await appleSignIn(subject), await appleSignIn(subject)];
    expect(userKeyOf(second.session)).toBe(userKeyOf(first.session));
    expect((await me(second.session)).accounts).toHaveLength(1);
  });

  it("links Google afterwards", async () => {
    const { session } = await appleSignIn();
    await linkAccount(session, "google");
    expect((await me(session)).accounts.map((account) => account.kind)).toEqual(["apple", "google"]);
  });

  it("opens only one session for each code", async () => {
    const { code, verifier } = await appleSignIn();
    expect((await openSession({ code, verifier })).status).toBe(401);
  });

  it("refuses an identity token made for another sign-in", async () => {
    expect((await refused(grantOf({ sub: "someone", nonce: "another" }))).status).toBe(401);
    expect((await refused(grantOf({ sub: "someone" }))).status).toBe(401);
  });

  it("refuses a code Apple does not know and says when Apple is down", async () => {
    expect((await refused(() => Response.json({ error: "invalid_grant" }, { status: 400 }))).status).toBe(401);
    expect((await refused(() => new Response("down", { status: 503 }))).status).toBe(502);
    expect((await refused(() => Promise.reject(new Error("offline")))).status).toBe(502);
  });

  it("refuses a request without a code or a challenge", async () => {
    expect((await askForCode({ code: "apple-code" })).status).toBe(400);
    expect((await askForCode({ code: "", challenge: (await newPkce()).challenge })).status).toBe(400);
  });

  it("answers unavailable until the server has a key", async () => {
    const body = JSON.stringify({ code: "apple-code", challenge: (await newPkce()).challenge });
    const response = await worker.fetch(new Request(`${ORIGIN}/v1/apple/code`, { method: "POST", body }), { ...env, APNS_KEY_ID: "" }, createExecutionContext());
    expect(response.status).toBe(503);
    expect(await response.json()).toMatchObject({ reason: "unavailable" });
  });
});

describe("the ways to sign in", () => {
  it("lists only the providers that the server is set up for", async () => {
    const kinds = async (changes: Partial<typeof env>) => {
      const response = await worker.fetch(new Request(`${ORIGIN}/v1/sign-in`), { ...env, ...changes }, createExecutionContext());
      return response.json();
    };
    expect(await kinds({})).toEqual({ kinds: ["google", "microsoft", "apple"] });
    expect(await kinds({ APNS_KEY_ID: "" })).toEqual({ kinds: ["google", "microsoft"] });
    expect(await kinds({ MICROSOFT_CLIENT_ID: "" })).toEqual({ kinds: ["google", "apple"] });
  });
});

describe("an Apple account", () => {
  it("cannot go through the browser flow or hand out tokens", async () => {
    const { session } = await appleSignIn();
    const [account] = (await me(session)).accounts;
    expect((await authed(session, "/v1/oauth/apple/link-ticket", "POST", { return: RETURN_URL })).status).toBe(404);
    expect((await mint(session, account?.id ?? "")).status).toBe(404);
  });

  it("cannot be removed on its own, so it is still there to revoke", async () => {
    const { session } = await appleSignIn();
    const [account] = (await me(session)).accounts;
    expect((await authed(session, `/v1/accounts/${account?.id}`, "DELETE")).status).toBe(400);
    expect((await me(session)).accounts).toHaveLength(1);
  });

  it("is revoked at Apple when the user is deleted", async () => {
    const { session, calls } = await appleSignIn();
    await linkAccount(session, "google");
    fakeProviders({ [GOOGLE_REVOKE]: () => new Response(null) });
    expect((await authed(session, "/v1/me", "DELETE")).status).toBe(204);
    const [revoke] = callsTo(calls, APPLE_REVOKE);
    expect(Object.fromEntries(formOf(revoke))).toMatchObject({ token: REFRESH, token_type_hint: "refresh_token", client_id: "dev.pd494.moneta" });
    expect(await storedIn(userKeyOf(session))).toEqual(NOTHING_STORED);
  });

  it("is deleted even when Apple refuses the revocation", async () => {
    const { session } = await appleSignIn();
    fakeProviders({ [APPLE_REVOKE]: () => Response.json({ error: "invalid_client" }, { status: 400 }) });
    expect((await authed(session, "/v1/me", "DELETE")).status).toBe(204);
    expect(await storedIn(userKeyOf(session))).toEqual(NOTHING_STORED);
  });
});
