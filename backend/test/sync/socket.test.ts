import { env, exports } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import accountNeedsReauthFixture from "../../../protocol/fixtures/socket/account-needs-reauth.json";
import calendarsDirtyFixture from "../../../protocol/fixtures/socket/calendars-dirty.json";
import calendarsDirtyListFixture from "../../../protocol/fixtures/socket/calendars-dirty-list.json";
import helloFixture from "../../../protocol/fixtures/socket/hello.json";
import recordsFixture from "../../../protocol/fixtures/socket/records.json";
import type { SocketMessage } from "../../src/core/protocol";
import { connect, ORIGIN, postPatches, signIn, todo, userKeyOf } from "../support/support";

function upgrade(headers: Record<string, string>) {
  return exports.default.fetch(`${ORIGIN}/v1/socket`, { headers });
}

describe("socket handshake", () => {
  it("greets a new socket with the current record seq", async () => {
    const session = await signIn();
    await postPatches(session, [todo("a", { title: "one" }), todo("b", { notes: "two" }, "t-2")]);
    const connection = await connect(session);
    expect(await connection.next()).toEqual({ type: "hello", seq: 2 });
    connection.close();
  });

  it("rejects an upgrade without a valid session and asks a plain GET to upgrade", async () => {
    const token = await signIn();
    const forged = `Bearer ${token.slice(0, -43)}${"A".repeat(43)}`;
    const responses = [await upgrade({ upgrade: "websocket" }), await upgrade({ upgrade: "websocket", authorization: forged })];
    expect(responses.map((response) => [response.status, response.webSocket])).toEqual([
      [401, null],
      [401, null],
    ]);
    expect((await upgrade({ authorization: `Bearer ${token}` })).status).toBe(426);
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

describe("socket traffic from clients", () => {
  it("answers ping with pong and closes a socket that sends anything else", async () => {
    const connection = await connect(await signIn());
    await connection.next();
    connection.send("ping");
    expect(await connection.next()).toBe("pong");
    connection.send(JSON.stringify({ type: "records" }));
    expect(await connection.closed).toBe(1008);
  });
});

describe("broadcast", () => {
  const messages: [string, unknown][] = [
    ["hello", helloFixture],
    ["accountNeedsReauth", accountNeedsReauthFixture],
    ["calendarsDirty with calendars", calendarsDirtyFixture],
    ["calendarsDirty with the list", calendarsDirtyListFixture],
  ];

  it.each(messages)("delivers the %s fixture unchanged to every socket", async (_name, fixture) => {
    const session = await signIn();
    const [first, second] = [await connect(session), await connect(session)];
    await first.next();
    await second.next();

    await env.USER.getByName(userKeyOf(session)).broadcast(fixture as SocketMessage, null);

    expect(await first.next()).toEqual(fixture);
    expect(await second.next()).toEqual(fixture);
    first.close();
    second.close();
  });
});
