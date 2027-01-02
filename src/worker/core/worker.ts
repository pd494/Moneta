import { AuthorizationError, CimdFetchError, OAuthError, OAuthProvider, type OAuthHelpers } from "@cloudflare/workers-oauth-provider";
import { env } from "cloudflare:workers";
import { Hono, type Context } from "hono";
import { bodyLimit } from "hono/body-limit";
import { deleteCookie, getCookie } from "hono/cookie";
import { createMiddleware } from "hono/factory";
import { HTTPException } from "hono/http-exception";
import type { ContentfulStatusCode } from "hono/utils/http-status";
import { getPath } from "hono/utils/url";
import type { z } from "zod";
import { AppleId } from "../auth/apple-id";
import { BookingRequest } from "../booking/booking";
import { bookedPage, offerPage, refusalPage } from "../booking/booking-page";
import { consentPage } from "../auth/consent-page";
import { OAuth } from "../auth/oauth";
import { GoogleChannels } from "../push/google-channels";
import { GraphSubscriptions } from "../push/graph-subscriptions";
import { randomSecret, sameText, sha256, toHex } from "./crypto";
import {
  AccountId,
  AppleSignIn,
  Confirm,
  DesignChanges,
  Device,
  DeviceToken,
  GoogleHook,
  GraphHook,
  LinkTicketRequest,
  LiveActivity,
  McpProps,
  MintRequest,
  OAUTH_KINDS,
  Patches,
  Provider,
  SessionRequest,
  SIGN_IN_KINDS,
  Since,
  Start,
  BookingTicket,
  Ticket,
  WatchRequest,
  sessionToken,
  type AccountKind,
  type GraphNotification,
  type Refusal,
  type UserKey,
} from "./protocol";
import type { Session } from "./session";
import type { UserDO } from "./user-durable-object";

export { UserDO } from "./user-durable-object";

export interface Env {
  USER_REQUESTS: RateLimit;
  OPEN_REQUESTS: RateLimit;
  USER: DurableObjectNamespace<UserDO>;
  OAUTH_KV: KVNamespace;
  ROUTING_KEY: string;
  PUBLIC_BASE: string;
  VAULT_KEY: string;
  GOOGLE_CLIENT_ID: string;
  GOOGLE_CLIENT_SECRET: string;
  MICROSOFT_CLIENT_ID: string;
  MICROSOFT_CLIENT_SECRET: string;
  ZOOM_CLIENT_ID: string;
  ZOOM_CLIENT_SECRET: string;
  APPLE_CLIENT_ID: string;
  APNS_TEAM_ID: string;
  APNS_KEY_ID: string;
  APNS_KEY: string;
  APNS_BUNDLE_IDS: string;
  DESIGN_KEY_HASH?: string;
}

type App = { Bindings: Env & { OAUTH_PROVIDER: OAuthHelpers }; Variables: { session: Rpc.Stub<Session> } };

const TOO_MANY_REQUESTS = "too many requests";
const OPEN_PATH = /^\/(v1\/session|v1\/apple\/code|v1\/oauth\/[^/]+\/(start|callback)|authorize|token|register)$/;
const MB = 1024 * 1024;
const MAX_JSON_BYTES = MB;
const MAX_BOOKING_BYTES = 16 * 1024;
const MAX_PATCH_BODY_BYTES = 4 * MB;
const PROVIDER = `:provider{${OAUTH_KINDS.join("|")}}`;

const checkBundle = (c: Context<App>, bundleId: string) => {
  if (!c.env.APNS_BUNDLE_IDS.split(",").includes(bundleId)) throw refuse(400, "bundleId is not allowed");
};
const refuse = (status: ContentfulStatusCode, error: string) => new HTTPException(status, { message: error });
const limit = (maxSize: number) => bodyLimit({ maxSize, onError: () => { throw refuse(413, "payload too large"); } });
const MCP_BROWSER_COOKIE = "__Host-moneta-mcp";
const MCP_BROWSER_LIFETIME_SECONDS = 10 * 60;
const STALE_CONSENT = "this page expired or was opened in another browser: start again from the app";
const invalidAuthorization = (message: string) => (error: unknown) => {
  if (error instanceof AuthorizationError || error instanceof CimdFetchError) throw refuse(400, message);
  throw error;
};
const providerOf = (c: Context) => Provider.parse(c.req.param("provider"));
const accountIdOf = (c: Context) => valid(AccountId, c.req.param("id"));

