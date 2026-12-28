import { env } from "cloudflare:workers";
import { runInDurableObject } from "cloudflare:test";
import { describe, expect, it } from "vitest";
import { openSession, signIn, signInCode } from "../support/accounts";
import { bearer, me, postPatches, send, todo, userKeyOf } from "../support/http";
import { connectGreeted, expectSilence } from "../support/socket";
import { execIn, makeJobsDue, rowsIn, runDueJobs } from "../support/storage";

const DAY_MS = 24 * 60 * 60 * 1000;
const HOUR_MS = 60 * 60 * 1000;
const MINUTE_MS = 60 * 1000;
const SESSION_IDLE_DAYS = 90;
const USER_KEY_HEX_LENGTH = 64;
const SECRET_LENGTH = 43;

const someSecret = "A".repeat(SECRET_LENGTH);

function status(session: string | null): Promise<number> {
  const headers = session === null ? {} : bearer(session);
  return send("/v1/me", { headers }).then((response) => response.status);
}

async function sessionsOfOneUser(count: number): Promise<string[]> {
  const subject = crypto.randomUUID();
  const sessions: string[] = [];
  for (let index = 0; index < count; index += 1) sessions.push(await signIn({ subject }));
  return sessions;
}

async function lastUses(session: string): Promise<number[]> {
  const rows = await rowsIn<{ last_used_at: number }>(session, "SELECT last_used_at FROM sessions ORDER BY rowid");
  return rows.map((row) => row.last_used_at);
}

const expireOldest = (session: string) =>
  execIn(session, "UPDATE sessions SET last_used_at = ? WHERE rowid = (SELECT MIN(rowid) FROM sessions)", Date.now() - (SESSION_IDLE_DAYS + 1) * DAY_MS);

async function runDailyCleanup(session: string): Promise<void> {
  await makeJobsDue(session, "dailyCleanup");
  await runDueJobs(session);
}

const signOut = (session: string | null, path = "/v1/session") => send(path, { method: "DELETE", headers: session === null ? {} : bearer(session) });

describe("signing in", () => {
  it("gives a session that names the Google identity on every use", async () => {
    const subject = crypto.randomUUID();
    const session = await signIn({ subject });
    expect(session).toMatch(/^mt_[0-9a-f]{64}\.[A-Za-z0-9_-]{43}$/);
    const profile = await me(session);
    expect(await me(session)).toEqual(profile);
    expect(profile.identity).toBe(`google:${subject}`);
    expect(profile.userKey).toBe(userKeyOf(session));
    expect(profile.userKey).toHaveLength(USER_KEY_HEX_LENGTH);
  });

  it("gives the same user to every sign-in with one identity and a new user to another", async () => {
    const [first, second] = await sessionsOfOneUser(2);
    const other = await signIn();
    expect(userKeyOf(first ?? "")).toBe(userKeyOf(second ?? ""));
    expect(userKeyOf(other)).not.toBe(userKeyOf(first ?? ""));
  });

  it("stores only a hash of the session secret", async () => {
    const session = await signIn();
    const secret = session.split(".")[1] ?? "";
    const stored = await rowsIn(session, "SELECT * FROM sessions");
    expect(stored).toHaveLength(1);
    expect(JSON.stringify(stored.map((row) => Object.values(row).map(String)))).not.toContain(secret);
  });
});

describe("rejected tokens", () => {
  it.each([
    ["a missing header", null],
    ["a non-bearer header", "Basic abc"],
    ["a malformed token", "Bearer mt_nope"],
    ["a token without the prefix", `Bearer ${"a".repeat(64)}.${"b".repeat(43)}`],
  ])("returns 401 for %s", async (_name, header) => {
    expect((await send("/v1/me", { headers: header === null ? {} : { authorization: header } })).status).toBe(401);
  });

  it("returns 401 for a wrong secret on a real user, an unknown user and a secret of another user", async () => {
    const [alice, bob] = [await signIn(), await signIn()];
    expect(await status(`${alice.split(".")[0]}.${someSecret}`)).toBe(401);
    expect(await status(`mt_${"0".repeat(USER_KEY_HEX_LENGTH)}.${someSecret}`)).toBe(401);
    expect(await status(`${alice.split(".")[0]}.${bob.split(".")[1]}`)).toBe(401);
  });
});

describe("POST /v1/session", () => {
  it("opens a session for the code and the verifier of its challenge, once", async () => {
    const signedIn = await signInCode();
    const opened = await openSession(signedIn);
    expect(opened.status).toBe(200);
    expect(await status((await opened.json<{ session: string }>()).session)).toBe(200);
    expect((await openSession(signedIn)).status).toBe(401);
  });

  it("refuses a missing or wrong verifier with 400 and leaves the code usable", async () => {
    const signedIn = await signInCode();
    const other = await signInCode();
    expect((await openSession({ code: signedIn.code })).status).toBe(400);
    const wrong = await openSession({ code: signedIn.code, verifier: other.verifier });
    expect(wrong.status).toBe(400);
    expect(await wrong.json()).toEqual({ error: "verifier does not match" });
    expect((await openSession(signedIn)).status).toBe(200);
  });
});

