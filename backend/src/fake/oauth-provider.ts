import { isAccountKind, isEmailAddress } from "../protocol";
import { FAKE_ACCESS_TOKEN_PREFIX, FAKE_CODE_PREFIX } from "./token-endpoint";

export function fakeAccountEmail(request: Request): string | null {
  const header = request.headers.get("authorization") ?? "";
  const token = header.startsWith("Bearer ") ? header.slice("Bearer ".length) : "";
  const email = token.startsWith(FAKE_ACCESS_TOKEN_PREFIX) ? token.slice(FAKE_ACCESS_TOKEN_PREFIX.length) : null;
  return isEmailAddress(email) ? email : null;
}

export function fakeAuthorize(provider: string, request: Request): Response {
  const { searchParams, origin } = new URL(request.url);
  const redirectUri = URL.parse(searchParams.get("redirect_uri") ?? "");
  const state = searchParams.get("state");
  if (!isAccountKind(provider) || redirectUri === null || state === null) return Response.json({ error: "invalid_request" }, { status: 400 });
  if (redirectUri.origin !== origin || redirectUri.pathname !== `/v1/oauth/${provider}/callback`) return Response.json({ error: "invalid_redirect_uri" }, { status: 400 });
  const email = searchParams.get("login_hint") ?? `dev-${provider}@example.test`;
  redirectUri.searchParams.set("code", `${FAKE_CODE_PREFIX}${email}`);
  redirectUri.searchParams.set("state", state);
  return Response.redirect(redirectUri.href, 302);
}

export function fakeGithubEmails(request: Request): Response {
  const email = fakeAccountEmail(request);
  if (email === null) return Response.json({ message: "Bad credentials" }, { status: 401 });
  return Response.json([
    { email: `noreply-${email}`, primary: false, verified: false },
    { email, primary: true, verified: true },
  ]);
}

export function fakeLinearGraphql(request: Request): Response {
  const email = fakeAccountEmail(request);
  if (email === null) return Response.json({ errors: [{ message: "Authentication required" }] }, { status: 401 });
  return Response.json({ data: { viewer: { email } } });
}
