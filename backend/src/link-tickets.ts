import { newSessionSecret, type AccountKind } from "./protocol";

export const LINK_TICKET_MIGRATION_STATEMENTS: readonly string[] = [
  `CREATE TABLE link_tickets (
     secret_hash BLOB PRIMARY KEY,
     provider TEXT NOT NULL,
     expires_at INTEGER NOT NULL
   )`,
];

const TICKET_LIFETIME_MS = 10 * 60 * 1000;

export async function hashSecret(secret: string): Promise<ArrayBuffer> {
  return crypto.subtle.digest("SHA-256", new TextEncoder().encode(secret));
}

export class LinkTickets {
  constructor(private readonly sql: SqlStorage) {}

  async issue(provider: AccountKind): Promise<string> {
    const secret = newSessionSecret();
    const now = Date.now();
    this.sql.exec("DELETE FROM link_tickets WHERE expires_at <= ?", now);
    this.sql.exec("INSERT INTO link_tickets (secret_hash, provider, expires_at) VALUES (?, ?, ?)", await hashSecret(secret), provider, now + TICKET_LIFETIME_MS);
    return secret;
  }

  async redeem(secret: string, provider: AccountKind): Promise<boolean> {
    const redeemed = this.sql
      .exec("DELETE FROM link_tickets WHERE secret_hash = ? AND provider = ? AND expires_at > ? RETURNING provider", await hashSecret(secret), provider, Date.now())
      .toArray();
    return redeemed.length === 1;
  }
}
