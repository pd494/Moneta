import { describe, expect, it } from "vitest";
import { signIn } from "../support/accounts";
import { authed, postPatches, todo } from "../support/http";
import { execIn, makeJobsDue, rowsIn, runDueJobs } from "../support/storage";

type Row = { kind: string; id: string; body: string; seq: number };

const stored = (session: string) => rowsIn<Row>(session, "SELECT kind, id, body, seq FROM records ORDER BY seq");

async function read(session: string) {
  return (await (await authed(session, "/v1/records?since=0")).json<{ records: { id: string; body: unknown; seq: number }[] }>()).records;
}

const list = (patchId: string, id: string, set: object) => ({ patchId, kind: "list", id, set });
const setReadable = (session: string, id: string, body: object) => execIn(session, "UPDATE records SET body = ? WHERE id = ?", JSON.stringify(body), id);

describe("records in the database", () => {
  it("never stores words from to-dos, categories or settings as text", async () => {
    const session = await signIn();
    await postPatches(session, [list("a", "l-1", { name: "Secret project" }), todo("b", { title: "Call the lawyer", notes: "about the contract", listId: "l-1" })]);
    const tables = await rowsIn<{ name: string }>(session, "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE '_cf_%'");
    const everything = JSON.stringify(await Promise.all(tables.map(({ name }) => rowsIn(session, `SELECT * FROM "${name}"`))));
    for (const word of ["Secret", "lawyer", "contract", "listId", "title"]) expect(everything).not.toContain(word);
    expect((await read(session)).map(({ body }) => body)).toEqual([{ name: "Secret project" }, { title: "Call the lawyer", notes: "about the contract", listId: "l-1" }]);
  });

  it("stores the same words differently every time", async () => {
    const session = await signIn();
    await postPatches(session, [todo("a", { title: "same" }, "t-1"), todo("b", { title: "same" }, "t-2")]);
    const [first, second] = await stored(session);
    expect(first?.body).not.toBe(second?.body);
  });

  it("does not open a body that was moved to another to-do", async () => {
    const session = await signIn();
    await postPatches(session, [todo("a", { title: "one" }, "t-1"), todo("b", { title: "two" }, "t-2")]);
    await execIn(session, "UPDATE records SET body = (SELECT body FROM records WHERE id = 't-1') WHERE id = 't-2'");
    await expect(authed(session, "/v1/records?since=0")).rejects.toThrow("Authentication failed");
  });

  it("reads and changes to-dos stored before they were encrypted", async () => {
    const session = await signIn();
    await postPatches(session, [todo("a", { title: "new" })]);
    await setReadable(session, "t-1", { title: "old", notes: "kept", listId: "inbox" });
    expect((await read(session))[0]?.body).toEqual({ title: "old", notes: "kept", listId: "inbox" });
    await postPatches(session, [todo("b", { title: "changed" })]);
    expect((await read(session))[0]?.body).toEqual({ title: "changed", notes: "kept", listId: "inbox" });
    expect((await stored(session))[0]?.body).not.toContain("kept");
  });

  it("encrypts older to-dos in the daily cleanup without sending them again", async () => {
    const session = await signIn();
    await postPatches(session, [todo("a", { title: "one" }, "t-1"), todo("b", { title: "two" }, "t-2")]);
    await setReadable(session, "t-1", { title: "old", listId: "inbox" });
    const before = await read(session);
    await makeJobsDue(session, "dailyCleanup");
    await runDueJobs(session);
    expect((await stored(session)).every(({ body }) => !body.startsWith("{"))).toBe(true);
    expect(await read(session)).toEqual(before);
  });
});
