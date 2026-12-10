import { afterEach, describe, expect, it, vi } from "vitest";
import { outboundFetch } from "../src/outbound";

const selfStub = () => {
  const seen: string[] = [];
  const self = { fetch: async (request: Request) => (seen.push(request.url), new Response("self")) } as unknown as Fetcher;
  return { self, seen };
};

describe("outboundFetch", () => {
  afterEach(() => vi.unstubAllGlobals());

  it("sends requests for the worker's own origin through the self binding", async () => {
    const { self, seen } = selfStub();
    const fetcher = outboundFetch({ PUBLIC_BASE: "https://moneta-staging.example.workers.dev", SELF: self });
    const response = await fetcher("https://moneta-staging.example.workers.dev/fake/oauth/google/token", { method: "POST" });
    expect(await response.text()).toBe("self");
    expect(seen).toEqual(["https://moneta-staging.example.workers.dev/fake/oauth/google/token"]);
  });

  it("sends other origins to the network", async () => {
    const { self, seen } = selfStub();
    const network = vi.fn(async () => new Response("network"));
    vi.stubGlobal("fetch", network);
    const fetcher = outboundFetch({ PUBLIC_BASE: "https://moneta-staging.example.workers.dev", SELF: self });
    expect(await (await fetcher("https://oauth2.googleapis.com/token")).text()).toBe("network");
    expect(seen).toEqual([]);
  });

  it("uses the network for everything without a self binding", async () => {
    const network = vi.fn(async () => new Response("network"));
    vi.stubGlobal("fetch", network);
    const fetcher = outboundFetch({ PUBLIC_BASE: "http://localhost:8787" });
    expect(await (await fetcher("http://localhost:8787/fake/oauth/google/token")).text()).toBe("network");
  });
});
