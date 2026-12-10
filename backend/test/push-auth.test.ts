import { describe, expect, it } from "vitest";
import { APNS_TOKEN_LIFETIME_MS, ApnsAuth } from "../src/apns-auth";
import { decodeBase64Url } from "../src/base64url";

const MINUTE = 60 * 1000;

async function newCredentials() {
  const pair = (await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"])) as CryptoKeyPair;
  const der = new Uint8Array((await crypto.subtle.exportKey("pkcs8", pair.privateKey)) as ArrayBuffer);
  const privateKey = `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...der))}\n-----END PRIVATE KEY-----`;
  return { credentials: { teamId: "TEAM123456", keyId: "KEY1234567", privateKey }, publicKey: pair.publicKey };
}

function claimsOf(jwt: string): Record<string, unknown> {
  const bytes = decodeBase64Url(jwt.split(".")[1] ?? "");
  return JSON.parse(new TextDecoder().decode(bytes ?? new Uint8Array()));
}

describe("APNs provider token", () => {
  it("is an ES256 token for the team and key that the matching public key verifies", async () => {
    const { credentials, publicKey } = await newCredentials();
    const jwt = await new ApnsAuth(credentials, () => 1_700_000_000_000).token();

    const [header, claims, signature] = jwt.split(".");
    const verified = await crypto.subtle.verify(
      { name: "ECDSA", hash: "SHA-256" },
      publicKey,
      decodeBase64Url(signature ?? "") ?? new Uint8Array(),
      new TextEncoder().encode(`${header}.${claims}`),
    );
    expect(JSON.parse(new TextDecoder().decode(decodeBase64Url(header ?? "") ?? new Uint8Array()))).toEqual({ alg: "ES256", kid: "KEY1234567" });
    expect(claimsOf(jwt)).toEqual({ iss: "TEAM123456", iat: 1_700_000_000 });
    expect(verified).toBe(true);
  });

  it("is reused for 50 minutes and then replaced by a fresh token", async () => {
    const { credentials } = await newCredentials();
    let now = 1_700_000_000_000;
    const auth = new ApnsAuth(credentials, () => now);

    const first = await auth.token();
    now += APNS_TOKEN_LIFETIME_MS - MINUTE;
    expect(await auth.token()).toBe(first);

    now += 2 * MINUTE;
    const second = await auth.token();
    expect(second).not.toBe(first);
    expect(claimsOf(second)["iat"]).toBe(Math.floor(now / 1000));
    expect(await auth.token()).toBe(second);
  });
});
