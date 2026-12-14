import { env } from "cloudflare:workers";
import { describe, expect, it, vi } from "vitest";
import { signIn } from "../support/accounts";
import { decodeBase64Url, decodeJsonPart } from "../support/crypto";
import { APNS_PRODUCTION, APNS_SANDBOX } from "../support/endpoints";
import { authed, postPatches, todo } from "../support/http";
import { fakeProviders, jsonOf, type ProviderCall, type ProviderReply } from "../support/providers";
import { connectGreeted } from "../support/socket";
import { makeJobsDue, rowsIn, runDueJobs } from "../support/storage";

const BUNDLE_ID = "com.pd494.moneta";
const PHONE = "a".repeat(64);
const MAC = "b".repeat(64);
const TABLET = "c".repeat(64);
const MAX_DEVICES = 10;
const SHORTEST_TOKEN_HEX = 32;
const SECOND_MS = 1000;
const MINUTE_MS = 60 * SECOND_MS;
const FIRST_RETRY_MS = 30 * SECOND_MS;

type Environment = "sandbox" | "production";

const pushUrl = (token: string, environment: Environment = "sandbox") => `POST ${environment === "sandbox" ? APNS_SANDBOX : APNS_PRODUCTION}/3/device/${token}`;
const delivered = () => new Response(null, { status: 200 });
const refused = (status: number, reason: string) => () => Response.json({ reason }, { status });

function fakeApns(tokens: string[], reply: ProviderReply = delivered): ProviderCall[] {
  return fakeProviders(Object.fromEntries(tokens.map((token) => [pushUrl(token), reply])));
}

async function sessionsOfOneUser(count: number): Promise<string[]> {
  const subject = crypto.randomUUID();
  const sessions: string[] = [];
  for (let index = 0; index < count; index += 1) sessions.push(await signIn({ subject }));
  return sessions;
}

const registration = (token: string, environment: Environment = "sandbox", bundleId = BUNDLE_ID) => ({ token, environment, bundleId });

async function registerDevice(session: string, token: string, environment: Environment = "sandbox"): Promise<void> {
  expect((await authed(session, "/v1/devices", "POST", registration(token, environment))).status).toBe(200);
}

async function deviceTokens(session: string): Promise<string[]> {
  const rows = await rowsIn<{ token: string }>(session, "SELECT token FROM devices ORDER BY token");
  return rows.map((row) => row.token);
}

async function changeRecords(writer: string): Promise<void> {
  expect((await postPatches(writer, [todo(crypto.randomUUID(), { title: "a" })])).status).toBe(200);
  await runDueJobs(writer);
}

