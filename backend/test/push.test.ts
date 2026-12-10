import { env, exports } from "cloudflare:workers";
import { runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { afterEach, describe, expect, it, vi } from "vitest";
import type { SocketMessage } from "../src/protocol";
import { PUSH_INTERVAL_MS } from "../src/push";
import { stubProviders, type Providers } from "./providers";

const ORIGIN = "https://moneta.test";
const BUNDLE_ID = "com.pd494.moneta";
const SILENT = { aps: { "content-available": 1 }, type: "resync" };

interface User {
  session: string;
  userKey: string;
}

let counter = 0;

afterEach(() => vi.restoreAllMocks());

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

const recordedPushes = (remote: Providers, token: string) => remote.pushes.filter((push) => push.token === token);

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
    state.storage.sql.exec("UPDATE devices SET last_pushed_at = 0");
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
    const remote = stubProviders();
    const user = await signIn();
    const token = await register(user);

    await announce(user);
    await announce(user);
    await runJobs(user);

    const [push, ...others] = recordedPushes(remote, token);
    expect(others).toEqual([]);
    expect(push).toMatchObject({ topic: BUNDLE_ID, priority: "5", payload: SILENT });
    expect(push?.authorization).toMatch(/^bearer [\w-]+\.[\w-]+\.[\w-]+$/);
  });

  it("sends nothing while the user has an open socket", async () => {
    const remote = stubProviders();
    const user = await signIn();
    const token = await register(user);
    const response = await exports.default.fetch(`${ORIGIN}/v1/socket`, { headers: { upgrade: "websocket", authorization: `Bearer ${user.session}` } });
    response.webSocket?.accept();

    await announce(user);
    await runJobs(user);

    expect(recordedPushes(remote, token)).toEqual([]);
    expect(await pushJobs(user)).toEqual([]);
    response.webSocket?.close(1000);
  });

  it("sends at most one push per device in 15 seconds", async () => {
    const remote = stubProviders();
    const user = await signIn();
    const token = await register(user);

    await announce(user);
    await runJobs(user);
    await announce(user, { type: "accountNeedsReauth", accountId: "a1" });
    await announce(user);
    const [pending] = await pushJobs(user);
    await runJobs(user);

    expect(pending?.run_at).toBeGreaterThan(Date.now() + PUSH_INTERVAL_MS - 5_000);
    expect(recordedPushes(remote, token)).toHaveLength(1);
    await makePushDue(user);
    await runJobs(user);
    expect(recordedPushes(remote, token)).toHaveLength(2);
  });

  it("sends one push when a change arrives while that push is in flight", async () => {
    const remote = stubProviders({ delayMs: 50 });
    const user = await signIn();
    const token = await register(user);

    await announce(user);
    const running = runJobs(user);
    await new Promise((resolve) => setTimeout(resolve, 10));
    await announce(user);
    await running;
    await runJobs(user);

    expect(recordedPushes(remote, token)).toHaveLength(1);
    const [pending] = await pushJobs(user);
    expect(pending?.run_at).toBeGreaterThan(Date.now() + PUSH_INTERVAL_MS - 5_000);
  });

  it.each([410, 400])("deletes the device when APNs answers %i", async (status) => {
    const remote = stubProviders();
    const user = await signIn();
    const token = await register(user);
    const kept = await register(user);
    remote.failNext(status, token);

    await announce(user);
    await runJobs(user);

    expect(await listDevices(user)).toMatchObject([{ token: kept }]);
  });

  it("retries later when APNs answers 503 and keeps the device", async () => {
    const remote = stubProviders();
    const user = await signIn();
    const token = await register(user);
    remote.failNext(503, token);

    await announce(user);
    await runJobs(user);
    const [retry] = await pushJobs(user);
    expect(retry).toMatchObject({ attempts: 1 });
    expect(retry?.run_at).toBeGreaterThan(Date.now());
    expect(recordedPushes(remote, token)).toEqual([]);

    await makePushDue(user);
    await runJobs(user);
    expect(recordedPushes(remote, token)).toHaveLength(1);
    expect(await listDevices(user)).toHaveLength(1);
  });
});
