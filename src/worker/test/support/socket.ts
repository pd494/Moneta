import { expect } from "vitest";
import { bearer, send } from "./http";

const SILENCE_MS = 300;
const NORMAL_CLOSURE = 1000;

export interface Socket {
  next(): Promise<unknown>;
  queued(): unknown[];
  send(text: string): void;
  close(): void;
  closed: Promise<number>;
}

function parse(data: unknown): unknown {
  return typeof data === "string" && data.startsWith("{") ? JSON.parse(data) : data;
}

export async function connect(session: string): Promise<Socket> {
  const response = await send("/v1/socket", { headers: { upgrade: "websocket", ...bearer(session) } });
  const socket = response.webSocket;
  if (socket === null) throw new Error(`upgrade failed with status ${response.status}`);
  const received: unknown[] = [];
  const waiting: ((message: unknown) => void)[] = [];
  const closed = new Promise<number>((resolve) => socket.addEventListener("close", (event) => resolve(event.code)));
  socket.addEventListener("message", (event) => {
    const message = parse(event.data);
    const waiter = waiting.shift();
    if (waiter === undefined) received.push(message);
    else waiter(message);
  });
  socket.accept();
  return {
    next: () => (received.length > 0 ? Promise.resolve(received.shift()) : new Promise((resolve) => waiting.push(resolve))),
    queued: () => [...received],
    send: (text) => socket.send(text),
    close: () => socket.close(NORMAL_CLOSURE),
    closed,
  };
}

export async function connectGreeted(session: string): Promise<Socket> {
  const socket = await connect(session);
  await expectHello(socket);
  return socket;
}

export async function expectHello(socket: Socket): Promise<void> {
  expect(await socket.next()).toMatchObject({ type: "hello" });
}

export async function expectSilence(socket: Socket): Promise<void> {
  await new Promise((resolve) => setTimeout(resolve, SILENCE_MS));
  expect(socket.queued()).toEqual([]);
}
