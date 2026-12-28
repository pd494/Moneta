import { describe, expect, it } from "vitest";
import { sessionsOfOneUser, signIn } from "../support/accounts";
import { authed } from "../support/http";
import { rowsIn } from "../support/storage";

const BUNDLE_ID = "app.moneta.ios";
const PHONE = "a".repeat(64);
const MAC = "b".repeat(64);
const MAX_DEVICES = 10;
const SHORTEST_TOKEN_HEX = 32;

type Environment = "sandbox" | "production";

const registration = (token: string, environment: Environment = "sandbox", bundleId = BUNDLE_ID) => ({ token, environment, bundleId });

async function registerDevice(session: string, token: string): Promise<void> {
  expect((await authed(session, "/v1/devices", "POST", registration(token))).status).toBe(200);
}

async function deviceTokens(session: string): Promise<string[]> {
  const rows = await rowsIn<{ token: string }>(session, "SELECT token FROM devices ORDER BY token");
  return rows.map((row) => row.token);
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
