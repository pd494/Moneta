import { env, exports } from "cloudflare:workers";
import { runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { afterEach, describe, expect, it, vi } from "vitest";
import { RENEW_BEFORE_EXPIRY_MS } from "../src/channels";
import { signClientState, SUBSCRIPTION_TTL_MS } from "../src/graph-subscriptions";
import type { UserKey } from "../src/protocol";
import {
  ORIGIN,
  authed,
  defaultCalendarId,
  expectSilence,
  fakeSubscriptions,
  graph,
  openSocket,
  routeLocalFetches,
  signInMicrosoft,
  type Microsoft,
} from "./graph-support";

afterEach(() => vi.restoreAllMocks());

const SUBSCRIPTION_LIMIT_MS = 4230 * 60 * 1000;

type OwnSubscription = { id: string; account_id: string; calendar: string; expires_at: number };

const ownSubscriptions = (user: Microsoft) =>
  runInDurableObject(env.USER.getByName(user.userKey), (_instance, state) =>
    state.storage.sql.exec<OwnSubscription>("SELECT id, account_id, calendar, expires_at FROM graph_subscriptions ORDER BY calendar").toArray(),
  );

const renewalJobs = (user: Microsoft) =>
  runInDurableObject(env.USER.getByName(user.userKey), (_instance, state) =>
    state.storage.sql.exec<{ id: string; run_at: number }>("SELECT id, run_at FROM jobs WHERE kind = 'renewSubscription' ORDER BY id").toArray(),
  );

function makeJobDue(user: Microsoft, subscriptionId: string): Promise<void> {
  return runInDurableObject(env.USER.getByName(user.userKey), (_instance, state) => {
    state.storage.sql.exec("UPDATE jobs SET run_at = 1 WHERE id = ?", `renewSubscription:${subscriptionId}`);
  });
}

function watch(user: Microsoft, calendars: string[]): Promise<Response> {
  return authed(user.session, `/v1/accounts/${user.accountId}/watch`, "POST", { calendars });
}

function postHook(body: unknown): Promise<Response> {
  return exports.default.fetch(`${ORIGIN}/v1/hooks/graph`, { method: "POST", body: JSON.stringify(body) });
}

async function notification(user: Microsoft, subscriptionId: string, lifecycleEvent?: string): Promise<Record<string, unknown>> {
  return {
    subscriptionId,
    clientState: await signClientState(env.ROUTING_KEY, user.userKey as UserKey),
    changeType: "updated",
    ...(lifecycleEvent === undefined ? {} : { lifecycleEvent }),
  };
}

async function watched(): Promise<{ user: Microsoft; calendar: string; subscriptionId: string }> {
  const user = await signInMicrosoft();
  const calendar = await defaultCalendarId(user.accessToken);
  expect((await watch(user, [calendar])).status).toBe(200);
  const [own] = await ownSubscriptions(user);
  return { user, calendar, subscriptionId: own!.id };
}

const event = (subject: string) => ({
  subject,
  start: { dateTime: "2026-12-14T09:00:00", timeZone: "UTC" },
  end: { dateTime: "2026-12-14T10:00:00", timeZone: "UTC" },
});

describe("POST /v1/hooks/graph validation handshake", () => {
  it("echoes the validation token as text/plain with status 200", async () => {
    const response = await exports.default.fetch(`${ORIGIN}/v1/hooks/graph?validationToken=${encodeURIComponent("Validation: token 1/2")}`, { method: "POST" });
    expect(response.status).toBe(200);
    expect(response.headers.get("content-type")).toContain("text/plain");
    expect(await response.text()).toBe("Validation: token 1/2");
  });
});

describe("POST /v1/accounts/:id/watch for a Microsoft account", () => {
  it("creates one validated subscription per calendar under the Graph limit and schedules its renewal", async () => {
    const calls = routeLocalFetches();
    const user = await signInMicrosoft();
    const calendar = await defaultCalendarId(user.accessToken);
    const team = (await graph(user.accessToken, "POST", "/me/calendars", { name: "Team" })).body["id"] as string;
    const before = Date.now();
    const response = await watch(user, [calendar, team]);
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ calendars: [calendar, team] });

    const own = await ownSubscriptions(user);
    expect(own.map((row) => row.calendar).sort()).toEqual([calendar, team].sort());
    const remote = await fakeSubscriptions(user.accessToken);
    expect(remote.map((row) => row.id).sort()).toEqual(own.map((row) => row.id).sort());
    for (const row of remote) {
      const body = JSON.parse(row.body) as Record<string, unknown>;
      expect(body["resource"]).toBe(`me/calendars/${row.calendar_id}/events`);
      expect(body["changeType"]).toBe("created,updated,deleted");
      expect(String(body["clientState"]).startsWith(`${user.userKey}.`)).toBe(true);
      expect(String(body["clientState"]).length).toBeLessThanOrEqual(128);
      expect(row.expires_at).toBeLessThan(before + SUBSCRIPTION_LIMIT_MS);
      expect(row.expires_at).toBeGreaterThan(before + SUBSCRIPTION_TTL_MS - 60_000);
    }
    expect(calls.filter((call) => call.path === "/v1/hooks/graph" && call.status === 200)).toHaveLength(2);
    expect((await renewalJobs(user)).map((job) => job.run_at).sort()).toEqual(own.map((row) => row.expires_at - RENEW_BEFORE_EXPIRY_MS).sort());
  });

  it("is idempotent", async () => {
    routeLocalFetches();
    const { user, calendar } = await watched();
    const first = await ownSubscriptions(user);
    expect((await watch(user, [calendar])).status).toBe(200);
    expect(await ownSubscriptions(user)).toEqual(first);
    expect(await fakeSubscriptions(user.accessToken)).toHaveLength(1);
    expect(await renewalJobs(user)).toHaveLength(1);
  });

  it("deletes the subscription of a calendar that is no longer listed", async () => {
    routeLocalFetches();
    const user = await signInMicrosoft();
    const calendar = await defaultCalendarId(user.accessToken);
    const team = (await graph(user.accessToken, "POST", "/me/calendars", { name: "Team" })).body["id"] as string;
    await watch(user, [calendar, team]);
    expect(await fakeSubscriptions(user.accessToken)).toHaveLength(2);

    await watch(user, [calendar]);
    expect((await fakeSubscriptions(user.accessToken)).map((row) => row.calendar_id)).toEqual([calendar]);
    expect((await ownSubscriptions(user)).map((row) => row.calendar)).toEqual([calendar]);
  });

  it("answers 502 and keeps no row when the provider cannot validate", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      const request = new Request(input, init);
      return new URL(request.url).pathname === "/v1/hooks/graph" ? new Response("no", { status: 500 }) : exports.default.fetch(request);
    });
    const user = await signInMicrosoft();
    expect((await watch(user, [await defaultCalendarId(user.accessToken)])).status).toBe(502);
    expect(await ownSubscriptions(user)).toEqual([]);
  });
});

