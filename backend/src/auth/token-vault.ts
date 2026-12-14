import { open, seal, sha256, toHex, type Sealed } from "../core/crypto";
import type { ACCOUNT_STATUSES, AccountKind, Refusal, Token } from "../core/protocol";
import type { UserDO } from "../core/user-durable-object";
import { CODE_LIFETIME_MS } from "./account-link-tickets";
import { requestToken } from "./oauth";

const REUSE_MARGIN_MS = 5 * 60 * 1000;
const ACCOUNT_ID_BYTES = 16;

export type AccountSummary = { id: string; kind: AccountKind; email: string; status: (typeof ACCOUNT_STATUSES)[number] };
type MintRefusal = Exclude<Refusal, "notCalendar">;
type AccountRow = AccountSummary & { refresh_ciphertext: ArrayBuffer; refresh_iv: ArrayBuffer; access_token: string | null; access_expires_at: number | null };

async function accountIdFor(kind: AccountKind, email: string): Promise<string> {
  return toHex((await sha256(`${kind}:${email.toLowerCase()}`)).slice(0, ACCOUNT_ID_BYTES));
}

export class Vault {
  private readonly inflight = new Map<string, Promise<Token | MintRefusal>>();

  constructor(private readonly user: UserDO) {}

  async hold(kind: AccountKind, email: string, refreshToken: string, codeHash: ArrayBuffer): Promise<string> {
    const id = await accountIdFor(kind, email);
    const sealed = await this.seal(id, refreshToken);
    this.discardExpiredPending(Date.now());
    const query = "INSERT OR REPLACE INTO pending_accounts (id, kind, email, refresh_ciphertext, refresh_iv, created_at, code_hash) VALUES (?, ?, ?, ?, ?, ?, ?)";
    this.user.sql.exec(query, id, kind, email, sealed.ciphertext, sealed.iv, Date.now(), codeHash);
    return id;
  }

  confirm(id: string, codeHash: ArrayBuffer): boolean {
    const query = "DELETE FROM pending_accounts WHERE id = ? AND code_hash = ? AND created_at > ? RETURNING *";
    const pending = this.user.sql.exec<AccountRow>(query, id, codeHash, Date.now() - CODE_LIFETIME_MS).toArray()[0];
    if (pending === undefined) return false;
    this.upsert(id, pending.kind, pending.email, { ciphertext: pending.refresh_ciphertext, iv: pending.refresh_iv });
    return true;
  }

  async store(kind: AccountKind, email: string, refreshToken: string): Promise<void> {
    const id = await accountIdFor(kind, email);
    this.upsert(id, kind, email, await this.seal(id, refreshToken));
  }

  discardExpiredPending(now: number): void {
    this.user.sql.exec("DELETE FROM pending_accounts WHERE created_at <= ?", now - CODE_LIFETIME_MS);
  }

  list(): AccountSummary[] {
    return this.user.sql.exec<AccountSummary>("SELECT id, kind, email, status FROM accounts ORDER BY created_at, id").toArray();
  }

  remove(id: string): void {
    this.user.sql.exec("DELETE FROM accounts WHERE id = ?", id);
  }

  mint(id: string): Promise<Token | MintRefusal> {
    const running = this.inflight.get(id);
    if (running !== undefined) return running;
    const started = this.settle(id).finally(() => this.inflight.delete(id));
    this.inflight.set(id, started);
    return started;
  }

  private upsert(id: string, kind: AccountKind, email: string, refresh: Sealed): void {
    this.user.sql.exec(
      `INSERT INTO accounts (id, kind, email, status, refresh_ciphertext, refresh_iv, created_at) VALUES (?, ?, ?, 'active', ?, ?, ?)
       ON CONFLICT (id) DO UPDATE SET email = excluded.email, status = 'active', refresh_ciphertext = excluded.refresh_ciphertext,
         refresh_iv = excluded.refresh_iv, access_token = NULL, access_expires_at = NULL`,
      id, kind, email, refresh.ciphertext, refresh.iv, Date.now(),
    );
  }

  private async settle(id: string): Promise<Token | MintRefusal> {
    for (;;) {
      const account = this.user.sql.exec<AccountRow>("SELECT * FROM accounts WHERE id = ?", id).toArray()[0];
      if (account === undefined) return "notFound";
      if (account.status === "needsReauth") return "needsReauth";
      const { access_token: accessToken, access_expires_at: expiresAt } = account;
      if (accessToken !== null && expiresAt !== null && expiresAt - Date.now() > REUSE_MARGIN_MS) return { accessToken, expiresAt };
      const refreshed = await this.refresh(account);
      if (refreshed !== "grantReplaced") return refreshed;
    }
  }

  private async refresh(account: AccountRow): Promise<Token | MintRefusal | "grantReplaced"> {
    const refreshToken = await open(this.user.env.VAULT_KEY, this.aad(account.id), { ciphertext: account.refresh_ciphertext, iv: account.refresh_iv });
    const reply = await requestToken(this.user.env, account.kind, { grant_type: "refresh_token", refresh_token: refreshToken }).catch(() => null);
    if (reply === null) return "providerUnavailable";
    if (reply.error === "invalid_grant" || reply.error === "bad_refresh_token") return this.markNeedsReauth(account);
    if (!reply.ok || !reply.access_token || !reply.expires_in) return "providerUnavailable";
    const token = { accessToken: reply.access_token, expiresAt: Date.now() + reply.expires_in * 1000 };
    const rotated = reply.refresh_token ? await this.seal(account.id, reply.refresh_token) : null;
    const set = "access_token = ?, access_expires_at = ?, refresh_ciphertext = COALESCE(?, refresh_ciphertext), refresh_iv = COALESCE(?, refresh_iv)";
    return this.updateIfUnchanged(account, set, token.accessToken, token.expiresAt, rotated?.ciphertext ?? null, rotated?.iv ?? null) ? token : "grantReplaced";
  }

  private markNeedsReauth(account: AccountRow): "needsReauth" | "grantReplaced" {
    if (!this.updateIfUnchanged(account, "status = 'needsReauth', access_token = NULL, access_expires_at = NULL")) return "grantReplaced";
    this.user.broadcast({ type: "accountNeedsReauth", accountId: account.id }, null);
    return "needsReauth";
  }

  private updateIfUnchanged(account: AccountRow, set: string, ...values: SqlStorageValue[]): boolean {
    return this.user.sql.exec(`UPDATE accounts SET ${set} WHERE id = ? AND refresh_iv = ? RETURNING id`, ...values, account.id, account.refresh_iv).toArray().length === 1;
  }

  private aad(id: string): string {
    return `${this.user.userKey()}:${id}`;
  }

  private seal(id: string, text: string): Promise<Sealed> {
    return seal(this.user.env.VAULT_KEY, this.aad(id), text);
  }
}
