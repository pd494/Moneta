import { env, exports } from "cloudflare:workers";
import { runInDurableObject } from "cloudflare:test";
import { describe, expect, it } from "vitest";
import worker from "../src/worker";

interface DevSessionBody {
  session: string;
}

interface MeBody {
  userKey: string;
  identity: string;
}

function devSession(identity: string, target: { fetch: typeof fetch } = exports.default) {
  return target.fetch("https://moneta.test/v1/dev/session", { method: "POST", body: JSON.stringify({ identity }) });
}

function me(authorization: string | null) {
  const headers = authorization === null ? {} : { authorization };
  return exports.default.fetch("https://moneta.test/v1/me", { headers });
}

async function signIn(identity: string): Promise<string> {
  const response = await devSession(identity);
  expect(response.status).toBe(200);
  return ((await response.json()) as DevSessionBody).session;
}

describe("session tokens", () => {
  it("mints a token that authenticates the same user on every use", async () => {
    const token = await signIn("dev:alice");
    expect(token).toMatch(/^mt_[0-9a-f]{64}\.[A-Za-z0-9_-]{43}$/);

    const first = await me(`Bearer ${token}`);
    const second = await me(`Bearer ${token}`);
    expect(first.status).toBe(200);
    expect(await second.json()).toEqual(await first.json());
  });

  it("gives one user several independent sessions", async () => {
    const [first, second] = [await signIn("dev:bob"), await signIn("dev:bob")];
    expect(first).not.toBe(second);

    const firstMe = (await (await me(`Bearer ${first}`)).json()) as MeBody;
    const secondMe = (await (await me(`Bearer ${second}`)).json()) as MeBody;
    expect(firstMe).toEqual(secondMe);
  });

  it("stores only a hash of the secret", async () => {
    const token = await signIn("dev:carol");
    const [prefix, secret] = token.split(".") as [string, string];
    const stub = env.USER.getByName(prefix.slice("mt_".length));

    const stored = await runInDurableObject(stub, (_instance, state) =>
      JSON.stringify(state.storage.sql.exec("SELECT * FROM sessions").toArray().map((row) => ({ ...row, secret_hash: Array.from(new Uint8Array(row["secret_hash"] as ArrayBuffer)) }))),
    );
    expect(stored).not.toContain(secret);
    expect(stored).toContain("secret_hash");
  });
});

describe("rejected tokens", () => {
  it.each([
    ["a missing header", null],
    ["a non-bearer header", "Basic abc"],
    ["a malformed token", "Bearer mt_nope"],
    ["a token without the prefix", `Bearer ${"a".repeat(64)}.${"b".repeat(43)}`],
  ])("returns 401 for %s", async (_name, header) => {
    expect((await me(header)).status).toBe(401);
  });

  it("returns 401 for a wrong secret on a real user", async () => {
    const token = await signIn("dev:dave");
    const forged = `${token.split(".")[0]}.${"A".repeat(43)}`;
    expect((await me(`Bearer ${forged}`)).status).toBe(401);
  });

  it("returns 401 for a well-formed token of an unknown user", async () => {
    expect((await me(`Bearer mt_${"0".repeat(64)}.${"A".repeat(43)}`)).status).toBe(401);
  });

  it("does not accept a secret from another user's object", async () => {
    const eve = await signIn("dev:eve");
    const frank = await signIn("dev:frank");
    const crossed = `${eve.split(".")[0]}.${frank.split(".")[1]}`;
    expect((await me(`Bearer ${crossed}`)).status).toBe(401);
  });
});

describe("GET /v1/me", () => {
  it("returns the user the session belongs to", async () => {
    const token = await signIn("dev:alice");
    const body = (await (await me(`Bearer ${token}`)).json()) as MeBody;
    expect(body.identity).toBe("dev:alice");
    expect(`mt_${body.userKey}.`).toBe(token.slice(0, "mt_".length + 64 + 1));
  });
});

describe("POST /v1/dev/session", () => {
  it.each(["production", "unknown"])("is refused when MONETA_ENV is %s", async (deployment) => {
    const locked = { ...env, MONETA_ENV: deployment } as unknown as typeof env;
    const response = await worker.fetch(
      new Request("https://moneta.test/v1/dev/session", { method: "POST", body: JSON.stringify({ identity: "dev:alice" }) }),
      locked,
    );
    expect(response.status).toBe(403);
  });

  it("is allowed in staging", async () => {
    const staging = { ...env, MONETA_ENV: "staging" } as typeof env;
    const response = await worker.fetch(
      new Request("https://moneta.test/v1/dev/session", { method: "POST", body: JSON.stringify({ identity: "dev:alice" }) }),
      staging,
    );
    expect(response.status).toBe(200);
  });

  it.each(["not json", JSON.stringify({}), JSON.stringify({ identity: "google:123" }), JSON.stringify({ identity: "dev:" })])(
    "rejects the body %s with 400",
    async (body) => {
      const response = await exports.default.fetch("https://moneta.test/v1/dev/session", { method: "POST", body });
      expect(response.status).toBe(400);
    },
  );
});

describe("GET /v1/config", () => {
  it("returns provider API bases without authentication", async () => {
    const response = await exports.default.fetch("https://moneta.test/v1/config");
    expect(await response.json()).toEqual({
      providers: {
        google: { calendarApi: env.GOOGLE_CALENDAR_API_BASE },
        microsoft: { graphApi: env.GRAPH_API_BASE },
      },
    });
  });

  it("answers 404 for unknown routes", async () => {
    expect((await exports.default.fetch("https://moneta.test/v1/nothing")).status).toBe(404);
  });
});
