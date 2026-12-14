import { pkceChallenge, randomSecret, sameText, sha256 } from "../core/crypto";
import type { AccountKind } from "../core/protocol";

export const CODE_LIFETIME_MS = 60 * 1000;
const TICKET_LIFETIME_MS = 10 * 60 * 1000;
const SIGN_IN_PURPOSE = "signin";

export type SignInRefusal = "invalidCode" | "wrongVerifier";

export class LinkTickets {
  constructor(private readonly sql: SqlStorage) {}

  issue(provider: AccountKind): Promise<string> {
    return this.insert(provider, TICKET_LIFETIME_MS, null);
  }

  issueSignInCode(challenge: string): Promise<string> {
    return this.insert(SIGN_IN_PURPOSE, CODE_LIFETIME_MS, challenge);
  }

  async redeem(secret: string, provider: AccountKind): Promise<boolean> {
    const query = "DELETE FROM link_tickets WHERE secret_hash = ? AND purpose = ? AND expires_at > ? RETURNING purpose";
    return this.sql.exec(query, await sha256(secret), provider, Date.now()).toArray().length === 1;
  }

  async redeemSignInCode(secret: string, verifier: string): Promise<SignInRefusal | "redeemed"> {
    const secretHash = await sha256(secret);
    const challenge = await pkceChallenge(verifier);
    const query = "SELECT challenge FROM link_tickets WHERE secret_hash = ? AND purpose = ? AND expires_at > ?";
    const code = this.sql.exec<{ challenge: string | null }>(query, secretHash, SIGN_IN_PURPOSE, Date.now()).toArray()[0];
    if (code === undefined) return "invalidCode";
    if (!sameText(code.challenge ?? "", challenge)) return "wrongVerifier";
    this.sql.exec("DELETE FROM link_tickets WHERE secret_hash = ?", secretHash);
    return "redeemed";
  }

  private async insert(purpose: AccountKind | typeof SIGN_IN_PURPOSE, lifetimeMs: number, challenge: string | null): Promise<string> {
    const secret = randomSecret();
    const now = Date.now();
    this.sql.exec("DELETE FROM link_tickets WHERE expires_at <= ?", now);
    this.sql.exec("INSERT INTO link_tickets (secret_hash, purpose, expires_at, challenge) VALUES (?, ?, ?, ?)", await sha256(secret), purpose, now + lifetimeMs, challenge);
    return secret;
  }
}
