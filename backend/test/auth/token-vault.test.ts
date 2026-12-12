import { env, exports } from "cloudflare:workers";
import { runInDurableObject } from "cloudflare:test";
import { describe, expect, it } from "vitest";
import worker from "../../src/core/worker";
import { decrypt, encrypt, importVaultKey } from "../../src/auth/token-vault";

async function signIn(identity: string): Promise<string> {
  const response = await exports.default.fetch("https://moneta.test/v1/dev/session", { method: "POST", body: JSON.stringify({ identity }) });
  return ((await response.json()) as { session: string }).session;
}

function authed(session: string, path: string, method = "GET", body?: unknown): Promise<Response> {
  return exports.default.fetch(`https://moneta.test${path}`, { method, headers: { authorization: `Bearer ${session}` }, body: body === undefined ? null : JSON.stringify(body) });
}

async function linkAccount(session: string, kind: string, email: string, refreshToken: string): Promise<string> {
  const response = await authed(session, "/v1/dev/accounts", "POST", { kind, email, refreshToken });
  expect(response.status).toBe(200);
  return ((await response.json()) as { id: string }).id;
}

describe("refresh token storage", () => {
  it("never stores the refresh token as plaintext", async () => {
    const session = await signIn("dev:vault-plaintext");
    await linkAccount(session, "google", "a@example.com", "refresh-plaintext-marker");
    const dump = await runInDurableObject(env.USER.getByName(session.slice("mt_".length).split(".")[0] ?? ""), (_instance, state) =>
      state.storage.sql
        .exec("SELECT * FROM accounts")
        .toArray()
        .map((row) => Object.values(row).map((value) => (value instanceof ArrayBuffer ? new TextDecoder("latin1").decode(value) : String(value))).join("|"))
        .join("\n"),
    );
    expect(dump).toContain("a@example.com");
    expect(dump).not.toContain("refresh-plaintext-marker");
  });

  it("refuses to decrypt under a different user or account", async () => {
    const key = await importVaultKey(env.VAULT_KEY);
    const sealed = await encrypt(key, "user-1:account-1", "secret");
    expect(await decrypt(key, "user-1:account-1", sealed)).toBe("secret");
    await expect(decrypt(key, "user-2:account-1", sealed)).rejects.toThrow();
    await expect(decrypt(key, "user-1:account-2", sealed)).rejects.toThrow();
  });
});

describe("accounts", () => {
  it("lists accounts without any token, deletes them idempotently and then refuses to mint", async () => {
    const session = await signIn("dev:me-accounts");
    const google = await linkAccount(session, "google", "g@example.com", "refresh-secret-g");
    const github = await linkAccount(session, "github", "h@example.com", "refresh-secret-h");
    const body = await (await authed(session, "/v1/me")).text();
    expect(JSON.parse(body).accounts).toEqual([
      { id: google, kind: "google", email: "g@example.com", status: "active" },
      { id: github, kind: "github", email: "h@example.com", status: "active" },
    ]);
    expect(body).not.toContain("refresh-secret");

    expect((await authed(session, `/v1/accounts/${google}`, "DELETE")).status).toBe(204);
    expect((await authed(session, `/v1/accounts/${google}`, "DELETE")).status).toBe(204);
    expect((await authed(session, `/v1/accounts/${google}/token`, "POST")).status).toBe(404);
    expect(((await (await authed(session, "/v1/me")).json()) as { accounts: unknown[] }).accounts).toHaveLength(1);
  });

  it("answers 400 for a malformed id and 401 without a session", async () => {
    const session = await signIn("dev:mint-malformed");
    expect((await authed(session, "/v1/accounts/not-an-id/token", "POST")).status).toBe(400);
    const anonymous = await exports.default.fetch(`https://moneta.test/v1/accounts/${"0".repeat(32)}/token`, { method: "POST" });
    expect(anonymous.status).toBe(401);
  });

  it.each(["staging", "production"])("refuses /v1/dev/accounts in %s", async (moneta) => {
    const locked = { ...env, MONETA_ENV: moneta } as typeof env;
    const body = JSON.stringify({ kind: "google", email: "a@example.com", refreshToken: "x" });
    expect((await worker.fetch(new Request("https://moneta.test/v1/dev/accounts", { method: "POST", body }), locked)).status).toBe(403);
  });
});
