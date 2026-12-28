import { z } from "zod";
import { hmacHex, signedJwt } from "../core/crypto";
import { logError } from "../core/log";
import { UserKey } from "../core/protocol";
import type { Env } from "../core/worker";
import { idTokenOf } from "./oauth";

const APPLE_URL = "https://appleid.apple.com";
const CLIENT_SECRET_LIFETIME_SECONDS = 5 * 60;

const AppleGrant = z.object({ refresh_token: z.string().min(1), id_token: idTokenOf(z.object({ sub: z.string().min(1), nonce: z.string() })) });
const AppleRefusal = z.object({ error: z.string() });

export class AppleId {
  constructor(private readonly env: Env) {}

  get configured(): boolean {
    return Boolean(this.env.APPLE_CLIENT_ID && this.env.APNS_TEAM_ID && this.env.APNS_KEY_ID && this.env.APNS_KEY);
  }

  async signInCode({ code, challenge }: { code: string; challenge: string }): Promise<string | "invalidCode" | "providerUnavailable"> {
    const response = await this.post("/auth/token", { grant_type: "authorization_code", code }).catch(() => null);
    if (response === null || response.status >= 500) return "providerUnavailable";
    const reply: unknown = await response.json().catch(() => null);
    const grant = AppleGrant.safeParse(reply).data;
    if (grant === undefined || grant.id_token.nonce !== challenge) {
      logError("apple refused a sign-in", { status: response.status }, AppleRefusal.safeParse(reply).data?.error);
      return "invalidCode";
    }
    const identity = `apple:${grant.id_token.sub}`;
    const userKey = UserKey.parse(await hmacHex({ key: this.env.ROUTING_KEY, message: identity }));
    return this.env.USER.getByName(userKey).signInCode({ userKey, identity, grant: { kind: "apple", email: "", refreshToken: grant.refresh_token }, challenge });
  }

  async revoke(refreshToken: string): Promise<void> {
    const response = await this.post("/auth/revoke", { token: refreshToken, token_type_hint: "refresh_token" });
    if (!response.ok) throw new Error(`revocation answered ${response.status}`);
  }

  private async post(path: string, form: Record<string, string>): Promise<Response> {
    const { APPLE_CLIENT_ID, APNS_TEAM_ID, APNS_KEY_ID, APNS_KEY } = this.env;
    const issuedAt = Math.floor(Date.now() / 1000);
    const claims = { iss: APNS_TEAM_ID, iat: issuedAt, exp: issuedAt + CLIENT_SECRET_LIFETIME_SECONDS, aud: APPLE_URL, sub: APPLE_CLIENT_ID };
    const secret = await signedJwt({ keyId: APNS_KEY_ID, privateKey: APNS_KEY, claims });
    return fetch(`${APPLE_URL}${path}`, { method: "POST", body: new URLSearchParams({ ...form, client_id: APPLE_CLIENT_ID, client_secret: secret }) });
  }
}
