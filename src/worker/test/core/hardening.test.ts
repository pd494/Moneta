import { describe, expect, it } from "vitest";
import { signIn } from "../support/accounts";
import { bearer, send } from "../support/http";

const MB = 1024 * 1024;
const JSON_LIMIT = MB;
const PATCH_LIMIT = 4 * MB;
const NOTES_LENGTH = 15_000;
const PATCH_COUNT = 100;
const SOME_ACCOUNT = "a".repeat(32);

const padded = (bytes: number) => JSON.stringify({ pad: "x".repeat(bytes) });

function post(path: string, body: BodyInit, session?: string): Promise<Response> {
  return send(path, { method: "POST", body, headers: session === undefined ? {} : bearer(session) });
}

function inTwoChunks(text: string): ReadableStream<Uint8Array> {
  const bytes = new TextEncoder().encode(text);
  const middle = Math.floor(bytes.length / 2);
  return new ReadableStream({
    start(controller) {
      controller.enqueue(bytes.slice(0, middle));
      controller.enqueue(bytes.slice(middle));
      controller.close();
    },
  });
}

describe("request body limits", () => {
  it.each([
    ["/v1/devices", true],
    ["/v1/oauth/github/link-ticket", true],
    [`/v1/accounts/${SOME_ACCOUNT}/watch`, true],
    [`/v1/accounts/${SOME_ACCOUNT}/confirm`, true],
    ["/v1/accounts/not-an-id/watch", true],
    ["/v1/records/patches", true],
    ["/v1/hooks/graph", false],
    ["/v1/session", false],
  ])("refuses a body above the limit on %s (signed in: %s)", async (path, signedIn) => {
    const session = signedIn ? await signIn() : undefined;
    const body = path === "/v1/records/patches" ? padded(PATCH_LIMIT) : padded(JSON_LIMIT);
    expect((await post(path, body, session)).status).toBe(413);
  });

  it("allows a body between 1 MB and 4 MB for record patches", async () => {
    const session = await signIn();
    const patches = Array.from({ length: PATCH_COUNT }, (_, index) => ({ patchId: `big-${index}`, kind: "todo", id: `big-${index}`, set: { notes: "x".repeat(NOTES_LENGTH) } }));
    const body = JSON.stringify({ patches });
    expect(body.length).toBeGreaterThan(JSON_LIMIT);
    expect((await post("/v1/records/patches", body, session)).status).toBe(200);
  });

  it("refuses a body above the limit that arrives with no content-length", async () => {
    expect((await post("/v1/session", inTwoChunks(padded(2 * JSON_LIMIT)))).status).toBe(413);
  });

  it("reads a small body that arrives with no content-length", async () => {
    const body = JSON.stringify({ code: `${"0".repeat(64)}.${"A".repeat(43)}`, verifier: "A".repeat(43) });
    expect((await post("/v1/session", inTwoChunks(body))).status).toBe(401);
  });
});

describe("body reads", () => {
  it.each(["/v1/records/patches", "/v1/devices", "/v1/oauth/github/link-ticket", `/v1/accounts/${SOME_ACCOUNT}/watch`])(
    "checks the session before it reads the body on %s",
    async (path) => {
      expect((await post(path, padded(PATCH_LIMIT))).status).toBe(401);
    },
  );
});

describe("the socket route", () => {
  it("does not take the session from the query string", async () => {
    const session = await signIn();
    expect((await send(`/v1/socket?token=${session}`, { headers: { upgrade: "websocket" } })).status).toBe(401);
  });
});
