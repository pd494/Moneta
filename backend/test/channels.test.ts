import { env, exports } from "cloudflare:workers";
import { runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { afterEach, describe, expect, it, vi } from "vitest";
import { RENEW_BEFORE_EXPIRY_MS, signChannelToken } from "../src/channels";
import type { ChannelId, UserKey } from "../src/protocol";

const ORIGIN = "https://moneta.test";
const HOOK = "http://localhost:8787/v1/hooks/google";
const WEEK = 7 * 24 * 60 * 60 * 1000;

interface Call {
  method: string;
  path: string;
  status: number;
}

interface Setup {
  session: string;
  userKey: string;
  accountId: string;
  accessToken: string;
}

type WatchedRow = {
  id: string;
  resource_id: string;
  target: string;
  token: string;
};

type OwnChannel = {
  id: string;
  kind: string;
  calendar: string | null;
  resource_id: string;
  expires_at: number;
};

interface Socket {
  next(): Promise<unknown>;
  queued(): unknown[];
  close(): void;
}

function routeLocalFetches(): Call[] {
  const calls: Call[] = [];
  vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
    const request = new Request(input, init);
    const response = await exports.default.fetch(request);
    calls.push({ method: request.method, path: new URL(request.url).pathname, status: response.status });
    return response;
  });
  return calls;
}

afterEach(() => vi.restoreAllMocks());

