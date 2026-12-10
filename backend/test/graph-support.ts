import { env, exports } from "cloudflare:workers";
import { runInDurableObject } from "cloudflare:test";
import { expect, vi } from "vitest";

export const ORIGIN = "https://moneta.test";
export const GRAPH = `${ORIGIN}/fake/graph/v1.0`;

export type Body = { [key: string]: unknown };

export interface Call {
  method: string;
  path: string;
  status: number;
}

export interface Microsoft {
  session: string;
  userKey: string;
  accountId: string;
  accessToken: string;
}

export interface Socket {
  next(): Promise<unknown>;
  queued(): unknown[];
  close(): void;
}

export interface FakeSubscriptionRow {
  id: string;
  calendar_id: string;
  expires_at: number;
  body: string;
  [column: string]: SqlStorageValue;
}

export function routeLocalFetches(): Call[] {
  const calls: Call[] = [];
  vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
    const request = new Request(input, init);
    const response = await exports.default.fetch(request);
    calls.push({ method: request.method, path: new URL(request.url).pathname, status: response.status });
    return response;
  });
  return calls;
}

export function authed(session: string, path: string, method = "GET", body?: unknown): Promise<Response> {
  return exports.default.fetch(`${ORIGIN}${path}`, {
    method,
    headers: { authorization: `Bearer ${session}` },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
}

let counter = 0;

export async function signInMicrosoft(): Promise<Microsoft> {
  counter += 1;
  const signedIn = await exports.default.fetch(`${ORIGIN}/v1/dev/session`, { method: "POST", body: JSON.stringify({ identity: `dev:graph-${counter}` }) });
  const { session } = (await signedIn.json()) as { session: string };
  const linked = await authed(session, "/v1/dev/accounts", "POST", { kind: "microsoft", email: `graph-${counter}@example.com`, refreshToken: "refresh-1" });
  const { id: accountId } = (await linked.json()) as { id: string };
  const minted = await authed(session, `/v1/accounts/${accountId}/token`, "POST");
  const { accessToken } = (await minted.json()) as { accessToken: string };
  return { session, userKey: session.slice("mt_".length).split(".")[0] ?? "", accountId, accessToken };
}

export async function graph(token: string, method: string, path: string, body?: unknown, headers: Record<string, string> = {}): Promise<{ status: number; body: Body }> {
  const response = await exports.default.fetch(path.startsWith("http") ? path : `${GRAPH}${path}`, {
    method,
    headers: { authorization: `Bearer ${token}`, ...headers },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
  const text = await response.text();
  return { status: response.status, body: text === "" ? {} : (JSON.parse(text) as Body) };
}

export async function defaultCalendarId(token: string): Promise<string> {
  const { body } = await graph(token, "GET", "/me/calendars");
  const calendars = body["value"] as { id: string; isDefaultCalendar: boolean }[];
  return calendars.find((calendar) => calendar.isDefaultCalendar)!.id;
}

export const fakeSubscriptions = (token: string) =>
  runInDurableObject(env.FAKE_PROVIDER!.getByName(token), (_instance, state) =>
    state.storage.sql.exec<FakeSubscriptionRow>("SELECT id, calendar_id, expires_at, body FROM graph_subscriptions ORDER BY calendar_id").toArray(),
  );

export async function openSocket(session: string): Promise<Socket> {
  const response = await exports.default.fetch(`${ORIGIN}/v1/socket`, { headers: { upgrade: "websocket", authorization: `Bearer ${session}` } });
  const socket = response.webSocket;
  if (socket === null) throw new Error(`upgrade failed with status ${response.status}`);
  const received: unknown[] = [];
  const waiting: ((message: unknown) => void)[] = [];
  socket.addEventListener("message", (event) => {
    const message: unknown = JSON.parse(String(event.data));
    const waiter = waiting.shift();
    if (waiter === undefined) received.push(message);
    else waiter(message);
  });
  socket.accept();
  const connection: Socket = {
    next: () => {
      const message = received.shift();
      return message === undefined ? new Promise((resolve) => waiting.push(resolve)) : Promise.resolve(message);
    },
    queued: () => [...received],
    close: () => socket.close(1000),
  };
  expect(await connection.next()).toMatchObject({ type: "hello" });
  return connection;
}

export async function expectSilence(socket: Socket): Promise<void> {
  await new Promise((resolve) => setTimeout(resolve, 300));
  expect(socket.queued()).toEqual([]);
}
