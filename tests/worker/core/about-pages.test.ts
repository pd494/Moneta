import { env } from "cloudflare:workers";
import { afterEach, describe, expect, it } from "vitest";
import { send } from "../support/http";

describe.each(["/privacy", "/support"])("%s", (path) => {
  afterEach(() => {
    delete env.SUPPORT_EMAIL;
  });

  it("is closed until there is a support address", async () => {
    expect((await send(path)).status).toBe(404);
  });

  it("shows the support address", async () => {
    env.SUPPORT_EMAIL = "help@example.com";
    const response = await send(path);
    expect(response.status).toBe(200);
    expect(await response.text()).toContain('href="mailto:help@example.com"');
  });
});
