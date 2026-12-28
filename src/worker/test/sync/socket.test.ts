import { describe, expect, it } from "vitest";
import { runInDurableObject } from "cloudflare:test";
import helloFixture from "../fixtures/socket/hello.json";
import recordsFixture from "../fixtures/socket/records.json";
import { signIn } from "../support/accounts";
import { bearer, postPatches, send, todo } from "../support/http";
import { connect, connectGreeted } from "../support/socket";
import { userObject } from "../support/storage";

const POLICY_VIOLATION = 1008;
const SECRET_LENGTH = 43;

function upgrade(headers: Record<string, string>) {
  return send("/v1/socket", { headers });
}

describe("socket handshake", () => {
  it("greets a new socket with the current record seq", async () => {
    const session = await signIn();
    await postPatches(session, [todo("a", { title: "one" }), todo("b", { notes: "two" }, "t-2")]);
    const connection = await connect(session);
    expect(await connection.next()).toEqual({ ...helloFixture, seq: 2 });
    connection.close();
  });

  it("asks a plain GET to upgrade, then refuses a missing or malformed session and then an invalid one", async () => {
    const session = await signIn();
    const forged = `${session.slice(0, -SECRET_LENGTH)}${"A".repeat(SECRET_LENGTH)}`;
    expect((await upgrade({ authorization: "Bearer nope" })).status).toBe(426);
    const refused = [await upgrade({ upgrade: "websocket" }), await upgrade({ upgrade: "websocket", authorization: "Bearer nope" }), await upgrade({ upgrade: "websocket", ...bearer(forged) })];
    expect(refused.map((response) => [response.status, response.webSocket])).toEqual([
      [401, null],
      [401, null],
      [401, null],
    ]);
  });
});

describe("live records", () => {
  it("pushes only the changed records to every open socket and skips repeated patches", async () => {
    const session = await signIn();
    const [first, second] = [await connect(session), await connect(session)];
    await first.next();
    await second.next();

    await postPatches(session, [{ patchId: "p-1", kind: "todo", id: "t-001", set: { title: "Write report", listId: "inbox", orderKey: "a0" } }]);
    expect(await first.next()).toEqual(recordsFixture);
    expect(await second.next()).toEqual(recordsFixture);

    await postPatches(session, [{ patchId: "p-1", kind: "todo", id: "t-001", set: { title: "replayed" } }]);
    await postPatches(session, [todo("b", { notes: "two" }, "t-2")]);
    expect(await first.next()).toMatchObject({ type: "records", seq: 2, records: [{ id: "t-2", seq: 2 }] });
    first.close();
    second.close();
  });
});

describe("a closing socket", () => {
  it("does not break a change for the other sockets", async () => {
    const session = await signIn();
    const sockets = [await connectGreeted(session), await connectGreeted(session)];
    await runInDurableObject(userObject(session), (user, state) => {
      state.getWebSockets()[0]?.close(POLICY_VIOLATION, "session ended");
      user.broadcast({ type: "records", seq: 1, records: [] }, null);
    });
    expect(await Promise.race(sockets.map((socket) => socket.next()))).toEqual({ type: "records", seq: 1, records: [] });
    for (const socket of sockets) socket.close();
  });
});

describe("socket traffic from clients", () => {
  it("answers ping with pong and closes a socket that sends anything else", async () => {
    const connection = await connect(await signIn());
    await connection.next();
    connection.send("ping");
    expect(await connection.next()).toBe("pong");
    connection.send(JSON.stringify({ type: "records" }));
    expect(await connection.closed).toBe(POLICY_VIOLATION);
  });
});