function tokenOf(c: Context) {
  const token = sessionToken(c.req.header("authorization"));
  if (token === undefined) throw refuse(401, "malformed session token");
  return token;
}

async function agentGrants(c: Context<App>) {
  const { userKey } = tokenOf(c);
  const grants = [];
  let cursor: string | undefined;
  do {
    const page = await c.env.OAUTH_PROVIDER.listUserGrants(userKey, cursor === undefined ? {} : { cursor });
    grants.push(...page.items);
    cursor = page.cursor;
  } while (cursor !== undefined);
  return grants;
}

async function revokeAgentGrants(c: Context<App>): Promise<void> {
  const { userKey } = tokenOf(c);
  await Promise.all((await agentGrants(c)).map((grant) => c.env.OAUTH_PROVIDER.revokeGrant(grant.id, userKey)));
}

const authed = createMiddleware<App>(async (c, next) => {
  const token = tokenOf(c);
  using session = await c.env.USER.getByName(token.userKey).authenticate(token.secret);
  if (session === null) throw refuse(401, "invalid session");
  // Booking links show the user key, so only requests with a valid session count against it.
  // Deletes have their own count, so a flood from one device or agent cannot stop the person from signing it out.
  const key = c.req.method === "DELETE" ? `delete:${token.userKey}` : token.userKey;
  if (!(await c.env.USER_REQUESTS.limit({ key })).success) throw refuse(429, TOO_MANY_REQUESTS);
  c.set("session", session);
  await next();
});

function valid<Schema extends z.ZodType>(schema: Schema, value: unknown) {
  const parsed = schema.safeParse(value);
  if (parsed.success) return parsed.data;
  const [issue] = parsed.error.issues;
  throw refuse(400, issue?.message ?? "invalid request");
}

async function body<Schema extends z.ZodType>(c: Context, schema: Schema) {
  const json: unknown = await c.req.json().catch(() => {
    throw refuse(400, "body must be JSON");
  });
  return valid(schema, json);
}

const REFUSALS = {
  notFound: [404, { error: "account not found" }],
  signsIn: [400, { error: "an Apple account goes only with the whole user" }],
  notCalendar: [400, { error: "only google and microsoft accounts have calendar notifications" }],
  needsReauth: [409, { reason: "needsReauth" }],
  providerUnavailable: [502, { error: "provider unavailable" }],
  // The app drops a change refused with 413 and keeps one refused with 507 to send later.
  storageFull: [507, { error: "storage limit reached" }],
} as const satisfies Record<Refusal, [ContentfulStatusCode, object]>;

function refused(c: Context, reason: Refusal) {
  const [status, reply] = REFUSALS[reason];
  return c.json(reply, status);
}

function redirect(c: Context, location: string) {
  c.header("cache-control", "no-store");
  return c.redirect(location, 302);
}

function withParams(url: string, params: Record<string, string>) {
  const target = new URL(url);
  for (const [name, value] of Object.entries(params)) target.searchParams.set(name, value);
  return target.href;
}

const app = new Hono<App>();

app.use(async (c, next) => {
  if (c.req.method === "HEAD") return c.json({ error: "not found" }, 404);
  await next();
});

app.get("/v1/me", authed, async (c) => c.json(await c.var.session.me()));

app.delete("/v1/me", authed, async (c) => {
  await revokeAgentGrants(c);
  await c.var.session.deleteUser();
  await c.env.USER.getByName(tokenOf(c).userKey).abandonWork().catch(() => undefined);
  return c.body(null, 204);
});

app.post("/v1/session", limit(MAX_JSON_BYTES), async (c) => {
  const { code, verifier } = await body(c, SessionRequest);
  const opened = await c.env.USER.getByName(code.userKey).openSession({ secret: code.secret, verifier });
  if (opened === "wrongVerifier") throw refuse(400, "verifier does not match");
  if (opened === "invalidCode") throw refuse(401, "invalid code");
  return c.json(opened);
});

app.get("/v1/sign-in", (c) => {
  const kinds: AccountKind[] = SIGN_IN_KINDS.filter((kind) => new OAuth(c.env, kind).configured);
  return c.json({ kinds: new AppleId(c.env).configured ? [...kinds, "apple"] : kinds });
});

app.post("/v1/apple/code", limit(MAX_JSON_BYTES), async (c) => {
  const signIn = await body(c, AppleSignIn);
  const apple = new AppleId(c.env);
  if (!apple.configured) return c.json({ error: "sign-in with Apple is not set up", reason: "unavailable" }, 503);
  const code = await apple.signInCode(signIn);
  if (code === "providerUnavailable") return refused(c, code);
  if (code === "invalidCode") throw refuse(401, "invalid code");
  return c.json({ code });
});

