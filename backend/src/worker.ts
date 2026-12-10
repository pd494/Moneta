import { authorizationUrl, exchangeCode, readState, userKeyFor, type ProviderAccount } from "./oauth";
import {
  formatLinkTicket,
  formatSessionToken,
  isSignInKind,
  parseAccountId,
  parseAccountKind,
  parseDevSessionRequest,
  parseDevice,
  parseDeviceToken,
  parseGoogleHook,
  parseGraphNotifications,
  parseGrantRequest,
  parseIssueImport,
  parseIssueSearch,
  parseLinkTicketRequest,
  parsePatches,
  parseProviderIdentity,
  parseSince,
  parseSessionToken,
  parseSocketToken,
  parseStartRequest,
  type AccountKind,
  parseWatchRequest,
  type ClientConfig,
  type GraphNotification,
  type UserKey,
} from "./protocol";
import { isGenuineChannelToken } from "./channels";
import { userKeyOfGenuineClientState } from "./graph-subscriptions";
import { routeFakeProvider } from "./fake/fake-provider-route";
import type { IssueFailure } from "./issues";
import type { FakeProviderDO } from "./fake/fake-provider-do";
import { UNAUTHORIZED_MESSAGE, type UserDO } from "./user-do";
import { routeFakeIssues } from "./fake/fake-issues-route";
import { fakeAuthorize, fakeGithubEmails } from "./fake/oauth-provider";
import { fakeTokenEndpoint } from "./fake/token-endpoint";

export { FakeProviderDO } from "./fake/fake-provider-do";
export { UserDO } from "./user-do";

export interface Env {
  USER: DurableObjectNamespace<UserDO>;
  SELF?: Fetcher;
  FAKE_PROVIDER?: DurableObjectNamespace<FakeProviderDO>;
  MONETA_ENV: "dev" | "staging" | "production";
  ROUTING_KEY: string;
  PUBLIC_BASE: string;
  GOOGLE_CALENDAR_API_BASE: string;
  GRAPH_API_BASE: string;
  VAULT_KEY: string;
  GOOGLE_TOKEN_URL: string;
  GOOGLE_CLIENT_ID: string;
  GOOGLE_CLIENT_SECRET: string;
  MICROSOFT_TOKEN_URL: string;
  MICROSOFT_CLIENT_ID: string;
  MICROSOFT_CLIENT_SECRET: string;
  GOOGLE_AUTHORIZE_URL: string;
  MICROSOFT_AUTHORIZE_URL: string;
  GITHUB_AUTHORIZE_URL: string;
  GITHUB_TOKEN_URL: string;
  GITHUB_CLIENT_ID: string;
  GITHUB_CLIENT_SECRET: string;
  GITHUB_API_BASE: string;
  LINEAR_AUTHORIZE_URL: string;
  LINEAR_TOKEN_URL: string;
  LINEAR_CLIENT_ID: string;
  LINEAR_CLIENT_SECRET: string;
  LINEAR_API_URL: string;
  APNS_BASE: string;
  APNS_SANDBOX_BASE: string;
  APNS_TEAM_ID: string;
  APNS_KEY_ID: string;
  APNS_KEY: string;
}

type PendingUser = ReturnType<DurableObjectStub<UserDO>["authenticate"]>;
type Route = (request: Request, env: Env) => Promise<Response> | Response;
type ParamRoute = (request: Request, env: Env, param: string) => Promise<Response> | Response;

