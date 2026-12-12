import { exports } from "cloudflare:workers";
import { expect } from "vitest";

export const ORIGIN = "https://moneta.test";

export interface Socket {
  next(): Promise<unknown>;
  queued(): unknown[];
  send(text: string): void;
  close(): void;
  closed: Promise<number>;
}

export function authed(session: string, path: string, method = "GET", body?: unknown): Promise<Response> {
  return exports.default.fetch(`${ORIGIN}${path}`, {
    method,
    headers: { authorization: `Bearer ${session}` },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
}

export async function signIn(): Promise<string> {
  const response = await exports.default.fetch(`${ORIGIN}/v1/dev/session`, { method: "POST", body: JSON.stringify({ identity: `dev:${crypto.randomUUID()}` }) });
  return ((await response.json()) as { session: string }).session;
}

export function userKeyOf(session: string): string {
  return session.slice("mt_".length, session.indexOf("."));
}

export function postPatches(session: string, patches: unknown[]): Promise<Response> {
  return authed(session, "/v1/records/patches", "POST", { patches });
}

export function todo(patchId: string, set: Record<string, unknown>, id = "t-1") {
  return { patchId, kind: "todo", id, set };
}

export async function connect(session: string): Promise<Socket> {
  const response = await exports.default.fetch(`${ORIGIN}/v1/socket`, { headers: { upgrade: "websocket", authorization: `Bearer ${session}` } });
  const socket = response.webSocket;
  if (socket === null) throw new Error(`upgrade failed with status ${response.status}`);
  const received: unknown[] = [];
  const waiting: ((message: unknown) => void)[] = [];
  const closed = new Promise<number>((resolve) => socket.addEventListener("close", (event) => resolve(event.code)));
  socket.addEventListener("message", (event) => {
    const message: unknown = typeof event.data === "string" && event.data.startsWith("{") ? JSON.parse(event.data) : event.data;
    const waiter = waiting.shift();
    if (waiter === undefined) received.push(message);
    else waiter(message);
  });
  socket.accept();
  return {
    next: () => (received.length > 0 ? Promise.resolve(received.shift()) : new Promise((resolve) => waiting.push(resolve))),
    queued: () => [...received],
    send: (text) => socket.send(text),
    close: () => socket.close(1000),
    closed,
  };
}

const SILENCE_MS = 300;

export async function expectHello(socket: Socket): Promise<void> {
  expect(await socket.next()).toMatchObject({ type: "hello" });
}

export async function expectSilence(socket: Socket): Promise<void> {
  await new Promise((resolve) => setTimeout(resolve, SILENCE_MS));
  expect(socket.queued()).toEqual([]);
}

export interface LinkedAccount {
  session: string;
  userKey: string;
  accountId: string;
}

export async function setupAccount(kind: "google" | "microsoft" | "github"): Promise<LinkedAccount> {
  const session = await signIn();
  const linked = await authed(session, "/v1/dev/accounts", "POST", { kind, email: `${crypto.randomUUID()}@example.com`, refreshToken: "refresh-1" });
  const { id: accountId } = (await linked.json()) as { id: string };
  return { session, userKey: userKeyOf(session), accountId };
}
