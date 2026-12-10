import { env, exports } from "cloudflare:workers";
import { runInDurableObject } from "cloudflare:test";
import { describe, expect, it } from "vitest";
import { authed } from "./support";

const ORIGIN = "https://moneta.test";
const MB = 1024 * 1024;

let counter = 0;

async function signIn(): Promise<string> {
  counter += 1;
  const response = await exports.default.fetch(`${ORIGIN}/v1/dev/session`, { method: "POST", body: JSON.stringify({ identity: `dev:hardening-${counter}` }) });
  return ((await response.json()) as { session: string }).session;
}

function inUserObject<T>(session: string, run: (sql: SqlStorage) => T): Promise<T> {
  const userKey = (session.split(".")[0] ?? "").slice("mt_".length);
  return runInDurableObject(env.USER.getByName(userKey), (_instance, state) => run(state.storage.sql));
}

const padded = (bytes: number) => JSON.stringify({ pad: "x".repeat(bytes) });

function post(path: string, body: BodyInit, session?: string): Promise<Response> {
  const headers = session === undefined ? {} : { authorization: `Bearer ${session}` };
  return exports.default.fetch(`${ORIGIN}${path}`, { method: "POST", body, headers });
}

function stream(text: string): ReadableStream<Uint8Array> {
  const bytes = new TextEncoder().encode(text);
  return new ReadableStream({
    start(controller) {
      controller.enqueue(bytes.slice(0, bytes.length / 2));
      controller.enqueue(bytes.slice(bytes.length / 2));
      controller.close();
    },
  });
}

describe("request body limits", () => {
  it.each([
    ["/v1/dev/session", false],
    ["/v1/dev/accounts", true],
    ["/v1/devices", true],
    ["/v1/oauth/github/link-ticket", true],
    [`/v1/accounts/${"a".repeat(32)}/watch`, true],
    ["/v1/records/patches", true],
    ["/v1/hooks/graph", false],
    ["/v1/session", false],
  ])("refuses a body above the limit on %s (signed in: %s)", async (path, signedIn) => {
    const session = signedIn ? await signIn() : undefined;
    const body = path === "/v1/records/patches" ? padded(4 * MB) : padded(MB);
    expect((await post(path, body, session)).status).toBe(413);
  });

  it("allows a body between 1 MB and 4 MB for record patches", async () => {
    const session = await signIn();
    const patches = Array.from({ length: 100 }, (_, index) => ({ patchId: `big-${index}`, kind: "todo", id: `big-${index}`, set: { notes: "x".repeat(15000) } }));
    const body = JSON.stringify({ patches });
    expect(body.length).toBeGreaterThan(MB);
    expect((await post("/v1/records/patches", body, session)).status).toBe(200);
  });

  it("refuses a body above the limit that arrives with no content-length", async () => {
    const response = await exports.default.fetch(`${ORIGIN}/v1/dev/session`, { method: "POST", body: stream(padded(2 * MB)) });
    expect(response.status).toBe(413);
  });

  it("reads a small body that arrives with no content-length", async () => {
    const response = await exports.default.fetch(`${ORIGIN}/v1/dev/session`, { method: "POST", body: stream(JSON.stringify({ identity: "dev:chunked" })) });
    expect(response.status).toBe(200);
  });
});

describe("body reads", () => {
  it.each(["/v1/records/patches", "/v1/devices", "/v1/dev/accounts", "/v1/oauth/github/link-ticket"])("checks the session before it reads the body on %s", async (path) => {
    expect((await post(path, padded(4 * MB))).status).toBe(401);
  });
});

