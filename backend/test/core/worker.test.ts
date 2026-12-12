import { exports } from "cloudflare:workers";
import { expect, it } from "vitest";
import { ORIGIN } from "../support/support";

async function devSession(body: string): Promise<Response> {
  return exports.default.fetch(`${ORIGIN}/v1/dev/session`, { method: "POST", body });
}

it("answers 400 with a JSON error for a body that is not JSON", async () => {
  const response = await devSession("{bad");
  expect(response.status).toBe(400);
  expect(await response.json()).toEqual({ error: "body must be JSON" });
});

it("accepts the bearer scheme in any case", async () => {
  const { session } = (await (await devSession(JSON.stringify({ identity: "dev:scheme-case" }))).json()) as { session: string };
  for (const scheme of ["Bearer", "bearer", "BEARER"]) {
    const response = await exports.default.fetch(`${ORIGIN}/v1/me`, { headers: { authorization: `${scheme} ${session}` } });
    expect(response.status).toBe(200);
  }
});
