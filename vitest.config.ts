import { cloudflareTest } from "@cloudflare/vitest-plugin";
import { defineConfig } from "vitest/config";

const APNS_SIGNING = { name: "ECDSA", namedCurve: "P-256" } as const;
const PEM_LINE = /.{1,64}/g;

function isKeyPair(key: CryptoKey | CryptoKeyPair): key is CryptoKeyPair {
  return "privateKey" in key;
}

async function exportPrivatePem(key: CryptoKey): Promise<string> {
  const der = await crypto.subtle.exportKey("pkcs8", key);
  if (!(der instanceof ArrayBuffer)) throw new Error("pkcs8 export did not give bytes");
  const lines = btoa(String.fromCharCode(...new Uint8Array(der))).match(PEM_LINE) ?? [];
  return ["-----BEGIN PRIVATE KEY-----", ...lines, "-----END PRIVATE KEY-----"].join("\n");
}

async function throwawayApnsKey(): Promise<{ privatePem: string; publicJwk: string }> {
  const pair = await crypto.subtle.generateKey(APNS_SIGNING, true, ["sign", "verify"]);
  if (!isKeyPair(pair)) throw new Error("ECDSA generation did not give a key pair");
  return { privatePem: await exportPrivatePem(pair.privateKey), publicJwk: JSON.stringify(await crypto.subtle.exportKey("jwk", pair.publicKey)) };
}

const apnsKey = await throwawayApnsKey();

export default defineConfig({
  plugins: [
    cloudflareTest({
      wrangler: { configPath: "./wrangler.jsonc", environment: "dev" },
      miniflare: {
        bindings: {
          PUBLIC_BASE: "https://moneta.test",
          APNS_TEAM_ID: "TEAM123456",
          APNS_KEY_ID: "KEY1234567",
          APNS_KEY: apnsKey.privatePem,
          APNS_PUBLIC_KEY: apnsKey.publicJwk,
        },
      },
    }),
  ],
  test: { setupFiles: ["./tests/worker/support/setup.ts"], testTimeout: 15_000 },
});
