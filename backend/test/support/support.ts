import { exports } from "cloudflare:workers";

export const ORIGIN = "https://moneta.test";

export interface Socket {
  next(): Promise<unknown>;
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
    send: (text) => socket.send(text),
    close: () => socket.close(1000),
    closed,
  };
}
