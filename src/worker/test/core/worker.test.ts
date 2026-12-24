import { expect, it } from "vitest";
import { signIn } from "../support/accounts";
import { send } from "../support/http";

it("answers 400 with a JSON error for a body that is not JSON", async () => {
  const response = await send("/v1/session", { method: "POST", body: "{bad" });
  expect(response.status).toBe(400);
  expect(await response.json()).toEqual({ error: "body must be JSON" });
});

it("accepts the bearer scheme in any case", async () => {
  const session = await signIn();
  for (const scheme of ["Bearer", "bearer", "BEARER"]) {
    expect((await send("/v1/me", { headers: { authorization: `${scheme} ${session}` } })).status).toBe(200);
  }
});

it("answers 404 for unknown routes without a session", async () => {
  const response = await send("/v1/nothing");
  expect(response.status).toBe(404);
  expect(await response.json()).toEqual({ error: "not found" });
});