describe("devices", () => {
  const registration = (token: string, bundleId = "com.pd494.moneta") => ({ token, platform: "ios", environment: "sandbox", bundleId });
  const tokenOf = (index: number) => index.toString(16).padStart(32, "0");

  it("refuses an eleventh device and still updates a known one", async () => {
    const session = await signIn();
    for (let index = 0; index < 10; index += 1) expect((await authed(session, "/v1/devices", "POST", registration(tokenOf(index)))).status).toBe(200);
    expect((await authed(session, "/v1/devices", "POST", registration(tokenOf(10)))).status).toBe(409);
    expect((await authed(session, "/v1/devices", "POST", { ...registration(tokenOf(3)), environment: "production" })).status).toBe(200);
    const devices = ((await (await authed(session, "/v1/devices")).json()) as { devices: unknown[] }).devices;
    expect(devices).toHaveLength(10);
  });

  it("frees a place when a device is removed", async () => {
    const session = await signIn();
    for (let index = 0; index < 10; index += 1) await authed(session, "/v1/devices", "POST", registration(tokenOf(index)));
    expect((await authed(session, `/v1/devices/${tokenOf(0)}`, "DELETE")).status).toBe(204);
    expect((await authed(session, "/v1/devices", "POST", registration(tokenOf(10)))).status).toBe(200);
  });

  it("accepts the app bundle id and refuses any other", async () => {
    const session = await signIn();
    expect((await authed(session, "/v1/devices", "POST", registration(tokenOf(1), "com.pd494.moneta"))).status).toBe(200);
    expect((await authed(session, "/v1/devices", "POST", registration(tokenOf(2), "app.moneta.ios"))).status).toBe(400);
    expect((await authed(session, "/v1/devices", "POST", registration(tokenOf(3), "com.attacker.app"))).status).toBe(400);
  });
});

describe("the socket route", () => {
  it("does not take the session from the query string", async () => {
    const session = await signIn();
    const response = await exports.default.fetch(`${ORIGIN}/v1/socket?token=${session}`, { headers: { upgrade: "websocket" } });
    expect(response.status).toBe(401);
  });
});

describe("record limits", () => {
  const patch = (patchId: string, id: string, set: object = { title: "t" }) => ({ patchId, kind: "todo", id, set });
  const send = (session: string, patches: object[]) => authed(session, "/v1/records/patches", "POST", { patches });

  async function fullUser(): Promise<string> {
    const session = await signIn();
    await inUserObject(session, (sql) =>
      sql.exec(
        `INSERT INTO records (kind, id, body, seq, deleted_at)
         WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 50000)
         SELECT 'todo', 'bulk-' || i, '{}', 0, NULL FROM n`,
      ),
    );
    return session;
  }

  it("refuses a new record above 50,000 and still changes and deletes existing ones", async () => {
    const session = await fullUser();
    expect((await send(session, [patch("full-new", "extra")])).status).toBe(409);
    expect((await send(session, [patch("full-update", "bulk-1")])).status).toBe(200);
    expect((await send(session, [{ patchId: "full-delete", kind: "todo", id: "bulk-2", delete: true }])).status).toBe(200);
  });

  it("applies none of a batch that grows past the limit", async () => {
    const session = await fullUser();
    expect((await send(session, [patch("mixed-update", "bulk-3"), patch("mixed-new", "extra-2")])).status).toBe(409);
    const body = await inUserObject(session, (sql) => sql.exec<{ body: string }>("SELECT body FROM records WHERE id = 'bulk-3'").one().body);
    expect(body).toBe("{}");
  });

  it("keeps only the newest 10,000 applied patch ids", async () => {
    const session = await signIn();
    await inUserObject(session, (sql) =>
      sql.exec(
        `INSERT INTO applied_patches (patch_id, seq, applied_at)
         WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 10000)
         SELECT 'old-' || i, 0, 1 FROM n`,
      ),
    );
    expect((await send(session, [patch("newest", "capped")])).status).toBe(200);
    const kept = await inUserObject(session, (sql) => ({
      total: sql.exec<{ total: number }>("SELECT COUNT(*) AS total FROM applied_patches").one().total,
      oldest: sql.exec("SELECT 1 FROM applied_patches WHERE patch_id = 'old-1'").toArray().length,
      newest: sql.exec("SELECT 1 FROM applied_patches WHERE patch_id = 'newest'").toArray().length,
    }));
    expect(kept).toEqual({ total: 10000, oldest: 0, newest: 1 });
  });

  it("accepts a new record below the limit", async () => {
    const session = await signIn();
    expect((await send(session, [patch("small-new", "small")])).status).toBe(200);
  });

  it("allows ten working hour ranges a day and refuses eleven", async () => {
    const session = await signIn();
    const ranges = (count: number) => Array.from({ length: count }, (_, index) => `${String(index).padStart(2, "0")}:00-${String(index).padStart(2, "0")}:30`);
    const settings = (count: number) => ({ patchId: `hours-${count}`, kind: "settings", id: "user", set: { workingHours: { mon: ranges(count) } } });
    expect((await send(session, [settings(10)])).status).toBe(200);
    expect((await send(session, [settings(11)])).status).toBe(400);
  });
});
