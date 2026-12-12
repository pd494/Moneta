import { encodeBase64Url } from "../core/base64url";
import { hashSecret, newSessionSecret, type AccountKind } from "../core/protocol";

export const LINK_TICKET_MIGRATION_STATEMENTS: readonly string[] = [
  `CREATE TABLE link_tickets (
     secret_hash BLOB PRIMARY KEY,
     provider TEXT NOT NULL,
     expires_at INTEGER NOT NULL
   )`,
];

export const SIGN_IN_CHALLENGE_MIGRATION_STATEMENTS: readonly string[] = [
  "ALTER TABLE link_tickets RENAME COLUMN provider TO purpose",
  "ALTER TABLE link_tickets ADD COLUMN challenge TEXT",
];

export type SignInRedemption = "redeemed" | "invalidCode" | "wrongVerifier";

type TicketPurpose = AccountKind | typeof SIGN_IN_PURPOSE;

const SIGN_IN_PURPOSE = "signin";
const TICKET_LIFETIME_MS = 10 * 60 * 1000;
export const CODE_LIFETIME_MS = 60 * 1000;

export class LinkTickets {
  constructor(private readonly sql: SqlStorage) {}

  issue(purpose: AccountKind): Promise<string> {
    return this.insert(purpose, TICKET_LIFETIME_MS, null);
  }

  issueSignInCode(challenge: string): Promise<string> {
    return this.insert(SIGN_IN_PURPOSE, CODE_LIFETIME_MS, challenge);
  }

  async redeem(secret: string, purpose: AccountKind): Promise<boolean> {
    const redeemed = this.sql
      .exec("DELETE FROM link_tickets WHERE secret_hash = ? AND purpose = ? AND expires_at > ? RETURNING purpose", await hashSecret(secret), purpose, Date.now())
      .toArray();
    return redeemed.length === 1;
  }

  async redeemSignInCode(secret: string, verifier: string): Promise<SignInRedemption> {
    const secretHash = await hashSecret(secret);
    const challenge = await challengeFor(verifier);
    const code = this.sql
      .exec<{ challenge: string | null }>("SELECT challenge FROM link_tickets WHERE secret_hash = ? AND purpose = ? AND expires_at > ?", secretHash, SIGN_IN_PURPOSE, Date.now())
      .toArray()[0];
    if (code === undefined) return "invalidCode";
    if (code.challenge !== challenge) return "wrongVerifier";
    this.sql.exec("DELETE FROM link_tickets WHERE secret_hash = ?", secretHash);
    return "redeemed";
  }

  private async insert(purpose: TicketPurpose, lifetimeMs: number, challenge: string | null): Promise<string> {
    const secret = newSessionSecret();
    const now = Date.now();
    this.sql.exec("DELETE FROM link_tickets WHERE expires_at <= ?", now);
    this.sql.exec("INSERT INTO link_tickets (secret_hash, purpose, expires_at, challenge) VALUES (?, ?, ?, ?)", await hashSecret(secret), purpose, now + lifetimeMs, challenge);
    return secret;
  }
}

async function challengeFor(verifier: string): Promise<string> {
  return encodeBase64Url(await hashSecret(verifier));
}
