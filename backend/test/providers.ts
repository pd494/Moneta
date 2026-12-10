import { vi } from "vitest";

interface Sent {
  method: string;
  path: string;
  status: number;
}

interface Channel {
  id: string;
  resourceId: string;
  target: string;
  token: string;
}

interface Subscription {
  id: string;
  calendar: string;
  expiresAt: number;
  body: Record<string, unknown>;
}

interface Push {
  token: string;
  topic: string;
  priority: string;
  payload: unknown;
  authorization: string;
}

export interface Providers {
  sent: Sent[];
  tokenRequests: { host: string; refreshToken: string; reply: Record<string, unknown> }[];
  channels: Map<string, Channel>;
  subscriptions: Map<string, Subscription>;
  pushes: Push[];
  failNext(status: number, urlPart?: string, reply?: Record<string, unknown>): void;
}

export function stubProviders(options: { delayMs?: number; tokenStatus?: number } = {}): Providers {
  const providers: Providers = {
    sent: [],
    tokenRequests: [],
    channels: new Map(),
    subscriptions: new Map(),
    pushes: [],
    failNext: (status, urlPart = "", reply = { reason: "BadDeviceToken" }) => {
      failure = { status, urlPart, reply };
    },
  };
  let failure: { status: number; urlPart: string; reply: Record<string, unknown> } | null = null;
  let issued = 0;

  function answerToken(url: URL, body: URLSearchParams): Response {
    const refreshToken = body.get("refresh_token") ?? "";
    issued += 1;
    const dead = refreshToken.startsWith("dead");
    const reply: Record<string, unknown> = dead
      ? { error: "invalid_grant" }
      : { access_token: `access-${issued}`, expires_in: 3600, ...(url.host === "login.microsoftonline.com" ? { refresh_token: `rotated-${issued}` } : {}) };
    providers.tokenRequests.push({ host: url.host, refreshToken, reply });
    if (options.tokenStatus !== undefined) return Response.json({ error: "server_error" }, { status: options.tokenStatus });
    return Response.json(reply, { status: dead ? 400 : 200 });
  }

  function answerApi(request: Request, url: URL, body: Record<string, any>): Response {
    const { method } = request;
    const { pathname } = url;
    if (pathname.startsWith("/3/device/")) {
      providers.pushes.push({
        token: pathname.slice("/3/device/".length),
        topic: request.headers.get("apns-topic") ?? "",
        priority: request.headers.get("apns-priority") ?? "",
        payload: body,
        authorization: request.headers.get("authorization") ?? "",
      });
      return Response.json({});
    }
    if (pathname.endsWith("/watch")) {
      const target = pathname.includes("calendarList") ? "list" : `events:${decodeURIComponent(pathname.split("/")[4] ?? "")}`;
      providers.channels.set(body["id"], { id: body["id"], resourceId: `resource-${body["id"]}`, target, token: body["token"] });
      return Response.json({ resourceId: `resource-${body["id"]}`, expiration: String(Date.now() + Number(body["params"].ttl) * 1000) });
    }
    if (pathname.endsWith("/channels/stop")) {
      providers.channels.delete(body["id"]);
      return new Response(null, { status: 204 });
    }
    if (method === "POST" && pathname.endsWith("/subscriptions")) {
      const id = crypto.randomUUID();
      const calendar = String(body["resource"]).split("/")[2] ?? "";
      providers.subscriptions.set(id, { id, calendar, expiresAt: Date.parse(body["expirationDateTime"]), body });
      return Response.json({ id, expirationDateTime: body["expirationDateTime"] }, { status: 201 });
    }
    const subscription = providers.subscriptions.get(pathname.split("/").pop() ?? "");
    if (method === "PATCH" && subscription !== undefined) {
      subscription.expiresAt = Date.parse(body["expirationDateTime"]);
      return Response.json({ id: subscription.id, expirationDateTime: body["expirationDateTime"] });
    }
    if (method === "DELETE") {
      providers.subscriptions.delete(pathname.split("/").pop() ?? "");
      return new Response(null, { status: 204 });
    }
    return Response.json({}, { status: 404 });
  }

  vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
    const request = new Request(input, init);
    const url = new URL(request.url);
    const text = await request.text();
    if (options.delayMs !== undefined) await new Promise((resolve) => setTimeout(resolve, options.delayMs));
    if (new URLSearchParams(text).get("grant_type") === "refresh_token") return answerToken(url, new URLSearchParams(text));
    let response: Response;
    if (failure !== null && `${request.method} ${url.href}`.includes(failure.urlPart)) {
      response = Response.json(failure.reply, { status: failure.status });
      failure = null;
    } else {
      response = answerApi(request, url, text === "" ? {} : JSON.parse(text));
    }
    providers.sent.push({ method: request.method, path: url.pathname, status: response.status });
    return response;
  });
  return providers;
}
