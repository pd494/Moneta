import { env, exports } from "cloudflare:workers";
import { runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { afterEach, describe, expect, it, vi } from "vitest";
import { RENEW_BEFORE_EXPIRY_MS } from "../src/channels";
import { signClientState, SUBSCRIPTION_TTL_MS } from "../src/graph-subscriptions";
import type { UserKey } from "../src/protocol";
import { stubProviders } from "./providers";
import { ORIGIN, authed, expectSilence, openSocket, setupAccount, type Setup } from "./support";

afterEach(() => vi.restoreAllMocks());

const SUBSCRIPTION_LIMIT_MS = 4230 * 60 * 1000;
const CALENDAR = "calendar-1";

type OwnSubscription = { id: string; account_id: string; calendar: string; expires_at: number };

const ownSubscriptions = (user: Setup) =>
  runInDurableObject(env.USER.getByName(user.userKey), (_instance, state) =>
    state.storage.sql.exec<OwnSubscription>("SELECT id, account_id, calendar, expires_at FROM graph_subscriptions ORDER BY calendar").toArray(),
  );

const renewalJobs = (user: Setup) =>
  runInDurableObject(env.USER.getByName(user.userKey), (_instance, state) =>
    state.storage.sql.exec<{ id: string; run_at: number }>("SELECT id, run_at FROM jobs WHERE kind = 'renewSubscription' ORDER BY id").toArray(),
  );

function makeJobDue(user: Setup, subscriptionId: string): Promise<void> {
  return runInDurableObject(env.USER.getByName(user.userKey), (_instance, state) => {
    state.storage.sql.exec("UPDATE jobs SET run_at = 1 WHERE id = ?", `renewSubscription:${subscriptionId}`);
  });
}

const setAccountStatus = (user: Setup, status: string) =>
  runInDurableObject(env.USER.getByName(user.userKey), (_instance, state) => {
    state.storage.sql.exec("UPDATE accounts SET status = ?", status);
  });

const forgetToken = (user: Setup) =>
  runInDurableObject(env.USER.getByName(user.userKey), (_instance, state) => {
    state.storage.sql.exec("UPDATE accounts SET access_token = NULL, access_expires_at = NULL");
  });

function watch(user: Setup, calendars: string[]): Promise<Response> {
  return authed(user.session, `/v1/accounts/${user.accountId}/watch`, "POST", { calendars });
}

function postHook(body: unknown): Promise<Response> {
  return exports.default.fetch(`${ORIGIN}/v1/hooks/graph`, { method: "POST", body: JSON.stringify(body) });
}

async function notification(user: Setup, subscriptionId: string, lifecycleEvent?: string): Promise<Record<string, unknown>> {
  return {
    subscriptionId,
    clientState: await signClientState(env.ROUTING_KEY, user.userKey as UserKey),
    changeType: "updated",
    ...(lifecycleEvent === undefined ? {} : { lifecycleEvent }),
  };
}

async function watched(): Promise<{ user: Setup; calendar: string; subscriptionId: string }> {
  const user = await setupAccount("microsoft", "graph");
  expect((await watch(user, [CALENDAR])).status).toBe(200);
  const [own] = await ownSubscriptions(user);
  return { user, calendar: CALENDAR, subscriptionId: own!.id };
}

describe("POST /v1/hooks/graph validation handshake", () => {
  it("echoes the validation token as text/plain with status 200", async () => {
    const response = await exports.default.fetch(`${ORIGIN}/v1/hooks/graph?validationToken=${encodeURIComponent("Validation: token 1/2")}`, { method: "POST" });
    expect(response.status).toBe(200);
    expect(response.headers.get("content-type")).toContain("text/plain");
    expect(await response.text()).toBe("Validation: token 1/2");
  });
});

describe("POST /v1/accounts/:id/watch for a Microsoft account", () => {
  it("creates one subscription per calendar under the Graph limit and schedules its renewal", async () => {
    const remote = stubProviders();
    const user = await setupAccount("microsoft", "graph");
    const before = Date.now();
    const response = await watch(user, [CALENDAR, "calendar-2"]);
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ calendars: [CALENDAR, "calendar-2"] });

    const own = await ownSubscriptions(user);
    expect(own.map((row) => row.calendar)).toEqual([CALENDAR, "calendar-2"]);
    const subscriptions = [...remote.subscriptions.values()];
    expect(subscriptions.map((row) => row.id).sort()).toEqual(own.map((row) => row.id).sort());
    for (const row of subscriptions) {
      expect(row.body["resource"]).toBe(`me/calendars/${row.calendar}/events`);
      expect(row.body["changeType"]).toBe("created,updated,deleted");
      expect(String(row.body["clientState"]).startsWith(`${user.userKey}.`)).toBe(true);
      expect(String(row.body["clientState"]).length).toBeLessThanOrEqual(128);
      expect(row.expiresAt).toBeLessThan(before + SUBSCRIPTION_LIMIT_MS);
      expect(row.expiresAt).toBeGreaterThan(before + SUBSCRIPTION_TTL_MS - 60_000);
    }
    expect((await renewalJobs(user)).map((job) => job.run_at).sort()).toEqual(own.map((row) => row.expires_at - RENEW_BEFORE_EXPIRY_MS).sort());
  });

  it("puts the calendar id in the resource path percent-encoded", async () => {
    const remote = stubProviders();
    const user = await setupAccount("microsoft", "graph");
    const calendar = "AAMk/+a=b c";
    expect((await watch(user, [calendar])).status).toBe(200);
    expect([...remote.subscriptions.values()].map((subscription) => subscription.body["resource"])).toEqual([`me/calendars/${encodeURIComponent(calendar)}/events`]);
  });

  it("is idempotent", async () => {
    const remote = stubProviders();
    const { user, calendar } = await watched();
    const first = await ownSubscriptions(user);
    expect((await watch(user, [calendar])).status).toBe(200);
    expect(await ownSubscriptions(user)).toEqual(first);
    expect(remote.subscriptions.size).toBe(1);
    expect(await renewalJobs(user)).toHaveLength(1);
  });

  it("deletes the subscription of a calendar that is no longer listed", async () => {
    const remote = stubProviders();
    const user = await setupAccount("microsoft", "graph");
    await watch(user, [CALENDAR, "calendar-2"]);
    expect(remote.subscriptions.size).toBe(2);

    await watch(user, [CALENDAR]);
    expect([...remote.subscriptions.values()].map((row) => row.calendar)).toEqual([CALENDAR]);
    expect((await ownSubscriptions(user)).map((row) => row.calendar)).toEqual([CALENDAR]);
  });

  it("answers 502 and keeps no row when the provider refuses", async () => {
    const remote = stubProviders();
    const user = await setupAccount("microsoft", "graph");
    remote.failNext(500);
    expect((await watch(user, [CALENDAR])).status).toBe(502);
    expect(await ownSubscriptions(user)).toEqual([]);
  });
});

