import { describe, expect, it } from "vitest";
import { grantFor, signIn } from "../support/accounts";
import { connectAgent } from "../support/agent";
import { GOOGLE_REVOKE } from "../support/endpoints";
import { authed, todo } from "../support/http";
import { fakeProviders } from "../support/providers";
import { connectGreeted } from "../support/socket";
import { rowsIn } from "../support/storage";

const KEY = "0123456789abcdef0123456789abcdef";
const OTHER_KEY = "f".repeat(32);

type Stored = { kind: string; id: string; body: Record<string, unknown>; seq: number; deletedAt: number | null };

const locked = (text: string) => ({ locked: btoa(text) });
const list = (patchId: string, id: string, set: Record<string, unknown>) => ({ patchId, kind: "list", id, set });
const push = (session: string, patches: unknown[], key?: string) => authed(session, "/v1/records/patches", "POST", { patches, key });
const pull = (session: string, key?: string) => authed(session, `/v1/records?since=0${key === undefined ? "" : `&key=${key}`}`);
const records = async (session: string, key?: string) => (await (await pull(session, key)).json<{ records: Stored[] }>()).records;
const status = async (session: string) => (await authed(session, "/v1/todo-key")).json();
const lock = async (session: string, id = KEY) => (await authed(session, "/v1/todo-key", "POST", { id })).json();

async function refuses(sent: Promise<Response>): Promise<void> {
  const response = await sent;
  expect(response.status).toBe(409);
  expect(await response.json()).toMatchObject({ reason: "locked" });
}

describe("choosing the key", () => {
  it("keeps the first key when two devices choose one", async () => {
    const session = await signIn();
    expect(await status(session)).toEqual({ id: null, readable: 0 });
    expect(await lock(session)).toEqual({ id: KEY, readable: 0 });
    expect(await lock(session, OTHER_KEY)).toEqual({ id: KEY, readable: 0 });
  });

  it("rejects a malformed key id and forgets the key with the account", async () => {
    fakeProviders({ [GOOGLE_REVOKE]: () => new Response() });
    const grant = grantFor();
    const session = await signIn(grant);
    expect((await authed(session, "/v1/todo-key", "POST", { id: "secret" })).status).toBe(400);
    await lock(session);
    expect((await authed(session, "/v1/me", "DELETE")).status).toBe(204);
    expect(await status(await signIn(grant))).toEqual({ id: null, readable: 0 });
  });
});

describe("once to-dos are locked", () => {
  it("refuses readable fields, other keys and apps that do not know about keys", async () => {
    const session = await signIn();
    await lock(session);
    await refuses(push(session, [todo("a", { title: "Buy milk" })], KEY));
    await refuses(push(session, [todo("a", { title: locked("x"), due: null })], KEY));
    await refuses(push(session, [list("a", "l-1", { name: "Home", orderKey: "1" })], KEY));
    await refuses(push(session, [todo("a", { title: locked("x") })], OTHER_KEY));
    await refuses(push(session, [todo("a", { title: locked("x") })]));
    await refuses(pull(session));
    await refuses(pull(session, OTHER_KEY));
    expect(await records(session, KEY)).toEqual([]);
  });

  it("stores locked fields next to the ones it needs and merges them one by one", async () => {
    const session = await signIn();
    await lock(session);
    const fields = { title: locked("t"), completedAt: locked("c"), source: locked("s") };
    expect((await push(session, [todo("a", { ...fields, listId: "inbox", orderKey: "1", parentId: null }), todo("b", { title: locked("new") })], KEY)).status).toBe(200);
    expect((await records(session, KEY))[0]?.body).toEqual({ ...fields, title: locked("new"), listId: "inbox", orderKey: "1", parentId: null });
  });

  it("still moves the to-dos of a deleted category to the inbox and takes settings", async () => {
    const session = await signIn();
    await lock(session);
    const patches = [list("a", "home", { name: locked("Home"), orderKey: "1" }), todo("b", { title: locked("t"), listId: "home" }), { patchId: "c", kind: "list", id: "home", delete: true }];
    await push(session, [...patches, { patchId: "d", kind: "setting", id: "weekends", set: { value: "true" } }], KEY);
    expect(await records(session, KEY)).toMatchObject([{ id: "t-1", body: { listId: "inbox" } }, { id: "weekends", body: { value: "true" } }]);
  });

  it("refuses locked fields while there is no key", async () => {
    const session = await signIn();
    await refuses(push(session, [todo("a", { title: locked("x") })]));
    await refuses(push(session, [todo("a", { title: "x" })], KEY));
  });

  it("takes the to-do tools away from agents, and keeps the calendar tools", async () => {
    const grant = grantFor();
    const session = await signIn(grant);
    const agent = await connectAgent(grant);
    const names = async () => (await agent.tools()).tools.map(({ name }) => name);
    expect(await names()).toContain("list_todos");
    await lock(session);
    expect((await names()).filter((name) => name.includes("todo"))).toEqual([]);
    expect(await names()).toContain("list_events");
    expect((await agent.call("add_todo", { title: "leak" }).catch(() => ({ isError: true }))).isError).toBe(true);
    expect(await records(session, KEY)).toEqual([]);
  });
});

