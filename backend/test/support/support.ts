import { exports } from "cloudflare:workers";

export const ORIGIN = "https://moneta.test";

export function authed(session: string, path: string, method = "GET", body?: unknown): Promise<Response> {
  return exports.default.fetch(`${ORIGIN}${path}`, {
    method,
    headers: { authorization: `Bearer ${session}` },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
}
