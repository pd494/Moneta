import {
  formatSessionToken,
  parseDevSessionRequest,
  parsePatches,
  parseSince,
  parseSessionToken,
  parseSocketToken,
  userKeyFromDigest,
  type ClientConfig,
  type Identity,
  type UserKey,
} from "./protocol";
import { UNAUTHORIZED_MESSAGE, type UserDO } from "./user-do";

export { UserDO } from "./user-do";

export interface Env {
  USER: DurableObjectNamespace<UserDO>;
  MONETA_ENV: "dev" | "staging" | "production";
  ROUTING_KEY: string;
  GOOGLE_CALENDAR_API_BASE: string;
  GRAPH_API_BASE: string;
}

type PendingUser = ReturnType<DurableObjectStub<UserDO>["authenticate"]>;
type Route =(request: Request, env: Env) => Promise<Response> | Response;

const routes = new Map<string, Route>([
  ["GET /v1/config", (_request, env) => Response.json(clientConfig(env))],
  ["GET /v1/me", (request, env) => asUser(request, env, async (user) => Response.json(await user.me()))],
  ["POST /v1/records/patches", postPatches],
  ["GET /v1/records", getRecords],
  ["GET /v1/socket", openSocket],
  ["POST /v1/dev/session", devSession],
]);

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const route = routes.get(`${request.method} ${new URL(request.url).pathname}`);
    return route === undefined ? failure("not found", 404) : route(request, env);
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

async function asUser(request: Request, env: Env, run: (user: PendingUser) => Promise<Response>): Promise<Response> {
  const token = parseSessionToken(request.headers.get("authorization"));
  if (!token.ok) return failure(token.error, 401);
  const user = env.USER.getByName(token.value.userKey).authenticate(token.value.secret);
  user.catch(() => undefined);
  try {
    return await run(user);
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

async function devSession(request: Request, env: Env): Promise<Response> {
  if (env.MONETA_ENV !== "dev" && env.MONETA_ENV !== "staging") return failure("dev sessions are disabled", 403);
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
