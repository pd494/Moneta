import type { Env as WorkerEnv } from "../../src/core/worker";

declare global {
  namespace Cloudflare {
    interface Env extends WorkerEnv {}
    interface GlobalProps {
      mainModule: typeof import("../../src/core/worker");
      durableNamespaces: "UserDO";
    }
  }
}
