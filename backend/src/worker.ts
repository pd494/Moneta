import {
  formatSessionToken,
  parseAccountId,
  parseDevSessionRequest,
  parseGrantRequest,
  parsePatches,
  parseSince,
  parseSessionToken,
  parseSocketToken,
  userKeyFromDigest,
  type ClientConfig,
  type Identity,
  type UserKey,
} from "./protocol";
import { routeFakeGoogle } from "./fake/fake-google-route";
import type { FakeProviderDO } from "./fake/fake-provider-do";
import { UNAUTHORIZED_MESSAGE, type UserDO } from "./user-do";
import { fakeTokenEndpoint } from "./fake/token-endpoint";

export { FakeProviderDO } from "./fake/fake-provider-do";
export { UserDO } from "./user-do";

export interface Env {
  USER: DurableObjectNamespace<UserDO>;
  FAKE_PROVIDER?: DurableObjectNamespace<FakeProviderDO>;
  MONETA_ENV: "dev" | "staging" | "production";
  ROUTING_KEY: string;
  GOOGLE_CALENDAR_API_BASE: string;
  GRAPH_API_BASE: string;
  VAULT_KEY: string;
  GOOGLE_TOKEN_URL: string;
  GOOGLE_CLIENT_ID: string;
  GOOGLE_CLIENT_SECRET: string;
  MICROSOFT_TOKEN_URL: string;
  MICROSOFT_CLIENT_ID: string;
  MICROSOFT_CLIENT_SECRET: string;
}

type PendingUser = ReturnType<DurableObjectStub<UserDO>["authenticate"]>;
type Route = (request: Request, env: Env) => Promise<Response> | Response;
type ParamRoute = (request: Request, env: Env, param: string) => Promise<Response> | Response;

const routes = new Map<string, Route>([
  ["GET /v1/config", (_request, env) => Response.json(clientConfig(env))],
  ["GET /v1/me", (request, env) => asUser(request, env, async (user) => Response.json(await user.me()))],
  ["POST /v1/records/patches", postPatches],
  ["GET /v1/records", getRecords],
  ["GET /v1/socket", openSocket],
  ["POST /v1/dev/session", devSession],
  ["POST /v1/dev/accounts", devAccount],
]);

const paramRoutes: readonly { method: string; pattern: RegExp; handle: ParamRoute }[] = [
  { method: "POST", pattern: /^\/v1\/accounts\/([^/]+)\/token$/, handle: mintToken },
  { method: "DELETE", pattern: /^\/v1\/accounts\/([^/]+)$/, handle: deleteAccount },
  { method: "POST", pattern: /^\/fake\/oauth\/([^/]+)\/token$/, handle: fakeToken },
];

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const { pathname } = new URL(request.url);
    const fake = routeFakeGoogle(request, env, pathname);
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

async function userKeyFor(identity: Identity, env: Env): Promise<UserKey> {
  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey("raw", encoder.encode(env.ROUTING_KEY), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return userKeyFromDigest(await crypto.subtle.sign("HMAC", key, encoder.encode(identity)));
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
  if (!devToolsEnabled(env)) return failure("dev sessions are disabled", 403);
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

function fakeToken(request: Request, env: Env, provider: string): Promise<Response> | Response {
  if (!devToolsEnabled(env)) return failure("fake providers are disabled", 403);
  return fakeTokenEndpoint(provider, request);
}