app.delete("/v1/session", authed, async (c) => {
  await c.var.session.signOut();
  return c.body(null, 204);
});

app.delete("/v1/sessions", authed, async (c) => {
  await revokeAgentGrants(c);
  await c.var.session.signOutEverywhere();
  return c.body(null, 204);
});

app.post("/v1/records/patches", authed, limit(MAX_PATCH_BODY_BYTES), async (c) => {
  const { patches } = await body(c, Patches);
  const acks = await c.var.session.applyPatches(patches);
  return typeof acks === "string" ? refused(c, acks) : c.json({ acks });
});

app.get("/v1/records", authed, async (c) => c.json(await c.var.session.changesSince(valid(Since, c.req.query("since")))));

app.post("/v1/accounts/:id/token", authed, limit(MAX_JSON_BYTES), async (c) => {
  const { rejected } = valid(MintRequest, await c.req.json().catch(() => ({})));
  const result = await c.var.session.mintToken(accountIdOf(c), rejected);
  return typeof result === "string" ? refused(c, result) : c.json(result);
});

app.post("/v1/accounts/:id/confirm", authed, limit(MAX_JSON_BYTES), async (c) => {
  const id = accountIdOf(c);
  const { code } = await body(c, Confirm);
  if (!(await c.var.session.confirmAccount(id, code.secret))) throw refuse(403, "invalid code");
  return c.body(null, 204);
});

app.post("/v1/accounts/:id/watch", authed, limit(MAX_JSON_BYTES), async (c) => {
  const id = accountIdOf(c);
  const { calendars } = await body(c, WatchRequest);
  const result = await c.var.session.watch(id, calendars);
  return typeof result === "string" ? refused(c, result) : c.json({ calendars: result });
});

app.delete("/v1/accounts/:id", authed, async (c) => {
  const id = accountIdOf(c);
  const isGoogle = (await c.var.session.me()).accounts.some((account) => account.id === id && account.kind === "google");
  const removed = await c.var.session.removeAccount(id);
  if (removed !== "removed") return refused(c, removed);
  if (isGoogle) await revokeAgentGrants(c);
  return c.body(null, 204);
});

app.get("/v1/agents", authed, async (c) => {
  const agents = await Promise.all(
    (await agentGrants(c)).map(async ({ id, clientId }) => ({ id, name: (await c.env.OAUTH_PROVIDER.lookupClient(clientId))?.clientName ?? "AI app" })),
  );
  return c.json({ agents });
});

app.delete("/v1/agents/:id", authed, async (c) => {
  await c.env.OAUTH_PROVIDER.revokeGrant(c.req.param("id"), tokenOf(c).userKey);
  return c.body(null, 204);
});

app.post("/v1/devices", authed, limit(MAX_JSON_BYTES), async (c) => {
  const device = await body(c, Device);
  checkBundle(c, device.bundleId);
  if (!(await c.var.session.registerDevice(device))) throw refuse(409, "device limit reached");
  return c.json({ device });
});

app.post("/v1/live", authed, limit(MAX_JSON_BYTES), async (c) => {
  const activity = await body(c, LiveActivity);
  checkBundle(c, activity.bundleId);
  if (!(await c.var.session.endLiveOnTime(activity))) throw refuse(409, "too many live activities, or too far ahead");
  return c.body(null, 204);
});

app.delete("/v1/devices/:token", authed, async (c) => {
  await c.var.session.removeDevice(valid(DeviceToken, c.req.param("token")));
  return c.body(null, 204);
});

async function designOwner(c: Context<App>) {
  const key = c.req.header("authorization")?.replace(/^Bearer /i, "") ?? "";
  const ticket = Ticket.safeParse(key).data;
  const wanted = c.env.DESIGN_KEY_HASH;
  if (!wanted || ticket === undefined || !sameText(toHex(await sha256(key)), wanted)) throw refuse(401, "invalid design key");
  return c.env.USER.getByName(ticket.userKey);
}

app.get("/v1/design", async (c) => {
  const shown = await (await designOwner(c)).changeDesign({});
  return shown === null ? refused(c, "notFound") : c.json(shown);
});

