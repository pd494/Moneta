import { env, exports } from "cloudflare:workers";
import { runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { afterEach, describe, expect, it, vi } from "vitest";
import { RENEW_BEFORE_EXPIRY_MS, signChannelToken } from "../src/channels";
import type { ChannelId, UserKey } from "../src/protocol";
import { stubProviders } from "./providers";
import { ORIGIN, authed, expectSilence, openSocket, setupAccount, type Setup } from "./support";

const WEEK = 7 * 24 * 60 * 60 * 1000;

type OwnChannel = {
  id: string;
  kind: string;
  calendar: string | null;
  resource_id: string;
  expires_at: number;
};

afterEach(() => vi.restoreAllMocks());

const setup = (kind: "google" | "github" = "google") => setupAccount(kind, "channels");

function watch(user: Setup, calendars: string[]): Promise<Response> {
  return authed(user.session, `/v1/accounts/${user.accountId}/watch`, "POST", { calendars });
}

const ownChannels = (user: Setup) =>
  runInDurableObject(env.USER.getByName(user.userKey), (_instance, state) =>
    state.storage.sql.exec<OwnChannel>("SELECT id, kind, calendar, resource_id, expires_at FROM channels ORDER BY kind, calendar").toArray(),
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

const setAccountStatus = (user: Setup, status: string) =>
  runInDurableObject(env.USER.getByName(user.userKey), (_instance, state) => {
    state.storage.sql.exec("UPDATE accounts SET status = ?", status);
  });

const forgetToken = (user: Setup) =>
  runInDurableObject(env.USER.getByName(user.userKey), (_instance, state) => {
    state.storage.sql.exec("UPDATE accounts SET access_token = NULL, access_expires_at = NULL");
  });

function postHook(headers: Record<string, string>): Promise<Response> {
  return exports.default.fetch(`${ORIGIN}/v1/hooks/google`, { method: "POST", headers });
}

function hookHeaders(channel: { id: string; resourceId: string; token: string }, state: "sync" | "exists"): Record<string, string> {
  return {
    "x-goog-channel-id": channel.id,
    "x-goog-channel-token": channel.token,
    "x-goog-resource-id": channel.resourceId,
    "x-goog-resource-state": state,
  };
}

async function watched(): Promise<Setup> {
  const user = await setup();
  expect((await watch(user, ["primary"])).status).toBe(200);
  return user;
}

const remoteChannel = (remote: ReturnType<typeof stubProviders>, target: string) => [...remote.channels.values()].find((channel) => channel.target === target)!;

describe("POST /v1/accounts/:id/watch", () => {
  it("creates a calendarList channel and one events channel per calendar at the provider", async () => {
    const remote = stubProviders();
    const user = await setup();
    const response = await watch(user, ["primary"]);
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ calendars: ["primary"] });

    const own = await ownChannels(user);
    expect(own.map((channel) => [channel.kind, channel.calendar])).toEqual([
      ["events", "primary"],
      ["list", null],
    ]);
    const channels = [...remote.channels.values()];
    expect(channels.map((channel) => channel.target).sort()).toEqual(["events:primary", "list"]);
    expect(new Set(channels.map((channel) => channel.id))).toEqual(new Set(own.map((channel) => channel.id)));
    for (const channel of channels) expect(channel.token.startsWith(`${user.userKey}.`)).toBe(true);
    for (const channel of own) expect(channel.expires_at).toBeGreaterThan(Date.now() + WEEK - 60_000);
    expect((await renewalJobs(user)).map((job) => job.run_at).sort()).toEqual(own.map((channel) => channel.expires_at - RENEW_BEFORE_EXPIRY_MS).sort());
  });

  it("is idempotent and keeps the channels it already has", async () => {
    const remote = stubProviders();
    const user = await watched();
    const first = await ownChannels(user);
    expect((await watch(user, ["primary"])).status).toBe(200);
    expect(await ownChannels(user)).toEqual(first);
    expect(remote.channels.size).toBe(2);
    expect(await renewalJobs(user)).toHaveLength(2);
  });

  it("stops the events channel of a calendar that is no longer listed", async () => {
    const remote = stubProviders();
    const user = await setup();
    await watch(user, ["primary", "team"]);
    expect(remote.channels.size).toBe(3);

    await watch(user, ["primary"]);
    expect([...remote.channels.values()].map((channel) => channel.target).sort()).toEqual(["events:primary", "list"]);
    expect(await ownChannels(user)).toHaveLength(2);
  });

  it("rejects bad requests with clear statuses", async () => {
    stubProviders();
    const user = await setup();
    const github = await setup("github");
    expect((await watch(github, [])).status).toBe(400);
    expect((await authed(user.session, `/v1/accounts/${"0".repeat(32)}/watch`, "POST", { calendars: [] })).status).toBe(404);
    expect((await authed(user.session, `/v1/accounts/${user.accountId}/watch`, "POST", { calendars: "primary" })).status).toBe(400);
    expect((await exports.default.fetch(`${ORIGIN}/v1/accounts/${user.accountId}/watch`, { method: "POST", body: "{}" })).status).toBe(401);
    expect(await ownChannels(user)).toEqual([]);
  });

  it("answers 502 and creates no channel row when the provider refuses, then succeeds on retry", async () => {
    const remote = stubProviders();
    const user = await setup();
    remote.failNext(503);
    expect((await watch(user, ["primary"])).status).toBe(502);
    expect(await ownChannels(user)).toEqual([]);
    expect((await watch(user, ["primary"])).status).toBe(200);
    expect(await ownChannels(user)).toHaveLength(2);
  });
  it("watches the other calendars when Google cannot push for one, and tries it again on the next watch", async () => {
    const remote = stubProviders();
    const user = await setup();
    const holidays = "en.usa#holiday@group.v.calendar.google.com";
    const unsupported = { error: { errors: [{ domain: "calendar", reason: "pushNotSupportedForRequestedResource" }] } };
    remote.failNext(400, encodeURIComponent(holidays), unsupported);
    const reply = await watch(user, [holidays, "primary"]);
    expect(reply.status).toBe(200);
    expect(await reply.json()).toEqual({ calendars: ["primary"] });
    expect((await ownChannels(user)).map((channel) => [channel.kind, channel.calendar])).toEqual([
      ["events", "primary"],
      ["list", null],
    ]);
    expect([...remote.channels.values()].map((channel) => channel.target).sort()).toEqual(["events:primary", "list"]);

    remote.failNext(400, encodeURIComponent(holidays), unsupported);
    expect((await watch(user, [holidays, "primary"])).status).toBe(200);
    expect(await ownChannels(user)).toHaveLength(2);
  });

  it("answers 502 when Google refuses a calendar for another reason with a 400", async () => {
    const remote = stubProviders();
    const user = await setup();
    remote.failNext(400, "primary", { error: { errors: [{ reason: "invalid" }] } });
    expect((await watch(user, ["primary"])).status).toBe(502);
    expect((await ownChannels(user)).map((channel) => channel.kind)).toEqual(["list"]);
  });
});

