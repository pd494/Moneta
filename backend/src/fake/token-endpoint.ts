const ACCESS_TOKEN_SECONDS = 3600;
const DEAD_REFRESH_TOKEN_PREFIX = "dead";

function oauthError(error: string, status: number): Response {
  return Response.json({ error }, { status });
}

export async function fakeTokenEndpoint(provider: string, request: Request): Promise<Response> {
  if (provider !== "google" && provider !== "microsoft") return Response.json({ error: "not found" }, { status: 404 });
  const form = await request.formData().catch(() => undefined);
  if (form === undefined) return oauthError("invalid_request", 400);
  if (form.get("grant_type") !== "refresh_token") return oauthError("unsupported_grant_type", 400);
  const refreshToken = form.get("refresh_token");
  if (typeof refreshToken !== "string" || refreshToken === "") return oauthError("invalid_request", 400);
  if (refreshToken.startsWith(DEAD_REFRESH_TOKEN_PREFIX)) return oauthError("invalid_grant", 400);
  return Response.json({
    access_token: `fake-access-${provider}-${crypto.randomUUID()}`,
    token_type: "Bearer",
    expires_in: ACCESS_TOKEN_SECONDS,
    ...(provider === "microsoft" ? { refresh_token: `fake-rotated-${crypto.randomUUID()}` } : {}),
  });
}
