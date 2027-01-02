import { runInDurableObject } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { describe, expect, it, vi } from "vitest";
import { grantFor, signIn } from "../support/accounts";
import { connectAgent } from "../support/agent";
import { authed, bearer, postPatches, send, todo, userKeyOf } from "../support/http";
import { fakeProviders } from "../support/providers";
import { userObject } from "../support/storage";

const BUSY_ADDRESS = "192.0.2.1";

const refuseOnly = (limiter: RateLimit, key: string) => vi.spyOn(limiter, "limit").mockImplementation(async (options) => ({ success: options?.key !== key }));
const fillStorage = (session: string) =>
  runInDurableObject(userObject(session), (_instance, state) => void vi.spyOn(state.storage.sql, "databaseSize", "get").mockReturnValue(2 ** 30));

describe("limits", () => {
  it("counts signed-in requests per person, from the app and from agents", async () => {
    const grant = grantFor();
    const [busy, quiet] = [await signIn(grant), await signIn(grantFor({ email: "quiet@example.com" }))];
    const agent = await connectAgent(grant);
    using _limit = refuseOnly(env.USER_REQUESTS, userKeyOf(busy));
    expect((await authed(busy, "/v1/me")).status).toBe(429);
    expect((await send("/mcp", { method: "POST", headers: bearer(agent.accessToken) })).status).toBe(429);
    expect((await authed(quiet, "/v1/me")).status).toBe(200);
    expect((await authed(busy, "/v1/sessions", "DELETE")).status).toBe(204);
  });

  it("does not count a request with a wrong session against the person", async () => {
    const session = await signIn();
    using limited = vi.spyOn(env.USER_REQUESTS, "limit");
    const forged = `mt_${userKeyOf(session)}.${"x".repeat(43)}`;
    expect((await send("/v1/me", { headers: bearer(forged) })).status).toBe(401);
    expect(limited).not.toHaveBeenCalled();
  });

  it("counts sign-in requests per address and leaves provider notifications alone", async () => {
    using _limit = refuseOnly(env.OPEN_REQUESTS, BUSY_ADDRESS);
    const from = (address: string) => ({ headers: { "cf-connecting-ip": address } });
    for (const path of ["/register", "/token", "/authorize", "/v1/session", "/v1/apple/code", "/v1/oauth/google/start", "/v1/%73ession"]) {
      expect((await send(path, from(BUSY_ADDRESS))).status).toBe(429);
      expect((await send(path, from("192.0.2.2"))).status).not.toBe(429);
    }
    expect((await send("/v1/hooks/google", { method: "POST", ...from(BUSY_ADDRESS) })).status).toBe(404);
  });

  it("refuses new changes with a status the app retries when storage is full, and still deletes", async () => {
    const session = await signIn();
    expect((await postPatches(session, [todo("a", { title: "first" })])).status).toBe(200);
    await fillStorage(session);
    expect((await postPatches(session, [todo("b", { title: "second" })])).status).toBe(507);
    expect((await postPatches(session, [{ patchId: "c", kind: "todo", id: "t-1", delete: true }])).status).toBe(200);
    expect((await postPatches(session, [todo("a", { title: "first" })])).status).toBe(200);
  });

  it("gets space back from deleted to-dos", async () => {
    const session = await signIn();
    const size = () => runInDurableObject(userObject(session), (_instance, state) => state.storage.sql.databaseSize);
    const ids = Array.from({ length: 100 }, (_, index) => `big-${index}`);
    await postPatches(session, ids.map((id) => todo(`add-${id}`, { title: "x", notes: "n".repeat(8000) }, id)));
    const before = await size();
    await postPatches(session, ids.map((id) => ({ patchId: `delete-${id}`, kind: "todo", id, delete: true })));
    expect(await size()).toBeLessThan(before / 2);
  });

  it("tells an agent when storage is full", async () => {
    const grant = grantFor();
    const session = await signIn(grant);
    const agent = await connectAgent(grant);
    expect((await postPatches(session, [todo("a", { title: "Call", listId: "inbox", orderKey: "1" })])).status).toBe(200);
    await fillStorage(session);
    expect(await agent.call("create_category", { name: "Home" })).toMatchObject({ isError: true, text: expect.stringContaining("storage is full") });
    const calls = fakeProviders({});
    expect(await agent.call("complete_todo", { id: "t-1", completed: true })).toMatchObject({ isError: true, text: expect.stringContaining("storage is full") });
    expect(calls).toEqual([]);
  });
});
