import { describe, expect, it, vi } from "vitest";
import { authorizationState, codeExchange, finishAuthorization, grantFor, holdAccount, linkAccount, linkStart, signIn } from "../support/accounts";
import { accessReply, channelOpened, channelsOpened, channelWatch, CREATE_SUBSCRIPTION, noContent, openChannel, openSubscription, STOP_CHANNEL, subscription, subscriptionId, watch } from "../support/calendars";
import { GITHUB_GRANT, GOOGLE_REVOKE, LINEAR_REVOKE, TOKEN_ENDPOINT } from "../support/endpoints";
import { authed, me, mint, postPatches, send, todo, userKeyOf } from "../support/http";
import { callsTo, fakeProviders, formOf, gate, jsonOf, type ProviderReplies } from "../support/providers";
import { connectGreeted } from "../support/socket";
import { makeJobsDue, NOTHING_STORED, runDueJobs, storedIn } from "../support/storage";

const POLICY_VIOLATION = 1008;
const SHORT_LIVED_SECONDS = 60;
const HANGING_PROVIDER_TIMEOUT_MS = 20_000;

const deleteUser = (session: string) => authed(session, "/v1/me", "DELETE");
const ok = () => new Response(null, { status: 200 });

function providers(overrides: ProviderReplies = {}) {
  return fakeProviders({
    ...accessReply("google"),
    ...accessReply("microsoft"),
    [channelWatch(null)]: openChannel,
    [channelWatch("primary")]: openChannel,
    [CREATE_SUBSCRIPTION]: openSubscription,
    [STOP_CHANNEL]: noContent,
    [subscription("DELETE", subscriptionId("cal-1"))]: noContent,
    [GOOGLE_REVOKE]: ok,
    [LINEAR_REVOKE]: ok,
    [GITHUB_GRANT]: noContent,
    ...overrides,
  });
}

async function watchedUser(overrides?: ProviderReplies) {
  const subject = crypto.randomUUID();
  const session = await signIn({ subject });
  const [account] = (await me(session)).accounts;
  if (account === undefined) throw new Error("sign-in linked no account");
  const calls = providers(overrides);
  expect((await watch(session, account.id, ["primary"])).status).toBe(200);
  return { subject, session, account: account.id, userKey: userKeyOf(session), calls };
}

describe("DELETE /v1/me", () => {
  it("stops every channel and subscription, revokes the grants and stores nothing", async () => {
    const { subject, session, userKey, calls } = await watchedUser();
    const second = await linkAccount(session, "google", { refreshToken: "second-google" });
    const microsoft = await linkAccount(session, "microsoft");
    await linkAccount(session, "github", { refreshToken: "github-refresh" });
    await linkAccount(session, "linear", { refreshToken: "linear-refresh" });
    const exchanges = providers({ [TOKEN_ENDPOINT.github]: () => Response.json({ access_token: "github-access", expires_in: 3600 }) });
    await watch(session, second, []);
    await watch(session, microsoft, ["cal-1"]);

    const response = await deleteUser(session);

    expect(response.status).toBe(204);
    expect(await response.text()).toBe("");
    const opened = [...channelsOpened(calls), ...channelsOpened(exchanges)].map((channel) => channel.id);
    expect(opened).toHaveLength(3);
    expect(callsTo(exchanges, STOP_CHANNEL).map((call) => jsonOf<{ id: string }>(call).id).sort()).toEqual(opened.sort());
    expect(callsTo(exchanges, subscription("DELETE", subscriptionId("cal-1")))).toHaveLength(1);
    expect(callsTo(exchanges, GOOGLE_REVOKE).map((call) => formOf(call).get("token")).sort()).toEqual([`refresh-${subject}`, "second-google"].sort());
    expect(callsTo(exchanges, LINEAR_REVOKE).map((call) => Object.fromEntries(formOf(call)))).toEqual([{ token: "linear-refresh", token_type_hint: "refresh_token" }]);
    const [githubGrant] = callsTo(exchanges, GITHUB_GRANT);
    expect(jsonOf(githubGrant)).toEqual({ access_token: "github-access" });
    expect(githubGrant?.headers.get("authorization")).toBe(`Basic ${btoa("dev-github-client:dev-github-secret")}`);
    expect(await storedIn(userKey)).toEqual(NOTHING_STORED);
  });

  it("ends every session, closes the open sockets and answers 401 from then on", async () => {
    const { subject, session } = await watchedUser();
    const other = await signIn({ subject });
    const sockets = [await connectGreeted(session), await connectGreeted(other)];

    expect((await deleteUser(session)).status).toBe(204);

    expect(await Promise.all(sockets.map((socket) => socket.closed))).toEqual([POLICY_VIOLATION, POLICY_VIOLATION]);
    expect((await deleteUser(session)).status).toBe(401);
    expect((await authed(other, "/v1/me")).status).toBe(401);
  });

  it("answers two deletions at once", async () => {
    const { session, userKey } = await watchedUser();
    const statuses = (await Promise.all([deleteUser(session), deleteUser(session)])).map((response) => response.status);
    expect(statuses).toContain(204);
    expect(statuses.every((status) => status === 204 || status === 401)).toBe(true);
    expect(await storedIn(userKey)).toEqual(NOTHING_STORED);
  });

  it("revokes an account that was never confirmed", async () => {
    const { subject, session, calls } = await watchedUser();
    await holdAccount(session, "google", { refreshToken: "unconfirmed" });
    const revokes = providers();
    await deleteUser(session);
    expect([...callsTo(calls, GOOGLE_REVOKE), ...callsTo(revokes, GOOGLE_REVOKE)].map((call) => formOf(call).get("token")).sort()).toEqual([`refresh-${subject}`, "unconfirmed"].sort());
  });

  it("refuses a request without a session", async () => {
    expect((await send("/v1/me", { method: "DELETE" })).status).toBe(401);
  });

  it("leaves other users alone", async () => {
    const [{ session }, other] = [await watchedUser(), await signIn()];
    expect((await deleteUser(session)).status).toBe(204);
    expect((await me(other)).accounts).toHaveLength(1);
  });

  it("starts empty when the same person signs in again", async () => {
    const { subject, session, account } = await watchedUser();
    await linkAccount(session, "linear");
    await postPatches(session, [todo("p-1", { title: "old" })]);
    await deleteUser(session);

    const again = await signIn({ subject });

    expect((await me(again)).accounts.map((summary) => summary.id)).toEqual([account]);
    expect(await (await authed(again, "/v1/records?since=0")).json()).toEqual({ seq: 0, records: [], more: false });
    const calls = providers({ [TOKEN_ENDPOINT.google]: () => Response.json({ access_token: "fresh", expires_in: 3600 }) });
    expect(await (await mint(again, account)).json()).toMatchObject({ accessToken: "fresh" });
    expect(callsTo(calls, TOKEN_ENDPOINT.google)).toHaveLength(1);
  });
});

