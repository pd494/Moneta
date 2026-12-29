import { describe, expect, it } from "vitest";
import { grantFor, signIn } from "../support/accounts";
import { connectAgent } from "../support/agent";
import { bearer, send } from "../support/http";

type Listed = { agents: { id: string; name: string }[] };

describe("connected AI apps", () => {
  it("are listed by name and disconnected one at a time", async () => {
    const grant = grantFor();
    const session = await signIn(grant);
    const first = await connectAgent(grant);
    const list = async () => (await (await send("/v1/agents", { headers: bearer(session) })).json<Listed>()).agents;
    const [one] = await list();
    expect(one?.name).toBe("test agent");
    const second = await connectAgent(grant);

    const gone = await send(`/v1/agents/${encodeURIComponent(one?.id ?? "")}`, { method: "DELETE", headers: bearer(session) });

    expect(gone.status).toBe(204);
    expect((await list()).map(({ id }) => id)).not.toContain(one?.id);
    expect(await list()).toHaveLength(1);
    await expect(first.call("list_accounts")).rejects.toThrow();
    expect((await second.call("list_accounts")).isError).toBe(false);
  });
});
