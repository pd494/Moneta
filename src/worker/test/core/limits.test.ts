import { env } from "cloudflare:workers";
import { runInDurableObject } from "cloudflare:test";
import { describe, expect, it, vi } from "vitest";
import { signIn } from "../support/accounts";
import { authed, postPatches, send, todo, userKeyOf } from "../support/http";
import { userObject } from "../support/storage";

describe("limits", () => {
  it("counts signed-in requests per person", async () => {
    const [busy, quiet] = [await signIn(), await signIn({ email: "quiet@example.com" })];
    using _limit = vi.spyOn(env.USER_REQUESTS, "limit").mockImplementation(async (options) => ({ success: options?.key !== userKeyOf(busy) }));
    expect((await authed(busy, "/v1/me")).status).toBe(429);
    expect((await authed(quiet, "/v1/me")).status).toBe(200);
  });

  it("counts requests without a session per address and leaves provider notifications alone", async () => {
    using _limit = vi.spyOn(env.OPEN_REQUESTS, "limit").mockImplementation(async (options) => ({ success: options?.key !== "192.0.2.1" }));
    const from = (address: string) => ({ headers: { "cf-connecting-ip": address } });
    for (const path of ["/register", "/token", "/authorize", "/v1/oauth/google/start"]) {
      expect((await send(path, from("192.0.2.1"))).status).toBe(429);
      expect((await send(path, from("192.0.2.2"))).status).not.toBe(429);
    }
    expect((await send("/v1/hooks/google", { method: "POST", ...from("192.0.2.1") })).status).toBe(404);
  });

  it("refuses new changes when a person's storage is full and still deletes", async () => {
    const session = await signIn();
    expect((await postPatches(session, [todo("a", { title: "first" })])).status).toBe(200);
    await runInDurableObject(userObject(session), (_instance, state) => {
      vi.spyOn(state.storage.sql, "databaseSize", "get").mockReturnValue(2 ** 30);
    });
    expect((await postPatches(session, [todo("b", { title: "second" })])).status).toBe(413);
    expect((await postPatches(session, [{ patchId: "c", kind: "todo", id: "t-1", delete: true }])).status).toBe(200);
  });
});
