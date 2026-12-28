import type { Env as WorkerEnv } from "../../../src/worker/core/worker";

declare global {
  namespace Cloudflare {
    interface Env extends WorkerEnv {
      APNS_PUBLIC_KEY: string;
    }
    interface GlobalProps {
      mainModule: typeof import("../../../src/worker/core/worker");
      durableNamespaces: "UserDO";
    }
  }
}
