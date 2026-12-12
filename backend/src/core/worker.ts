import { parseDevSessionRequest, parsePatches, parseSessionToken, userKeyFor, type Seq } from "./protocol";
import type { AuthedUser, UserDO } from "./user-durable-object";

export { UserDO } from "./user-durable-object";

export interface Env {
  USER: DurableObjectNamespace<UserDO>;
  MONETA_ENV: "dev" | "staging" | "production";
  ROUTING_KEY: string;
}

type Route = (request: Request, env: Env) => Promise<Response> | Response;

const MAX_JSON_BYTES = 1024 * 1024;
const MAX_PATCH_BODY_BYTES = 4 * 1024 * 1024;
const SINCE_PATTERN = /^\d{1,15}$/;

const routes = new Map<string, Route>([
  ["GET /v1/me", (request, env) => asUser(request, env, async (user) => Response.json(await user.me()))],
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
  ["GET /v1/socket", openSocket],
  ["POST /v1/dev/session", devSession],
]);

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