describe("POST /v1/hooks/graph notifications", () => {
  it("broadcasts calendarsDirty with the calendar id when an event changes at the provider", async () => {
    const calls = routeLocalFetches();
    const { user, calendar } = await watched();
    const socket = await openSocket(user.session);

    const created = await graph(user.accessToken, "POST", `/me/calendars/${calendar}/events`, event("Lunch"));
    expect(created.status).toBe(201);

    expect(await socket.next()).toEqual({ type: "calendarsDirty", accountId: user.accountId, calendars: [calendar] });
    await vi.waitFor(() => expect(calls.some((call) => call.path === "/v1/hooks/graph" && call.status === 202)).toBe(true));
    await graph(user.accessToken, "PATCH", `/me/events/${created.body["id"]}`, { subject: "Brunch" });
    expect(await socket.next()).toMatchObject({ type: "calendarsDirty", calendars: [calendar] });
    socket.close();
  });

  it("groups a batch by account and carries no event data", async () => {
    routeLocalFetches();
    const { user, calendar, subscriptionId } = await watched();
    const socket = await openSocket(user.session);
    const same = await notification(user, subscriptionId);
    expect((await postHook({ value: [same, same] })).status).toBe(202);
    expect(await socket.next()).toEqual({ type: "calendarsDirty", accountId: user.accountId, calendars: [calendar] });
    await expectSilence(socket);
    socket.close();
  });

  it("rejects a forged or malformed clientState and stays silent", async () => {
    routeLocalFetches();
    const { user, subscriptionId } = await watched();
    const socket = await openSocket(user.session);
    const genuine = await notification(user, subscriptionId);
    const forgedMac = `${user.userKey}.${"0".repeat(32)}`;

    for (const clientState of [forgedMac, "garbage", `${"f".repeat(64)}.${"0".repeat(32)}`, ""]) {
      expect((await postHook({ value: [{ ...genuine, clientState }] })).status).toBe(401);
    }
    expect((await postHook({ value: "nope" })).status).toBe(400);
    expect((await exports.default.fetch(`${ORIGIN}/v1/hooks/graph`, { method: "POST", body: "not json" })).status).toBe(400);
    await expectSilence(socket);
    socket.close();
  });

  it("accepts and ignores a genuine notification for an unknown subscription", async () => {
    routeLocalFetches();
    const { user } = await watched();
    const socket = await openSocket(user.session);
    expect((await postHook({ value: [await notification(user, crypto.randomUUID())] })).status).toBe(202);
    await expectSilence(socket);
    socket.close();
  });
});

