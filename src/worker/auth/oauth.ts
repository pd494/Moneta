import type { OAuthHelpers } from "@cloudflare/workers-oauth-provider";
import { z } from "zod";
import { decodeBase64Url, encodeBase64Url, hmacHex, open, pkceChallenge, randomSecret, seal } from "../core/crypto";
import { logError } from "../core/log";
import { Email, McpAuthRequest, UserKey, type AccountKind, type OAuthKind } from "../core/protocol";
import type { Env } from "../core/worker";
import { fetchWithTimeout } from "../core/outbound";

const STATE_LIFETIME_MS = 10 * 60 * 1000;
const TOKEN_TIMEOUT_MS = 45_000;
const ACCESS_DENIED = "access_denied";
export const GITHUB_API_BASE = "https://api.github.com";
export const GITHUB_HEADERS = { accept: "application/vnd.github+json", "user-agent": "moneta" };
export const LINEAR_API_URL = "https://api.linear.app/graphql";
export const ZOOM_API_BASE = "https://api.zoom.us/v2";
const ZOOM_REVOKE_URL = "https://zoom.us/oauth/revoke";
const GOOGLE_REVOKE_URL = "https://oauth2.googleapis.com/revoke";
const LINEAR_REVOKE_URL = "https://api.linear.app/oauth/revoke";

const GOOGLE_SCOPE =
  "openid email https://www.googleapis.com/auth/calendar https://www.googleapis.com/auth/contacts.readonly https://www.googleapis.com/auth/contacts.other.readonly https://www.googleapis.com/auth/directory.readonly";

const PROVIDERS = {
  google: {
    authorizeUrl: "https://accounts.google.com/o/oauth2/v2/auth",
    tokenUrl: "https://oauth2.googleapis.com/token",
    client: "GOOGLE",
    params: { scope: GOOGLE_SCOPE, access_type: "offline", prompt: "select_account consent" },
  },
  microsoft: {
    authorizeUrl: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize",
    tokenUrl: "https://login.microsoftonline.com/common/oauth2/v2.0/token",
    client: "MICROSOFT",
    params: { scope: "openid email profile offline_access Calendars.ReadWrite User.Read" },
  },
  github: {
    authorizeUrl: "https://github.com/login/oauth/authorize",
    tokenUrl: "https://github.com/login/oauth/access_token",
    client: "GITHUB",
    params: { scope: "repo read:user user:email" },
  },
  linear: {
    authorizeUrl: "https://linear.app/oauth/authorize",
    tokenUrl: "https://api.linear.app/oauth/token",
    client: "LINEAR",
    params: { scope: "read,write" },
  },
  zoom: {
    authorizeUrl: "https://zoom.us/oauth/authorize",
    tokenUrl: "https://zoom.us/oauth/token",
    client: "ZOOM",
    params: {},
  },
} as const satisfies Record<OAuthKind, { authorizeUrl: string; tokenUrl: string; client: Uppercase<OAuthKind>; params: Record<string, string> }>;

const TokenReply = z.union([
  z.object({ error: z.string() }),
  z.object({ access_token: z.string().min(1), refresh_token: z.string().optional(), id_token: z.string().optional(), expires_in: z.number().optional() }),
]);
const GithubEmails = z.array(z.object({ email: z.unknown(), primary: z.boolean(), verified: z.boolean() }));
const ZoomUser = z.object({ email: Email });
const LinearViewer = z.object({ data: z.object({ viewer: z.object({ email: Email }) }) });

export function idTokenOf<Claims extends z.ZodType>(claims: Claims) {
  const payload = z.string().transform((token) => token.split(".")[1]).pipe(z.string());
  return payload.transform((encoded): unknown => JSON.parse(new TextDecoder().decode(decodeBase64Url(encoded)))).pipe(claims);
}

export async function userOf(env: Env, { kind, subject }: { kind: AccountKind; subject: string }) {
  const identity = `${kind}:${subject}`;
  const userKey = UserKey.parse(await hmacHex({ key: env.ROUTING_KEY, message: identity }));
  return { identity, userKey, user: env.USER.getByName(userKey) };
}

const GoogleIdToken = idTokenOf(
  z.object({ sub: z.string(), email: Email, email_verified: z.boolean().optional() }).refine((claims) => claims.email_verified !== false, "google email is not verified"),
);
const MicrosoftIdToken = idTokenOf(z.object({ tid: z.string(), oid: z.string(), email: Email }));

const AuthorizationFlow = z.discriminatedUnion("intent", [
  z.object({ intent: z.literal("signin"), returnUrl: z.string(), challenge: z.string() }),
  z.object({ intent: z.literal("link"), returnUrl: z.string(), userKey: UserKey }),
  z.object({ intent: z.literal("mcp"), request: McpAuthRequest, browser: z.string() }),
]);
const AuthorizationState = z.intersection(AuthorizationFlow, z.object({ verifier: z.string(), expiresAt: z.number() }));

