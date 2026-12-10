import { env, exports } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import accountNeedsReauthFixture from "../../protocol/fixtures/socket/account-needs-reauth.json";
import calendarsDirtyFixture from "../../protocol/fixtures/socket/calendars-dirty.json";
import calendarsDirtyListFixture from "../../protocol/fixtures/socket/calendars-dirty-list.json";
import helloFixture from "../../protocol/fixtures/socket/hello.json";
import recordsFixture from "../../protocol/fixtures/socket/records.json";
import resyncFixture from "../../protocol/fixtures/socket/resync.json";
import type { SocketMessage } from "../src/protocol";

const BASE = "https://moneta.test/v1";

interface Session {
  token: string;
  userKey: string;
}

interface Connection {
  next(): Promise<unknown>;
  send(text: string): void;
  close(): void;
  closed: Promise<{ code: number }>;
}

let identityCounter = 0;

async function signIn(): Promise<Session> {
  identityCounter += 1;
  const response = await exports.default.fetch(`${BASE}/dev/session`, {
    method: "POST",
    body: JSON.stringify({ identity: `dev:socket-${identityCounter}` }),
  });
  const { session } = (await response.json()) as { session: string };
  return { token: session, userKey: session.slice("mt_".length, "mt_".length + 64) };
}

async function connect(session: Session, via: "header" | "query" = "header"): Promise<Connection> {
  const response =
    via === "header"
      ? await exports.default.fetch(`${BASE}/socket`, { headers: { upgrade: "websocket", authorization: `Bearer ${session.token}` } })
      : await exports.default.fetch(`${BASE}/socket?token=${session.token}`, { headers: { upgrade: "websocket" } });
  const socket = response.webSocket;
  if (socket === null) throw new Error(`upgrade failed with status ${response.status}`);
  const received: unknown[] = [];
  const waiting: ((message: unknown) => void)[] = [];
  const closed = new Promise<{ code: number }>((resolve) => socket.addEventListener("close", (event) => resolve({ code: event.code })));
  socket.addEventListener("message", (event) => {
    const message: unknown = typeof event.data === "string" && event.data.startsWith("{") ? JSON.parse(event.data) : event.data;
    const waiter = waiting.shift();
    if (waiter === undefined) received.push(message);
    else waiter(message);
  });
  socket.accept();
  return {
    next: () => {
      const message = received.shift();
      return message === undefined ? new Promise((resolve) => waiting.push(resolve)) : Promise.resolve(message);
    },
    send: (text) => socket.send(text),
    close: () => socket.close(1000),
    closed,
  };
}

function postPatches(session: Session, patches: unknown[]) {
  return exports.default.fetch(`${BASE}/records/patches`, {
    method: "POST",
    headers: { authorization: `Bearer ${session.token}` },
    body: JSON.stringify({ patches }),
  });
}

const todo = (patchId: string, set: Record<string, unknown>, id = "t-1") => ({ patchId, kind: "todo", id, set });

describe("socket handshake", () => {
  it("greets a new socket with the current record seq", async () => {
    const session = await signIn();
    const first = await connect(session);
    expect(await first.next()).toEqual({ type: "hello", seq: 0 });

    await postPatches(session, [todo("a", { title: "one" }), todo("b", { notes: "two" }, "t-2")]);
    const second = await connect(session);
    expect(await second.next()).toEqual({ type: "hello", seq: 2 });
    first.close();
    second.close();
  });

  it("accepts the session token as a query parameter", async () => {
    const connection = await connect(await signIn(), "query");
    expect(await connection.next()).toEqual({ type: "hello", seq: 0 });
    connection.close();
  });

  it("rejects an upgrade without a valid session", async () => {
    const session = await signIn();
    const upgrade = { upgrade: "websocket" };
    const missing = await exports.default.fetch(`${BASE}/socket`, { headers: upgrade });
    const malformed = await exports.default.fetch(`${BASE}/socket?token=nope`, { headers: upgrade });
    const wrongLast = session.token.endsWith("A") ? "B" : "A";
    const wrongSecret = await exports.default.fetch(`${BASE}/socket?token=${session.token.slice(0, -1)}${wrongLast}`, { headers: upgrade });
    expect([missing.status, malformed.status, wrongSecret.status]).toEqual([401, 401, 401]);
    expect([missing.webSocket, malformed.webSocket, wrongSecret.webSocket]).toEqual([null, null, null]);
  });

  it("asks for an upgrade when the request is a plain GET", async () => {
    const session = await signIn();
    const response = await exports.default.fetch(`${BASE}/socket`, { headers: { authorization: `Bearer ${session.token}` } });
    expect(response.status).toBe(426);
  });
});

