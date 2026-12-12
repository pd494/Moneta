import { env } from "cloudflare:workers";
import { runInDurableObject } from "cloudflare:test";
import { expect, it } from "vitest";

it("creates no tables for an object nobody signed in to", async () => {
  const stub = env.USER.getByName("migrations-nobody");
  const tables = await runInDurableObject(stub, (_instance, state) => state.storage.sql.exec("SELECT name FROM sqlite_master WHERE name = 'user'").toArray());
  expect(tables).toEqual([]);
});
