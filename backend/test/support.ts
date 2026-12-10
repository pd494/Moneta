import { exports } from "cloudflare:workers";
import { expect } from "vitest";

export const ORIGIN = "https://moneta.test";

export interface Setup {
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

export function authed(session: string, path: string, method = "GET", body?: unknown): Promise<Response> {
  return exports.default.fetch(`${ORIGIN}${path}`, {
    method,
    headers: { authorization: `Bearer ${session}` },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
}

let counter = 0;

export async function setupAccount(kind: "google" | "microsoft" | "github", name: string): Promise<Setup> {
  counter += 1;
  const signedIn = await exports.default.fetch(`${ORIGIN}/v1/dev/session`, { method: "POST", body: JSON.stringify({ identity: `dev:${name}-${counter}` }) });
  const { session } = (await signedIn.json()) as { session: string };
  const linked = await authed(session, "/v1/dev/accounts", "POST", { kind, email: `${name}-${counter}@example.com`, refreshToken: "refresh-1" });
  const { id: accountId } = (await linked.json()) as { id: string };
  const minted = await authed(session, `/v1/accounts/${accountId}/token`, "POST");
  const { accessToken } = (await minted.json()) as { accessToken: string };
  return { session, userKey: session.slice("mt_".length).split(".")[0] ?? "", accountId, accessToken };
}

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
