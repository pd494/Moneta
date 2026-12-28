import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import calendarsDirtyListFixture from "../fixtures/socket/calendars-dirty-list.json";
import { linkAccount, signIn } from "../support/accounts";
import {
  accessReply,
  CALENDAR_ACCESS_TOKEN,
  channelOpened,
  channelsOpened,
  channelWatch,
  noContent,
  openChannel,
  STOP_CHANNEL,
  unwatchable,
  watch,
} from "../support/calendars";
import { channelToken } from "../support/crypto";
import { TOKEN_ENDPOINT } from "../support/endpoints";
import { authed, me, send, userKeyOf } from "../support/http";
import { callsTo, fakeProviders, jsonOf, type ProviderReplies } from "../support/providers";
import { connectGreeted, expectSilence } from "../support/socket";
import { makeJobsDue, runDueJobs } from "../support/storage";

const CHANNEL_TTL_SECONDS = 7 * 24 * 60 * 60;
const SHORT_LIVED_SECONDS = 60;
const TEAM = "team@group.calendar.google.com";
const HOLIDAYS = "en.usa#holiday@group.v.calendar.google.com";
const UNKNOWN_ACCOUNT = "0".repeat(32);

function googleCalendar(overrides: ProviderReplies = {}, tokenLifetimeSeconds?: number) {
  return fakeProviders({
    ...accessReply("google", tokenLifetimeSeconds),
    [channelWatch(null)]: openChannel,
    [channelWatch("primary")]: openChannel,
    [channelWatch(TEAM)]: openChannel,
    [channelWatch(HOLIDAYS)]: unwatchable,
    [STOP_CHANNEL]: noContent,
    ...overrides,
  });
}

async function googleUser() {
  const session = await signIn();
  const account = await linkAccount(session, "google");
  return { session, account, userKey: userKeyOf(session) };
}

function postHook(channel: { id: string; token: string }, state: string): Promise<Response> {
  return send("/v1/hooks/google", {
    method: "POST",
    headers: { "x-goog-channel-id": channel.id, "x-goog-channel-token": channel.token, "x-goog-resource-state": state },
  });
}


describe("watching Google calendars", () => {
  it("opens a signed channel for the calendar list and each calendar and skips calendars without push", async () => {
    const { session, account, userKey } = await googleUser();
    const calls = googleCalendar();

    const response = await watch(session, account, ["primary", TEAM, HOLIDAYS, "primary"]);

    expect(await response.json()).toEqual({ calendars: ["primary", TEAM] });
    expect(calls.filter((call) => call.key.endsWith("/watch")).map((call) => call.key)).toEqual([channelWatch(null), channelWatch("primary"), channelWatch(TEAM), channelWatch(HOLIDAYS)]);
    for (const call of calls.filter((each) => each.key.endsWith("/watch"))) {
      expect(call.headers.get("authorization")).toBe(`Bearer ${CALENDAR_ACCESS_TOKEN}`);
    }
    for (const { calendar: _calendar, ...channel } of channelsOpened(calls)) {
      expect(channel).toEqual({
        id: channel.id,
        type: "web_hook",
        address: `${env.PUBLIC_BASE}/v1/hooks/google`,
        token: await channelToken(userKey, channel.id),
        params: { ttl: String(CHANNEL_TTL_SECONDS) },
      });
    }
  });

  it("delivers a change on a watched channel to open sockets and ignores sync, forged and unknown channels", async () => {
    const { session, account, userKey } = await googleUser();
    const calls = googleCalendar();
    await watch(session, account, ["primary"]);
    const [list, primary] = [channelOpened(calls, null), channelOpened(calls, "primary")];
    const socket = await connectGreeted(session);

    expect((await postHook(primary, "sync")).status).toBe(200);
    await expectSilence(socket);
    expect((await postHook(primary, "exists")).status).toBe(200);
    expect(await socket.next()).toEqual({ type: "calendarsDirty", accountId: account, calendars: ["primary"] });
    expect((await postHook(list, "exists")).status).toBe(200);
    expect(await socket.next()).toEqual({ ...calendarsDirtyListFixture, accountId: account });

    expect((await postHook({ id: primary.id, token: `${userKey}.${"0".repeat(64)}` }, "exists")).status).toBe(404);
    expect((await postHook({ id: "never-opened", token: await channelToken(userKey, "never-opened") }, "exists")).status).toBe(404);
    await expectSilence(socket);
    socket.close();
  });

  it("stops the channels of calendars that are no longer watched", async () => {
    const { session, account } = await googleUser();
    const calls = googleCalendar();
    await watch(session, account, ["primary", TEAM]);
    const team = channelOpened(calls, TEAM);

    const response = await watch(session, account, ["primary"]);

    expect(await response.json()).toEqual({ calendars: ["primary"] });
    expect(callsTo(calls, STOP_CHANNEL).map((call) => jsonOf(call))).toEqual([{ id: team.id, resourceId: `resource-${team.id}` }]);
    expect(channelsOpened(calls)).toHaveLength(3);
    expect((await postHook(team, "exists")).status).toBe(404);
  });

  it("answers 502 when Google's answer breaks off", async () => {
    const session = await signIn();
    const account = await linkAccount(session, "google");
    const brokenOff = () => new Response(new ReadableStream({ pull: (controller) => controller.error(new Error("connection lost")) }));
    fakeProviders({ ...accessReply("google"), [channelWatch(null)]: brokenOff });
    expect((await watch(session, account, [])).status).toBe(502);
  });

  it("answers 502 when Google refuses a channel", async () => {
    const { session, account } = await googleUser();
    googleCalendar({ [channelWatch("primary")]: () => new Response("down", { status: 500 }) });
    const response = await watch(session, account, ["primary"]);
    expect(response.status).toBe(502);
    expect(await response.json()).toEqual({ error: "provider unavailable" });
  });

  it("refuses a malformed body, an unknown account, an account without calendars and an account that needs reauth", async () => {
    const session = await signIn();
    const github = await linkAccount(session, "github");
    const google = await linkAccount(session, "google");
    fakeProviders({ [TOKEN_ENDPOINT.google]: () => Response.json({ error: "invalid_grant" }, { status: 400 }) });
    expect((await watch(session, google, "primary")).status).toBe(400);
    expect((await watch(session, UNKNOWN_ACCOUNT, [])).status).toBe(404);
    expect((await watch(session, github, [])).status).toBe(400);
    const reauth = await watch(session, google, []);
    expect(reauth.status).toBe(409);
    expect(await reauth.json()).toEqual({ reason: "needsReauth" });
  });
});

