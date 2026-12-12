import { env, exports } from "cloudflare:workers";
import { runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { describe, expect, it } from "vitest";
import { routingHmac, toHex } from "../../src/core/protocol";
import { ORIGIN, authed, connect, expectHello, expectSilence, setupAccount } from "../support/support";

async function linkedAccount(kind: "google" | "microsoft" | "github") {
  const user = await setupAccount(kind);
  return { ...user, stub: env.USER.getByName(user.userKey) };
}

async function channelToken(userKey: string, channelId: string): Promise<string> {
  return `${userKey}.${toHex(await routingHmac(env.ROUTING_KEY, `${userKey}:${channelId}`))}`;
}

async function clientState(userKey: string): Promise<string> {
  return `${userKey}.${toHex(await routingHmac(env.ROUTING_KEY, `${userKey}:graph`)).slice(0, 32)}`;
}

function postGoogleHook(channelId: string, token: string, state: string): Promise<Response> {
  return exports.default.fetch(`${ORIGIN}/v1/hooks/google`, {
    method: "POST",
    headers: { "x-goog-channel-id": channelId, "x-goog-channel-token": token, "x-goog-resource-state": state },
  });
}

function postGraphHook(body: unknown): Promise<Response> {
  return exports.default.fetch(`${ORIGIN}/v1/hooks/graph`, { method: "POST", body: JSON.stringify(body) });
}

describe("POST /v1/accounts/:id/watch", () => {
  it("rejects a malformed body, an unknown account and an account without a calendar", async () => {
    const github = await linkedAccount("github");
    expect((await authed(github.session, `/v1/accounts/${github.accountId}/watch`, "POST", { calendars: "primary" })).status).toBe(400);
    expect((await authed(github.session, `/v1/accounts/${"0".repeat(32)}/watch`, "POST", { calendars: [] })).status).toBe(404);
    expect((await authed(github.session, `/v1/accounts/${github.accountId}/watch`, "POST", { calendars: [] })).status).toBe(400);
  });
});

describe("POST /v1/hooks/google", () => {
  it("broadcasts calendarsDirty for a watched calendar, stays silent on sync and refuses a forged token", async () => {
    const user = await linkedAccount("google");
    await runInDurableObject(user.stub, (_instance, state) => {
      state.storage.sql.exec("INSERT INTO channels (id, account_id, kind, calendar, resource_id, expires_at) VALUES ('c1', ?, 'events', 'primary', 'r1', 1)", user.accountId);
    });
    const token = await channelToken(user.userKey, "c1");
    const socket = await connect(user.session);
    await expectHello(socket);

    expect((await postGoogleHook("c1", token, "sync")).status).toBe(200);
    await expectSilence(socket);
    expect((await postGoogleHook("c1", token, "exists")).status).toBe(200);
    expect(await socket.next()).toEqual({ type: "calendarsDirty", accountId: user.accountId, calendars: ["primary"] });
    expect((await postGoogleHook("c1", `${user.userKey}.${"0".repeat(64)}`, "exists")).status).toBe(404);
    expect((await postGoogleHook("c2", await channelToken(user.userKey, "c2"), "exists")).status).toBe(404);
    await expectSilence(socket);
    socket.close();
  });
});

describe("channel renewal", () => {
  it("forgets the channel and its job when the account needs reauth", async () => {
    const user = await linkedAccount("google");
    await runInDurableObject(user.stub, (_instance, state) => {
      state.storage.sql.exec("UPDATE accounts SET status = 'needsReauth'");
      state.storage.sql.exec("INSERT INTO channels (id, account_id, kind, resource_id, expires_at) VALUES ('c1', ?, 'list', 'r1', 1)", user.accountId);
      state.storage.sql.exec(`INSERT INTO jobs (id, kind, run_at, payload) VALUES ('renewChannel:c1', 'renewChannel', 1, '{"channelId":"c1"}')`);
    });
    await runDurableObjectAlarm(user.stub);
    const left = await runInDurableObject(user.stub, (_instance, state) => ({
      channels: state.storage.sql.exec("SELECT id FROM channels").toArray(),
      jobs: state.storage.sql.exec<{ kind: string }>("SELECT kind FROM jobs").toArray(),
    }));
    expect(left).toEqual({ channels: [], jobs: [{ kind: "dailyCleanup" }] });
  });
});

describe("POST /v1/hooks/graph", () => {
  it("echoes the validation token as text/plain", async () => {
    const response = await exports.default.fetch(`${ORIGIN}/v1/hooks/graph?validationToken=${encodeURIComponent("Validation: token 1/2")}`, { method: "POST" });
    expect(response.status).toBe(200);
    expect(response.headers.get("content-type")).toContain("text/plain");
    expect(await response.text()).toBe("Validation: token 1/2");
  });

  it("broadcasts calendarsDirty per account and schedules a renewal on a lifecycle event", async () => {
    const user = await linkedAccount("microsoft");
    await runInDurableObject(user.stub, (_instance, state) => {
      state.storage.sql.exec("INSERT INTO graph_subscriptions (id, account_id, calendar, expires_at) VALUES ('s1', ?, 'cal-1', ?)", user.accountId, Date.now() + 86_400_000);
    });
    const socket = await connect(user.session);
    await expectHello(socket);
    const genuine = await clientState(user.userKey);

    const changed = await postGraphHook({ value: [{ subscriptionId: "s1", clientState: genuine }, { subscriptionId: "unknown", clientState: genuine }] });
    expect(changed.status).toBe(202);
    expect(await socket.next()).toEqual({ type: "calendarsDirty", accountId: user.accountId, calendars: ["cal-1"] });

    expect((await postGraphHook({ value: [{ subscriptionId: "s1", clientState: genuine, lifecycleEvent: "reauthorizationRequired" }] })).status).toBe(202);
    const jobs = await runInDurableObject(user.stub, (_instance, state) => state.storage.sql.exec<{ id: string }>("SELECT id FROM jobs WHERE kind = 'renewSubscription'").toArray());
    expect(jobs).toEqual([{ id: "renewSubscription:s1" }]);
    socket.close();
  });

  it("refuses a forged clientState, a malformed body and more than 1000 notifications", async () => {
    const user = await linkedAccount("microsoft");
    expect((await postGraphHook({ value: [{ subscriptionId: "s1", clientState: `${user.userKey}.${"0".repeat(32)}` }] })).status).toBe(401);
    expect((await postGraphHook({ notifications: [] })).status).toBe(400);
    const many = Array.from({ length: 1001 }, () => ({ subscriptionId: "s1", clientState: "x" }));
    expect((await postGraphHook({ value: many })).status).toBe(400);
  });
});