const routes = new Map<string, Route>([
  ["GET /v1/config", (_request, env) => Response.json(clientConfig(env))],
  ["GET /v1/me", (request, env) => asUser(request, env, async (user) => Response.json(await user.me()))],
  ["POST /v1/records/patches", postPatches],
  ["GET /v1/records", getRecords],
  ["GET /v1/issues/search", searchIssues],
  ["POST /v1/issues/import", importIssue],
  ["POST /v1/devices", postDevice],
  ["GET /v1/devices", (request, env) => asUser(request, env, async (user) => Response.json({ devices: await user.listDevices() }))],
  ["GET /v1/socket", openSocket],
  ["POST /v1/hooks/google", postGoogleHook],
  ["POST /v1/hooks/graph", postGraphHook],
  ["POST /v1/dev/session", devSession],
  ["POST /v1/dev/accounts", devAccount],
  ["GET /fake/github/user/emails", (request, env) => fakeProvider(env, () => fakeGithubEmails(request))],
]);

const paramRoutes: readonly { method: string; pattern: RegExp; handle: ParamRoute }[] = [
  { method: "POST", pattern: /^\/v1\/accounts\/([^/]+)\/token$/, handle: mintToken },
  { method: "POST", pattern: /^\/v1\/accounts\/([^/]+)\/watch$/, handle: watchAccount },
  { method: "DELETE", pattern: /^\/v1\/devices\/([^/]+)$/, handle: deleteDevice },
  { method: "DELETE", pattern: /^\/v1\/accounts\/([^/]+)$/, handle: deleteAccount },
  { method: "GET", pattern: /^\/v1\/oauth\/([^/]+)\/start$/, handle: oauthStart },
  { method: "POST", pattern: /^\/v1\/oauth\/([^/]+)\/link-ticket$/, handle: oauthLinkTicket },
  { method: "GET", pattern: /^\/v1\/oauth\/([^/]+)\/callback$/, handle: oauthCallback },
  { method: "GET", pattern: /^\/fake\/oauth\/([^/]+)\/authorize$/, handle: (request, env, provider) => fakeProvider(env, () => fakeAuthorize(provider, request)) },
  { method: "POST", pattern: /^\/fake\/oauth\/([^/]+)\/token$/, handle: fakeToken },
];

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const { pathname } = new URL(request.url);
    const fake = routeFakeProvider(request, env, pathname) ?? routeFakeIssues(request, env, pathname);
    if (fake !== undefined) return fake;
    const route = routes.get(`${request.method} ${pathname}`);
    if (route !== undefined) return route(request, env);
    for (const { method, pattern, handle } of paramRoutes) {
      const param = request.method === method ? pattern.exec(pathname)?.[1] : undefined;
      if (param !== undefined) return handle(request, env, param);
    }
    return failure("not found", 404);
  },
} satisfies ExportedHandler<Env>;

function failure(error: string, status: number): Response {
  return Response.json({ error }, { status });
}

function clientConfig(env: Env): ClientConfig {
  return {
    providers: {
      google: { calendarApi: env.GOOGLE_CALENDAR_API_BASE },
      microsoft: { graphApi: env.GRAPH_API_BASE },
    },
  };
}

async function asUser(
  request: Request,
  env: Env,
  run: (user: PendingUser, stub: DurableObjectStub<UserDO>) => Promise<Response>,
): Promise<Response> {
  const token = parseSessionToken(request.headers.get("authorization"));
  if (!token.ok) return failure(token.error, 401);
  const stub = env.USER.getByName(token.value.userKey);
  const user = stub.authenticate(token.value.secret);
  user.catch(() => undefined);
  try {
    return await run(user, stub);
  } catch (error) {
    if (error instanceof Error && error.message === UNAUTHORIZED_MESSAGE) return failure("invalid session", 401);
    throw error;
  }
}

function openSocket(request: Request, env: Env): Promise<Response> | Response {
  if (request.headers.get("upgrade")?.toLowerCase() !== "websocket") return failure("websocket upgrade required", 426);
  const token = parseSocketToken(request.headers.get("authorization"), new URL(request.url).searchParams.get("token"));
  if (!token.ok) return failure(token.error, 401);
  const headers = new Headers(request.headers);
  headers.set("authorization", `Bearer ${formatSessionToken(token.value)}`);
  return env.USER.getByName(token.value.userKey).fetch(new Request(request, { headers }));
}

