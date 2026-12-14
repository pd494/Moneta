import { env } from "cloudflare:workers";
import { describe, expect, it, vi } from "vitest";
import calendarsDirtyFixture from "../../../protocol/fixtures/socket/calendars-dirty.json";
import { linkAccount, signIn } from "../support/accounts";
import {
  accessReply,
  CALENDAR_ACCESS_TOKEN,
  calendarOfSubscription,
  CREATE_SUBSCRIPTION,
  noContent,
  openSubscription,
  subscription,
  subscriptionId,
  watch,
  type SubscriptionRequest,
} from "../support/calendars";
import { graphClientState } from "../support/crypto";
import { authed, send, userKeyOf } from "../support/http";
import { callsTo, fakeProviders, jsonOf, type ProviderReplies } from "../support/providers";
import { connectGreeted } from "../support/socket";
import { runDueJobs } from "../support/storage";

const GONE = "deleted-calendar";
const MAX_NOTIFICATIONS = 1000;
const MINUTE_MS = 60 * 1000;
const LONGEST_SUBSCRIPTION_MINUTES = 4230 - 30;

function graph(overrides: ProviderReplies = {}) {
  return fakeProviders({
    ...accessReply("microsoft"),
    [CREATE_SUBSCRIPTION]: (call) => (calendarOfSubscription(call) === GONE ? new Response(null, { status: 404 }) : openSubscription(call)),
    [subscription("DELETE", subscriptionId("cal-1"))]: noContent,
    [subscription("DELETE", subscriptionId("cal-2"))]: noContent,
    ...overrides,
  });
}

async function microsoftUser() {
  const session = await signIn();
  const account = await linkAccount(session, "microsoft");
  const userKey = userKeyOf(session);
  return { session, account, userKey, clientState: await graphClientState(userKey) };
}

function postNotifications(body: unknown): Promise<Response> {
  return send("/v1/hooks/graph", { method: "POST", body: JSON.stringify(body) });
}

const created = (calls: ReturnType<typeof graph>) => callsTo(calls, CREATE_SUBSCRIPTION).map((call) => jsonOf<SubscriptionRequest>(call));

describe("watching Microsoft calendars", () => {
  it("creates a subscription with a signed client state for each calendar and skips calendars that are gone", async () => {
    const { session, account, clientState } = await microsoftUser();
    const calls = graph();
    const before = Date.now();

    const response = await watch(session, account, ["cal-1", GONE]);

    expect(await response.json()).toEqual({ calendars: ["cal-1"] });
    expect(callsTo(calls, CREATE_SUBSCRIPTION).map((call) => call.headers.get("authorization"))).toEqual([`Bearer ${CALENDAR_ACCESS_TOKEN}`, `Bearer ${CALENDAR_ACCESS_TOKEN}`]);
    const [request] = created(calls);
    expect(request).toEqual({
      changeType: "created,updated,deleted",
      notificationUrl: `${env.PUBLIC_BASE}/v1/hooks/graph`,
      lifecycleNotificationUrl: `${env.PUBLIC_BASE}/v1/hooks/graph`,
      resource: "me/calendars/cal-1/events",
      expirationDateTime: request?.expirationDateTime,
      clientState,
    });
    expect(Date.parse(request?.expirationDateTime ?? "")).toBeGreaterThanOrEqual(before + LONGEST_SUBSCRIPTION_MINUTES * MINUTE_MS);
  });

  it("deletes the subscriptions of calendars that are no longer watched", async () => {
    const { session, account } = await microsoftUser();
    const calls = graph();
    await watch(session, account, ["cal-1", "cal-2"]);

    expect(await (await watch(session, account, ["cal-1"])).json()).toEqual({ calendars: ["cal-1"] });

    expect(callsTo(calls, subscription("DELETE", subscriptionId("cal-2")))).toHaveLength(1);
    expect(created(calls)).toHaveLength(2);
  });

  it("answers 502 when Graph refuses a subscription", async () => {
    const { session, account } = await microsoftUser();
    graph({ [CREATE_SUBSCRIPTION]: () => new Response("down", { status: 500 }) });
    expect((await watch(session, account, ["cal-1"])).status).toBe(502);
  });
});

