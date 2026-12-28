import type { Env as WorkerEnv } from "../../../src/worker/core/worker";

declare global {
  namespace Cloudflare {
    interface Env extends WorkerEnv {}
    interface GlobalProps {
      mainModule: typeof import("../../../src/worker/core/worker");
      durableNamespaces: "UserDO";
    }
  }
}
