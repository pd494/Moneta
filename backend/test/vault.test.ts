import { env, exports } from "cloudflare:workers";
import { runInDurableObject } from "cloudflare:test";
import { afterEach, describe, expect, it, vi } from "vitest";
import worker from "../src/worker";
import { decrypt, encrypt, importVaultKey } from "../src/vault";

interface TokenCall {
  provider: string;
  refreshToken: string;
  reply: { access_token?: string; refresh_token?: string; error?: string };
}

interface Account {
  id: string;
  kind: string;
  email: string;
  status: string;
}

const MINUTE = 60 * 1000;

function interceptTokenEndpoints(options: { delayMs?: number; failWith?: number } = {}): TokenCall[] {
  const calls: TokenCall[] = [];
  vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
    const request = new Request(input, init);
    const provider = new URL(request.url).pathname.split("/")[3] ?? "";
    const refreshToken = new URLSearchParams(await request.clone().text()).get("refresh_token") ?? "";
    if (options.delayMs !== undefined) await new Promise((resolve) => setTimeout(resolve, options.delayMs));
    const response =
      options.failWith === undefined ? await exports.default.fetch(request) : Response.json({ error: "server_error" }, { status: options.failWith });
    calls.push({ provider, refreshToken, reply: await response.clone().json() });
    return response;
  });
  return calls;
}

async function signIn(identity: string): Promise<string> {
  const response = await exports.default.fetch("https://moneta.test/v1/dev/session", { method: "POST", body: JSON.stringify({ identity }) });
  return ((await response.json()) as { session: string }).session;
}

