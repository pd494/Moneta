import type { Env } from "../worker";
import { FAKE_GOOGLE_CALENDAR_PATH, FAKE_GOOGLE_FAIL_NEXT_PATH, FAKE_GRAPH_PATH } from "./fake-provider-do";
import { GoogleError, bearerToken, errorResponse } from "./google-wire";
import { errorResponse as graphErrorResponse, unauthorized } from "./graph-wire";

function isEnabled(env: Env, pathname: string): boolean {
  if (pathname === FAKE_GOOGLE_FAIL_NEXT_PATH) return env.MONETA_ENV === "dev";
  const served = pathname.startsWith(FAKE_GOOGLE_CALENDAR_PATH) || pathname.startsWith(FAKE_GRAPH_PATH);
  return served && (env.MONETA_ENV === "dev" || env.MONETA_ENV === "staging");
}

export function routeFakeProvider(request: Request, env: Env, pathname: string): Promise<Response> | Response | undefined {
  if (env.FAKE_PROVIDER === undefined || !isEnabled(env, pathname)) return undefined;
  const token = bearerToken(request);
  if (token === undefined) return pathname.startsWith(FAKE_GRAPH_PATH) ? graphErrorResponse(unauthorized()) : errorResponse(GoogleError.injected(401));
  return env.FAKE_PROVIDER.getByName(token).fetch(request);
}
