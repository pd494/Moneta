import { and, eq, gt, lte } from "drizzle-orm";
import type { DrizzleSqliteDODatabase } from "drizzle-orm/durable-sqlite";
import { pkceChallenge, randomSecret, sameText, sha256 } from "../core/crypto";
import type { AccountKind } from "../core/protocol";
import { linkTickets } from "../core/schema";

export const CODE_LIFETIME_MS = 60 * 1000;
const TICKET_LIFETIME_MS = 10 * 60 * 1000;
const SIGN_IN_PURPOSE = "signin";

export type SignInRefusal = "invalidCode" | "wrongVerifier";

export class LinkTickets {
  constructor(private readonly db: DrizzleSqliteDODatabase) {}

  issue(provider: AccountKind): Promise<string> {
    return this.insert(provider, TICKET_LIFETIME_MS, null);
  }

  issueSignInCode(challenge: string): Promise<string> {
    return this.insert(SIGN_IN_PURPOSE, CODE_LIFETIME_MS, challenge);
  }

  async redeem(secret: string, provider: AccountKind): Promise<boolean> {
    return this.db.delete(linkTickets).where(this.live(await sha256(secret), provider)).returning({ purpose: linkTickets.purpose }).get() !== undefined;
  }

  async redeemSignInCode({ secret, verifier }: { secret: string; verifier: string }): Promise<SignInRefusal | "redeemed"> {
    const secretHash = await sha256(secret);
    const challenge = await pkceChallenge(verifier);
    const code = this.db.select({ challenge: linkTickets.challenge }).from(linkTickets).where(this.live(secretHash, SIGN_IN_PURPOSE)).get();
    if (code === undefined || code.challenge === null) return "invalidCode";
    if (!sameText(code.challenge, challenge)) return "wrongVerifier";
    this.db.delete(linkTickets).where(eq(linkTickets.secretHash, secretHash)).run();
    return "redeemed";
  }

  private async insert(purpose: AccountKind | typeof SIGN_IN_PURPOSE, lifetimeMs: number, challenge: string | null): Promise<string> {
    const secret = randomSecret();
    const now = Date.now();
    this.db.delete(linkTickets).where(lte(linkTickets.expiresAt, now)).run();
    this.db.insert(linkTickets).values({ secretHash: await sha256(secret), purpose, expiresAt: now + lifetimeMs, challenge }).run();
    return secret;
  }

  private live(secretHash: ArrayBuffer, purpose: AccountKind | typeof SIGN_IN_PURPOSE) {
    return and(eq(linkTickets.secretHash, secretHash), eq(linkTickets.purpose, purpose), gt(linkTickets.expiresAt, Date.now()));
  }
}
