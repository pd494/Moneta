import { env, exports } from "cloudflare:workers";
import { runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { afterEach, describe, expect, it, vi } from "vitest";
import type { SocketMessage } from "../src/protocol";
import { PUSH_INTERVAL_MS } from "../src/push";

const ORIGIN = "https://moneta.test";
const BUNDLE_ID = "app.moneta.ios";
const SILENT = { aps: { "content-available": 1 }, type: "resync" };

interface User {
  session: string;
  userKey: string;
}

interface RecordedPush {
  token: string;
  topic: string;
  priority: string;
  payload: unknown;
  authorization: string;
}

let counter = 0;

afterEach(() => vi.restoreAllMocks());

function routeLocalFetches(): void {
  vi.spyOn(globalThis, "fetch").mockImplementation((input, init) => exports.default.fetch(new Request(input, init)));
}

async function signIn(): Promise<User> {
  counter += 1;
  const response = await exports.default.fetch(`${ORIGIN}/v1/dev/session`, { method: "POST", body: JSON.stringify({ identity: `dev:push-${counter}` }) });
  const { session } = (await response.json()) as { session: string };
  return { session, userKey: session.slice("mt_".length).split(".")[0] ?? "" };
}

function authed(user: User, path: string, method = "GET", body?: unknown): Promise<Response> {
  return exports.default.fetch(`${ORIGIN}${path}`, {
    method,
    headers: { authorization: `Bearer ${user.session}` },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
}

const registration = (token: string, overrides: Record<string, unknown> = {}) => ({ token, platform: "ios", environment: "sandbox", bundleId: BUNDLE_ID, ...overrides });

async function register(user: User): Promise<string> {
  counter += 1;
  const token = `${counter.toString(16).padStart(8, "0")}${crypto.randomUUID().replaceAll("-", "")}`;
  expect((await authed(user, "/v1/devices", "POST", registration(token))).status).toBe(200);
  return token;
}

async function listDevices(user: User): Promise<unknown[]> {
  return ((await (await authed(user, "/v1/devices")).json()) as { devices: unknown[] }).devices;
}

async function recordedPushes(token: string): Promise<RecordedPush[]> {
  const response = await exports.default.fetch(`${ORIGIN}/fake/apns/_control/pushes`);
  return ((await response.json()) as { pushes: RecordedPush[] }).pushes.filter((push) => push.token === token);
}

function failNext(token: string, status: number): Promise<Response> {
  return exports.default.fetch(`${ORIGIN}/fake/apns/_control/fail`, { method: "POST", body: JSON.stringify({ token, status }) });
}

function announce(user: User, message: object = { type: "resync" }): Promise<void> {
  return env.USER.getByName(user.userKey).broadcast(message as SocketMessage);
}

const runJobs = (user: User) => runDurableObjectAlarm(env.USER.getByName(user.userKey));

const pushJobs = (user: User) =>
  runInDurableObject(env.USER.getByName(user.userKey), (_instance, state) =>
    state.storage.sql.exec<{ run_at: number; attempts: number }>("SELECT run_at, attempts FROM jobs WHERE kind = 'pushDevice'").toArray(),
  );

const makePushDue = (user: User) =>
  runInDurableObject(env.USER.getByName(user.userKey), (_instance, state) => {
    state.storage.sql.exec("UPDATE jobs SET run_at = 1 WHERE kind = 'pushDevice'");
  });

describe("device registration", () => {
  it("registers a device, lists it and rejects malformed registrations", async () => {
    const user = await signIn();
    const token = await register(user);

    expect(await listDevices(user)).toEqual([{ token, platform: "ios", environment: "sandbox", bundleId: BUNDLE_ID }]);
    for (const bad of [{ token: "nothex" }, { platform: "tvos" }, { environment: "beta" }, { bundleId: "no spaces" }]) {
      expect((await authed(user, "/v1/devices", "POST", registration(token, bad))).status).toBe(400);
    }
    expect((await exports.default.fetch(`${ORIGIN}/v1/devices`)).status).toBe(401);
  });

  it("keeps one device when the same token registers again and takes the new details", async () => {
    const user = await signIn();
    const token = await register(user);
    await authed(user, "/v1/devices", "POST", registration(token.toUpperCase(), { platform: "macos", environment: "production" }));

    expect(await listDevices(user)).toEqual([{ token, platform: "macos", environment: "production", bundleId: BUNDLE_ID }]);
  });

  it("deletes a device and treats a second delete as success", async () => {
    const user = await signIn();
    const token = await register(user);

    expect((await authed(user, `/v1/devices/${token}`, "DELETE")).status).toBe(204);
    expect((await authed(user, `/v1/devices/${token}`, "DELETE")).status).toBe(204);
    expect(await listDevices(user)).toEqual([]);
  });
});

describe("background pushes", () => {
  it("sends one background push without event data when a broadcast finds no open socket", async () => {
    routeLocalFetches();
    const user = await signIn();
    const token = await register(user);

    await announce(user);
    await announce(user);
    await runJobs(user);

    const [push, ...others] = await recordedPushes(token);
    expect(others).toEqual([]);
    expect(push).toMatchObject({ topic: BUNDLE_ID, priority: "5", payload: SILENT });
    expect(push?.authorization).toMatch(/^bearer [\w-]+\.[\w-]+\.[\w-]+$/);
  });

  it("sends nothing while the user has an open socket", async () => {
    routeLocalFetches();
    const user = await signIn();
    const token = await register(user);
    const response = await exports.default.fetch(`${ORIGIN}/v1/socket`, { headers: { upgrade: "websocket", authorization: `Bearer ${user.session}` } });
    response.webSocket?.accept();

    await announce(user);
    await runJobs(user);

    expect(await recordedPushes(token)).toEqual([]);
    expect(await pushJobs(user)).toEqual([]);
    response.webSocket?.close(1000);
  });

  it("sends at most one push per device in 15 seconds", async () => {
    routeLocalFetches();
    const user = await signIn();
    const token = await register(user);

    await announce(user);
    await runJobs(user);
    await announce(user, { type: "accountNeedsReauth", accountId: "a1" });
    await announce(user);
    const [pending] = await pushJobs(user);
    await runJobs(user);

    expect(pending?.run_at).toBeGreaterThan(Date.now() + PUSH_INTERVAL_MS - 5_000);
    expect(await recordedPushes(token)).toHaveLength(1);
    await makePushDue(user);
    await runJobs(user);
    expect(await recordedPushes(token)).toHaveLength(2);
  });

  it.each([410, 400])("deletes the device when APNs answers %i", async (status) => {
    routeLocalFetches();
    const user = await signIn();
    const token = await register(user);
    const kept = await register(user);
    await failNext(token, status);

    await announce(user);
    await runJobs(user);

    expect(await listDevices(user)).toMatchObject([{ token: kept }]);
  });

  it("retries later when APNs answers 503 and keeps the device", async () => {
    routeLocalFetches();
    const user = await signIn();
    const token = await register(user);
    await failNext(token, 503);

    await announce(user);
    await runJobs(user);
    const [retry] = await pushJobs(user);
    expect(retry).toMatchObject({ attempts: 1 });
    expect(retry?.run_at).toBeGreaterThan(Date.now());
    expect(await recordedPushes(token)).toEqual([]);

    await makePushDue(user);
    await runJobs(user);
    expect(await recordedPushes(token)).toHaveLength(1);
    expect(await listDevices(user)).toHaveLength(1);
  });
});