type TokenReply = z.infer<typeof TokenReply>;
type TokenGrant = Exclude<TokenReply, { error: string }>;
type AuthorizationFlow = z.infer<typeof AuthorizationFlow>;
type AuthorizationState = z.infer<typeof AuthorizationState>;
type ProviderAccount = { email: string; subject: string | null };

export class OAuth {
  constructor(
    private readonly env: Env,
    private readonly kind: OAuthKind,
  ) {}

  get configured(): boolean {
    return Boolean(this.env[`${PROVIDERS[this.kind].client}_CLIENT_ID`]);
  }

  get revokesAccess(): boolean {
    return this.kind === "github" || this.kind === "zoom";
  }

  async requestToken(grant: Record<string, string>): Promise<TokenReply> {
    const provider = PROVIDERS[this.kind];
    const isZoom = this.kind === "zoom";
    const client = { client_id: this.env[`${provider.client}_CLIENT_ID`], client_secret: this.env[`${provider.client}_CLIENT_SECRET`] };
    const body = new URLSearchParams({ ...grant, ...(!isZoom && client) });
    const headers = { accept: "application/json", ...(isZoom && { authorization: this.basic() }) };
    const response = await fetchWithTimeout(provider.tokenUrl, { method: "POST", body, headers }, TOKEN_TIMEOUT_MS);
    const reply = TokenReply.parse(await response.json());
    if (!response.ok && !("error" in reply)) throw new Error(`token endpoint answered ${response.status}`);
    return reply;
  }

  async revoke(token: string): Promise<void> {
    const response = await this.requestRevocation(token);
    if (response !== null && !response.ok) throw new Error(`revocation answered ${response.status}`);
  }

  async authorizationUrl({ origin, flow, email }: { origin: string; flow: AuthorizationFlow; email?: string | undefined }): Promise<string> {
    const verifier = randomSecret();
    const state: AuthorizationState = { ...flow, verifier, expiresAt: Date.now() + STATE_LIFETIME_MS };
    const sealed = await seal({ key: this.env.VAULT_KEY, aad: this.stateAad(), text: JSON.stringify(state) });
    const provider = PROVIDERS[this.kind];
    const url = new URL(provider.authorizeUrl);
    url.search = new URLSearchParams({
      ...provider.params,
      response_type: "code",
      client_id: this.env[`${provider.client}_CLIENT_ID`],
      redirect_uri: this.callbackUrl(origin),
      state: `${encodeBase64Url(sealed.iv)}.${encodeBase64Url(sealed.ciphertext)}`,
      code_challenge: await pkceChallenge(verifier),
      code_challenge_method: "S256",
      ...(email && { login_hint: email, prompt: "consent" }),
    }).toString();
    return url.href;
  }

  async readState(raw: string | null): Promise<AuthorizationState | null> {
    if (raw === null) return null;
    const [iv, ciphertext] = raw.split(".");
    if (iv === undefined || ciphertext === undefined) return null;
    try {
      const sealed = { iv: decodeBase64Url(iv).buffer, ciphertext: decodeBase64Url(ciphertext).buffer };
      const json: unknown = JSON.parse(await open({ key: this.env.VAULT_KEY, aad: this.stateAad(), sealed }));
      const state = AuthorizationState.parse(json);
      return state.expiresAt > Date.now() ? state : null;
    } catch {
      return null;
    }
  }

  async complete({ origin, params, state, helpers }: { origin: string; params: URLSearchParams; state: AuthorizationState; helpers: OAuthHelpers }): Promise<string> {
    const fail = (error: string) => this.returnTo(state, { error });
    const providerError = params.get("error");
    if (providerError !== null) return fail(providerError === ACCESS_DENIED ? ACCESS_DENIED : "provider_error");
    const code = params.get("code");
    if (!code) return fail("invalid_request");
    const request = { grant_type: "authorization_code", code, redirect_uri: this.callbackUrl(origin), code_verifier: state.verifier };
    const reply = await this.requestToken(request).catch(() => null);
    if (reply === null || "error" in reply) return fail("exchange_failed");
    if (!reply.refresh_token) return fail("no_refresh_token");
    const account = await this.readAccount(reply).catch(() => null);
    if (account === null) return fail("account_unreadable");
    const grant = { kind: this.kind, email: account.email, refreshToken: reply.refresh_token };
    if (state.intent === "link") {
      const held = await this.env.USER.getByName(state.userKey).holdGrant(grant);
      if (held === null) {
        await this.revoke(this.revokesAccess ? reply.access_token : reply.refresh_token).catch((error: unknown) => logError("revoking a grant failed", { kind: this.kind }, error));
        return fail("account_deleted");
      }
      return this.returnTo(state, { account: held.id, code: held.code });
    }
    if (account.subject === null) return fail("account_unreadable");
    const { identity, userKey, user } = await userOf(this.env, { kind: this.kind, subject: account.subject });
    if (state.intent === "signin") return this.returnTo(state, { code: await user.signInCode({ userKey, identity, grant, challenge: state.challenge }) });
    const connected = await user.connectAgent(grant);
    if (connected === null) return this.returnTo(state, { error: ACCESS_DENIED, error_description: "open Moneta and sign in with this Google account first" });
    const { redirectTo } = await helpers.completeAuthorization({ request: state.request, userId: userKey, metadata: {}, scope: state.request.scope, props: { userKey, pass: connected.pass } });
    return redirectTo;
  }

