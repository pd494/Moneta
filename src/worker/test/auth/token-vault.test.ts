import { env } from "cloudflare:workers";
import { describe, expect, it, vi } from "vitest";
import accountNeedsReauthFixture from "../fixtures/socket/account-needs-reauth.json";
import { ACCESS_LIFETIME_SECONDS, linkAccount, signIn } from "../support/accounts";
import { TOKEN_ENDPOINT } from "../support/endpoints";
import { authed, me, mint, send } from "../support/http";
import { fakeProviders, formOf, gate, type ProviderCall } from "../support/providers";
import { connectGreeted } from "../support/socket";
import { execIn, rowsIn } from "../support/storage";

const SECOND_MS = 1000;
const INSIDE_REUSE_MARGIN_SECONDS = 4 * 60;
const CONCURRENT_MINTS = 5;
const ARRIVAL_WAIT_MS = 100;
const ACCOUNT_ID_HEX_LENGTH = 32;

type Token = { accessToken: string; expiresAt: number };

async function googleAccount(refreshToken = "refresh-google") {
  const session = await signIn();
  const account = await linkAccount(session, "google", { refreshToken });
  return { session, account };
}

function refreshReplies(lifetimeSeconds = ACCESS_LIFETIME_SECONDS, extra: Record<string, string> = {}): ProviderCall[] {
  let issued = 0;
  return fakeProviders({
    [TOKEN_ENDPOINT.google]: () => {
      issued += 1;
      return Response.json({ access_token: `access-${issued}`, expires_in: lifetimeSeconds, ...extra });
    },
  });
}

async function mintedToken(session: string, account: string, rejected?: string): Promise<Token> {
  const response = await mint(session, account, rejected);
  expect(response.status).toBe(200);
  return response.json<Token>();
}

const refreshTokensSent = (calls: ProviderCall[]) => calls.map((call) => formOf(call).get("refresh_token"));

describe("minting a token", () => {
  it("refreshes with the stored grant and reuses the token while it lives", async () => {
    const { session, account } = await googleAccount("refresh-stored");
    const calls = refreshReplies();
    const before = Date.now();
    const first = await mintedToken(session, account);
    expect(first.accessToken).toBe("access-1");
    expect(first.expiresAt).toBeGreaterThanOrEqual(before + ACCESS_LIFETIME_SECONDS * SECOND_MS);
    expect(first.expiresAt).toBeLessThanOrEqual(Date.now() + ACCESS_LIFETIME_SECONDS * SECOND_MS);
    expect(await mintedToken(session, account)).toEqual(first);
    expect(calls).toHaveLength(1);
    expect(Object.fromEntries(formOf(calls[0]))).toEqual({
      grant_type: "refresh_token",
      refresh_token: "refresh-stored",
      client_id: env.GOOGLE_CLIENT_ID,
      client_secret: env.GOOGLE_CLIENT_SECRET,
    });
  });

  it("refreshes again only when the client says the provider rejected the cached token", async () => {
    const { session, account } = await googleAccount();
    const calls = refreshReplies();
    const first = await mintedToken(session, account);
    expect((await mintedToken(session, account, "access-older")).accessToken).toBe("access-1");
    expect((await mintedToken(session, account, first.accessToken)).accessToken).toBe("access-2");
    expect(calls).toHaveLength(2);
  });

  it("refreshes a token that expires within five minutes and keeps a rotated grant", async () => {
    const { session, account } = await googleAccount("refresh-original");
    const calls = refreshReplies(INSIDE_REUSE_MARGIN_SECONDS, { refresh_token: "refresh-rotated" });
    expect((await mintedToken(session, account)).accessToken).toBe("access-1");
    expect((await mintedToken(session, account)).accessToken).toBe("access-2");
    expect(refreshTokensSent(calls)).toEqual(["refresh-original", "refresh-rotated"]);
  });

  it.each(["invalid_grant", "bad_refresh_token"])("marks the account for reauth on %s and tells open sockets", async (error) => {
    const { session, account } = await googleAccount();
    const calls = fakeProviders({ [TOKEN_ENDPOINT.google]: () => Response.json({ error }, { status: 400 }) });
    const socket = await connectGreeted(session);

    const refused = await mint(session, account);
    expect(refused.status).toBe(409);
    expect(await refused.json()).toEqual({ reason: "needsReauth" });
    expect(await socket.next()).toEqual({ ...accountNeedsReauthFixture, accountId: account });
    expect((await me(session)).accounts.find((summary) => summary.id === account)?.status).toBe("needsReauth");
    expect((await mint(session, account)).status).toBe(409);
    expect(calls).toHaveLength(1);
    socket.close();
  });

  it.each([
    ["answers 500", () => new Response("down", { status: 500 })],
    ["cannot be reached", () => Promise.reject(new Error("offline"))],
  ])("answers 502 when the provider %s and keeps the account active", async (_name, reply) => {
    const { session, account } = await googleAccount();
    fakeProviders({ [TOKEN_ENDPOINT.google]: reply });
    const response = await mint(session, account);
    expect(response.status).toBe(502);
    expect(await response.json()).toEqual({ error: "provider unavailable" });
    expect((await me(session)).accounts.find((summary) => summary.id === account)?.status).toBe("active");
  });

  it("gives up on a provider that never answers, then refreshes on the next request", async () => {
    const { session, account } = await googleAccount();
    vi.spyOn(AbortSignal, "timeout").mockReturnValueOnce(AbortSignal.abort(new Error("timed out")));
    fakeProviders({ [TOKEN_ENDPOINT.google]: () => new Promise(() => {}) });
    expect((await mint(session, account)).status).toBe(502);

    refreshReplies();
    expect((await mint(session, account)).status).toBe(200);
  });

  it("answers 404 for an unknown account, 400 for a malformed id and 401 without a session", async () => {
    const session = await signIn();
    const unknown = await mint(session, "0".repeat(ACCOUNT_ID_HEX_LENGTH));
    expect(unknown.status).toBe(404);
    expect(await unknown.json()).toEqual({ error: "account not found" });
    expect((await mint(session, "not-an-id")).status).toBe(400);
    expect((await send(`/v1/accounts/${"0".repeat(ACCOUNT_ID_HEX_LENGTH)}/token`, { method: "POST" })).status).toBe(401);
  });
});