function authed(session: string, path: string, method = "GET", body?: unknown): Promise<Response> {
  return exports.default.fetch(`${ORIGIN}${path}`, {
    method,
    headers: { authorization: `Bearer ${session}` },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
}

let counter = 0;

async function setup(kind: "google" | "microsoft" = "google"): Promise<Setup> {
  counter += 1;
  const identity = `dev:channels-${counter}`;
  const signedIn = await exports.default.fetch(`${ORIGIN}/v1/dev/session`, { method: "POST", body: JSON.stringify({ identity }) });
  const { session } = (await signedIn.json()) as { session: string };
  const email = `channels-${counter}@example.com`;
  const linked = await authed(session, "/v1/dev/accounts", "POST", { kind, email, refreshToken: "refresh-1" });
  const { id: accountId } = (await linked.json()) as { id: string };
  const minted = await authed(session, `/v1/accounts/${accountId}/token`, "POST");
  const { accessToken } = (await minted.json()) as { accessToken: string };
  return { session, userKey: session.slice("mt_".length).split(".")[0] ?? "", accountId, accessToken };
}

function watch(user: Setup, calendars: string[]): Promise<Response> {
  return authed(user.session, `/v1/accounts/${user.accountId}/watch`, "POST", { calendars });
}

function fake(user: Setup, method: string, path: string, body?: unknown): Promise<Response> {
  return exports.default.fetch(`${ORIGIN}/fake/google/calendar/v3${path}`, {
    method,
    headers: { authorization: `Bearer ${user.accessToken}` },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
}

const ownChannels = (user: Setup) =>
  runInDurableObject(env.USER.getByName(user.userKey), (_instance, state) =>
    state.storage.sql.exec<OwnChannel>("SELECT id, kind, calendar, resource_id, expires_at FROM channels ORDER BY kind, calendar").toArray(),
  );

const fakeChannels = (user: Setup) =>
  runInDurableObject(env.FAKE_PROVIDER!.getByName(user.accessToken), (_instance, state) =>
    state.storage.sql.exec<WatchedRow>("SELECT id, resource_id, target, token FROM channels ORDER BY target").toArray(),
  );

const renewalJobs = (user: Setup) =>
  runInDurableObject(env.USER.getByName(user.userKey), (_instance, state) =>
    state.storage.sql.exec<{ id: string; run_at: number; attempts: number }>("SELECT id, run_at, attempts FROM jobs WHERE kind = 'renewChannel' ORDER BY id").toArray(),
  );

function makeJobDue(user: Setup, channelId: string): Promise<void> {
  return runInDurableObject(env.USER.getByName(user.userKey), (_instance, state) => {
    state.storage.sql.exec("UPDATE jobs SET run_at = 1 WHERE id = ?", `renewChannel:${channelId}`);
  });
}

function postHook(headers: Record<string, string>): Promise<Response> {
  return exports.default.fetch(`${ORIGIN}/v1/hooks/google`, { method: "POST", headers });
}

function hookHeaders(channel: { id: string; resource_id: string; token: string }, state: "sync" | "exists"): Record<string, string> {
  return {
    "x-goog-channel-id": channel.id,
    "x-goog-channel-token": channel.token,
    "x-goog-resource-id": channel.resource_id,
    "x-goog-resource-state": state,
  };
}

async function openSocket(user: Setup): Promise<Socket> {
  const response = await exports.default.fetch(`${ORIGIN}/v1/socket`, { headers: { upgrade: "websocket", authorization: `Bearer ${user.session}` } });
  const socket = response.webSocket;
  if (socket === null) throw new Error(`upgrade failed with status ${response.status}`);
  const received: unknown[] = [];
  const waiting: ((message: unknown) => void)[] = [];
  socket.addEventListener("message", (event) => {
    const message: unknown = JSON.parse(String(event.data));
    const waiter = waiting.shift();
    if (waiter === undefined) received.push(message);
    else waiter(message);
  });
  socket.accept();
  const connection: Socket = {
    next: () => {
      const message = received.shift();
      return message === undefined ? new Promise((resolve) => waiting.push(resolve)) : Promise.resolve(message);
    },
    queued: () => [...received],
    close: () => socket.close(1000),
  };
  expect(await connection.next()).toMatchObject({ type: "hello" });
  return connection;
}

async function expectSilence(socket: Socket): Promise<void> {
  await new Promise((resolve) => setTimeout(resolve, 300));
  expect(socket.queued()).toEqual([]);
}

async function primaryId(user: Setup): Promise<string> {
  const calendar = (await (await fake(user, "GET", "/calendars/primary")).json()) as { id: string };
  return calendar.id;
}

async function watched(calendars = ["primary"]): Promise<Setup> {
  const user = await setup();
  expect((await watch(user, calendars)).status).toBe(200);
  return user;
}

describe("POST /v1/accounts/:id/watch", () => {
  it("creates a calendarList channel and one events channel per calendar at the provider", async () => {
    routeLocalFetches();
    const user = await setup();
    const response = await watch(user, ["primary"]);
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ calendars: ["primary"] });

    const own = await ownChannels(user);
    expect(own.map((channel) => [channel.kind, channel.calendar])).toEqual([
      ["events", "primary"],
      ["list", null],
    ]);
    const remote = await fakeChannels(user);
    expect(remote.map((channel) => channel.target)).toEqual([`events:${await primaryId(user)}`, "list"]);
    expect(new Set(remote.map((channel) => channel.id))).toEqual(new Set(own.map((channel) => channel.id)));
    for (const channel of remote) expect(channel.token.startsWith(`${user.userKey}.`)).toBe(true);
    for (const channel of own) expect(channel.expires_at).toBeGreaterThan(Date.now() + WEEK - 60_000);
    expect((await renewalJobs(user)).map((job) => job.run_at).sort()).toEqual(own.map((channel) => channel.expires_at - RENEW_BEFORE_EXPIRY_MS).sort());
  });

  it("is idempotent and keeps the channels it already has", async () => {
    routeLocalFetches();
    const user = await watched();
    const first = await ownChannels(user);
    expect((await watch(user, ["primary"])).status).toBe(200);
    expect(await ownChannels(user)).toEqual(first);
    expect(await fakeChannels(user)).toHaveLength(2);
    expect(await renewalJobs(user)).toHaveLength(2);
  });

  it("stops the events channel of a calendar that is no longer listed", async () => {
    routeLocalFetches();
    const user = await setup();
    const created = (await (await fake(user, "POST", "/calendars", { summary: "Team" })).json()) as { id: string };
    await watch(user, ["primary", created.id]);
    expect(await fakeChannels(user)).toHaveLength(3);

    await watch(user, ["primary"]);
    expect((await fakeChannels(user)).map((channel) => channel.target)).toEqual([`events:${await primaryId(user)}`, "list"]);
    expect(await ownChannels(user)).toHaveLength(2);
  });

  it("rejects bad requests with clear statuses", async () => {
    routeLocalFetches();
    const user = await setup();
    const microsoft = await setup("microsoft");
    expect((await watch(microsoft, [])).status).toBe(400);
    expect((await authed(user.session, `/v1/accounts/${"0".repeat(32)}/watch`, "POST", { calendars: [] })).status).toBe(404);
    expect((await authed(user.session, `/v1/accounts/${user.accountId}/watch`, "POST", { calendars: "primary" })).status).toBe(400);
    expect((await exports.default.fetch(`${ORIGIN}/v1/accounts/${user.accountId}/watch`, { method: "POST", body: "{}" })).status).toBe(401);
    expect(await ownChannels(user)).toEqual([]);
  });

  it("answers 502 and creates no channel row when the provider refuses, then succeeds on retry", async () => {
    routeLocalFetches();
    const user = await setup();
    await exports.default.fetch(`${ORIGIN}/fake/google/_control/fail-next`, {
      method: "POST",
      headers: { authorization: `Bearer ${user.accessToken}` },
      body: JSON.stringify({ status: 503 }),
    });
    expect((await watch(user, ["primary"])).status).toBe(502);
    expect(await ownChannels(user)).toEqual([]);
    expect((await watch(user, ["primary"])).status).toBe(200);
    expect(await ownChannels(user)).toHaveLength(2);
  });
});

describe("POST /v1/hooks/google", () => {
  it("broadcasts calendarsDirty for the calendar when the provider pings a watched events channel", async () => {
    const calls = routeLocalFetches();
    const user = await watched();
    const socket = await openSocket(user);

    const inserted = await fake(user, "POST", "/calendars/primary/events", {
      id: "pingevent1",
      summary: "Lunch",
      start: { dateTime: "2026-12-14T09:00:00Z" },
      end: { dateTime: "2026-12-14T10:00:00Z" },
    });
    expect(inserted.status).toBe(200);

    expect(await socket.next()).toEqual({ type: "calendarsDirty", accountId: user.accountId, calendars: ["primary"] });
    expect(calls.some((call) => call.path === "/v1/hooks/google" && call.status === 200)).toBe(true);
    socket.close();
  });

  it("broadcasts calendarsDirty with list when the calendar list changes", async () => {
    routeLocalFetches();
    const user = await watched();
    const socket = await openSocket(user);
    await fake(user, "POST", "/calendars", { summary: "Another" });
    expect(await socket.next()).toEqual({ type: "calendarsDirty", accountId: user.accountId, calendars: "list" });
    socket.close();
  });

  it("answers 200 and stays silent for the sync message", async () => {
    routeLocalFetches();
    const user = await watched();
    const [channel] = await fakeChannels(user);
    const socket = await openSocket(user);

    expect((await postHook(hookHeaders(channel!, "sync"))).status).toBe(200);
    await expectSilence(socket);
    expect((await postHook(hookHeaders(channel!, "exists"))).status).toBe(200);
    expect(await socket.next()).toMatchObject({ type: "calendarsDirty" });
    socket.close();
  });

  it("answers 404 and stays silent for bad tokens and unknown channels", async () => {
    routeLocalFetches();
    const user = await watched();
    const [channel] = await fakeChannels(user);
    const socket = await openSocket(user);
    const valid = hookHeaders(channel!, "exists");
    const forgedMac = `${user.userKey}.${"0".repeat(64)}`;
    const unknownId = crypto.randomUUID();
    const signedForUnknown = await signChannelToken(env.ROUTING_KEY, user.userKey as UserKey, unknownId as ChannelId);

    const attempts: Record<string, string>[] = [
      {},
      { ...valid, "x-goog-channel-token": "garbage" },
      { ...valid, "x-goog-channel-token": forgedMac },
      { ...valid, "x-goog-channel-id": unknownId },
      { ...valid, "x-goog-channel-id": unknownId, "x-goog-channel-token": signedForUnknown },
    ];
    for (const headers of attempts) expect((await postHook(headers)).status).toBe(404);
    await expectSilence(socket);
    socket.close();
  });
});

describe("channel renewal", () => {
  it("creates the new channel first, then stops the old one", async () => {
    const calls = routeLocalFetches();
    const user = await watched();
    const before = await ownChannels(user);
    const old = before.find((channel) => channel.kind === "events")!;
    const oldToken = (await fakeChannels(user)).find((channel) => channel.id === old.id)!;
    await makeJobDue(user, old.id);
    const start = calls.length;

    expect(await runDurableObjectAlarm(env.USER.getByName(user.userKey))).toBe(true);

    const renewal = calls.slice(start).filter((call) => call.path.endsWith("/events/watch") || call.path.endsWith("/channels/stop"));
    expect(renewal.map((call) => (call.path.endsWith("/channels/stop") ? "stop" : "watch"))).toEqual(["watch", "stop"]);
    expect(renewal.map((call) => call.status)).toEqual([200, 204]);

    const after = await ownChannels(user);
    const renewed = after.find((channel) => channel.kind === "events")!;
    expect(renewed.id).not.toBe(old.id);
    expect(after.find((channel) => channel.kind === "list")).toEqual(before.find((channel) => channel.kind === "list"));
    expect((await fakeChannels(user)).map((channel) => channel.id).sort()).toEqual(after.map((channel) => channel.id).sort());
    expect((await postHook(hookHeaders(oldToken, "exists"))).status).toBe(404);

    const jobs = await renewalJobs(user);
    expect(jobs.map((job) => job.id)).toContain(`renewChannel:${renewed.id}`);
    expect(jobs.map((job) => job.id)).not.toContain(`renewChannel:${old.id}`);
    const nextRenewal = jobs.find((job) => job.id === `renewChannel:${renewed.id}`)!;
    expect(nextRenewal.run_at).toBe(renewed.expires_at - RENEW_BEFORE_EXPIRY_MS);
  });

  it("keeps the old channel and retries later when the provider fails", async () => {
    routeLocalFetches();
    vi.spyOn(console, "error").mockImplementation(() => undefined);
    const user = await watched();
    const before = await ownChannels(user);
    const target = before.find((channel) => channel.kind === "events")!;
    await makeJobDue(user, target.id);
    await exports.default.fetch(`${ORIGIN}/fake/google/_control/fail-next`, {
      method: "POST",
      headers: { authorization: `Bearer ${user.accessToken}` },
      body: JSON.stringify({ status: 503 }),
    });

    await runDurableObjectAlarm(env.USER.getByName(user.userKey));

    expect(await ownChannels(user)).toEqual(before);
    const job = (await renewalJobs(user)).find((candidate) => candidate.id === `renewChannel:${target.id}`)!;
    expect(job.attempts).toBe(1);
    expect(job.run_at).toBeGreaterThan(Date.now());

    await makeJobDue(user, target.id);
    await runDurableObjectAlarm(env.USER.getByName(user.userKey));
    expect((await ownChannels(user)).find((channel) => channel.kind === "events")?.id).not.toBe(target.id);
  });
});

describe("DELETE /v1/accounts/:id", () => {
  it("stops the account's channels at the provider and forgets them", async () => {
    routeLocalFetches();
    const user = await watched();
    const [channel] = await fakeChannels(user);
    expect(await fakeChannels(user)).toHaveLength(2);

    const removed = await authed(user.session, `/v1/accounts/${user.accountId}`, "DELETE");
    expect(removed.status).toBe(204);

    expect(await fakeChannels(user)).toEqual([]);
    expect(await ownChannels(user)).toEqual([]);
    expect((await postHook(hookHeaders(channel!, "exists"))).status).toBe(404);
    expect(((await (await authed(user.session, "/v1/me")).json()) as { accounts: unknown[] }).accounts).toEqual([]);
  });

  it("still removes an account that has no channels", async () => {
    routeLocalFetches();
    const user = await setup();
    expect((await authed(user.session, `/v1/accounts/${user.accountId}`, "DELETE")).status).toBe(204);
    expect((await authed(user.session, `/v1/accounts/${user.accountId}`, "DELETE")).status).toBe(204);
  });
});