describe("converting older to-dos", () => {
  const convert = (patch: object) => ({ ...patch, convert: true });

  it("replaces only fields that are still readable, once, and counts what is left", async () => {
    const session = await signIn();
    await push(session, [todo("a", { title: "Old title", notes: "Old notes", listId: "inbox" }), list("b", "l-1", { name: "Home", orderKey: "1" }), todo("c", { title: "gone" }, "t-2")]);
    expect(await lock(session)).toEqual({ id: KEY, readable: 3 });

    await push(session, [todo("d", { title: locked("edited since") }), { patchId: "e", kind: "todo", id: "t-2", delete: true }], KEY);
    const old = [todo("f", { title: locked("old"), notes: locked("notes") }), list("g", "l-1", { name: locked("Home") }), todo("h", { title: locked("gone") }, "t-2"), todo("i", { title: locked("unknown") }, "t-3")];
    expect((await push(session, old.map(convert), KEY)).status).toBe(200);

    expect((await records(session, KEY)).map(({ id, body }) => [id, body])).toEqual([
      ["t-1", { title: locked("edited since"), notes: locked("notes"), listId: "inbox" }],
      ["l-1", { name: locked("Home"), orderKey: "1" }],
    ]);
    expect(await status(session)).toEqual({ id: KEY, readable: 0 });
    const rows = await rowsIn<{ body: string }>(session, "SELECT body FROM records");
    expect(rows.map(({ body }) => body).join()).not.toMatch(/Old|Home|gone/);
  });

  it("does not store a readable value", async () => {
    const session = await signIn();
    await push(session, [todo("a", { title: "Old" })]);
    await lock(session);
    await refuses(push(session, [convert(todo("b", { title: "Readable" }))], KEY));
  });
});

describe("starting over", () => {
  it("lets the inbox be renamed and styled again", async () => {
    const session = await signIn();
    await lock(session);
    await push(session, [list("a", "inbox", { name: locked("Old"), look: locked("old look"), orderKey: "1" })], KEY);
    await authed(session, `/v1/todo-key/${KEY}`, "DELETE");
    await lock(session, OTHER_KEY);
    const inbox = { name: locked("New"), orderKey: "2" };
    await push(session, [list("b", "inbox", inbox)], OTHER_KEY);
    expect(await records(session, OTHER_KEY)).toMatchObject([{ id: "inbox", body: inbox, deletedAt: null }]);
    expect((await records(session, OTHER_KEY))[0]?.body).toEqual(inbox);
  });

  it("deletes to-dos and categories, keeps settings and frees the key, but only for the key that is named", async () => {
    const session = await signIn();
    await lock(session);
    const setting = { patchId: "c", kind: "setting", id: "weekends", set: { value: "true" } };
    await push(session, [todo("a", { title: locked("t") }), list("b", "l-1", { name: locked("n"), orderKey: "1" }), setting], KEY);
    const socket = await connectGreeted(session);

    await refuses(authed(session, `/v1/todo-key/${OTHER_KEY}`, "DELETE"));
    expect((await authed(session, `/v1/todo-key/${KEY}`, "DELETE")).status).toBe(204);
    expect(await socket.next()).toMatchObject({ type: "records", records: [{ id: "t-1", body: {}, seq: 4 }, { id: "l-1", body: {}, seq: 5 }] });
    expect((await records(session)).map(({ id }) => id)).toEqual(["weekends"]);
    expect(await lock(session, OTHER_KEY)).toEqual({ id: OTHER_KEY, readable: 0 });
    await refuses(authed(session, `/v1/todo-key/${KEY}`, "DELETE"));
  });
});
