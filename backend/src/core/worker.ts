import { authorizationUrl, exchangeCode, readState, type AuthorizationState } from "../auth/oauth";
import { isGenuineChannelToken } from "../calendar-push/google-channels";
import { userKeyOfGenuineClientState } from "../calendar-push/graph-subscriptions";
import {
  isAccountKind,
  isJsonObject,
  parseAccountId,
  parseDevSessionRequest,
  parseDevice,
  parseDeviceToken,
  parseGoogleHook,
  parseGraphNotifications,
  parseGrantRequest,
  parseLinkTicket,
  parsePatches,
  parseReturnUrl,
  parseSessionRequest,
  parseSessionToken,
  parseStartRequest,
  parseWatchRequest,
  userKeyFor,
  type AccountKind,
  type GraphNotification,
  type Identity,
  type Seq,
  type UserKey,
  type WatchResult,
} from "./protocol";
import type { AuthedUser, OpenSessionResult, UserDO } from "./user-durable-object";

export { UserDO } from "./user-durable-object";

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
  APNS_TEAM_ID: string | undefined;
  APNS_KEY_ID: string | undefined;
  APNS_KEY: string | undefined;
  APNS_BUNDLE_IDS: string;
}

type Route = (request: Request, env: Env) => Promise<Response> | Response;
type ParamRoute = (request: Request, env: Env, param: string) => Promise<Response> | Response;

const MAX_JSON_BYTES = 1024 * 1024;
const ACCESS_DENIED = "access_denied";
const MAX_NOTIFICATIONS = 1000;
const MAX_PATCH_BODY_BYTES = 4 * 1024 * 1024;
const SINCE_PATTERN = /^\d{1,15}$/;