function devToolsEnabled(env: Env): boolean {
  return env.MONETA_ENV === "dev" || env.MONETA_ENV === "staging";
}

async function devSession(request: Request, env: Env): Promise<Response> {
  if (env.MONETA_ENV !== "dev") return failure("dev sessions are disabled", 403);
  const body: unknown = await request.json().catch(() => undefined);
  const identity = parseDevSessionRequest(body);
  if (!identity.ok) return failure(identity.error, 400);
  const userKey = await userKeyFor(identity.value, env);
  const session = await env.USER.getByName(userKey).signIn(userKey, identity.value);
  return Response.json({ session });
}

async function postPatches(request: Request, env: Env): Promise<Response> {
  const body: unknown = await request.json().catch(() => undefined);
  return asUser(request, env, async (user) => {
    const patches = parsePatches(body);
    if (!patches.ok) return rejectAfterAuthenticating(user, patches.error);
    return Response.json({ acks: await user.applyPatches(patches.value) });
  });
}

function getRecords(request: Request, env: Env): Promise<Response> {
  const since = parseSince(new URL(request.url).searchParams.get("since"));
  return asUser(request, env, async (user) => {
    if (!since.ok) return rejectAfterAuthenticating(user, since.error);
    return new Response(await user.changesSince(since.value), { headers: { "content-type": "application/json" } });
  });
}

async function rejectAfterAuthenticating(user: PendingUser, error: string): Promise<Response> {
  await user.me();
  return failure(error, 400);
}

async function devAccount(request: Request, env: Env): Promise<Response> {
  if (!devToolsEnabled(env)) return failure("dev accounts are disabled", 403);
  const body: unknown = await request.json().catch(() => undefined);
  return asUser(request, env, async (user, stub) => {
    const grant = parseGrantRequest(body);
    if (!grant.ok) return rejectAfterAuthenticating(user, grant.error);
    await user.me();
    return Response.json({ id: await stub.storeGrant(grant.value.kind, grant.value.email, grant.value.refreshToken) });
  });
}

function mintToken(request: Request, env: Env, rawId: string): Promise<Response> {
  const id = parseAccountId(rawId);
  return asUser(request, env, async (user) => {
    if (!id.ok) return rejectAfterAuthenticating(user, id.error);
    const result = await user.mintToken(id.value);
    if (result.ok) return Response.json(result.token);
    if (result.reason === "needsReauth") return Response.json({ reason: "needsReauth" }, { status: 409 });
    if (result.reason === "notFound") return failure("account not found", 404);
    if (result.reason === "notMintable") return failure("tokens for this account never leave the server", 403);
    return failure("provider unavailable", 502);
  });
}

function deleteAccount(request: Request, env: Env, rawId: string): Promise<Response> {
  const id = parseAccountId(rawId);
  return asUser(request, env, async (user) => {
    if (!id.ok) return rejectAfterAuthenticating(user, id.error);
    await user.removeAccount(id.value);
    return new Response(null, { status: 204 });
  });
}

function watchAccount(request: Request, env: Env, rawId: string): Promise<Response> {
  const id = parseAccountId(rawId);
  return asUser(request, env, async (user) => {
    const calendars = parseWatchRequest(await request.json().catch(() => undefined));
    if (!id.ok) return rejectAfterAuthenticating(user, id.error);
    if (!calendars.ok) return rejectAfterAuthenticating(user, calendars.error);
    const result = await user.watch(id.value, calendars.value);
    if (result.ok) return Response.json({ calendars: calendars.value });
    if (result.reason === "needsReauth") return Response.json({ reason: "needsReauth" }, { status: 409 });
    if (result.reason === "notFound") return failure("account not found", 404);
    if (result.reason === "notCalendar") return failure("only google and microsoft accounts have calendar notifications", 400);
    return failure("provider unavailable", 502);
  });
}

