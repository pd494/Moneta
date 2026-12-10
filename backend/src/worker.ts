import { authorizationUrl, exchangeCode, readState, userKeyFor, type ProviderAccount } from "./oauth";
import {
  formatLinkTicket,
  formatSessionToken,
  isSignInKind,
  parseAccountId,
  parseAccountKind,
  parseCodeRequest,
  parseDevSessionRequest,
  parseDevice,
  parseDeviceToken,
  parseGoogleHook,
  parseGraphNotifications,
  parseGrantRequest,
  parseLinkTicketRequest,
  parsePatches,
  parseProviderIdentity,
  parseSince,
  parseSessionToken,
  parseStartRequest,
  type AccountKind,
  parseWatchRequest,
  type GraphNotification,
  type UserKey,
} from "./protocol";
import { isGenuineChannelToken } from "./channels";
import { userKeyOfGenuineClientState } from "./graph-subscriptions";
import { UNAUTHORIZED_MESSAGE, type UserDO } from "./user-do";

export { UserDO } from "./user-do";

export interface Env {
  USER: DurableObjectNamespace<UserDO>;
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
  APNS_BUNDLE_IDS: string;
}

const MAX_NOTIFICATIONS = 1000;

type PendingUser = ReturnType<DurableObjectStub<UserDO>["authenticate"]>;
type Route = (request: Request, env: Env) => Promise<Response> | Response;
type ParamRoute = (request: Request, env: Env, param: string) => Promise<Response> | Response;

const routes = new Map<string, Route>([
  ["GET /v1/config", (_request, env) => Response.json({ providers: { google: { calendarApi: env.GOOGLE_CALENDAR_API_BASE }, microsoft: { graphApi: env.GRAPH_API_BASE } } })],
  ["GET /v1/me", (request, env) => asUser(request, env, async (user) => Response.json(await user.me()))],
  ["POST /v1/session", postSession],
  ["DELETE /v1/session", signOut],
  ["DELETE /v1/sessions", signOutEverywhere],
  ["POST /v1/records/patches", postPatches],
  ["GET /v1/records", getRecords],
  ["POST /v1/devices", postDevice],
  ["GET /v1/devices", (request, env) => asUser(request, env, async (user) => Response.json({ devices: await user.listDevices() }))],
  ["GET /v1/socket", openSocket],
  ["POST /v1/hooks/google", postGoogleHook],
  ["POST /v1/hooks/graph", postGraphHook],
  ["POST /v1/dev/session", devSession],
  ["POST /v1/dev/accounts", devAccount],
]);

const paramRoutes: readonly { method: string; pattern: RegExp; handle: ParamRoute }[] = [
  { method: "POST", pattern: /^\/v1\/accounts\/([^/]+)\/token$/, handle: mintToken },
  { method: "POST", pattern: /^\/v1\/accounts\/([^/]+)\/watch$/, handle: watchAccount },
  { method: "POST", pattern: /^\/v1\/accounts\/([^/]+)\/confirm$/, handle: confirmAccount },
  { method: "DELETE", pattern: /^\/v1\/devices\/([^/]+)$/, handle: deleteDevice },
  { method: "DELETE", pattern: /^\/v1\/accounts\/([^/]+)$/, handle: deleteAccount },
  { method: "GET", pattern: /^\/v1\/oauth\/([^/]+)\/start$/, handle: oauthStart },
  { method: "POST", pattern: /^\/v1\/oauth\/([^/]+)\/link-ticket$/, handle: oauthLinkTicket },
  { method: "GET", pattern: /^\/v1\/oauth\/([^/]+)\/callback$/, handle: oauthCallback },
];

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    try {
      return await dispatch(request, env);
    } catch (error) {
      if (error instanceof PayloadTooLarge) return failure("payload too large", 413);
      throw error;
    }
  },
} satisfies ExportedHandler<Env>;

async function dispatch(request: Request, env: Env): Promise<Response> {
  const { pathname } = new URL(request.url);
  const route = routes.get(`${request.method} ${pathname}`);
  if (route !== undefined) return route(request, env);
  for (const { method, pattern, handle } of paramRoutes) {
    const param = request.method === method ? pattern.exec(pathname)?.[1] : undefined;
    if (param !== undefined) return handle(request, env, param);
  }
  return failure("not found", 404);
}

class PayloadTooLarge extends Error {}

