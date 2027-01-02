import { and, eq, gt, lte, notInArray } from "drizzle-orm";
import type { SQLiteUpdateSetSource } from "drizzle-orm/sqlite-core";
import { open, seal, sha256, toHex } from "../core/crypto";
import { logError } from "../core/log";
import { ACCOUNT_KINDS, AccountId, type Grant, type Refusal, type Token } from "../core/protocol";
import { accounts, pendingAccounts } from "../core/schema";
import type { UserDO } from "../core/user-durable-object";
import { AppleId } from "./apple-id";
import { CODE_LIFETIME_MS } from "./account-link-tickets";
import { OAuth } from "./oauth";

const REUSE_MARGIN_MS = 5 * 60 * 1000;
const MS_PER_SECOND = 1000;
const ACCOUNT_ID_BYTES = 16;
const REAUTH_ERRORS: readonly string[] = ["invalid_grant", "bad_refresh_token"];

type MintRefusal = Exclude<Refusal, "notCalendar" | "signsIn" | "storageFull">;
type Account = typeof accounts.$inferSelect;
type SealedRefresh = Pick<Account, "id" | "refreshCiphertext" | "refreshIv">;
type SealedGrant = Pick<Account, "id" | "kind" | "email" | "refreshCiphertext" | "refreshIv">;
const SUMMARY = { id: accounts.id, kind: accounts.kind, email: accounts.email, status: accounts.status } as const;

export class Vault {
  private readonly inflight = new Map<AccountId, Promise<Token | MintRefusal>>();
  private readonly minted = new Map<AccountId, Token>();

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

  async forgetRetiredKinds(): Promise<void> {
    const { db, storage } = this.user;
    const retired = db.select({ id: accounts.id }).from(accounts).where(notInArray(accounts.kind, [...ACCOUNT_KINDS])).all();
    db.delete(pendingAccounts).where(notInArray(pendingAccounts.kind, [...ACCOUNT_KINDS])).run();
    if (retired.length === 0) return;
    const restorePoint = await storage.getCurrentBookmark();
    db.delete(accounts).where(notInArray(accounts.kind, [...ACCOUNT_KINDS])).run();
    console.log(JSON.stringify({ level: "info", event: "retired_accounts_removed", removed: retired.length, restorePoint }));
  }

  list() {
    return this.user.db.select(SUMMARY).from(accounts).orderBy(accounts.createdAt, accounts.id).all();
  }

  find(id: AccountId) {
    return this.user.db.select(SUMMARY).from(accounts).where(eq(accounts.id, id)).get();
  }

  remove(id: AccountId): void {
    this.user.db.delete(accounts).where(eq(accounts.id, id)).run();
    this.minted.delete(id);
  }

  async revokeAll(): Promise<void> {
    const { id, kind, refreshCiphertext, refreshIv } = pendingAccounts;
    const pending = this.user.db.select({ id, kind, refreshCiphertext, refreshIv }).from(pendingAccounts).all();
    const linked = this.user.db.select().from(accounts).all();
    await Promise.all([...linked, ...pending].map((account) => this.revoke(account).catch((error: unknown) => logError("revoking a grant failed", { kind: account.kind }, error))));
  }

  mint(id: AccountId, rejected?: string): Promise<Token | MintRefusal> {
    const running = this.inflight.get(id);
    if (running !== undefined) return running;
    if (rejected !== undefined && this.minted.get(id)?.accessToken === rejected) this.minted.delete(id);
    const started = this.settle(id).finally(() => this.inflight.delete(id));
    this.inflight.set(id, started);
    return started;
  }

  private async revoke(account: SealedRefresh & Pick<Account, "kind">): Promise<void> {
    const refreshToken = await this.openRefresh(account);
    if (account.kind === "apple") return new AppleId(this.user.env).revoke(refreshToken);
    const oauth = new OAuth(this.user.env, account.kind);
    if (!oauth.revokesAccess) return oauth.revoke(refreshToken);
    const cached = this.minted.get(account.id);
    if (cached !== undefined) return oauth.revoke(cached.accessToken);
    const reply = await oauth.requestToken({ grant_type: "refresh_token", refresh_token: refreshToken });
    if ("error" in reply) throw new Error(reply.error);
    return oauth.revoke(reply.access_token);
  }

