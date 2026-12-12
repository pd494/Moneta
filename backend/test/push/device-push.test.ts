import { env, exports } from "cloudflare:workers";
import { runInDurableObject } from "cloudflare:test";
import { describe, expect, it } from "vitest";
import type { DeviceToken } from "../../src/core/protocol";
import { authed, connect, expectHello, ORIGIN, postPatches, signIn, todo, userKeyOf } from "../support/support";

const PHONE = "a".repeat(64);
const MAC = "b".repeat(64);

async function sessionsOfOneUser(count: number): Promise<string[]> {
  const identity = `dev:${crypto.randomUUID()}`;
  const sessions: string[] = [];
  for (let index = 0; index < count; index += 1) {
    const response = await exports.default.fetch(`${ORIGIN}/v1/dev/session`, { method: "POST", body: JSON.stringify({ identity }) });
    sessions.push(((await response.json()) as { session: string }).session);
  }
  return sessions;
}

async function registerDevice(session: string, token: string): Promise<void> {
  const response = await authed(session, "/v1/devices", "POST", { token, environment: "sandbox", bundleId: "com.pd494.moneta" });
  expect(response.status).toBe(200);
}

function pushedTokens(session: string): Promise<string[]> {
  return runInDurableObject(env.USER.getByName(userKeyOf(session)), (_instance, state) =>
    state.storage.sql
      .exec<{ payload: string }>("SELECT payload FROM jobs WHERE kind = 'pushDevice'")
      .toArray()
      .map((row) => (JSON.parse(row.payload) as { token: string }).token)
      .sort(),
  );
}

function deviceTokens(session: string): Promise<string[]> {
  return runInDurableObject(env.USER.getByName(userKeyOf(session)), (_instance, state) =>
    state.storage.sql
      .exec<{ token: string }>("SELECT token FROM devices ORDER BY token")
      .toArray()
      .map((row) => row.token),
  );
}

describe("device registration", () => {
  const registration = (index: number, bundleId = "com.pd494.moneta") => ({ token: index.toString(16).padStart(32, "0"), environment: "sandbox", bundleId });

  it("holds ten devices, updates a known one and frees a place on removal", async () => {
    const session = await signIn();
    for (let index = 0; index < 10; index += 1) expect((await authed(session, "/v1/devices", "POST", registration(index))).status).toBe(200);
    expect((await authed(session, "/v1/devices", "POST", registration(10))).status).toBe(409);
    expect((await authed(session, "/v1/devices", "POST", { ...registration(3), environment: "production" })).status).toBe(200);
    expect((await authed(session, `/v1/devices/${registration(0).token}`, "DELETE")).status).toBe(204);
    expect((await authed(session, "/v1/devices", "POST", registration(10))).status).toBe(200);
  });

  it("refuses a bundle id outside the allowed list", async () => {
    const session = await signIn();
    expect((await authed(session, "/v1/devices", "POST", registration(1, "com.attacker.app"))).status).toBe(400);
  });
});

describe("device pushes", () => {
  it("push to each device whose session has no open socket", async () => {
    const [phone = "", mac = "", web = ""] = await sessionsOfOneUser(3);
    await registerDevice(phone, PHONE);
    await registerDevice(mac, MAC);
    const socket = await connect(mac);
    await expectHello(socket);

    expect((await postPatches(web, [todo("p1", { title: "a" })])).status).toBe(200);

    expect(await pushedTokens(web)).toEqual([PHONE]);
    socket.close();
  });

  it("skip the device that wrote the change", async () => {
    const [phone = "", mac = ""] = await sessionsOfOneUser(2);
    await registerDevice(phone, PHONE);
    await registerDevice(mac, MAC);

    expect((await postPatches(phone, [todo("p1", { title: "a" })])).status).toBe(200);

    expect(await pushedTokens(phone)).toEqual([MAC]);
  });

  it("fail loudly when the APNs team id is not set", async () => {
    const [phone = ""] = await sessionsOfOneUser(1);
    await registerDevice(phone, PHONE);
    const delivery = runInDurableObject(env.USER.getByName(userKeyOf(phone)), (instance) => instance["push"].deliver({ token: PHONE as DeviceToken, type: "records" }));
    await expect(delivery).rejects.toThrow("APNS_TEAM_ID is not set");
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

    expect(await deviceTokens(mac)).toEqual([]);
  });
});