describe("POST /v1/hooks/graph", () => {
  it("echoes the validation token as plain text", async () => {
    const token = "Validation: token 1/2";
    const response = await send(`/v1/hooks/graph?${new URLSearchParams({ validationToken: token })}`, { method: "POST" });
    expect(response.status).toBe(200);
    expect(response.headers.get("content-type")).toContain("text/plain");
    expect(response.headers.get("x-content-type-options")).toBe("nosniff");
    expect(await response.text()).toBe(token);
  });

  it("delivers changes of watched calendars to open sockets and drops unknown and invalid entries", async () => {
    const { session, account, clientState } = await microsoftUser();
    graph();
    await watch(session, account, ["cal-1", "cal-2"]);
    const socket = await connectGreeted(session);

    const response = await postNotifications({
      value: [
        { subscriptionId: subscriptionId("cal-1"), clientState },
        { subscriptionId: subscriptionId("cal-2"), clientState },
        { subscriptionId: "unknown", clientState },
        { subscriptionId: subscriptionId("cal-1"), clientState, lifecycleEvent: "unheardOf" },
        "not an object",
      ],
    });

    expect(response.status).toBe(202);
    expect(await socket.next()).toEqual({ ...calendarsDirtyFixture, accountId: account, calendars: ["cal-1", "cal-2"] });
    socket.close();
  });

  it("treats a missed lifecycle event as a change and does not renew", async () => {
    const { session, account, clientState } = await microsoftUser();
    const calls = graph();
    await watch(session, account, ["cal-1"]);
    const socket = await connectGreeted(session);

    await postNotifications({ value: [{ subscriptionId: subscriptionId("cal-1"), clientState, lifecycleEvent: "missed" }] });
    await runDueJobs(session);

    expect(await socket.next()).toEqual({ type: "calendarsDirty", accountId: account, calendars: ["cal-1"] });
    expect(callsTo(calls, subscription("PATCH", subscriptionId("cal-1")))).toEqual([]);
    socket.close();
  });

  it("refuses a forged client state, a malformed body and more than 1000 notifications", async () => {
    const { userKey, clientState } = await microsoftUser();
    expect((await postNotifications({ value: [{ subscriptionId: "s1", clientState: `${userKey}.${"0".repeat(32)}` }] })).status).toBe(401);
    expect((await postNotifications({ notifications: [] })).status).toBe(400);
    const many = Array.from({ length: MAX_NOTIFICATIONS + 1 }, () => ({ subscriptionId: "s1", clientState }));
    expect((await postNotifications({ value: many })).status).toBe(400);
  });
});

describe("renewing Graph subscriptions", () => {
  it("extends a subscription when Graph asks for reauthorization", async () => {
    const { session, account, clientState } = await microsoftUser();
    const renew = subscription("PATCH", subscriptionId("cal-1"));
    const calls = graph({ [renew]: (call) => Response.json({ expirationDateTime: jsonOf<{ expirationDateTime: string }>(call).expirationDateTime }) });
    await watch(session, account, ["cal-1"]);

    const notified = await postNotifications({ value: [{ subscriptionId: subscriptionId("cal-1"), clientState, lifecycleEvent: "reauthorizationRequired" }] });
    expect(notified.status).toBe(202);
    await runDueJobs(session);

    await vi.waitFor(() => expect(callsTo(calls, renew)).toHaveLength(1));
    expect(Object.keys(jsonOf<Record<string, string>>(callsTo(calls, renew)[0]))).toEqual(["expirationDateTime"]);
    expect(created(calls)).toHaveLength(1);
  });

  it("recreates a subscription that Graph no longer knows and tells open sockets", async () => {
    const { session, account, clientState } = await microsoftUser();
    const calls = graph({ [subscription("PATCH", subscriptionId("cal-1"))]: () => new Response(null, { status: 404 }) });
    await watch(session, account, ["cal-1"]);
    const socket = await connectGreeted(session);

    await postNotifications({ value: [{ subscriptionId: subscriptionId("cal-1"), clientState, lifecycleEvent: "subscriptionRemoved" }] });
    await runDueJobs(session);

    expect(await socket.next()).toEqual({ type: "calendarsDirty", accountId: account, calendars: ["cal-1"] });
    expect(created(calls).map((request) => request.resource)).toEqual(["me/calendars/cal-1/events", "me/calendars/cal-1/events"]);
    socket.close();
  });
});

describe("removing a Microsoft account", () => {
  it("deletes every subscription of the account", async () => {
    const { session, account } = await microsoftUser();
    const calls = graph();
    await watch(session, account, ["cal-1", "cal-2"]);

    expect((await authed(session, `/v1/accounts/${account}`, "DELETE")).status).toBe(204);

    expect(callsTo(calls, subscription("DELETE", subscriptionId("cal-1")))).toHaveLength(1);
    expect(callsTo(calls, subscription("DELETE", subscriptionId("cal-2")))).toHaveLength(1);
  });
});
