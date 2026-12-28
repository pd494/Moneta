import { createExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import worker from "../../../src/worker/core/worker";
import { linkAccount, signIn } from "../support/accounts";
import { newPkce } from "../support/crypto";
import { ORIGIN, RETURN_URL } from "../support/endpoints";
import { authed, me, mint, postPatches, send, todo } from "../support/http";
import { connectGreeted } from "../support/socket";
import { NOTHING_STORED, rowsIn, storedIn } from "../support/storage";

const ACCOUNT_ID_HEX_LENGTH = 32;
const UNKNOWN_ACCOUNT = "0".repeat(ACCOUNT_ID_HEX_LENGTH);
const POLICY_VIOLATION = 1008;

const askForCode = (body: unknown) => send("/v1/apple/code", { method: "POST", body: JSON.stringify(body) });
const deleteUser = (session: string) => authed(session, "/v1/me", "DELETE");

describe("accounts", () => {
  it("refuses a token for an unknown account, a malformed id and a missing session", async () => {
    const session = await signIn();
    const unknown = await mint(session, UNKNOWN_ACCOUNT);
    expect(unknown.status).toBe(404);
    expect(await unknown.json()).toEqual({ error: "account not found" });
    expect((await mint(session, "not-an-id")).status).toBe(400);
    expect((await send(`/v1/accounts/${UNKNOWN_ACCOUNT}/token`, { method: "POST" })).status).toBe(401);
  });

  it("lists accounts without any token, deletes them idempotently and then refuses to mint", async () => {
    const session = await signIn();
    const github = await linkAccount(session, "github", { email: "h@example.com", refreshToken: "refresh-secret-h" });
    const [signInAccount] = (await me(session)).accounts;
    const body = await (await authed(session, "/v1/me")).text();
    expect(JSON.parse(body).accounts).toEqual([signInAccount, { id: github, kind: "github", email: "h@example.com", status: "active" }]);
    expect(body).not.toContain("refresh-");

    for (let attempt = 0; attempt < 2; attempt += 1) {
      const deleted = await authed(session, `/v1/accounts/${github}`, "DELETE");
      expect(deleted.status).toBe(204);
      expect(await deleted.text()).toBe("");
    }
    expect((await mint(session, github)).status).toBe(404);
    expect((await me(session)).accounts).toEqual([signInAccount]);
  });

  it("never stores the refresh token as plaintext", async () => {
    const session = await signIn({ refreshToken: "refresh-plaintext-marker" });
    const [account] = (await me(session)).accounts;
    const rows = await rowsIn(session, "SELECT * FROM accounts");
    const dump = rows.flatMap((row) => Object.values(row).map((value) => (value instanceof ArrayBuffer ? new TextDecoder("latin1").decode(value) : String(value)))).join("|");
    expect(dump).toContain(account?.id);
    expect(dump).not.toContain("refresh-plaintext-marker");
  });
});

describe("an Apple account", () => {
  it("has working to-dos without a calendar and links Google afterwards", async () => {
    const session = await signIn({ kind: "apple", email: "" });
    expect((await me(session)).accounts).toMatchObject([{ kind: "apple", email: "", status: "active" }]);
    expect((await postPatches(session, [todo("p-1", { title: "Buy milk" })])).status).toBe(200);
    await linkAccount(session, "google");
    expect((await me(session)).accounts.map((account) => account.kind)).toEqual(["apple", "google"]);
  });

  it("cannot go through the browser flow, hand out tokens or be removed on its own", async () => {
    const session = await signIn({ kind: "apple", email: "" });
    const [account] = (await me(session)).accounts;
    expect((await authed(session, "/v1/oauth/apple/link-ticket", "POST", { return: RETURN_URL })).status).toBe(404);
    expect((await mint(session, account?.id ?? "")).status).toBe(404);
    expect((await authed(session, `/v1/accounts/${account?.id}`, "DELETE")).status).toBe(400);
    expect((await me(session)).accounts).toHaveLength(1);
  });

  it("refuses a sign-in without a code or a challenge", async () => {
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

describe("deleting a user while the providers are out of reach", () => {
  it("ends every session, closes the open sockets, stores nothing and leaves other users alone", async () => {
    const subject = crypto.randomUUID();
    const [session, second, other] = [await signIn({ subject }), await signIn({ subject }), await signIn()];
    const { userKey } = await me(session);
    const sockets = [await connectGreeted(session), await connectGreeted(second)];

    expect((await deleteUser(session)).status).toBe(204);

    expect(await Promise.all(sockets.map((socket) => socket.closed))).toEqual([POLICY_VIOLATION, POLICY_VIOLATION]);
    expect((await deleteUser(session)).status).toBe(401);
    expect((await authed(second, "/v1/me")).status).toBe(401);
    expect(await storedIn(userKey)).toEqual(NOTHING_STORED);
    expect((await me(other)).accounts).toHaveLength(1);
  });

  it("starts empty when the same person signs in again", async () => {
    const subject = crypto.randomUUID();
    const session = await signIn({ subject });
    await linkAccount(session, "linear");
    await postPatches(session, [todo("p-1", { title: "old" })]);
    await deleteUser(session);

    const again = await signIn({ subject });
    expect((await me(again)).accounts).toHaveLength(1);
    expect(await (await authed(again, "/v1/records?since=0")).json()).toEqual({ seq: 0, records: [], more: false });
  });

  it("refuses a request without a session", async () => {
    expect((await send("/v1/me", { method: "DELETE" })).status).toBe(401);
  });
});