describe("live records", () => {
  it("pushes a records message to every open socket after a patch", async () => {
    const session = await signIn();
    const [first, second] = [await connect(session), await connect(session, "query")];
    await first.next();
    await second.next();

    const response = await postPatches(session, [todo("a", { title: "Write report", orderKey: "a0" })]);
    expect(response.status).toBe(200);

    const expected = {
      type: "records",
      seq: 1,
      records: [{ kind: "todo", id: "t-1", body: { title: "Write report", orderKey: "a0" }, seq: 1, deletedAt: null }],
    };
    expect(await first.next()).toEqual(expected);
    expect(await second.next()).toEqual(expected);
    first.close();
    second.close();
  });

  it("matches the records fixture", async () => {
    const session = await signIn();
    const connection = await connect(session);
    await connection.next();

    await postPatches(session, [{ patchId: "p-1", kind: "todo", id: "t-001", set: { title: "Write report", listId: "inbox", orderKey: "a0" } }]);

    expect(await connection.next()).toEqual(recordsFixture);
    connection.close();
  });

  it("sends only the records a batch changed and skips repeated patches", async () => {
    const session = await signIn();
    const connection = await connect(session);
    await connection.next();

    await postPatches(session, [todo("a", { title: "one" })]);
    await connection.next();
    await postPatches(session, [todo("a", { title: "one" })]);
    await postPatches(session, [todo("b", { notes: "two" }, "t-2")]);

    expect(await connection.next()).toMatchObject({ type: "records", seq: 2, records: [{ id: "t-2", seq: 2 }] });
    connection.close();
  });

  it("keeps one user's records away from another user's socket", async () => {
    const [alice, bob] = [await signIn(), await signIn()];
    const bobSocket = await connect(bob);
    await bobSocket.next();

    await postPatches(alice, [todo("a", { title: "alice only" })]);
    await postPatches(bob, [todo("b", { title: "bob only" })]);

    expect(await bobSocket.next()).toMatchObject({ type: "records", records: [{ body: { title: "bob only" } }] });
    bobSocket.close();
  });
});

describe("socket traffic from clients", () => {
  it("answers ping with pong", async () => {
    const connection = await connect(await signIn());
    await connection.next();
    connection.send("ping");
    expect(await connection.next()).toBe("pong");
    connection.close();
  });

  it("closes a socket that sends anything but a ping", async () => {
    const connection = await connect(await signIn());
    await connection.next();
    connection.send(JSON.stringify({ type: "records" }));
    expect(await connection.closed).toEqual({ code: 1008 });
  });
});

describe("broadcast", () => {
  const messages: [string, unknown][] = [
    ["hello", helloFixture],
    ["resync", resyncFixture],
    ["accountNeedsReauth", accountNeedsReauthFixture],
    ["calendarsDirty with calendars", calendarsDirtyFixture],
    ["calendarsDirty with the list", calendarsDirtyListFixture],
  ];

  it.each(messages)("delivers the %s fixture unchanged to every socket", async (_name, fixture) => {
    const session = await signIn();
    const [first, second] = [await connect(session), await connect(session)];
    await first.next();
    await second.next();

    await env.USER.getByName(session.userKey).broadcast(fixture as SocketMessage);

    expect(await first.next()).toEqual(fixture);
    expect(await second.next()).toEqual(fixture);
    first.close();
    second.close();
  });
});