  private async sealGrant({ kind, email, refreshToken }: Grant): Promise<SealedGrant> {
    const id = AccountId.parse(toHex((await sha256(`${kind}:${email.toLowerCase()}`)).slice(0, ACCOUNT_ID_BYTES)));
    return { id, kind, email, ...(await this.sealRefresh(id, refreshToken)) };
  }

  private upsert({ id, kind, email, refreshCiphertext, refreshIv }: SealedGrant): void {
    const grant = { email, status: "active", refreshCiphertext, refreshIv } satisfies Partial<Account>;
    this.user.db.insert(accounts).values({ id, kind, createdAt: Date.now(), ...grant }).onConflictDoUpdate({ target: accounts.id, set: grant }).run();
    this.minted.delete(id);
  }

  private async settle(id: AccountId): Promise<Token | MintRefusal> {
    const minted = this.minted.get(id);
    if (minted !== undefined && minted.expiresAt - Date.now() > REUSE_MARGIN_MS) return minted;
    const account = this.user.db.select().from(accounts).where(eq(accounts.id, id)).get();
    if (account === undefined) return "notFound";
    if (account.status === "needsReauth") return "needsReauth";
    return (await this.refresh(account)) ?? this.settle(id);
  }

  private async refresh(account: Account): Promise<Token | MintRefusal | null> {
    if (account.kind === "apple") return "notFound";
    const refreshToken = await this.openRefresh(account);
    const reply = await new OAuth(this.user.env, account.kind).requestToken({ grant_type: "refresh_token", refresh_token: refreshToken }).catch(() => null);
    if (reply === null) return "providerUnavailable";
    if ("error" in reply) return REAUTH_ERRORS.includes(reply.error) ? this.markNeedsReauth(account) : "providerUnavailable";
    if (!reply.expires_in) return "providerUnavailable";
    const token = { accessToken: reply.access_token, expiresAt: Date.now() + reply.expires_in * MS_PER_SECOND };
    const unchanged = reply.refresh_token ? this.updateIfUnchanged(account, await this.sealRefresh(account.id, reply.refresh_token)) : this.isUnchanged(account);
    if (!unchanged) return null;
    this.minted.set(account.id, token);
    return token;
  }

  private markNeedsReauth(account: Account): "needsReauth" | null {
    if (!this.updateIfUnchanged(account, { status: "needsReauth" })) return null;
    this.minted.delete(account.id);
    this.user.broadcast({ type: "accountNeedsReauth", accountId: account.id }, null);
    return "needsReauth";
  }

  private updateIfUnchanged(account: Account, change: SQLiteUpdateSetSource<typeof accounts>): boolean {
    return this.user.db.update(accounts).set(change).where(this.sameGrant(account)).returning({ id: accounts.id }).get() !== undefined;
  }

  private isUnchanged(account: Account): boolean {
    return this.user.db.select({ id: accounts.id }).from(accounts).where(this.sameGrant(account)).get() !== undefined;
  }

  private sameGrant(account: Account) {
    return and(eq(accounts.id, account.id), eq(accounts.refreshIv, account.refreshIv));
  }

  private aad(id: AccountId): string {
    return `${this.user.userKey()}:${id}`;
  }

  private openRefresh({ id, refreshCiphertext, refreshIv }: SealedRefresh): Promise<string> {
    return open({ key: this.user.env.VAULT_KEY, aad: this.aad(id), sealed: { ciphertext: refreshCiphertext, iv: refreshIv } });
  }

  private async sealRefresh(id: AccountId, refreshToken: string): Promise<Pick<Account, "refreshCiphertext" | "refreshIv">> {
    const sealed = await seal({ key: this.user.env.VAULT_KEY, aad: this.aad(id), text: refreshToken });
    return { refreshCiphertext: sealed.ciphertext, refreshIv: sealed.iv };
  }
}