async function postDevice(request: Request, env: Env): Promise<Response> {
  const body: unknown = await request.json().catch(() => undefined);
  return asUser(request, env, async (user) => {
    const device = parseDevice(body);
    if (!device.ok) return rejectAfterAuthenticating(user, device.error);
    return Response.json({ device: await user.registerDevice(device.value) });
  });
}

function deleteDevice(request: Request, env: Env, rawToken: string): Promise<Response> {
  const token = parseDeviceToken(rawToken);
  return asUser(request, env, async (user) => {
    if (!token.ok) return rejectAfterAuthenticating(user, token.error);
    await user.removeDevice(token.value);
    return new Response(null, { status: 204 });
  });
}

function issueFailure(reason: IssueFailure): Response {
  switch (reason) {
    case "badRef":
      return failure("ref is malformed for this provider", 400);
    case "accountNotFound":
      return failure("account not found", 404);
    case "notAnIssueAccount":
      return failure("account is not a GitHub or Linear account", 400);
    case "needsReauth":
      return Response.json({ reason: "needsReauth" }, { status: 409 });
    case "issueNotFound":
      return failure("issue not found", 404);
    case "providerUnavailable":
      return failure("provider unavailable", 502);
  }
}

function searchIssues(request: Request, env: Env): Promise<Response> {
  const search = parseIssueSearch(new URL(request.url).searchParams);
  return asUser(request, env, async (user) => {
    if (!search.ok) return rejectAfterAuthenticating(user, search.error);
    const result = await user.searchIssues(search.value);
    return result.ok ? Response.json({ issues: result.value }) : issueFailure(result.reason);
  });
}

async function importIssue(request: Request, env: Env): Promise<Response> {
  const body: unknown = await request.json().catch(() => undefined);
  return asUser(request, env, async (user) => {
    const parsed = parseIssueImport(body);
    if (!parsed.ok) return rejectAfterAuthenticating(user, parsed.error);
    const result = await user.importIssue(parsed.value);
    return result.ok ? new Response(result.value, { headers: { "content-type": "application/json" } }) : issueFailure(result.reason);
  });
}

async function postGoogleHook(request: Request, env: Env): Promise<Response> {
  const hook = parseGoogleHook(request.headers);
  if (!hook.ok || !(await isGenuineChannelToken(env.ROUTING_KEY, hook.value.token, hook.value.channelId))) return failure("unknown channel", 404);
  const known = await env.USER.getByName(hook.value.token.userKey).receiveGoogleHook(hook.value.channelId, hook.value.state);
  return known ? new Response(null, { status: 200 }) : failure("unknown channel", 404);
}

async function postGraphHook(request: Request, env: Env): Promise<Response> {
  const validationToken = new URL(request.url).searchParams.get("validationToken");
  if (validationToken !== null) {
    return new Response(validationToken, { headers: { "content-type": "text/plain; charset=utf-8", "x-content-type-options": "nosniff" } });
  }
  const parsed = parseGraphNotifications(await request.json().catch(() => undefined));
  if (!parsed.ok) return failure(parsed.error, 400);
  const byUser = new Map<UserKey, GraphNotification[]>();
  for (const notification of parsed.value) {
    const userKey = await userKeyOfGenuineClientState(env.ROUTING_KEY, notification.clientState);
    if (userKey !== undefined) byUser.set(userKey, [...(byUser.get(userKey) ?? []), notification]);
  }
  if (byUser.size === 0) return failure("unknown clientState", 401);
  await Promise.all([...byUser].map(([userKey, notifications]) => env.USER.getByName(userKey).receiveGraphNotifications(notifications)));
  return new Response(null, { status: 202 });
}

function fakeProvider(env: Env, respond: () => Promise<Response> | Response): Promise<Response> | Response {
  if (!devToolsEnabled(env)) return failure("fake providers are disabled", 403);
  return respond();
}