app.post("/v1/design", limit(MAX_JSON_BYTES), async (c) => {
  const owner = await designOwner(c);
  const shown = await owner.changeDesign(await body(c, DesignChanges));
  return shown === null ? refused(c, "notFound") : c.json(shown);
});

app.get("/v1/socket", (c) => {
  if (c.req.header("upgrade")?.toLowerCase() !== "websocket") throw refuse(426, "websocket upgrade required");
  return c.env.USER.getByName(tokenOf(c).userKey).fetch(c.req.raw);
});

app.post("/v1/hooks/google", async (c) => {
  const hook = GoogleHook.safeParse(c.req.header()).data;
  const genuine = hook !== undefined && sameText(hook.ticket.secret, await GoogleChannels.secret(c.env.ROUTING_KEY, hook.ticket.userKey, hook.channelId));
  if (!genuine || !(await c.env.USER.getByName(hook.ticket.userKey).receiveGoogleHook(hook.channelId, hook.state))) throw refuse(404, "unknown channel");
  return c.body(null, 200);
});

app.post("/v1/hooks/graph", limit(MAX_JSON_BYTES), async (c) => {
  const validationToken = c.req.query("validationToken");
  if (validationToken !== undefined) return c.text(validationToken, 200, { "x-content-type-options": "nosniff" });
  const byUser = new Map<UserKey, GraphNotification[]>();
  for (const notification of await body(c, GraphHook)) {
    if (!(await GraphSubscriptions.isGenuine(c.env.ROUTING_KEY, notification.clientState))) continue;
    const { userKey } = notification.clientState;
    byUser.set(userKey, [...(byUser.get(userKey) ?? []), notification]);
  }
  if (byUser.size === 0) throw refuse(401, "unknown clientState");
  await Promise.all([...byUser].map(([userKey, notifications]) => c.env.USER.getByName(userKey).receiveGraphNotifications(notifications)));
  return c.body(null, 202);
});

app.get(`/v1/oauth/${PROVIDER}/start`, async (c) => {
  const provider = providerOf(c);
  const start = valid(Start, c.req.query());
  const oauth = new OAuth(c.env, provider);
  const origin = new URL(c.req.url).origin;
  if (!oauth.configured) return redirect(c, withParams(start.return, { error: "unavailable" }));
  if (start.intent === "signin") {
    if (!SIGN_IN_KINDS.includes(provider)) throw refuse(400, `sign-in is not available for ${provider}`);
    return redirect(c, await oauth.authorizationUrl({ origin, flow: { intent: "signin", returnUrl: start.return, challenge: start.challenge } }));
  }
  const { userKey, secret } = start.ticket;
  if (!(await c.env.USER.getByName(userKey).redeemLinkTicket(secret, provider))) throw refuse(401, "invalid link ticket");
  return redirect(c, await oauth.authorizationUrl({ origin, flow: { intent: "link", returnUrl: start.return, userKey }, email: start.email }));
});

app.post(`/v1/oauth/${PROVIDER}/link-ticket`, authed, limit(MAX_JSON_BYTES), async (c) => {
  const provider = providerOf(c);
  const { return: returnUrl, email } = await body(c, LinkTicketRequest);
  const url = new URL(`/v1/oauth/${provider}/start`, c.req.url);
  url.search = new URLSearchParams({ intent: "link", ticket: await c.var.session.issueLinkTicket(provider), return: returnUrl, ...(email && { email }) }).toString();
  return c.json({ url: url.href });
});

app.get(`/v1/oauth/${PROVIDER}/callback`, async (c) => {
  const oauth = new OAuth(c.env, providerOf(c));
  const { searchParams, origin } = new URL(c.req.url);
  const state = await oauth.readState(searchParams.get("state"));
  if (state === null) throw refuse(400, "invalid state");
  if (state.intent === "mcp") {
    const browser = getCookie(c, MCP_BROWSER_COOKIE);
    if (browser === undefined || !sameText(browser, state.browser)) throw refuse(400, "finish signing in in the browser that allowed access");
    deleteCookie(c, MCP_BROWSER_COOKIE, { path: "/", secure: true });
  }
  return redirect(c, await oauth.complete({ origin, params: searchParams, state, helpers: c.env.OAUTH_PROVIDER }));
});

app.get("/authorize", async (c) => {
  const helpers = c.env.OAUTH_PROVIDER;
  const request = await helpers.parseAuthRequest(c.req.raw).catch(invalidAuthorization("invalid authorization request"));
  const details = await helpers.describeConsent(request).catch(invalidAuthorization("the app could not be verified"));
  const consent = await helpers.beginConsent(request);
  consent.headers.set("content-type", "text/html; charset=utf-8");
  return new Response(consentPage(details, consent.handle), { headers: consent.headers });
});