describe("deleting a user while a provider fails", () => {
  const down = () => new Response("down", { status: 500 });
  const offline = () => Promise.reject(new Error("offline"));

  it.each([
    ["answers 500", down],
    ["is unreachable", offline],
  ])("deletes everything when Google %s", async (_name, reply) => {
    const { session, userKey } = await watchedUser(accessReply("google", SHORT_LIVED_SECONDS));
    providers({ [TOKEN_ENDPOINT.google]: reply, [STOP_CHANNEL]: reply, [GOOGLE_REVOKE]: reply });
    expect((await deleteUser(session)).status).toBe(204);
    expect(await storedIn(userKey)).toEqual(NOTHING_STORED);
  });

  it("deletes everything when Google never answers", { timeout: HANGING_PROVIDER_TIMEOUT_MS }, async () => {
    const { session, userKey } = await watchedUser();
    const release = gate();
    const hang = () => release.opened.then(noContent);
    providers({ [STOP_CHANNEL]: hang, [GOOGLE_REVOKE]: hang });
    expect((await deleteUser(session)).status).toBe(204);
    release.open();
    expect(await storedIn(userKey)).toEqual(NOTHING_STORED);
  });
});

describe("work that outlives its user", () => {
  it("does not store anything when a mint finishes after the deletion", async () => {
    const { session, account, userKey } = await watchedUser(accessReply("google", SHORT_LIVED_SECONDS));
    const linear = await linkAccount(session, "linear");
    const release = gate();
    const calls = providers({ [TOKEN_ENDPOINT.linear]: () => release.opened.then(() => Response.json({ access_token: "late", refresh_token: "late-refresh", expires_in: 3600 })) });
    const late = mint(session, linear).catch(() => undefined);
    await vi.waitFor(() => expect(callsTo(calls, TOKEN_ENDPOINT.linear)).toHaveLength(1));

    expect((await deleteUser(session)).status).toBe(204);
    release.open();

    expect((await late)?.status).not.toBe(200);
    expect(await storedIn(userKey)).toEqual(NOTHING_STORED);
    expect((await mint(session, account)).status).toBe(401);
  });

  it("does not store anything when a running job finishes after the deletion", { timeout: HANGING_PROVIDER_TIMEOUT_MS }, async () => {
    const { session, userKey } = await watchedUser();
    const release = gate();
    const calls = providers({ [channelWatch(null)]: (call) => release.opened.then(() => openChannel(call)), [channelWatch("primary")]: (call) => release.opened.then(() => openChannel(call)) });
    await makeJobsDue(session, "renewChannel");
    const job = runDueJobs(session).catch(() => undefined);
    await vi.waitFor(() => expect(channelsOpened(calls)).toHaveLength(1));

    expect((await deleteUser(session)).status).toBe(204);
    release.open();
    await job;

    expect(await storedIn(userKey)).toEqual(NOTHING_STORED);
  });

  it("refuses a late webhook and a late link callback", async () => {
    const { session, userKey, calls } = await watchedUser();
    const channel = channelOpened(calls, "primary");
    const state = await authorizationState(await linkStart(session, "github"));
    await deleteUser(session);

    const headers = { "x-goog-channel-id": channel.id, "x-goog-channel-token": channel.token, "x-goog-resource-state": "exists" };
    expect((await send("/v1/hooks/google", { method: "POST", headers })).status).toBe(404);
    expect(Object.fromEntries(await finishAuthorization("github", state, codeExchange("github", grantFor())))).toEqual({ error: "account_deleted" });
    expect(await storedIn(userKey)).toEqual(NOTHING_STORED);
  });
});
