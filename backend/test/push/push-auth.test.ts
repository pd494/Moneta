import { describe, expect, it } from "vitest";
import { signApnsToken } from "../../src/push/device-push";
import { decodeBase64Url } from "../../src/core/base64url";

function decodeJson(part: string): unknown {
  return JSON.parse(new TextDecoder().decode(decodeBase64Url(part) ?? new Uint8Array()));
}

describe("APNs provider token", () => {
  it("is an ES256 token for the team and key that the matching public key verifies", async () => {
    const pair = (await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"])) as CryptoKeyPair;
    const der = new Uint8Array((await crypto.subtle.exportKey("pkcs8", pair.privateKey)) as ArrayBuffer);
    const pem = `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...der))}\n-----END PRIVATE KEY-----`;

    const [header = "", claims = "", signature = ""] = (await signApnsToken("TEAM123456", "KEY1234567", pem, 1_700_000_000_000)).split(".");

    expect(decodeJson(header)).toEqual({ alg: "ES256", kid: "KEY1234567" });
    expect(decodeJson(claims)).toEqual({ iss: "TEAM123456", iat: 1_700_000_000 });
    const signed = new TextEncoder().encode(`${header}.${claims}`);
    expect(await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, pair.publicKey, decodeBase64Url(signature) ?? new Uint8Array(), signed)).toBe(true);
  });
});