  private returnTo(state: AuthorizationState, outcome: Record<string, string>): string {
    const target = new URL(state.intent === "mcp" ? state.request.redirectUri : state.returnUrl);
    if (state.intent === "mcp") target.searchParams.set("state", state.request.state);
    if (state.intent === "mcp" && state.request.issuer !== undefined) target.searchParams.set("iss", state.request.issuer);
    for (const [name, value] of Object.entries(outcome)) target.searchParams.set(name, value);
    return target.href;
  }

  private async requestRevocation(token: string): Promise<Response | null> {
    switch (this.kind) {
      case "google":
        return fetchWithTimeout(GOOGLE_REVOKE_URL, { method: "POST", body: new URLSearchParams({ token }) });
      case "linear":
        return fetchWithTimeout(LINEAR_REVOKE_URL, { method: "POST", body: new URLSearchParams({ token, token_type_hint: "refresh_token" }) });
      case "github": {
        const headers = { ...GITHUB_HEADERS, authorization: this.basic() };
        return fetchWithTimeout(`${GITHUB_API_BASE}/applications/${this.env.GITHUB_CLIENT_ID}/grant`, { method: "DELETE", headers, body: JSON.stringify({ access_token: token }) });
      }
      case "zoom":
        return fetchWithTimeout(ZOOM_REVOKE_URL, { method: "POST", headers: { authorization: this.basic() }, body: new URLSearchParams({ token }) });
      case "microsoft":
        return null;
      default: {
        const _exhaustive: never = this.kind;
        return _exhaustive;
      }
    }
  }

  private basic(): string {
    const { client } = PROVIDERS[this.kind];
    return `Basic ${btoa(`${this.env[`${client}_CLIENT_ID`]}:${this.env[`${client}_CLIENT_SECRET`]}`)}`;
  }

  private stateAad(): string {
    return `oauth-state:${this.kind}`;
  }

  private callbackUrl(origin: string): string {
    return `${origin}/v1/oauth/${this.kind}/callback`;
  }

  private async readAccount(reply: TokenGrant): Promise<ProviderAccount> {
    switch (this.kind) {
      case "google": {
        const { email, sub } = GoogleIdToken.parse(reply.id_token);
        return { email, subject: sub };
      }
      case "microsoft": {
        const { email, tid, oid } = MicrosoftIdToken.parse(reply.id_token);
        return { email, subject: `${tid}:${oid}` };
      }
      case "github":
        return { email: await this.readGithubEmail(reply.access_token), subject: null };
      case "linear":
        return { email: await this.readLinearEmail(reply.access_token), subject: null };
      case "zoom":
        return { email: await this.readZoomEmail(reply.access_token), subject: null };
      default: {
        const _exhaustive: never = this.kind;
        return _exhaustive;
      }
    }
  }

  private async readGithubEmail(accessToken: string): Promise<string> {
    const headers = { ...GITHUB_HEADERS, authorization: `Bearer ${accessToken}` };
    const response = await fetchWithTimeout(`${GITHUB_API_BASE}/user/emails`, { headers });
    const primary = GithubEmails.parse(await response.json()).find((entry) => entry.primary && entry.verified);
    return Email.parse(primary?.email);
  }

  private async readZoomEmail(accessToken: string): Promise<string> {
    const response = await fetchWithTimeout(`${ZOOM_API_BASE}/users/me`, { headers: { authorization: `Bearer ${accessToken}` } });
    return ZoomUser.parse(await response.json()).email;
  }

  private async readLinearEmail(accessToken: string): Promise<string> {
    const response = await fetchWithTimeout(LINEAR_API_URL, {
      method: "POST",
      headers: { authorization: `Bearer ${accessToken}`, "content-type": "application/json" },
      body: JSON.stringify({ query: "query { viewer { email } }" }),
    });
    return LinearViewer.parse(await response.json()).data.viewer.email;
  }
}
