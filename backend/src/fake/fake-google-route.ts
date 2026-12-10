import type { Env } from "../worker";
import { FAKE_GOOGLE_CALENDAR_PATH, FAKE_GOOGLE_FAIL_NEXT_PATH } from "./fake-provider-do";
import { GoogleError, bearerToken, errorResponse } from "./google-wire";

function isEnabled(env: Env, pathname: string): boolean {
  if (pathname === FAKE_GOOGLE_FAIL_NEXT_PATH) return env.MONETA_ENV === "dev";
  return pathname.startsWith(FAKE_GOOGLE_CALENDAR_PATH) && (env.MONETA_ENV === "dev" || env.MONETA_ENV === "staging");
}

export function routeFakeGoogle(request: Request, env: Env, pathname: string): Promise<Response> | Response | undefined {
  if (env.FAKE_PROVIDER === undefined || !isEnabled(env, pathname)) return undefined;
  const token = bearerToken(request);
  if (token === undefined) return errorResponse(GoogleError.injected(401));
  return env.FAKE_PROVIDER.getByName(token).fetch(request);
}
