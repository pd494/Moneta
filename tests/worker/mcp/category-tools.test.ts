import { beforeEach, describe, expect, it } from "vitest";
import { grantFor, signIn } from "../support/accounts";
import { connectAgent, type Agent } from "../support/agent";
import { googleCalendar } from "../support/calendars";
import { authed, postPatches, todo } from "../support/http";
import { fakeProviders } from "../support/providers";

type Category = { id: string; name: string; color: string; emoji?: string };

let session: string;
let agent: Agent;

beforeEach(async () => {
  const grant = grantFor();
  session = await signIn(grant);
  agent = await connectAgent(grant);
  fakeProviders(googleCalendar());
});

async function bodyOf(id: string): Promise<unknown> {
  const { records } = await (await authed(session, "/v1/records?since=0")).json<{ records: { id: string; body: unknown }[] }>();
  return records.find((record) => record.id === id)?.body;
}

async function names(): Promise<string[]> {
  return (await agent.result<Category[]>("list_categories")).map(({ name }) => name);
}

describe("creating categories", () => {
  it("adds a category after the others with its color and emoji", async () => {
    const created = await agent.result<Category>("create_category", { name: " Work ", color: "tomato", emoji: "💼" });
    expect(created).toEqual({ id: expect.any(String), name: "Work", color: "tomato", emoji: "💼" });
    expect(await bodyOf(created.id)).toEqual({ name: "Work", orderKey: expect.any(String), look: { tone: "#D9493C", emoji: "💼" } });
    expect(await names()).toEqual(["Inbox", "Work"]);
  });

  it.each(["work", "Inbox", "Completed", "GitHub"])("refuses the taken name %s", async (name) => {
    await agent.result("create_category", { name: "Work" });
    expect((await agent.call("create_category", { name })).isError).toBe(true);
    expect(await names()).toEqual(["Inbox", "Work"]);
  });
});

describe("changing categories", () => {
  it("renames and recolors, and keeps the rest", async () => {
    const { id } = await agent.result<Category>("create_category", { name: "Work", color: "sage", emoji: "💼" });
    expect(await agent.result("update_category", { category: "work", name: "Office" })).toEqual({ id, name: "Office", color: "sage", emoji: "💼" });
    expect(await agent.result("update_category", { category: id, color: "grape" })).toEqual({ id, name: "Office", color: "grape", emoji: "💼" });
  });

  it("styles the built-in Inbox, which has no record yet", async () => {
    expect(await agent.result("update_category", { category: "Inbox", emoji: "📮" })).toEqual({ id: "inbox", name: "Inbox", color: "grape", emoji: "📮" });
    expect(await bodyOf("inbox")).toEqual({ name: "Inbox", orderKey: "0", look: { tone: "#6F63D9", emoji: "📮" } });
  });

  it("keeps the shown color of a category without a saved look", async () => {
    await postPatches(session, [{ patchId: "list", kind: "list", id: "l-1", set: { name: "Work", orderKey: "1" } }]);
    const [, shown] = await agent.result<Category[]>("list_categories");
    expect(await agent.result("update_category", { category: "Work", emoji: "💼" })).toEqual({ ...shown, color: "lavender", emoji: "💼" });
  });

  it("moves a category before another one, or to the end", async () => {
    for (const name of ["Work", "Home", "Trips"]) await agent.result("create_category", { name });
    await agent.result("update_category", { category: "Trips", before: "Work" });
    expect(await names()).toEqual(["Inbox", "Trips", "Work", "Home"]);
    await agent.result("update_category", { category: "Inbox", before: null });
    expect(await names()).toEqual(["Trips", "Work", "Home", "Inbox"]);
    await agent.result("update_category", { category: "Home", before: "Trips" });
    expect(await names()).toEqual(["Home", "Trips", "Work", "Inbox"]);
  });
});

describe("deleting categories", () => {
  it("moves the to-dos to Inbox", async () => {
    const { id } = await agent.result<Category>("create_category", { name: "Work" });
    expect((await postPatches(session, [todo("seed", { title: "Report", listId: id, orderKey: "1" })])).status).toBe(200);
    expect(await agent.result("delete_category", { category: "Work" })).toEqual({ deleted: id });
    expect(await bodyOf("t-1")).toMatchObject({ title: "Report", listId: "inbox" });
    expect(await names()).toEqual(["Inbox"]);
  });

  it("refuses to delete Inbox", async () => {
    expect(await agent.call("delete_category", { category: "Inbox" })).toEqual({ isError: true, text: "Inbox cannot be deleted" });
  });
});