describe("renewing Google channels", () => {
  it("opens a new channel for the same calendar and then stops the old one", async () => {
    const { session, account } = await googleUser();
    const calls = googleCalendar();
    await watch(session, account, []);
    const old = channelOpened(calls, null);

    await makeJobsDue(session, "renewChannel");
    await runDueJobs(session);

    const renewed = channelOpened(calls, null, 1);
    expect(calls.map((call) => call.key)).toEqual([TOKEN_ENDPOINT.google, channelWatch(null), channelWatch(null), STOP_CHANNEL]);
    expect(jsonOf(callsTo(calls, STOP_CHANNEL)[0])).toEqual({ id: old.id, resourceId: `resource-${old.id}` });
    expect((await postHook(old, "exists")).status).toBe(404);
    expect((await postHook(renewed, "exists")).status).toBe(200);
  });

  it("forgets the channel when the account needs reauth", async () => {
    const { session, account } = await googleUser();
    const calls = googleCalendar({}, SHORT_LIVED_SECONDS);
    await watch(session, account, []);
    const channel = channelOpened(calls, null);
    fakeProviders({ [TOKEN_ENDPOINT.google]: () => Response.json({ error: "invalid_grant" }, { status: 400 }) });

    await makeJobsDue(session, "renewChannel");
    await runDueJobs(session);

    expect(channelsOpened(calls)).toHaveLength(1);
    expect(callsTo(calls, STOP_CHANNEL)).toEqual([]);
    expect((await postHook(channel, "exists")).status).toBe(404);
  });
});

describe("removing a Google account", () => {
  it("stops every channel of the account", async () => {
    const { session, account } = await googleUser();
    const calls = googleCalendar();
    await watch(session, account, ["primary"]);
    const opened = channelsOpened(calls);

    expect((await authed(session, `/v1/accounts/${account}`, "DELETE")).status).toBe(204);

    const stopped = callsTo(calls, STOP_CHANNEL).map((call) => jsonOf<{ id: string }>(call).id);
    expect(stopped.sort()).toEqual(opened.map((channel) => channel.id).sort());
    expect((await me(session)).accounts.map((summary) => summary.id)).not.toContain(account);
  });

  it("answers 502 and keeps the account when Google cannot give a token to stop its channels", async () => {
    const { session, account } = await googleUser();
    const calls = googleCalendar({}, SHORT_LIVED_SECONDS);
    await watch(session, account, []);
    const channel = channelOpened(calls, null);
    fakeProviders({ [TOKEN_ENDPOINT.google]: () => new Response("down", { status: 500 }) });

    const response = await authed(session, `/v1/accounts/${account}`, "DELETE");

    expect(response.status).toBe(502);
    expect((await me(session)).accounts.map((summary) => summary.id)).toContain(account);
    expect((await postHook(channel, "exists")).status).toBe(200);
  });
});