async function apnsPublicKey(): Promise<CryptoKey> {
  const jwk: JsonWebKey = JSON.parse(env.APNS_PUBLIC_KEY);
  return crypto.subtle.importKey("jwk", jwk, { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
}

async function expectSignedProviderToken(authorization: string | null, issuedAfter: number): Promise<void> {
  const [header = "", claims = "", signature = ""] = (authorization ?? "").replace(/^bearer /, "").split(".");
  expect(decodeJsonPart(header)).toEqual({ alg: "ES256", kid: env.APNS_KEY_ID });
  expect(decodeJsonPart(claims)).toEqual({ iss: env.APNS_TEAM_ID, iat: expect.any(Number) });
  const { iat } = decodeJsonPart<{ iat: number }>(claims);
  expect(iat * SECOND_MS).toBeGreaterThan(issuedAfter - MINUTE_MS);
  const signed = new TextEncoder().encode(`${header}.${claims}`);
  expect(await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, await apnsPublicKey(), decodeBase64Url(signature), signed)).toBe(true);
}

describe("device registration", () => {
  const indexed = (index: number) => index.toString(16).padStart(SHORTEST_TOKEN_HEX, "0");

  it("holds ten devices, updates a known one and frees a place on removal", async () => {
    const session = await signIn();
    for (let index = 0; index < MAX_DEVICES; index += 1) expect((await authed(session, "/v1/devices", "POST", registration(indexed(index)))).status).toBe(200);
    expect((await authed(session, "/v1/devices", "POST", registration(indexed(MAX_DEVICES)))).status).toBe(409);
    expect((await authed(session, "/v1/devices", "POST", registration(indexed(3), "production"))).status).toBe(200);
    for (let attempt = 0; attempt < 2; attempt += 1) expect((await authed(session, `/v1/devices/${indexed(0)}`, "DELETE")).status).toBe(204);
    expect((await authed(session, "/v1/devices", "POST", registration(indexed(MAX_DEVICES)))).status).toBe(200);
  });

  it("stores the token in lowercase and answers with the stored device", async () => {
    const session = await signIn();
    const response = await authed(session, "/v1/devices", "POST", registration(PHONE.toUpperCase()));
    expect(await response.json()).toEqual({ device: registration(PHONE) });
    expect(await deviceTokens(session)).toEqual([PHONE]);
  });

  it.each([
    ["a bundle id outside the allowed list", registration(PHONE, "sandbox", "com.attacker.app")],
    ["a token that is not hex", registration("z".repeat(64))],
    ["a short token", registration("a".repeat(SHORTEST_TOKEN_HEX - 1))],
    ["an unknown environment", { ...registration(PHONE), environment: "staging" }],
  ])("refuses %s", async (_name, device) => {
    expect((await authed(await signIn(), "/v1/devices", "POST", device)).status).toBe(400);
  });
});

describe("device pushes", () => {
  it("send a signed background push to each device whose session has no open socket", async () => {
    const [phone = "", mac = "", tablet = "", web = ""] = await sessionsOfOneUser(4);
    await registerDevice(phone, PHONE);
    await registerDevice(mac, MAC);
    await registerDevice(tablet, TABLET, "production");
    const socket = await connectGreeted(mac);
    const calls = fakeProviders({ [pushUrl(PHONE)]: delivered, [pushUrl(MAC)]: delivered, [pushUrl(TABLET, "production")]: delivered });
    const before = Date.now();

    await changeRecords(web);

    await vi.waitFor(() => expect(calls).toHaveLength(2));
    expect(calls.map((call) => call.key).sort()).toEqual([pushUrl(PHONE), pushUrl(TABLET, "production")].sort());
    for (const call of calls) {
      expect(Object.fromEntries(call.headers)).toMatchObject({ "apns-topic": BUNDLE_ID, "apns-push-type": "background", "apns-priority": "5" });
      expect(jsonOf(call)).toEqual({ aps: { "content-available": 1 }, type: "records" });
      await expectSignedProviderToken(call.headers.get("authorization"), before);
    }
    expect(calls[0]?.headers.get("authorization")).toBe(calls[1]?.headers.get("authorization"));
    socket.close();
  });

  it("skip the device that wrote the change", async () => {
    const [phone = "", mac = ""] = await sessionsOfOneUser(2);
    await registerDevice(phone, PHONE);
    await registerDevice(mac, MAC);
    const calls = fakeApns([PHONE, MAC]);

    await changeRecords(phone);

    await vi.waitFor(() => expect(calls.map((call) => call.key)).toEqual([pushUrl(MAC)]));
  });

  it.each([
    ["410", refused(410, "Unregistered")],
    ["410 without a body", () => new Response(null, { status: 410 })],
    ["BadDeviceToken", refused(400, "BadDeviceToken")],
  ])("forget a device that APNs answers with %s", async (_name, reply) => {
    const [phone = "", web = ""] = await sessionsOfOneUser(2);
    await registerDevice(phone, PHONE);
    const calls = fakeApns([PHONE], reply);

    await changeRecords(web);

    await vi.waitFor(() => expect(calls).toHaveLength(1));
    await vi.waitFor(async () => expect(await deviceTokens(web)).toEqual([]));
  });

  it.each([
    [429, "TooManyRequests"],
    [503, "ServiceUnavailable"],
  ])("retry a push that APNs answers with %s", async (status, reason) => {
    const [phone = "", web = ""] = await sessionsOfOneUser(2);
    await registerDevice(phone, PHONE);
    let throttled = false;
    const calls = fakeApns([PHONE], () => {
      if (throttled) return delivered();
      throttled = true;
      return refused(status, reason)();
    });
    const before = Date.now();

    await changeRecords(web);
    await vi.waitFor(() => expect(calls).toHaveLength(1));
    const [retry] = await vi.waitFor(async () => {
      const jobs = await rowsIn<{ run_at: number; attempts: number }>(web, "SELECT run_at, attempts FROM jobs WHERE kind = 'pushDevice'");
      expect(jobs).toMatchObject([{ attempts: 1 }]);
      return jobs;
    });
    expect(retry?.run_at).toBeGreaterThanOrEqual(before + FIRST_RETRY_MS);

    await makeJobsDue(web, "pushDevice");
    await runDueJobs(web);

    await vi.waitFor(() => expect(calls).toHaveLength(2));
    expect(await deviceTokens(web)).toEqual([PHONE]);
  });
});

describe("sign-out", () => {
  it("removes the devices that the session registered", async () => {
    const [phone = "", mac = ""] = await sessionsOfOneUser(2);
    await registerDevice(phone, PHONE);
    await registerDevice(mac, MAC);
    expect((await authed(phone, "/v1/session", "DELETE")).status).toBe(204);
    expect(await deviceTokens(mac)).toEqual([MAC]);
  });

  it("everywhere removes every device", async () => {
    const [phone = "", mac = ""] = await sessionsOfOneUser(2);
    await registerDevice(phone, PHONE);
    await registerDevice(mac, MAC);
    expect((await authed(mac, "/v1/sessions", "DELETE")).status).toBe(204);
    expect(await deviceTokens(phone)).toEqual([]);
  });
});
