import { exports } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import { ORIGIN, signIn } from "../support/support";

const MB = 1024 * 1024;

const padded = (bytes: number) => JSON.stringify({ pad: "x".repeat(bytes) });

function post(path: string, body: BodyInit, session?: string): Promise<Response> {
  const headers = session === undefined ? {} : { authorization: `Bearer ${session}` };
  return exports.default.fetch(`${ORIGIN}${path}`, { method: "POST", body, headers });
}

function stream(text: string): ReadableStream<Uint8Array> {
  const bytes = new TextEncoder().encode(text);
  return new ReadableStream({
    start(controller) {
      controller.enqueue(bytes.slice(0, bytes.length / 2));
      controller.enqueue(bytes.slice(bytes.length / 2));
      controller.close();
    },
  });
}

describe("request body limits", () => {
  it.each([
    ["/v1/dev/session", false],
    ["/v1/dev/accounts", true],
    ["/v1/devices", true],
    ["/v1/oauth/github/link-ticket", true],
    [`/v1/accounts/${"a".repeat(32)}/watch`, true],
    ["/v1/records/patches", true],
    ["/v1/hooks/graph", false],
    ["/v1/session", false],
  ])("refuses a body above the limit on %s (signed in: %s)", async (path, signedIn) => {
    const session = signedIn ? await signIn() : undefined;
    const body = path === "/v1/records/patches" ? padded(4 * MB) : padded(MB);
    expect((await post(path, body, session)).status).toBe(413);
  });

  it("allows a body between 1 MB and 4 MB for record patches", async () => {
    const session = await signIn();
    const patches = Array.from({ length: 100 }, (_, index) => ({ patchId: `big-${index}`, kind: "todo", id: `big-${index}`, set: { notes: "x".repeat(15000) } }));
    const body = JSON.stringify({ patches });
    expect(body.length).toBeGreaterThan(MB);
    expect((await post("/v1/records/patches", body, session)).status).toBe(200);
  });

  it("refuses a body above the limit that arrives with no content-length", async () => {
    const response = await exports.default.fetch(`${ORIGIN}/v1/dev/session`, { method: "POST", body: stream(padded(2 * MB)) });
    expect(response.status).toBe(413);
  });

  it("reads a small body that arrives with no content-length", async () => {
    const response = await exports.default.fetch(`${ORIGIN}/v1/dev/session`, { method: "POST", body: stream(JSON.stringify({ identity: "dev:chunked" })) });
    expect(response.status).toBe(200);
  });
});

describe("body reads", () => {
  it.each(["/v1/records/patches", "/v1/devices", "/v1/dev/accounts", "/v1/oauth/github/link-ticket"])("checks the session before it reads the body on %s", async (path) => {
    expect((await post(path, padded(4 * MB))).status).toBe(401);
  });
});

describe("the socket route", () => {
  it("does not take the session from the query string", async () => {
    const session = await signIn();
    const response = await exports.default.fetch(`${ORIGIN}/v1/socket?token=${session}`, { headers: { upgrade: "websocket" } });
    expect(response.status).toBe(401);
  });
});
