import { and, eq, gt, lte } from "drizzle-orm";
import type { SQLiteUpdateSetSource } from "drizzle-orm/sqlite-core";
import { open, seal, sha256, toHex, type Sealed } from "../core/crypto";
import { AccountId, type Grant, type Refusal, type Token } from "../core/protocol";
import { accounts, pendingAccounts } from "../core/schema";
import type { UserDO } from "../core/user-durable-object";
import { CODE_LIFETIME_MS } from "./account-link-tickets";
import { OAuth } from "./oauth";

const REUSE_MARGIN_MS = 5 * 60 * 1000;
const MS_PER_SECOND = 1000;
const ACCOUNT_ID_BYTES = 16;
const REAUTH_ERRORS: readonly string[] = ["invalid_grant", "bad_refresh_token"];

type MintRefusal = Exclude<Refusal, "notCalendar">;
type Account = typeof accounts.$inferSelect;
const SUMMARY = { id: accounts.id, kind: accounts.kind, email: accounts.email, status: accounts.status } as const;

async function accountIdFor({ kind, email }: Pick<Grant, "kind" | "email">): Promise<AccountId> {
  return AccountId.parse(toHex((await sha256(`${kind}:${email.toLowerCase()}`)).slice(0, ACCOUNT_ID_BYTES)));
}

export class Vault {
  private readonly inflight = new Map<AccountId, Promise<Token | MintRefusal>>();

  constructor(private readonly user: UserDO) {}

  async hold(grant: Grant, codeHash: ArrayBuffer): Promise<AccountId> {
    const id = await accountIdFor(grant);
    const sealed = await this.seal(id, grant.refreshToken);
    this.discardExpiredPending(Date.now());
    const pending = { id, kind: grant.kind, email: grant.email, refreshCiphertext: sealed.ciphertext, refreshIv: sealed.iv, createdAt: Date.now(), codeHash };
    this.user.db.insert(pendingAccounts).values(pending).onConflictDoUpdate({ target: pendingAccounts.id, set: pending }).run();
    return id;
  }

  confirm(id: AccountId, codeHash: ArrayBuffer): boolean {
    const matching = and(eq(pendingAccounts.id, id), eq(pendingAccounts.codeHash, codeHash), gt(pendingAccounts.createdAt, Date.now() - CODE_LIFETIME_MS));
    const pending = this.user.db.delete(pendingAccounts).where(matching).returning().get();
    if (pending === undefined) return false;
    this.upsert(id, pending, { ciphertext: pending.refreshCiphertext, iv: pending.refreshIv });
    return true;
  }

  async store(grant: Grant): Promise<void> {
    const id = await accountIdFor(grant);
    this.upsert(id, grant, await this.seal(id, grant.refreshToken));
  }

  discardExpiredPending(now: number): void {
    this.user.db.delete(pendingAccounts).where(lte(pendingAccounts.createdAt, now - CODE_LIFETIME_MS)).run();
  }

  list() {
    return this.user.db.select(SUMMARY).from(accounts).orderBy(accounts.createdAt, accounts.id).all();
  }

  remove(id: AccountId): void {
    this.user.db.delete(accounts).where(eq(accounts.id, id)).run();
  }

  mint(id: AccountId): Promise<Token | MintRefusal> {
    const running = this.inflight.get(id);
    if (running !== undefined) return running;
    const started = this.settle(id).finally(() => this.inflight.delete(id));
    this.inflight.set(id, started);
    return started;
  }

  private upsert(id: AccountId, { kind, email }: Pick<Grant, "kind" | "email">, refresh: Sealed): void {
    const grant = { email, status: "active", refreshCiphertext: refresh.ciphertext, refreshIv: refresh.iv, accessToken: null, accessExpiresAt: null } satisfies Partial<Account>;
    this.user.db.insert(accounts).values({ id, kind, createdAt: Date.now(), ...grant }).onConflictDoUpdate({ target: accounts.id, set: grant }).run();
  }

  private async settle(id: AccountId): Promise<Token | MintRefusal> {
    for (;;) {
      const account = this.user.db.select().from(accounts).where(eq(accounts.id, id)).get();
      if (account === undefined) return "notFound";
      if (account.status === "needsReauth") return "needsReauth";
      const { accessToken, accessExpiresAt: expiresAt } = account;
      if (accessToken !== null && expiresAt !== null && expiresAt - Date.now() > REUSE_MARGIN_MS) return { accessToken, expiresAt };
      const refreshed = await this.refresh(account);
      if (refreshed !== "grantReplaced") return refreshed;
    }
  }

  private async refresh(account: Account): Promise<Token | MintRefusal | "grantReplaced"> {
    const refreshToken = await open({ key: this.user.env.VAULT_KEY, aad: this.aad(account.id), sealed: { ciphertext: account.refreshCiphertext, iv: account.refreshIv } });
    const reply = await new OAuth(this.user.env, account.kind).requestToken({ grant_type: "refresh_token", refresh_token: refreshToken }).catch(() => null);
    if (reply === null) return "providerUnavailable";
    if ("error" in reply) return REAUTH_ERRORS.includes(reply.error) ? this.markNeedsReauth(account) : "providerUnavailable";
    if (!reply.expires_in) return "providerUnavailable";
    const token = { accessToken: reply.access_token, expiresAt: Date.now() + reply.expires_in * MS_PER_SECOND };
    const rotated = reply.refresh_token ? await this.seal(account.id, reply.refresh_token) : null;
    const refresh = rotated === null ? {} : { refreshCiphertext: rotated.ciphertext, refreshIv: rotated.iv };
    return this.updateIfUnchanged(account, { accessToken: token.accessToken, accessExpiresAt: token.expiresAt, ...refresh }) ? token : "grantReplaced";
  }

  private markNeedsReauth(account: Account): "needsReauth" | "grantReplaced" {
    if (!this.updateIfUnchanged(account, { status: "needsReauth", accessToken: null, accessExpiresAt: null })) return "grantReplaced";
    this.user.broadcast({ type: "accountNeedsReauth", accountId: account.id }, null);
    return "needsReauth";
  }

  private updateIfUnchanged(account: Account, change: SQLiteUpdateSetSource<typeof accounts>): boolean {
    const unchanged = and(eq(accounts.id, account.id), eq(accounts.refreshIv, account.refreshIv));
    return this.user.db.update(accounts).set(change).where(unchanged).returning({ id: accounts.id }).get() !== undefined;
  }

  private aad(id: AccountId): string {
    return `${this.user.userKey()}:${id}`;
  }

  private seal(id: AccountId, text: string): Promise<Sealed> {
    return seal({ key: this.user.env.VAULT_KEY, aad: this.aad(id), text });
  }
}