describe("subscription renewal", () => {
  it("renews with PATCH through the jobs alarm and schedules the next renewal", async () => {
    const calls = routeLocalFetches();
    const { user, subscriptionId } = await watched();
    const soon = Date.now() + RENEW_BEFORE_EXPIRY_MS - 1;
    await runInDurableObject(env.USER.getByName(user.userKey), (_instance, state) => {
      state.storage.sql.exec("UPDATE graph_subscriptions SET expires_at = ?", soon);
    });
    await makeJobDue(user, subscriptionId);
    const start = calls.length;

    expect(await runDurableObjectAlarm(env.USER.getByName(user.userKey))).toBe(true);

    expect(calls.slice(start).filter((call) => call.path.includes("/subscriptions/"))).toEqual([{ method: "PATCH", path: `/fake/graph/v1.0/subscriptions/${subscriptionId}`, status: 200 }]);
    const [renewed] = await ownSubscriptions(user);
    expect(renewed!.id).toBe(subscriptionId);
    expect(renewed!.expires_at).toBeGreaterThan(Date.now() + SUBSCRIPTION_TTL_MS - 60_000);
    const [remote] = await fakeSubscriptions(user.accessToken);
    expect(remote!.expires_at).toBe(renewed!.expires_at);
    const [job] = await renewalJobs(user);
    expect(job).toEqual({ id: `renewSubscription:${subscriptionId}`, run_at: renewed!.expires_at - RENEW_BEFORE_EXPIRY_MS });
  });

  it("retries later when the provider fails", async () => {
    routeLocalFetches();
    vi.spyOn(console, "error").mockImplementation(() => undefined);
    const { user, subscriptionId } = await watched();
    await makeJobDue(user, subscriptionId);
    vi.spyOn(globalThis, "fetch").mockImplementation(async () => new Response("down", { status: 503 }));

    await runDurableObjectAlarm(env.USER.getByName(user.userKey));

    expect((await ownSubscriptions(user)).map((row) => row.id)).toEqual([subscriptionId]);
    const [job] = await runInDurableObject(env.USER.getByName(user.userKey), (_instance, state) =>
      state.storage.sql.exec<{ attempts: number; run_at: number }>("SELECT attempts, run_at FROM jobs WHERE id = ?", `renewSubscription:${subscriptionId}`).toArray(),
    );
    expect(job!.attempts).toBe(1);
    expect(job!.run_at).toBeGreaterThan(Date.now());
  });
});

describe("lifecycle notifications", () => {
  it("renews on reauthorizationRequired", async () => {
    const calls = routeLocalFetches();
    const { user, subscriptionId } = await watched();
    const start = calls.length;
    expect((await postHook({ value: [await notification(user, subscriptionId, "reauthorizationRequired")] })).status).toBe(202);

    await runDurableObjectAlarm(env.USER.getByName(user.userKey));

    expect(calls.slice(start).some((call) => call.method === "PATCH" && call.path.endsWith(`/subscriptions/${subscriptionId}`) && call.status === 200)).toBe(true);
    expect((await ownSubscriptions(user)).map((row) => row.id)).toEqual([subscriptionId]);
  });

  it("recreates the subscription on subscriptionRemoved and marks the calendar dirty", async () => {
    routeLocalFetches();
    const { user, calendar, subscriptionId } = await watched();
    expect((await graph(user.accessToken, "DELETE", `/subscriptions/${subscriptionId}`)).status).toBe(204);
    const socket = await openSocket(user.session);
    expect((await postHook({ value: [await notification(user, subscriptionId, "subscriptionRemoved")] })).status).toBe(202);

    await runDurableObjectAlarm(env.USER.getByName(user.userKey));

    const [recreated] = await ownSubscriptions(user);
    expect(recreated!.id).not.toBe(subscriptionId);
    expect(recreated!.calendar).toBe(calendar);
    expect((await fakeSubscriptions(user.accessToken)).map((row) => row.id)).toEqual([recreated!.id]);
    expect((await renewalJobs(user)).map((job) => job.id)).toEqual([`renewSubscription:${recreated!.id}`]);
    expect(await socket.next()).toEqual({ type: "calendarsDirty", accountId: user.accountId, calendars: [calendar] });
    socket.close();
  });

  it("broadcasts calendarsDirty on missed", async () => {
    routeLocalFetches();
    const { user, calendar, subscriptionId } = await watched();
    const socket = await openSocket(user.session);
    expect((await postHook({ value: [await notification(user, subscriptionId, "missed")] })).status).toBe(202);
    expect(await socket.next()).toEqual({ type: "calendarsDirty", accountId: user.accountId, calendars: [calendar] });
    socket.close();
  });
});

describe("DELETE /v1/accounts/:id", () => {
  it("deletes the account's subscriptions at the provider", async () => {
    routeLocalFetches();
    const { user } = await watched();
    expect((await authed(user.session, `/v1/accounts/${user.accountId}`, "DELETE")).status).toBe(204);
    expect(await fakeSubscriptions(user.accessToken)).toEqual([]);
    expect(await ownSubscriptions(user)).toEqual([]);
  });
});
