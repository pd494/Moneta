import { and, eq, gt, lte } from "drizzle-orm";
import type { SQLiteUpdateSetSource } from "drizzle-orm/sqlite-core";
import { open, seal, sha256, toHex } from "../core/crypto";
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
type SealedGrant = Pick<Account, "id" | "kind" | "email" | "refreshCiphertext" | "refreshIv">;
const SUMMARY = { id: accounts.id, kind: accounts.kind, email: accounts.email, status: accounts.status } as const;

export class Vault {
  private readonly inflight = new Map<AccountId, Promise<Token | MintRefusal>>();

  constructor(private readonly user: UserDO) {}

  async hold(grant: Grant, codeHash: ArrayBuffer): Promise<AccountId> {
    const pending = { ...(await this.sealGrant(grant)), createdAt: Date.now(), codeHash };
    this.discardExpiredPending(pending.createdAt);
    this.user.db.insert(pendingAccounts).values(pending).onConflictDoUpdate({ target: pendingAccounts.id, set: pending }).run();
    return pending.id;
  }

  confirm(id: AccountId, codeHash: ArrayBuffer): boolean {
    const matching = and(eq(pendingAccounts.id, id), eq(pendingAccounts.codeHash, codeHash), gt(pendingAccounts.createdAt, Date.now() - CODE_LIFETIME_MS));
    const pending = this.user.db.delete(pendingAccounts).where(matching).returning().get();
    if (pending === undefined) return false;
    this.upsert(pending);
    return true;
  }

  async store(grant: Grant): Promise<void> {
    this.upsert(await this.sealGrant(grant));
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

  private async sealGrant({ kind, email, refreshToken }: Grant): Promise<SealedGrant> {
    const id = AccountId.parse(toHex((await sha256(`${kind}:${email.toLowerCase()}`)).slice(0, ACCOUNT_ID_BYTES)));
    return { id, kind, email, ...(await this.sealRefresh(id, refreshToken)) };
  }

  private upsert({ id, kind, email, refreshCiphertext, refreshIv }: SealedGrant): void {
    const grant = { email, status: "active", refreshCiphertext, refreshIv, accessToken: null, accessExpiresAt: null } satisfies Partial<Account>;
    this.user.db.insert(accounts).values({ id, kind, createdAt: Date.now(), ...grant }).onConflictDoUpdate({ target: accounts.id, set: grant }).run();
  }

  private async settle(id: AccountId): Promise<Token | MintRefusal> {
    const account = this.user.db.select().from(accounts).where(eq(accounts.id, id)).get();
    if (account === undefined) return "notFound";
    if (account.status === "needsReauth") return "needsReauth";
    const { accessToken, accessExpiresAt: expiresAt } = account;
    if (accessToken !== null && expiresAt !== null && expiresAt - Date.now() > REUSE_MARGIN_MS) return { accessToken, expiresAt };
    return (await this.refresh(account)) ?? this.settle(id);
  }

  private async refresh(account: Account): Promise<Token | MintRefusal | null> {
    const refreshToken = await open({ key: this.user.env.VAULT_KEY, aad: this.aad(account.id), sealed: { ciphertext: account.refreshCiphertext, iv: account.refreshIv } });
    const reply = await new OAuth(this.user.env, account.kind).requestToken({ grant_type: "refresh_token", refresh_token: refreshToken }).catch(() => null);
    if (reply === null) return "providerUnavailable";
    if ("error" in reply) return REAUTH_ERRORS.includes(reply.error) ? this.markNeedsReauth(account) : "providerUnavailable";
    if (!reply.expires_in) return "providerUnavailable";
    const token = { accessToken: reply.access_token, expiresAt: Date.now() + reply.expires_in * MS_PER_SECOND };
    const rotated = reply.refresh_token ? await this.sealRefresh(account.id, reply.refresh_token) : {};
    return this.updateIfUnchanged(account, { accessToken: token.accessToken, accessExpiresAt: token.expiresAt, ...rotated }) ? token : null;
  }

  private markNeedsReauth(account: Account): "needsReauth" | null {
    if (!this.updateIfUnchanged(account, { status: "needsReauth", accessToken: null, accessExpiresAt: null })) return null;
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

  private async sealRefresh(id: AccountId, refreshToken: string): Promise<Pick<Account, "refreshCiphertext" | "refreshIv">> {
    const sealed = await seal({ key: this.user.env.VAULT_KEY, aad: this.aad(id), text: refreshToken });
    return { refreshCiphertext: sealed.ciphertext, refreshIv: sealed.iv };
  }
}
