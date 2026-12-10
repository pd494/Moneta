import { env, exports } from "cloudflare:workers";
import { runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { describe, expect, it } from "vitest";
import { MIGRATIONS, runMigrations } from "../src/user-do";
import worker from "../src/worker";
import { authed, expectSilence, openSocket } from "./support";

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
  it.each(["staging", "production", "unknown"])("is refused when MONETA_ENV is %s", async (deployment) => {
    const locked = { ...env, MONETA_ENV: deployment } as unknown as typeof env;
    const response = await worker.fetch(
      new Request("https://moneta.test/v1/dev/session", { method: "POST", body: JSON.stringify({ identity: "dev:alice" }) }),
      locked,
    );
    expect(response.status).toBe(403);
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

const DAY = 24 * 60 * 60 * 1000;

function sessionStub(token: string) {
  return env.USER.getByName((token.split(".")[0] ?? "").slice("mt_".length));
}

function setLastUsed(token: string, lastUsedAt: number): Promise<void> {
  return runInDurableObject(sessionStub(token), (_instance, state) => {
    state.storage.sql.exec("UPDATE sessions SET last_used_at = ?", lastUsedAt);
  });
}

function lastUsedOf(token: string): Promise<number[]> {
  return runInDurableObject(sessionStub(token), (_instance, state) =>
    state.storage.sql.exec<{ last_used_at: number }>("SELECT last_used_at FROM sessions ORDER BY rowid").toArray().map((row) => row.last_used_at),
  );
}

function signOut(authorization: string | null, path = "session") {
  const headers = authorization === null ? {} : { authorization };
  return exports.default.fetch(`https://moneta.test/v1/${path}`, { method: "DELETE", headers });
}

function expireOldest(token: string): Promise<void> {
  return runInDurableObject(sessionStub(token), (_instance, state) => {
    state.storage.sql.exec("UPDATE sessions SET last_used_at = ? WHERE rowid = (SELECT MIN(rowid) FROM sessions)", Date.now() - 91 * DAY);
  });
}

function makeCleanupDue(token: string): Promise<void> {
  return runInDurableObject(sessionStub(token), (_instance, state) => {
    state.storage.sql.exec("UPDATE jobs SET run_at = 1 WHERE kind = 'gcTombstones'");
  });
}

describe("DELETE /v1/session", () => {
  it("ends the calling session and leaves the user's other sessions working", async () => {
    const [first, second] = [await signIn("dev:sign-out"), await signIn("dev:sign-out")];

    expect((await signOut(`Bearer ${first}`)).status).toBe(204);

    expect((await me(`Bearer ${first}`)).status).toBe(401);
    expect((await me(`Bearer ${second}`)).status).toBe(200);
  });

  it("answers 401 for a missing or ended session", async () => {
    const token = await signIn("dev:sign-out-twice");
    expect((await signOut(null)).status).toBe(401);
    expect((await signOut(`Bearer ${token}`)).status).toBe(204);
    expect((await signOut(`Bearer ${token}`)).status).toBe(401);
  });
});

describe("DELETE /v1/sessions", () => {
  it("ends every session of the user and leaves other users alone", async () => {
    const [first, second, other] = [await signIn("dev:sign-out-all"), await signIn("dev:sign-out-all"), await signIn("dev:sign-out-all-other")];

    expect((await signOut(`Bearer ${first}`, "sessions")).status).toBe(204);

    expect((await me(`Bearer ${first}`)).status).toBe(401);
    expect((await me(`Bearer ${second}`)).status).toBe(401);
    expect((await me(`Bearer ${other}`)).status).toBe(200);
  });

  it("answers 401 without a session", async () => {
    expect((await signOut(null, "sessions")).status).toBe(401);
    expect((await signOut(`Bearer ${strangerToken()}`, "sessions")).status).toBe(401);
  });

  it("closes the sockets of every session", async () => {
    const [first, second] = [await signIn("dev:sign-out-all-sockets"), await signIn("dev:sign-out-all-sockets")];
    const sockets = [await openSocket(first), await openSocket(second)];

    expect((await signOut(`Bearer ${first}`, "sessions")).status).toBe(204);
    const patch = { patchId: "p-1", kind: "todo", id: "t-1", set: { title: "one" } };
    const third = await signIn("dev:sign-out-all-sockets");
    expect((await authed(third, "/v1/records/patches", "POST", { patches: [patch] })).status).toBe(200);

    for (const socket of sockets) await expectSilence(socket);
  });
});

describe("session expiry", () => {
  it("refuses and forgets a session unused for 90 days", async () => {
    const token = await signIn("dev:expiry-old");
    await setLastUsed(token, Date.now() - 91 * DAY);
    expect((await me(`Bearer ${token}`)).status).toBe(401);
    expect(await lastUsedOf(token)).toEqual([]);
  });

  it("accepts a session used 89 days ago and counts the call as a use", async () => {
    const token = await signIn("dev:expiry-edge");
    await setLastUsed(token, Date.now() - 89 * DAY);
    expect((await me(`Bearer ${token}`)).status).toBe(200);
    const [lastUsed] = await lastUsedOf(token);
    expect(lastUsed).toBeGreaterThan(Date.now() - 60_000);
  });

  it("writes the last use at most once a day", async () => {
    const token = await signIn("dev:expiry-once");
    const recent = Date.now() - 2 * 60 * 60 * 1000;
    await setLastUsed(token, recent);
    expect((await me(`Bearer ${token}`)).status).toBe(200);
    expect(await lastUsedOf(token)).toEqual([recent]);
  });

  it("deletes expired sessions in the daily cleanup", async () => {
    const [stale, fresh] = [await signIn("dev:expiry-gc"), await signIn("dev:expiry-gc")];
    await expireOldest(stale);
    await makeCleanupDue(stale);
    await runDurableObjectAlarm(sessionStub(stale));
    expect((await me(`Bearer ${fresh}`)).status).toBe(200);
    expect((await lastUsedOf(fresh)).length).toBe(1);
  });

  it("treats a session from before the column existed as used now", async () => {
    const token = await signIn("dev:expiry-legacy");
    const lastUsed = await runInDurableObject(sessionStub(token), (_instance, state) => {
      state.storage.sql.exec("ALTER TABLE sessions DROP COLUMN last_used_at");
      state.storage.sql.exec("DELETE FROM schema_migrations WHERE version = ?", 13);
      runMigrations(state.storage);
      return state.storage.sql.exec<{ last_used_at: number }>("SELECT last_used_at FROM sessions").one().last_used_at;
    });
    expect(lastUsed).toBeGreaterThan(Date.now() - 60_000);
    expect((await me(`Bearer ${token}`)).status).toBe(200);
  });
});

describe("open sockets of ended sessions", () => {
  it.each([
    ["sign-out", async (token: string) => void (await signOut(`Bearer ${token}`))],
    [
      "90 days without use",
      async (token: string) => {
        await expireOldest(token);
        await me(`Bearer ${token}`);
      },
    ],
    [
      "the daily cleanup",
      async (token: string) => {
        await expireOldest(token);
        await makeCleanupDue(token);
        await runDurableObjectAlarm(sessionStub(token));
      },
    ],
  ])("stops sending to the socket of a session ended by %s", async (name, end) => {
    const [first, second] = [await signIn(`dev:socket-end-${name.length}`), await signIn(`dev:socket-end-${name.length}`)];
    const ended = await openSocket(first);
    const kept = await openSocket(second);

    await end(first);
    const patch = { patchId: "p-1", kind: "todo", id: "t-1", set: { title: "one" } };
    expect((await authed(second, "/v1/records/patches", "POST", { patches: [patch] })).status).toBe(200);

    expect(await kept.next()).toMatchObject({ type: "records" });
    await expectSilence(ended);
    kept.close();
  });
});

function strangerKey(): string {
  return Array.from(crypto.getRandomValues(new Uint8Array(32)), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

const strangerToken = (userKey = strangerKey()) => `mt_${userKey}.${"A".repeat(43)}`;

async function leftovers(userKey: string) {
  return runInDurableObject(env.USER.getByName(userKey), async (_instance, state) => ({
    tables: state.storage.sql.exec<{ name: string }>("SELECT name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' AND name NOT LIKE '_cf_%'").toArray().map((row) => row.name),
    alarm: await state.storage.getAlarm(),
  }));
}

const nothing = { tables: [], alarm: null };

function leaveJunk(userKey: string): Promise<void> {
  return runInDurableObject(env.USER.getByName(userKey), async (_instance, state) => {
    runMigrations(state.storage);
    state.storage.sql.exec("INSERT INTO jobs (id, kind, run_at, payload, attempts) VALUES ('gcTombstones:', 'gcTombstones', ?, '{}', 0)", Date.now() + DAY);
    await state.storage.setAlarm(Date.now() + DAY);
  });
}

describe("requests for users that do not exist", () => {
  it("answers 401 and creates no storage and no alarm", async () => {
    const userKey = strangerKey();
    expect((await me(`Bearer ${strangerToken(userKey)}`)).status).toBe(401);
    expect(await leftovers(userKey)).toEqual(nothing);
  });

  it("answers 401 again from the same object", async () => {
    const userKey = strangerKey();
    expect((await me(`Bearer ${strangerToken(userKey)}`)).status).toBe(401);
    expect((await me(`Bearer ${strangerToken(userKey)}`)).status).toBe(401);
  });

  it("refuses a socket upgrade and creates no storage", async () => {
    const userKey = strangerKey();
    const response = await exports.default.fetch("https://moneta.test/v1/socket", { headers: { upgrade: "websocket", authorization: `Bearer ${strangerToken(userKey)}` } });
    expect(response.status).toBe(401);
    expect(await leftovers(userKey)).toEqual(nothing);
  });

  it("refuses a link ticket and creates no storage", async () => {
    const userKey = strangerKey();
    const ticket = `${userKey}.${"A".repeat(43)}`;
    const query = new URLSearchParams({ intent: "link", ticket, return: "http://127.0.0.1:9999/cb" });
    expect((await exports.default.fetch(`https://moneta.test/v1/oauth/github/start?${query}`, { redirect: "manual" })).status).toBe(401);
    expect(await leftovers(userKey)).toEqual(nothing);
  });

  it("refuses a sign-in code and creates no storage", async () => {
    const userKey = strangerKey();
    const response = await exports.default.fetch("https://moneta.test/v1/session", { method: "POST", body: JSON.stringify({ code: `${userKey}.${"A".repeat(43)}` }) });
    expect(response.status).toBe(401);
    expect(await leftovers(userKey)).toEqual(nothing);
  });

  it("wipes the storage and the alarm of an object left by an earlier version", async () => {
    const userKey = strangerKey();
    await leaveJunk(userKey);
    expect((await leftovers(userKey)).alarm).not.toBeNull();
    expect((await me(`Bearer ${strangerToken(userKey)}`)).status).toBe(401);
    expect(await leftovers(userKey)).toEqual(nothing);
  });

  it("wipes the storage and the alarm of such an object when its alarm fires", async () => {
    const userKey = strangerKey();
    await leaveJunk(userKey);
    await runDurableObjectAlarm(env.USER.getByName(userKey));
    expect(await leftovers(userKey)).toEqual(nothing);
  });

  it("keeps the storage of a real user", async () => {
    const token = await signIn("dev:real-user");
    const userKey = (token.split(".")[0] ?? "").slice("mt_".length);
    expect((await me(`Bearer ${strangerToken(userKey)}`)).status).toBe(401);
    const state = await leftovers(userKey);
    expect(state.tables).toContain("user");
    expect(state.alarm).not.toBeNull();
    expect((await me(`Bearer ${token}`)).status).toBe(200);
  });
});