describe("concurrent mints", () => {
  it("share one refresh", async () => {
    const { session, account } = await googleAccount();
    const release = gate();
    const calls = fakeProviders({
      [TOKEN_ENDPOINT.google]: async () => {
        await release.opened;
        return Response.json({ access_token: "shared", expires_in: INSIDE_REUSE_MARGIN_SECONDS });
      },
    });
    const mints = Array.from({ length: CONCURRENT_MINTS }, () => mintedToken(session, account));
    await vi.waitFor(() => expect(calls).toHaveLength(1));
    await new Promise((resolve) => setTimeout(resolve, ARRIVAL_WAIT_MS));
    release.open();
    const tokens = await Promise.all(mints);
    expect(new Set(tokens.map((token) => token.accessToken))).toEqual(new Set(["shared"]));
    expect(calls).toHaveLength(1);
  });

  it("refresh again with the new grant when the account is linked again during a refresh", async () => {
    const session = await signIn();
    const email = `${crypto.randomUUID()}@example.com`;
    const account = await linkAccount(session, "google", { email, refreshToken: "old-grant" });
    const release = gate();
    const calls = fakeProviders({
      [TOKEN_ENDPOINT.google]: async (call) => {
        const grant = formOf(call).get("refresh_token");
        if (grant === "old-grant") await release.opened;
        return Response.json({ access_token: `access-for-${grant}`, expires_in: ACCESS_LIFETIME_SECONDS });
      },
    });
    const minted = mintedToken(session, account);
    await vi.waitFor(() => expect(calls).toHaveLength(1));
    expect(await linkAccount(session, "google", { email, refreshToken: "new-grant" })).toBe(account);
    release.open();
    expect((await minted).accessToken).toBe("access-for-new-grant");
    expect(refreshTokensSent(calls)).toEqual(["old-grant", "new-grant"]);
  });
});

describe("token storage", () => {
  it("never stores the refresh token or a minted access token as plaintext", async () => {
    const { session, account } = await googleAccount("refresh-plaintext-marker");
    fakeProviders({ [TOKEN_ENDPOINT.google]: () => Response.json({ access_token: "access-plaintext-marker", expires_in: ACCESS_LIFETIME_SECONDS }) });
    expect((await mintedToken(session, account)).accessToken).toBe("access-plaintext-marker");
    const tables = await rowsIn<{ name: string }>(session, "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT GLOB '_cf_*' AND name NOT GLOB 'sqlite_*'");
    const rows = (await Promise.all(tables.map(({ name }) => rowsIn(session, `SELECT * FROM "${name}"`)))).flat();
    const dump = rows.flatMap((row) => Object.values(row).map((value) => (value instanceof ArrayBuffer ? new TextDecoder("latin1").decode(value) : String(value)))).join("|");
    expect(dump).toContain(account);
    expect(dump).not.toContain("refresh-plaintext-marker");
    expect(dump).not.toContain("access-plaintext-marker");
  });

  it("binds each sealed grant to its account so a swapped ciphertext never reaches the provider", async () => {
    const session = await signIn();
    const first = await linkAccount(session, "github");
    const second = await linkAccount(session, "github");
    const calls = fakeProviders({ [TOKEN_ENDPOINT.github]: () => Response.json({ access_token: "a", expires_in: ACCESS_LIFETIME_SECONDS }) });
    await execIn(
      session,
      `UPDATE accounts SET
         refresh_ciphertext = (SELECT refresh_ciphertext FROM accounts WHERE id = ?),
         refresh_iv = (SELECT refresh_iv FROM accounts WHERE id = ?)
       WHERE id = ?`,
      second,
      second,
      first,
    );
    const minted = await mint(session, first).catch(() => undefined);
    expect(minted?.status).not.toBe(200);
    expect(calls).toEqual([]);
  });
});

describe("accounts", () => {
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
});