describe("POST /v1/hooks/google", () => {
  it("broadcasts calendarsDirty for the calendar when the provider pings a watched events channel", async () => {
    const remote = stubProviders();
    const user = await watched();
    const socket = await openSocket(user.session);

    expect((await postHook(hookHeaders(remoteChannel(remote, "events:primary"), "exists"))).status).toBe(200);

    expect(await socket.next()).toEqual({ type: "calendarsDirty", accountId: user.accountId, calendars: ["primary"] });
    socket.close();
  });

  it("broadcasts calendarsDirty with list when the calendar list changes", async () => {
    const remote = stubProviders();
    const user = await watched();
    const socket = await openSocket(user.session);
    expect((await postHook(hookHeaders(remoteChannel(remote, "list"), "exists"))).status).toBe(200);
    expect(await socket.next()).toEqual({ type: "calendarsDirty", accountId: user.accountId, calendars: "list" });
    socket.close();
  });

  it("answers 200 and stays silent for the sync message", async () => {
    const remote = stubProviders();
    const user = await watched();
    const channel = remoteChannel(remote, "list");
    const socket = await openSocket(user.session);

    expect((await postHook(hookHeaders(channel, "sync"))).status).toBe(200);
    await expectSilence(socket);
    socket.close();
  });

  it("answers 404 and stays silent for bad tokens and unknown channels", async () => {
    const remote = stubProviders();
    const user = await watched();
    const channel = remoteChannel(remote, "list");
    const socket = await openSocket(user.session);
    const valid = hookHeaders(channel, "exists");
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
    const remote = stubProviders();
    const user = await watched();
    const before = await ownChannels(user);
    const old = before.find((channel) => channel.kind === "events")!;
    const oldChannel = remote.channels.get(old.id)!;
    await makeJobDue(user, old.id);
    const start = remote.sent.length;

    expect(await runDurableObjectAlarm(env.USER.getByName(user.userKey))).toBe(true);

    const renewal = remote.sent.slice(start).filter((call) => call.path.endsWith("/events/watch") || call.path.endsWith("/channels/stop"));
    expect(renewal.map((call) => (call.path.endsWith("/channels/stop") ? "stop" : "watch"))).toEqual(["watch", "stop"]);
    expect(renewal.map((call) => call.status)).toEqual([200, 204]);

    const after = await ownChannels(user);
    const renewed = after.find((channel) => channel.kind === "events")!;
    expect(renewed.id).not.toBe(old.id);
    expect(after.find((channel) => channel.kind === "list")).toEqual(before.find((channel) => channel.kind === "list"));
    expect([...remote.channels.keys()].sort()).toEqual(after.map((channel) => channel.id).sort());
    expect((await postHook(hookHeaders(oldChannel, "exists"))).status).toBe(404);

    const jobs = await renewalJobs(user);
    expect(jobs.map((job) => job.id)).toContain(`renewChannel:${renewed.id}`);
    expect(jobs.map((job) => job.id)).not.toContain(`renewChannel:${old.id}`);
    const nextRenewal = jobs.find((job) => job.id === `renewChannel:${renewed.id}`)!;
    expect(nextRenewal.run_at).toBe(renewed.expires_at - RENEW_BEFORE_EXPIRY_MS);
  });

  it("stops renewing and forgets the channel when the account needs reauth, and a later watch starts again", async () => {
    stubProviders();
    const user = await watched();
    const target = (await ownChannels(user)).find((channel) => channel.kind === "events")!;
    await setAccountStatus(user, "needsReauth");
    await makeJobDue(user, target.id);

    await runDurableObjectAlarm(env.USER.getByName(user.userKey));

    expect((await ownChannels(user)).map((channel) => channel.id)).not.toContain(target.id);
    expect((await renewalJobs(user)).map((job) => job.id)).not.toContain(`renewChannel:${target.id}`);

    await setAccountStatus(user, "active");
    expect((await watch(user, ["primary"])).status).toBe(200);
    expect((await ownChannels(user)).filter((channel) => channel.kind === "events")).toHaveLength(1);
  });

  it("stops renewing and stops the old channel when Google cannot push for the calendar any more", async () => {
    const remote = stubProviders();
    const user = await watched();
    const target = (await ownChannels(user)).find((channel) => channel.kind === "events")!;
    await makeJobDue(user, target.id);
    remote.failNext(400, "/events/watch", { error: { errors: [{ reason: "pushNotSupportedForRequestedResource" }] } });

    await runDurableObjectAlarm(env.USER.getByName(user.userKey));

    expect((await ownChannels(user)).map((channel) => channel.id)).not.toContain(target.id);
    expect((await renewalJobs(user)).map((job) => job.id)).not.toContain(`renewChannel:${target.id}`);
    expect(remote.channels.has(target.id)).toBe(false);
  });

  it("keeps the old channel and retries later when the provider fails", async () => {
    const remote = stubProviders();
    vi.spyOn(console, "error").mockImplementation(() => undefined);
    const user = await watched();
    const before = await ownChannels(user);
    const target = before.find((channel) => channel.kind === "events")!;
    await makeJobDue(user, target.id);
    remote.failNext(503);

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
    const remote = stubProviders();
    const user = await watched();
    const channel = remoteChannel(remote, "list");
    expect(remote.channels.size).toBe(2);

    const removed = await authed(user.session, `/v1/accounts/${user.accountId}`, "DELETE");
    expect(removed.status).toBe(204);

    expect(remote.channels.size).toBe(0);
    expect(await ownChannels(user)).toEqual([]);
    expect((await postHook(hookHeaders(channel, "exists"))).status).toBe(404);
    expect(((await (await authed(user.session, "/v1/me")).json()) as { accounts: unknown[] }).accounts).toEqual([]);
  });

  it("keeps the channels and the account when no token can be minted, so a retry can still stop them", async () => {
    stubProviders();
    const user = await watched();
    await forgetToken(user);
    vi.restoreAllMocks();
    stubProviders({ tokenStatus: 503 });

    const refused = await authed(user.session, `/v1/accounts/${user.accountId}`, "DELETE");

    expect(refused.status).toBe(502);
    expect(await ownChannels(user)).toHaveLength(2);
    expect(((await (await authed(user.session, "/v1/me")).json()) as { accounts: unknown[] }).accounts).toHaveLength(1);

    vi.restoreAllMocks();
    const recovered = stubProviders();
    expect((await authed(user.session, `/v1/accounts/${user.accountId}`, "DELETE")).status).toBe(204);
    expect(recovered.sent.filter((call) => call.path.endsWith("/channels/stop"))).toHaveLength(2);
    expect(await ownChannels(user)).toEqual([]);
  });

  it("still removes an account that has no channels", async () => {
    stubProviders();
    const user = await setup();
    expect((await authed(user.session, `/v1/accounts/${user.accountId}`, "DELETE")).status).toBe(204);
    expect((await authed(user.session, `/v1/accounts/${user.accountId}`, "DELETE")).status).toBe(204);
  });
});
