import { cloudflareTest } from "@cloudflare/vitest-plugin";
import { defineConfig } from "vitest/config";

export default defineConfig({
  plugins: [
    cloudflareTest({
      wrangler: { configPath: "./wrangler.jsonc", environment: "dev" },
      miniflare: {
        outboundService: () => new Response("tests stay offline", { status: 503 }),
        bindings: {
          PUBLIC_BASE: "https://moneta.test",
          APNS_TEAM_ID: "TEAM123456",
          APNS_KEY_ID: "KEY1234567",
          APNS_KEY: "not-a-key",
        },
      },
    }),
  ],
  test: { testTimeout: 15_000 },
});