describe("POST /v1/hooks/graph notifications", () => {
  it("groups a batch by account and carries no event data", async () => {
    stubProviders();
    const { user, calendar, subscriptionId } = await watched();
    const socket = await openSocket(user.session);
    const same = await notification(user, subscriptionId);
    expect((await postHook({ value: [same, same] })).status).toBe(202);
    expect(await socket.next()).toEqual({ type: "calendarsDirty", accountId: user.accountId, calendars: [calendar] });
    await expectSilence(socket);
    socket.close();
  });

  it("refuses more than 1000 notifications before it checks any clientState", async () => {
    stubProviders();
    const { user, subscriptionId } = await watched();
    const one = await notification(user, subscriptionId);
    expect((await postHook({ value: Array.from({ length: 1000 }, () => one) })).status).toBe(202);
    expect((await postHook({ value: Array.from({ length: 1001 }, () => one) })).status).toBe(400);
  });

  it("rejects a forged or malformed clientState and stays silent", async () => {
    stubProviders();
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
    stubProviders();
    const { user } = await watched();
    const socket = await openSocket(user.session);
    expect((await postHook({ value: [await notification(user, crypto.randomUUID())] })).status).toBe(202);
    await expectSilence(socket);
    socket.close();
  });
});

describe("subscription renewal", () => {
  it("renews with PATCH through the jobs alarm and schedules the next renewal", async () => {
    const remote = stubProviders();
    const { user, subscriptionId } = await watched();
    const soon = Date.now() + RENEW_BEFORE_EXPIRY_MS - 1;
    await runInDurableObject(env.USER.getByName(user.userKey), (_instance, state) => {
      state.storage.sql.exec("UPDATE graph_subscriptions SET expires_at = ?", soon);
    });
    await makeJobDue(user, subscriptionId);
    const start = remote.sent.length;

    expect(await runDurableObjectAlarm(env.USER.getByName(user.userKey))).toBe(true);

    expect(remote.sent.slice(start).filter((call) => call.path.includes("/subscriptions/"))).toEqual([{ method: "PATCH", path: `/v1.0/subscriptions/${subscriptionId}`, status: 200 }]);
    const [renewed] = await ownSubscriptions(user);
    expect(renewed!.id).toBe(subscriptionId);
    expect(renewed!.expires_at).toBeGreaterThan(Date.now() + SUBSCRIPTION_TTL_MS - 60_000);
    expect(remote.subscriptions.get(subscriptionId)!.expiresAt).toBe(renewed!.expires_at);
    const [job] = await renewalJobs(user);
    expect(job).toEqual({ id: `renewSubscription:${subscriptionId}`, run_at: renewed!.expires_at - RENEW_BEFORE_EXPIRY_MS });
  });

  it("stops renewing and forgets the subscription when the account needs reauth, and a later watch starts again", async () => {
    stubProviders();
    const { user, subscriptionId } = await watched();
    await setAccountStatus(user, "needsReauth");
    await makeJobDue(user, subscriptionId);

    await runDurableObjectAlarm(env.USER.getByName(user.userKey));

    expect(await ownSubscriptions(user)).toEqual([]);
    expect(await renewalJobs(user)).toEqual([]);

    await setAccountStatus(user, "active");
    expect((await watch(user, [CALENDAR])).status).toBe(200);
    expect(await ownSubscriptions(user)).toHaveLength(1);
  });

  it("forgets the subscription when the calendar is gone and cannot be watched again", async () => {
    const remote = stubProviders();
    const { user, subscriptionId } = await watched();
    remote.subscriptions.delete(subscriptionId);
    remote.failNext(404, `POST ${env.GRAPH_API_BASE}/subscriptions`);
    await makeJobDue(user, subscriptionId);

    await runDurableObjectAlarm(env.USER.getByName(user.userKey));

    expect(await ownSubscriptions(user)).toEqual([]);
    expect(await renewalJobs(user)).toEqual([]);
  });

  it("retries later when the provider fails", async () => {
    stubProviders();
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
    const remote = stubProviders();
    const { user, subscriptionId } = await watched();
    const start = remote.sent.length;
    expect((await postHook({ value: [await notification(user, subscriptionId, "reauthorizationRequired")] })).status).toBe(202);

    await runDurableObjectAlarm(env.USER.getByName(user.userKey));

    expect(remote.sent.slice(start).some((call) => call.method === "PATCH" && call.path.endsWith(`/subscriptions/${subscriptionId}`) && call.status === 200)).toBe(true);
    expect((await ownSubscriptions(user)).map((row) => row.id)).toEqual([subscriptionId]);
  });

  it("recreates the subscription on subscriptionRemoved and marks the calendar dirty", async () => {
    const remote = stubProviders();
    const { user, calendar, subscriptionId } = await watched();
    remote.subscriptions.delete(subscriptionId);
    const socket = await openSocket(user.session);
    expect((await postHook({ value: [await notification(user, subscriptionId, "subscriptionRemoved")] })).status).toBe(202);

    await runDurableObjectAlarm(env.USER.getByName(user.userKey));

    const [recreated] = await ownSubscriptions(user);
    expect(recreated!.id).not.toBe(subscriptionId);
    expect(recreated!.calendar).toBe(calendar);
    expect([...remote.subscriptions.keys()]).toEqual([recreated!.id]);
    expect((await renewalJobs(user)).map((job) => job.id)).toEqual([`renewSubscription:${recreated!.id}`]);
    expect(await socket.next()).toEqual({ type: "calendarsDirty", accountId: user.accountId, calendars: [calendar] });
    socket.close();
  });

  it("broadcasts calendarsDirty on missed", async () => {
    stubProviders();
    const { user, calendar, subscriptionId } = await watched();
    const socket = await openSocket(user.session);
    expect((await postHook({ value: [await notification(user, subscriptionId, "missed")] })).status).toBe(202);
    expect(await socket.next()).toEqual({ type: "calendarsDirty", accountId: user.accountId, calendars: [calendar] });
    socket.close();
  });
});