app.post("/authorize", limit(MAX_JSON_BYTES), async (c) => {
  const helpers = c.env.OAUTH_PROVIDER;
  const form = await c.req.formData();
  const handle = form.get("handle");
  if (typeof handle !== "string") throw refuse(400, STALE_CONSENT);
  if (form.get("decision") !== "approve") {
    const denied = await helpers.denyConsent(c.req.raw, handle).catch(invalidAuthorization(STALE_CONSENT));
    denied.headers.set("location", denied.redirectTo);
    return new Response(null, { status: 302, headers: denied.headers });
  }
  const approved = await helpers.approveConsent(c.req.raw, handle).catch(invalidAuthorization(STALE_CONSENT));
  const origin = new URL(c.req.url).origin;
  const browser = randomSecret();
  approved.headers.set("location", await new OAuth(c.env, "google").authorizationUrl({ origin, flow: { intent: "mcp", request: approved.request, browser } }));
  approved.headers.append("set-cookie", `${MCP_BROWSER_COOKIE}=${browser}; Path=/; Max-Age=${MCP_BROWSER_LIFETIME_SECONDS}; HttpOnly; Secure; SameSite=Lax`);
  approved.headers.set("cache-control", "no-store");
  return new Response(null, { status: 302, headers: approved.headers });
});

app.get("/book/:ticket", async (c) => {
  const ticket = BookingTicket.safeParse(c.req.param("ticket")).data;
  if (ticket === undefined) return refusalPage("closed");
  const offer = await c.env.USER.getByName(ticket.userKey).bookingOffer(ticket.secret);
  return typeof offer === "string" ? refusalPage(offer) : offerPage(offer);
});

app.post("/book/:ticket", limit(MAX_BOOKING_BYTES), async (c) => {
  const ticket = BookingTicket.safeParse(c.req.param("ticket")).data;
  if (ticket === undefined) return refusalPage("closed");
  const request = BookingRequest.safeParse(Object.fromEntries(await c.req.formData().catch(() => []))).data;
  if (request === undefined) return refusalPage("invalid");
  const booked = await c.env.USER.getByName(ticket.userKey).book(ticket.secret, request, c.req.header("cf-connecting-ip") ?? "");
  return typeof booked === "string" ? refusalPage(booked) : bookedPage(booked, request.zone);
});

app.notFound((c) => c.json({ error: "not found" }, 404));

app.onError((error, c) => {
  if (error instanceof HTTPException) return c.json({ error: error.message }, error.status);
  throw error;
});

function disconnected(): Response {
  const challenge = `Bearer error="invalid_token", resource_metadata="${env.PUBLIC_BASE}/.well-known/oauth-protected-resource/mcp"`;
  return Response.json({ error: "invalid_token" }, { status: 401, headers: { "www-authenticate": challenge } });
}

const tooManyRequests = () => Response.json({ error: TOO_MANY_REQUESTS }, { status: 429 });

const provider = new OAuthProvider<Env>({
  apiRoute: "/mcp",
  apiHandler: {
    fetch: async (request, bindings, ctx) => {
      const { userKey, pass } = McpProps.parse(ctx.props);
      if (!(await bindings.USER_REQUESTS.limit({ key: userKey })).success) return tooManyRequests();
      return (await bindings.USER.getByName(userKey).serveMcp(request, pass)) ?? disconnected();
    },
  },
  defaultHandler: app,
  tokenExchangeCallback: async ({ props, env: bindings }) => {
    const { userKey, pass } = McpProps.parse(props);
    if (!(await bindings.USER.getByName(userKey).admitsAgent(pass))) throw new OAuthError("invalid_grant", { description: "the user disconnected this app" });
  },
  authorizeEndpoint: "/authorize",
  tokenEndpoint: "/token",
  clientRegistrationEndpoint: "/register",
  resourceMetadata: { resource: `${env.PUBLIC_BASE}/mcp` },
});

export default {
  async fetch(request, bindings, ctx) {
    const key = request.headers.get("cf-connecting-ip") ?? "";
    if (OPEN_PATH.test(getPath(request)) && !(await bindings.OPEN_REQUESTS.limit({ key })).success) return tooManyRequests();
    return provider.fetch(request, bindings, ctx);
  },
} satisfies ExportedHandler<Env>;
