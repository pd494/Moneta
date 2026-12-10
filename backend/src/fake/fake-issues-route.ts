import type { Env } from "../worker";
import { FAKE_ISSUES_CONTROL_PATH, FAKE_ISSUE_API_PATHS } from "./fake-provider-do";
import { bearerToken } from "./google-wire";
import { FAKE_REFRESH_TOKEN_PREFIX } from "./token-endpoint";

function isEnabled(env: Env, pathname: string): boolean {
  if (pathname === FAKE_ISSUES_CONTROL_PATH) return env.MONETA_ENV === "dev";
  return FAKE_ISSUE_API_PATHS.some((prefix) => pathname.startsWith(prefix)) && (env.MONETA_ENV === "dev" || env.MONETA_ENV === "staging");
}

export function routeFakeIssues(request: Request, env: Env, pathname: string): Promise<Response> | Response | undefined {
  if (env.FAKE_PROVIDER === undefined || !isEnabled(env, pathname)) return undefined;
  const token = bearerToken(request);
  if (token === undefined || token.startsWith(FAKE_REFRESH_TOKEN_PREFIX)) return Response.json({ message: "Bad credentials" }, { status: 401 });
  return env.FAKE_PROVIDER.getByName(token).fetch(request);
}