async function readJson(request: Request, limit = 1024 * 1024): Promise<unknown> {
  let size = 0;
  const capped = request.body?.pipeThrough(
    new TransformStream<Uint8Array, Uint8Array>({
      transform(chunk, controller) {
        size += chunk.byteLength;
        if (size > limit) controller.error(new PayloadTooLarge());
        else controller.enqueue(chunk);
      },
    }),
  );
  const body: unknown = await new Response(capped).json().catch(() => undefined);
  if (size > limit) throw new PayloadTooLarge();
  return body;
}

function failure(error: string, status: number): Response {
  return Response.json({ error }, { status });
}

function refusal(reason: "notFound" | "notCalendar" | "needsReauth" | "providerUnavailable"): Response {
  if (reason === "needsReauth") return Response.json({ reason }, { status: 409 });
  if (reason === "notFound") return failure("account not found", 404);
  if (reason === "notCalendar") return failure("only google and microsoft accounts have calendar notifications", 400);
  return failure("provider unavailable", 502);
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
  const token = parseSessionToken(request.headers.get("authorization"));
  if (!token.ok) return failure(token.error, 401);
  const headers = new Headers(request.headers);
  headers.set("authorization", `Bearer ${formatSessionToken(token.value)}`);
  return env.USER.getByName(token.value.userKey).fetch(new Request(request, { headers }));
}

async function devSession(request: Request, env: Env): Promise<Response> {
  if (env.MONETA_ENV !== "dev") return failure("dev sessions are disabled", 403);
  const identity = parseDevSessionRequest(await readJson(request));
  if (!identity.ok) return failure(identity.error, 400);
  const userKey = await userKeyFor(identity.value, env);
  const session = await env.USER.getByName(userKey).signIn(userKey, identity.value);
  return Response.json({ session });
}

async function postPatches(request: Request, env: Env): Promise<Response> {
  return asUser(request, env, async (user) => {
    await user.me();
    const patches = parsePatches(await readJson(request, 4 * 1024 * 1024));
    if (!patches.ok) return failure(patches.error, 400);
    const acks = await user.applyPatches(patches.value);
    return acks === null ? failure("record limit reached", 409) : Response.json({ acks });
  });
}

function getRecords(request: Request, env: Env): Promise<Response> {
  const query = new URL(request.url).searchParams;
  const since = parseSince(query.get("since"));
  return asUser(request, env, async (user) => {
    if (!since.ok) return rejectAfterAuthenticating(user, since.error);
    return new Response(await user.changesSince(since.value, query.get("live") === "1"), { headers: { "content-type": "application/json" } });
  });
}

async function rejectAfterAuthenticating(user: PendingUser, error: string): Promise<Response> {
  await user.me();
  return failure(error, 400);
}

async function devAccount(request: Request, env: Env): Promise<Response> {
  if (env.MONETA_ENV !== "dev" && env.MONETA_ENV !== "staging") return failure("dev accounts are disabled", 403);
  return asUser(request, env, async (user, stub) => {
    await user.me();
    const grant = parseGrantRequest(await readJson(request));
    if (!grant.ok) return failure(grant.error, 400);
    return Response.json({ id: await stub.storeGrant(grant.value.kind, grant.value.email, grant.value.refreshToken) });
  });
}

function mintToken(request: Request, env: Env, rawId: string): Promise<Response> {
  const id = parseAccountId(rawId);
  return asUser(request, env, async (user) => {
    if (!id.ok) return rejectAfterAuthenticating(user, id.error);
    const result = await user.mintToken(id.value);
    return result.ok ? Response.json(result.token) : refusal(result.reason);
  });
}

async function postSession(request: Request, env: Env): Promise<Response> {
  const code = parseCodeRequest(await readJson(request));
  if (!code.ok) return failure(code.error, 400);
  const session = await env.USER.getByName(code.value.userKey).openSession(code.value.secret);
  return session === null ? failure("invalid code", 401) : Response.json({ session });
}

function confirmAccount(request: Request, env: Env, rawId: string): Promise<Response> {
  const id = parseAccountId(rawId);
  return asUser(request, env, async (user) => {
    await user.me();
    const code = parseCodeRequest(await readJson(request));
    if (!id.ok) return failure(id.error, 400);
    if (!code.ok) return failure(code.error, 400);
    if (!(await user.confirmAccount(id.value, code.value.secret))) return failure("invalid code", 403);
    return new Response(null, { status: 204 });
  });
}