function authed(session: string, path: string, method = "GET", body?: unknown): Promise<Response> {
  return exports.default.fetch(`https://moneta.test${path}`, {
    method,
    headers: { authorization: `Bearer ${session}` },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
}

async function linkAccount(session: string, kind: string, email: string, refreshToken: string): Promise<string> {
  const response = await authed(session, "/v1/dev/accounts", "POST", { kind, email, refreshToken });
  expect(response.status).toBe(200);
  return ((await response.json()) as { id: string }).id;
}

function mint(session: string, accountId: string): Promise<Response> {
  return authed(session, `/v1/accounts/${accountId}/token`, "POST");
}

async function accountsOf(session: string): Promise<Account[]> {
  return ((await (await authed(session, "/v1/me")).json()) as { accounts: Account[] }).accounts;
}

function stubOf(session: string) {
  return env.USER.getByName(session.slice("mt_".length).split(".")[0] ?? "");
}

afterEach(() => vi.restoreAllMocks());

describe("refresh token storage", () => {
  it("never stores the refresh token as plaintext", async () => {
    const session = await signIn("dev:vault-plaintext");
    await linkAccount(session, "google", "a@example.com", "refresh-plaintext-marker");

    const dump = await runInDurableObject(stubOf(session), (_instance, state) =>
      state.storage.sql
        .exec("SELECT * FROM accounts")
        .toArray()
        .map((row) => Object.values(row).map((value) => (value instanceof ArrayBuffer ? new TextDecoder("latin1").decode(value) : String(value))).join("|"))
        .join("\n"),
    );
    expect(dump).toContain("a@example.com");
    expect(dump).not.toContain("refresh-plaintext-marker");
  });

  it("uses a fresh iv for every write of the same token", async () => {
    const session = await signIn("dev:vault-iv");
    await linkAccount(session, "google", "a@example.com", "same-token");
    const read = () =>
      runInDurableObject(stubOf(session), (_instance, state) =>
        state.storage.sql.exec<{ iv: ArrayBuffer; ct: ArrayBuffer }>("SELECT refresh_iv AS iv, refresh_ciphertext AS ct FROM accounts").one(),
      );
    const first = await read();
    await linkAccount(session, "google", "a@example.com", "same-token");
    const second = await read();
    expect(Array.from(new Uint8Array(second.iv))).not.toEqual(Array.from(new Uint8Array(first.iv)));
    expect(Array.from(new Uint8Array(second.ct))).not.toEqual(Array.from(new Uint8Array(first.ct)));
  });

  it("refuses to decrypt under a different user or account", async () => {
    const key = await importVaultKey(env.VAULT_KEY);
    const sealed = await encrypt(key, "user-1:account-1", "secret");
    expect(await decrypt(key, "user-1:account-1", sealed)).toBe("secret");
    await expect(decrypt(key, "user-2:account-1", sealed)).rejects.toThrow();
    await expect(decrypt(key, "user-1:account-2", sealed)).rejects.toThrow();
  });
});

describe("POST /v1/accounts/:id/token", () => {
  it("reuses the cached access token while it has more than five minutes left", async () => {
    const calls = interceptTokenEndpoints();
    const session = await signIn("dev:mint-cache");
    const id = await linkAccount(session, "google", "a@example.com", "refresh-1");

    const first = await mint(session, id);
    const second = await mint(session, id);
    expect(first.status).toBe(200);
    const token = (await first.json()) as { accessToken: string; expiresAt: number };
    expect(await second.json()).toEqual(token);
    expect(token.expiresAt).toBeGreaterThan(Date.now() + 50 * MINUTE);
    expect(calls).toHaveLength(1);
  });

  it("refreshes once the cached token has under five minutes left", async () => {
    const calls = interceptTokenEndpoints();
    const session = await signIn("dev:mint-expiry");
    const id = await linkAccount(session, "google", "a@example.com", "refresh-1");
    const first = (await (await mint(session, id)).json()) as { accessToken: string };

    await runInDurableObject(stubOf(session), (_instance, state) => {
      state.storage.sql.exec("UPDATE accounts SET access_expires_at = ?", Date.now() + 4 * MINUTE);
    });
    const second = (await (await mint(session, id)).json()) as { accessToken: string };
    expect(second.accessToken).not.toBe(first.accessToken);
    expect(calls).toHaveLength(2);
  });

  it("shares one provider call between ten concurrent mints", async () => {
    const calls = interceptTokenEndpoints({ delayMs: 100 });
    const session = await signIn("dev:mint-single-flight");
    const id = await linkAccount(session, "microsoft", "a@example.com", "refresh-1");

    const responses = await Promise.all(Array.from({ length: 10 }, () => mint(session, id)));
    const tokens = await Promise.all(responses.map((response) => response.json()));
    expect(responses.map((response) => response.status)).toEqual(Array(10).fill(200));
    expect(new Set(tokens.map((token) => JSON.stringify(token))).size).toBe(1);
    expect(calls).toHaveLength(1);
  });

  it("persists a rotated Microsoft refresh token and uses it next time", async () => {
    const calls = interceptTokenEndpoints();
    const session = await signIn("dev:mint-rotation");
    const id = await linkAccount(session, "microsoft", "a@example.com", "ms-refresh-1");
    await mint(session, id);
    await runInDurableObject(stubOf(session), (_instance, state) => {
      state.storage.sql.exec("UPDATE accounts SET access_expires_at = ?", Date.now());
    });
    await mint(session, id);

    const rotated = calls[0]?.reply.refresh_token;
    expect(rotated).toMatch(/^fake-rotated-/);
    expect(calls.map((call) => call.refreshToken)).toEqual(["ms-refresh-1", rotated]);
  });

  it("keeps the same Google refresh token when the provider does not rotate it", async () => {
    const calls = interceptTokenEndpoints();
    const session = await signIn("dev:mint-no-rotation");
    const id = await linkAccount(session, "google", "a@example.com", "g-refresh-1");
    await mint(session, id);
    await runInDurableObject(stubOf(session), (_instance, state) => {
      state.storage.sql.exec("UPDATE accounts SET access_expires_at = ?", Date.now());
    });
    await mint(session, id);
    expect(calls.map((call) => call.refreshToken)).toEqual(["g-refresh-1", "g-refresh-1"]);
  });

  it("marks the account needsReauth on invalid_grant and stops calling the provider", async () => {
    const calls = interceptTokenEndpoints();
    const session = await signIn("dev:mint-dead");
    const id = await linkAccount(session, "google", "a@example.com", "dead-refresh");

    const first = await mint(session, id);
    expect(first.status).toBe(409);
    expect(await first.json()).toEqual({ reason: "needsReauth" });
    expect((await accountsOf(session)).map((account) => account.status)).toEqual(["needsReauth"]);

    expect((await mint(session, id)).status).toBe(409);
    expect(calls).toHaveLength(1);

    await linkAccount(session, "google", "a@example.com", "alive-refresh");
    expect((await accountsOf(session)).map((account) => account.status)).toEqual(["active"]);
    expect((await mint(session, id)).status).toBe(200);
  });

  it("tells open sockets which account needs reauth", async () => {
    interceptTokenEndpoints();
    const session = await signIn("dev:mint-dead-socket");
    const response = await exports.default.fetch("https://moneta.test/v1/socket", {
      headers: { upgrade: "websocket", authorization: `Bearer ${session}` },
    });
    const socket = response.webSocket;
    if (socket === null) throw new Error("upgrade failed");
    const messages: unknown[] = [];
    const reauth = new Promise<unknown>((resolve) =>
      socket.addEventListener("message", (event) => {
        const message: unknown = JSON.parse(String(event.data));
        messages.push(message);
        if (typeof message === "object" && message !== null && "type" in message && message.type === "accountNeedsReauth") resolve(message);
      }),
    );
    socket.accept();

    const id = await linkAccount(session, "google", "a@example.com", "dead-refresh");
    expect((await mint(session, id)).status).toBe(409);
    expect(await reauth).toEqual({ type: "accountNeedsReauth", accountId: id });
    socket.close(1000);
  });

  it("answers 502 when the provider fails and recovers on the next mint", async () => {
    interceptTokenEndpoints({ failWith: 503 });
    const session = await signIn("dev:mint-outage");
    const id = await linkAccount(session, "google", "a@example.com", "refresh-1");
    expect((await mint(session, id)).status).toBe(502);
    expect((await accountsOf(session)).map((account) => account.status)).toEqual(["active"]);

    vi.restoreAllMocks();
    interceptTokenEndpoints();
    expect((await mint(session, id)).status).toBe(200);
  });

  it.each(["github", "linear"])("answers 403 for %s and never calls a provider", async (kind) => {
    const calls = interceptTokenEndpoints();
    const session = await signIn(`dev:mint-${kind}`);
    const id = await linkAccount(session, kind, "a@example.com", "refresh-1");
    expect((await mint(session, id)).status).toBe(403);
    expect(calls).toHaveLength(0);
  });

  it("answers 404 for an unknown account and for another user's account", async () => {
    interceptTokenEndpoints();
    const owner = await signIn("dev:mint-owner");
    const stranger = await signIn("dev:mint-stranger");
    const id = await linkAccount(owner, "google", "a@example.com", "refresh-1");
    expect((await mint(stranger, id)).status).toBe(404);
    expect((await mint(owner, "0".repeat(32))).status).toBe(404);
  });

  it("answers 400 for a malformed id and 401 without a session", async () => {
    const session = await signIn("dev:mint-malformed");
    expect((await mint(session, "not-an-id")).status).toBe(400);
    const anonymous = await exports.default.fetch(`https://moneta.test/v1/accounts/${"0".repeat(32)}/token`, { method: "POST" });
    expect(anonymous.status).toBe(401);
  });
});

describe("DELETE /v1/accounts/:id", () => {
  it("deletes the grant and is idempotent", async () => {
    interceptTokenEndpoints();
    const session = await signIn("dev:delete");
    const id = await linkAccount(session, "google", "a@example.com", "refresh-1");

    expect((await authed(session, `/v1/accounts/${id}`, "DELETE")).status).toBe(204);
    expect((await authed(session, `/v1/accounts/${id}`, "DELETE")).status).toBe(204);
    expect(await accountsOf(session)).toEqual([]);
    expect((await mint(session, id)).status).toBe(404);
  });
});

describe("GET /v1/me", () => {
  it("lists accounts without any token", async () => {
    interceptTokenEndpoints();
    const session = await signIn("dev:me-accounts");
    const google = await linkAccount(session, "google", "g@example.com", "refresh-secret-g");
    const github = await linkAccount(session, "github", "h@example.com", "refresh-secret-h");
    await mint(session, google);

    const body = await (await authed(session, "/v1/me")).text();
    expect(JSON.parse(body).accounts).toEqual([
      { id: google, kind: "google", email: "g@example.com", status: "active" },
      { id: github, kind: "github", email: "h@example.com", status: "active" },
    ]);
    expect(body).not.toContain("refresh-secret");
    expect(body).not.toContain("fake-access");
  });
});

describe("dev-only routes", () => {
  it.each([
    ["/v1/dev/accounts", { kind: "google", email: "a@example.com", refreshToken: "x" }],
    ["/fake/oauth/google/token", {}],
  ])("%s is refused in production", async (path, body) => {
    const locked = { ...env, MONETA_ENV: "production" } as typeof env;
    const response = await worker.fetch(new Request(`https://moneta.test${path}`, { method: "POST", body: JSON.stringify(body) }), locked);
    expect(response.status).toBe(403);
  });

  it.each([
    ["no refresh token", new URLSearchParams({ grant_type: "refresh_token" })],
    ["another grant type", new URLSearchParams({ grant_type: "authorization_code", refresh_token: "x" })],
  ])("fake token endpoint rejects %s", async (_name, body) => {
    const response = await exports.default.fetch("https://moneta.test/fake/oauth/google/token", { method: "POST", body });
    expect(response.status).toBe(400);
  });
});