describe("DELETE /v1/accounts/:id", () => {
  it("deletes the account's subscriptions at the provider", async () => {
    const remote = stubProviders();
    const { user } = await watched();
    expect((await authed(user.session, `/v1/accounts/${user.accountId}`, "DELETE")).status).toBe(204);
    expect(remote.subscriptions.size).toBe(0);
    expect(await ownSubscriptions(user)).toEqual([]);
  });

  it("keeps the subscriptions and the account when no token can be minted, so a retry can still delete them", async () => {
    stubProviders();
    const { user } = await watched();
    await forgetToken(user);
    vi.restoreAllMocks();
    stubProviders({ tokenStatus: 503 });

    expect((await authed(user.session, `/v1/accounts/${user.accountId}`, "DELETE")).status).toBe(502);
    expect(await ownSubscriptions(user)).toHaveLength(1);
    expect(((await (await authed(user.session, "/v1/me")).json()) as { accounts: unknown[] }).accounts).toHaveLength(1);

    vi.restoreAllMocks();
    const recovered = stubProviders();
    expect((await authed(user.session, `/v1/accounts/${user.accountId}`, "DELETE")).status).toBe(204);
    expect(recovered.sent.filter((call) => call.method === "DELETE")).toHaveLength(1);
    expect(await ownSubscriptions(user)).toEqual([]);
  });
});