function signOut(request: Request, env: Env): Promise<Response> {
  return asUser(request, env, async (user) => {
    await user.signOut();
    return new Response(null, { status: 204 });
  });
}

function signOutEverywhere(request: Request, env: Env): Promise<Response> {
  return asUser(request, env, async (user) => {
    await user.signOutEverywhere();
    return new Response(null, { status: 204 });
  });
}

function deleteAccount(request: Request, env: Env, rawId: string): Promise<Response> {
  const id = parseAccountId(rawId);
  return asUser(request, env, async (user) => {
    if (!id.ok) return rejectAfterAuthenticating(user, id.error);
    if (!(await user.removeAccount(id.value))) return refusal("providerUnavailable");
    return new Response(null, { status: 204 });
  });
}

function watchAccount(request: Request, env: Env, rawId: string): Promise<Response> {
  const id = parseAccountId(rawId);
  return asUser(request, env, async (user) => {
    await user.me();
    const calendars = parseWatchRequest(await readJson(request));
    if (!id.ok) return failure(id.error, 400);
    if (!calendars.ok) return failure(calendars.error, 400);
    const result = await user.watch(id.value, calendars.value);
    return result.ok ? Response.json({ calendars: result.calendars }) : refusal(result.reason);
  });
}

async function postDevice(request: Request, env: Env): Promise<Response> {
  return asUser(request, env, async (user) => {
    await user.me();
    const device = parseDevice(await readJson(request));
    if (!device.ok) return failure(device.error, 400);
    if (!env.APNS_BUNDLE_IDS.split(",").includes(device.value.bundleId)) return failure("bundleId is not allowed", 400);
    const registered = await user.registerDevice(device.value);
    return registered === null ? failure("device limit reached", 409) : Response.json({ device: registered });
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
  const parsed = parseGraphNotifications(await readJson(request));
  if (!parsed.ok) return failure(parsed.error, 400);
  if (parsed.value.length > MAX_NOTIFICATIONS) return failure("too many notifications", 400);
  const byUser = new Map<UserKey, GraphNotification[]>();
  for (const notification of parsed.value) {
    const userKey = await userKeyOfGenuineClientState(env.ROUTING_KEY, notification.clientState);
    if (userKey !== undefined) byUser.set(userKey, [...(byUser.get(userKey) ?? []), notification]);
  }
  if (byUser.size === 0) return failure("unknown clientState", 401);
  await Promise.all([...byUser].map(([userKey, notifications]) => env.USER.getByName(userKey).receiveGraphNotifications(notifications)));
  return new Response(null, { status: 202 });
}

type Completion = Record<string, string>;

function redirectTo(location: string): Response {
  return new Response(null, { status: 302, headers: { location, "cache-control": "no-store" } });
}

function redirectWith(returnUrl: string, completion: Completion): Response {
  const target = new URL(returnUrl);
  for (const [name, value] of Object.entries(completion)) target.searchParams.set(name, value);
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
  return asUser(request, env, async (user) => {
    await user.me();
    const returnUrl = parseLinkTicketRequest(await readJson(request));
    if (!returnUrl.ok) return failure(returnUrl.error, 400);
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
  if (searchParams.has("error")) return redirectWith(returnUrl, { error: "access_denied" });
  if (code === null || code === "") return redirectWith(returnUrl, { error: "invalid_request" });
  const exchange = await exchangeCode(env, origin, provider.value, code, verifier);
  if (!exchange.ok) return redirectWith(returnUrl, { error: exchange.error });
  if (intent.tag === "signin") return redirectWith(returnUrl, await completeSignIn(env, provider.value, exchange.account, exchange.grant));
  const { id, code: confirmation } = await env.USER.getByName(intent.userKey).holdGrant(provider.value, exchange.account.email, exchange.grant);
  return redirectWith(returnUrl, { account: id, code: confirmation });
}

async function completeSignIn(env: Env, provider: AccountKind, account: ProviderAccount, grant: string): Promise<Completion> {
  const identity = isSignInKind(provider) && account.subject !== null ? parseProviderIdentity(provider, account.subject) : null;
  if (identity === null || !identity.ok) return { error: "account_unreadable" };
  const userKey = await userKeyFor(identity.value, env);
  const stub = env.USER.getByName(userKey);
  const code = await stub.signInCode(userKey, identity.value);
  await stub.storeGrant(provider, account.email, grant);
  return { code };
}