function fakeToken(request: Request, env: Env, provider: string): Promise<Response> | Response {
  return fakeProvider(env, () => fakeTokenEndpoint(provider, request));
}

type Completion = { param: "session" | "account" | "error"; value: string };

function redirectTo(location: string): Response {
  return new Response(null, { status: 302, headers: { location, "cache-control": "no-store" } });
}

function redirectWith(returnUrl: string, completion: Completion): Response {
  const target = new URL(returnUrl);
  target.searchParams.set(completion.param, completion.value);
  return redirectTo(target.href);
}

async function oauthStart(request: Request, env: Env, rawProvider: string): Promise<Response> {
  const provider = parseAccountKind(rawProvider);
  if (!provider.ok) return failure("not found", 404);
  const { searchParams, origin } = new URL(request.url);
  const start = parseStartRequest(provider.value, searchParams);
  if (!start.ok) return failure(start.error, 400);
  if (start.value.intent.tag === "link") {
    const { ticket } = start.value.intent;
    if (!(await env.USER.getByName(ticket.userKey).redeemLinkTicket(ticket.secret, provider.value))) return failure("invalid link ticket", 401);
  }
  return redirectTo(await authorizationUrl(env, origin, provider.value, start.value));
}

async function oauthLinkTicket(request: Request, env: Env, rawProvider: string): Promise<Response> {
  const provider = parseAccountKind(rawProvider);
  if (!provider.ok) return failure("not found", 404);
  const body: unknown = await request.json().catch(() => undefined);
  return asUser(request, env, async (user) => {
    const returnUrl = parseLinkTicketRequest(body);
    if (!returnUrl.ok) return rejectAfterAuthenticating(user, returnUrl.error);
    const ticket = await user.issueLinkTicket(provider.value);
    const url = new URL(`/v1/oauth/${provider.value}/start`, request.url);
    url.search = new URLSearchParams({ intent: "link", ticket: formatLinkTicket(ticket), return: returnUrl.value }).toString();
    return Response.json({ url: url.href });
  });
}

async function oauthCallback(request: Request, env: Env, rawProvider: string): Promise<Response> {
  const provider = parseAccountKind(rawProvider);
  if (!provider.ok) return failure("not found", 404);
  const { searchParams, origin } = new URL(request.url);
  const state = await readState(env, provider.value, searchParams.get("state"));
  if (!state.ok) return failure(state.error, 400);
  const { returnUrl, intent, verifier } = state.value;
  const code = searchParams.get("code");
  if (searchParams.has("error")) return redirectWith(returnUrl, { param: "error", value: "access_denied" });
  if (code === null || code === "") return redirectWith(returnUrl, { param: "error", value: "invalid_request" });
  const exchange = await exchangeCode(env, origin, provider.value, code, verifier);
  if (!exchange.ok) return redirectWith(returnUrl, { param: "error", value: exchange.error });
  const { account, grant } = exchange;
  const completion = intent.tag === "signin" ? await completeSignIn(env, provider.value, account, grant) : await completeLink(env, intent.userKey, provider.value, account, grant);
  return redirectWith(returnUrl, completion);
}

async function completeSignIn(env: Env, provider: AccountKind, account: ProviderAccount, grant: string): Promise<Completion> {
  const identity = isSignInKind(provider) && account.subject !== null ? parseProviderIdentity(provider, account.subject) : null;
  if (identity === null || !identity.ok) return { param: "error", value: "account_unreadable" };
  const userKey = await userKeyFor(identity.value, env);
  const stub = env.USER.getByName(userKey);
  const session = await stub.signIn(userKey, identity.value);
  await stub.storeGrant(provider, account.email, grant);
  return { param: "session", value: session };
}

async function completeLink(env: Env, userKey: UserKey, provider: AccountKind, account: ProviderAccount, grant: string): Promise<Completion> {
  return { param: "account", value: await env.USER.getByName(userKey).storeGrant(provider, account.email, grant) };
}