describe("DELETE /v1/session", () => {
  it("ends the calling session and leaves the user's other sessions working", async () => {
    const [first = "", second = ""] = await sessionsOfOneUser(2);
    expect((await signOut(first)).status).toBe(204);
    expect(await status(first)).toBe(401);
    expect(await status(second)).toBe(200);
  });

  it("answers 401 for a missing or ended session", async () => {
    const session = await signIn();
    expect((await signOut(null)).status).toBe(401);
    expect((await signOut(session)).status).toBe(204);
    expect((await signOut(session)).status).toBe(401);
  });
});

describe("DELETE /v1/sessions", () => {
  it("ends every session of the user and leaves other users alone", async () => {
    const [first = "", second = ""] = await sessionsOfOneUser(2);
    const other = await signIn();
    expect((await signOut(first, "/v1/sessions")).status).toBe(204);
    expect(await status(first)).toBe(401);
    expect(await status(second)).toBe(401);
    expect(await status(other)).toBe(200);
  });
});

describe("session expiry", () => {
  it("refuses and forgets a session unused for 90 days", async () => {
    const session = await signIn();
    await expireOldest(session);
    expect(await status(session)).toBe(401);
    expect(await lastUses(session)).toEqual([]);
  });

  it("accepts a session used 89 days ago and counts the call as a use", async () => {
    const session = await signIn();
    await execIn(session, "UPDATE sessions SET last_used_at = ?", Date.now() - (SESSION_IDLE_DAYS - 1) * DAY_MS);
    expect(await status(session)).toBe(200);
    const [lastUse = 0] = await lastUses(session);
    expect(lastUse).toBeGreaterThan(Date.now() - MINUTE_MS);
  });

  it("writes the last use at most once a day", async () => {
    const session = await signIn();
    const recent = Date.now() - 2 * HOUR_MS;
    await execIn(session, "UPDATE sessions SET last_used_at = ?", recent);
    expect(await status(session)).toBe(200);
    expect(await lastUses(session)).toEqual([recent]);
  });

  it("deletes expired sessions in the daily cleanup", async () => {
    const [stale = "", fresh = ""] = await sessionsOfOneUser(2);
    await expireOldest(stale);
    await runDailyCleanup(stale);
    expect(await status(fresh)).toBe(200);
    expect(await lastUses(fresh)).toHaveLength(1);
  });
});

describe("open sockets of ended sessions", () => {
  const endings: [string, (session: string) => Promise<unknown>][] = [
    ["sign-out", (session) => signOut(session)],
    ["sign-out everywhere", (session) => signOut(session, "/v1/sessions")],
    [
      "90 days without use",
      async (session) => {
        await expireOldest(session);
        await status(session);
      },
    ],
    [
      "the daily cleanup",
      async (session) => {
        await expireOldest(session);
        await runDailyCleanup(session);
      },
    ],
  ];

  it.each(endings)("stops sending to the socket of a session ended by %s", async (_name, end) => {
    const subject = crypto.randomUUID();
    const ended = await signIn({ subject });
    const endedSocket = await connectGreeted(ended);
    await end(ended);
    const writer = await signIn({ subject });
    const writerSocket = await connectGreeted(writer);
    expect((await postPatches(writer, [todo("p-1", { title: "one" })])).status).toBe(200);
    expect(await writerSocket.next()).toMatchObject({ type: "records" });
    await expectSilence(endedSocket);
    writerSocket.close();
  });
});

describe("requests for users that do not exist", () => {
  function strangerKey(): string {
    return Array.from(crypto.getRandomValues(new Uint8Array(USER_KEY_HEX_LENGTH / 2)), (byte) => byte.toString(16).padStart(2, "0")).join("");
  }

  function leftovers(userKey: string) {
    return runInDurableObject(env.USER.getByName(userKey), async (_instance, state) => ({
      tables: state.storage.sql.exec<{ name: string }>("SELECT name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' AND name NOT LIKE '_cf_%'").toArray().map((row) => row.name),
      alarm: await state.storage.getAlarm(),
    }));
  }

  const nothing = { tables: [], alarm: null };

  it.each([
    ["a signed-in request", (userKey: string) => send("/v1/me", { headers: bearer(`mt_${userKey}.${someSecret}`) })],
    ["a socket upgrade", (userKey: string) => send("/v1/socket", { headers: { upgrade: "websocket", ...bearer(`mt_${userKey}.${someSecret}`) } })],
    ["a link ticket", (userKey: string) => send(`/v1/oauth/github/start?${new URLSearchParams({ intent: "link", ticket: `${userKey}.${someSecret}`, return: "http://127.0.0.1:9999/cb" })}`)],
    ["a sign-in code", (userKey: string) => openSession({ code: `${userKey}.${someSecret}`, verifier: someSecret })],
  ])("refuses %s with 401 and creates no storage and no alarm", async (_name, request) => {
    const userKey = strangerKey();
    expect((await request(userKey)).status).toBe(401);
    expect(await leftovers(userKey)).toEqual(nothing);
  });

  it("keeps the storage of a real user", async () => {
    const session = await signIn();
    const userKey = userKeyOf(session);
    expect(await status(`mt_${userKey}.${someSecret}`)).toBe(401);
    const state = await leftovers(userKey);
    expect(state.tables).toContain("user");
    expect(state.alarm).not.toBeNull();
    expect(await status(session)).toBe(200);
  });
});