const routes = new Map<string, Route>([
  ["GET /v1/me", (request, env) => asUser(request, env, async (user) => Response.json(await user.me()))],
  ["POST /v1/session", postSession],
  ["DELETE /v1/session", (request, env) => asUser(request, env, async (user) => {
    await user.signOut();
    return new Response(null, { status: 204 });
  })],
  ["DELETE /v1/sessions", (request, env) => asUser(request, env, async (user) => {
    await user.signOutEverywhere();
    return new Response(null, { status: 204 });
  })],
  ["POST /v1/records/patches", postPatches],
  ["GET /v1/records", getRecords],
  ["POST /v1/devices", postDevice],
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
      if (error instanceof InvalidJson) return failure("body must be JSON", 400);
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
class InvalidJson extends Error {}

async function readJson(request: Request, limit = MAX_JSON_BYTES): Promise<unknown> {
  const chunks: Uint8Array[] = [];
  let size = 0;
  for await (const chunk of request.body ?? []) {
    size += chunk.byteLength;
    if (size > limit) throw new PayloadTooLarge();
    chunks.push(chunk);
  }
  const text = await new Blob(chunks).text();
  try {
    return JSON.parse(text);
  } catch {
    throw new InvalidJson();
  }
}

function failure(error: string, status: number): Response {
  return Response.json({ error }, { status });
}

function refusal(reason: Extract<WatchResult, { ok: false }>["reason"]): Response {
  if (reason === "needsReauth") return Response.json({ reason }, { status: 409 });
  if (reason === "notFound") return failure("account not found", 404);
  if (reason === "notCalendar") return failure("only google and microsoft accounts have calendar notifications", 400);
  return failure("provider unavailable", 502);
}

function sessionRefusal(reason: Extract<OpenSessionResult, { ok: false }>["reason"]): Response {
  if (reason === "wrongVerifier") return failure("verifier does not match", 400);
  return failure("invalid code", 401);
}

async function asUser(request: Request, env: Env, run: (user: Rpc.Stub<AuthedUser>) => Promise<Response>): Promise<Response> {
  const token = parseSessionToken(request.headers.get("authorization"));
  if (!token.ok) return failure(token.error, 401);
  const user = await env.USER.getByName(token.value.userKey).authenticate(token.value.secret);
  if (user === null) return failure("invalid session", 401);
  return run(user);
}

async function devSession(request: Request, env: Env): Promise<Response> {
  if (env.MONETA_ENV !== "dev") return failure("dev sessions are disabled", 403);
  const identity = parseDevSessionRequest(await readJson(request));
  if (!identity.ok) return failure(identity.error, 400);
  const userKey = await userKeyFor(env.ROUTING_KEY, identity.value);
  const session = await env.USER.getByName(userKey).signIn(userKey, identity.value);
  return Response.json({ session });
}

function openSocket(request: Request, env: Env): Promise<Response> | Response {
  if (request.headers.get("upgrade")?.toLowerCase() !== "websocket") return failure("websocket upgrade required", 426);
  const token = parseSessionToken(request.headers.get("authorization"));
  if (!token.ok) return failure(token.error, 401);
  return env.USER.getByName(token.value.userKey).fetch(request);
}

function postPatches(request: Request, env: Env): Promise<Response> {
  return asUser(request, env, async (user) => {
    const patches = parsePatches(await readJson(request, MAX_PATCH_BODY_BYTES));
    if (!patches.ok) return failure(patches.error, 400);
    return Response.json({ acks: await user.applyPatches(patches.value) });
  });
}

function getRecords(request: Request, env: Env): Promise<Response> {
  const since = new URL(request.url).searchParams.get("since") ?? "0";
  return asUser(request, env, async (user) => {
    if (!SINCE_PATTERN.test(since)) return failure("since must be a non-negative integer", 400);
    return new Response(await user.changesSince(Number(since) as Seq), { headers: { "content-type": "application/json" } });
  });
}

async function devAccount(request: Request, env: Env): Promise<Response> {
  if (env.MONETA_ENV !== "dev") return failure("dev accounts are disabled", 403);
  return asUser(request, env, async (user) => {
    const grant = parseGrantRequest(await readJson(request));
    if (!grant.ok) return failure(grant.error, 400);
    return Response.json({ id: await user.storeGrant(grant.value.kind, grant.value.email, grant.value.refreshToken) });
  });
}

function mintToken(request: Request, env: Env, rawId: string): Promise<Response> {
  const id = parseAccountId(rawId);
  return asUser(request, env, async (user) => {
    if (!id.ok) return failure(id.error, 400);
    const result = await user.mintToken(id.value);
    return result.ok ? Response.json(result.token) : refusal(result.reason);
  });
}

async function postSession(request: Request, env: Env): Promise<Response> {
  const signIn = parseSessionRequest(await readJson(request));
  if (!signIn.ok) return failure(signIn.error, 400);
  const { code, verifier } = signIn.value;
  const opened = await env.USER.getByName(code.userKey).openSession(code.secret, verifier);
  return opened.ok ? Response.json({ session: opened.session }) : sessionRefusal(opened.reason);
}

function confirmAccount(request: Request, env: Env, rawId: string): Promise<Response> {
  const id = parseAccountId(rawId);
  return asUser(request, env, async (user) => {
    const body = await readJson(request);
    const code = parseLinkTicket(isJsonObject(body) ? body["code"] : null);
    if (!id.ok) return failure(id.error, 400);
    if (!code.ok) return failure(code.error, 400);
    if (!(await user.confirmAccount(id.value, code.value.secret))) return failure("invalid code", 403);
    return new Response(null, { status: 204 });
  });
}

function deleteAccount(request: Request, env: Env, rawId: string): Promise<Response> {
  const id = parseAccountId(rawId);
  return asUser(request, env, async (user) => {
    if (!id.ok) return failure(id.error, 400);
    if (!(await user.removeAccount(id.value))) return refusal("providerUnavailable");
    return new Response(null, { status: 204 });
  });
}

function watchAccount(request: Request, env: Env, rawId: string): Promise<Response> {
  const id = parseAccountId(rawId);
  return asUser(request, env, async (user) => {
    const calendars = parseWatchRequest(await readJson(request));
    if (!id.ok) return failure(id.error, 400);
    if (!calendars.ok) return failure(calendars.error, 400);
    const result = await user.watch(id.value, calendars.value);
    return result.ok ? Response.json({ calendars: result.calendars }) : refusal(result.reason);
  });
}

function postDevice(request: Request, env: Env): Promise<Response> {
  return asUser(request, env, async (user) => {
    const device = parseDevice(await readJson(request));
    if (!device.ok) return failure(device.error, 400);
    if (!env.APNS_BUNDLE_IDS.split(",").includes(device.value.bundleId)) return failure("bundleId is not allowed", 400);
    if (!(await user.registerDevice(device.value))) return failure("device limit reached", 409);
    return Response.json({ device: device.value });
  });
}

function deleteDevice(request: Request, env: Env, rawToken: string): Promise<Response> {
  const token = parseDeviceToken(rawToken);
  return asUser(request, env, async (user) => {
    if (!token.ok) return failure(token.error, 400);
    await user.removeDevice(token.value);
    return new Response(null, { status: 204 });
  });
}

async function postGoogleHook(request: Request, env: Env): Promise<Response> {
  const hook = parseGoogleHook(request.headers);
  if (!hook.ok || !(await isGenuineChannelToken(env.ROUTING_KEY, hook.value))) return failure("unknown channel", 404);
  const known = await env.USER.getByName(hook.value.userKey).receiveGoogleHook(hook.value.channelId, hook.value.state);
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
    if (userKey === undefined) continue;
    const forUser = byUser.get(userKey) ?? [];
    forUser.push(notification);
    byUser.set(userKey, forUser);
  }
  if (byUser.size === 0) return failure("unknown clientState", 401);
  await Promise.all([...byUser].map(([userKey, notifications]) => env.USER.getByName(userKey).receiveGraphNotifications(notifications)));
  return new Response(null, { status: 202 });
}

function redirectTo(location: string): Response {
  return new Response(null, { status: 302, headers: { location, "cache-control": "no-store" } });
}

async function oauthStart(request: Request, env: Env, provider: string): Promise<Response> {
  if (!isAccountKind(provider)) return failure("not found", 404);
  const { searchParams, origin } = new URL(request.url);
  const start = parseStartRequest(provider, searchParams);
  if (!start.ok) return failure(start.error, 400);
  const { returnUrl } = start.value;
  if (start.value.intent === "signin") return redirectTo(await authorizationUrl(env, origin, provider, returnUrl, { intent: "signin", challenge: start.value.challenge }));
  const { ticket } = start.value;
  if (!(await env.USER.getByName(ticket.userKey).redeemLinkTicket(ticket.secret, provider))) return failure("invalid link ticket", 401);
  return redirectTo(await authorizationUrl(env, origin, provider, returnUrl, { intent: "link", userKey: ticket.userKey }));
}

async function oauthLinkTicket(request: Request, env: Env, provider: string): Promise<Response> {
  if (!isAccountKind(provider)) return failure("not found", 404);
  return asUser(request, env, async (user) => {
    const body = await readJson(request);
    const returnUrl = parseReturnUrl(isJsonObject(body) ? body["return"] : null);
    if (!returnUrl.ok) return failure(returnUrl.error, 400);
    const url = new URL(`/v1/oauth/${provider}/start`, request.url);
    url.search = new URLSearchParams({ intent: "link", ticket: await user.issueLinkTicket(provider), return: returnUrl.value }).toString();
    return Response.json({ url: url.href });
  });
}

async function oauthCallback(request: Request, env: Env, provider: string): Promise<Response> {
  if (!isAccountKind(provider)) return failure("not found", 404);
  const { searchParams, origin } = new URL(request.url);
  const state = await readState(env, provider, searchParams.get("state") ?? "");
  if (state === null) return failure("invalid state", 400);
  const outcome = await completeAuthorization(env, origin, provider, searchParams, state);
  const target = new URL(state.returnUrl);
  for (const [name, value] of Object.entries(outcome)) target.searchParams.set(name, value);
  return redirectTo(target.href);
}

async function completeAuthorization(env: Env, origin: string, provider: AccountKind, params: URLSearchParams, state: AuthorizationState): Promise<Record<string, string>> {
  const providerError = params.get("error");
  if (providerError !== null) return { error: providerError === ACCESS_DENIED ? ACCESS_DENIED : "provider_error" };
  const code = params.get("code");
  if (!code) return { error: "invalid_request" };
  const exchange = await exchangeCode(env, origin, provider, code, state.verifier);
  if (typeof exchange === "string") return { error: exchange };
  const { account, grant } = exchange;
  if (state.intent === "link") {
    const held = await env.USER.getByName(state.userKey).holdGrant(provider, account.email, grant);
    return { account: held.id, code: held.code };
  }
  if (account.subject === null) return { error: "account_unreadable" };
  const identity = `${provider}:${account.subject}` as Identity;
  const userKey = await userKeyFor(env.ROUTING_KEY, identity);
  return { code: await env.USER.getByName(userKey).signInCode(userKey, identity, provider, account.email, grant, state.challenge) };
}
