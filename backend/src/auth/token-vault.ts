import { hashSecret, toHex, type AccountId, type AccountKind, type AccountStatus, type AccountSummary, type MintResult, type UserKey } from "../core/protocol";
import { decodeBase64Url } from "../core/base64url";
import { CODE_LIFETIME_MS } from "./account-link-tickets";
import type { Env } from "../core/worker";

export const VAULT_MIGRATION_STATEMENTS: readonly string[] = [
  `CREATE TABLE accounts (
     id TEXT PRIMARY KEY,
     kind TEXT NOT NULL CHECK (kind IN ('google', 'microsoft', 'github', 'linear')),
     email TEXT NOT NULL,
     status TEXT NOT NULL CHECK (status IN ('active', 'needsReauth')),
     refresh_ciphertext BLOB NOT NULL,
     refresh_iv BLOB NOT NULL,
     access_token TEXT,
     access_expires_at INTEGER,
     created_at INTEGER NOT NULL,
     CHECK ((access_token IS NULL) = (access_expires_at IS NULL))
   )`,
];

const REUSE_MARGIN_MS = 5 * 60 * 1000;
const AES_GCM_IV_BYTES = 12;
const ACCOUNT_ID_BYTES = 16;

export interface TokenReply {
  ok: boolean;
  access_token?: string;
  refresh_token?: string;
  id_token?: string;
  expires_in?: number;
  error?: string;
}

export function providerApp(env: Env, kind: AccountKind) {
  return {
    google: { authorizeUrl: env.GOOGLE_AUTHORIZE_URL, tokenUrl: env.GOOGLE_TOKEN_URL, clientId: env.GOOGLE_CLIENT_ID, clientSecret: env.GOOGLE_CLIENT_SECRET },
    microsoft: { authorizeUrl: env.MICROSOFT_AUTHORIZE_URL, tokenUrl: env.MICROSOFT_TOKEN_URL, clientId: env.MICROSOFT_CLIENT_ID, clientSecret: env.MICROSOFT_CLIENT_SECRET },
    github: { authorizeUrl: env.GITHUB_AUTHORIZE_URL, tokenUrl: env.GITHUB_TOKEN_URL, clientId: env.GITHUB_CLIENT_ID, clientSecret: env.GITHUB_CLIENT_SECRET },
    linear: { authorizeUrl: env.LINEAR_AUTHORIZE_URL, tokenUrl: env.LINEAR_TOKEN_URL, clientId: env.LINEAR_CLIENT_ID, clientSecret: env.LINEAR_CLIENT_SECRET },
  }[kind];
}

export async function requestToken(env: Env, kind: AccountKind, grant: Record<string, string>): Promise<TokenReply> {
  const { tokenUrl, clientId, clientSecret } = providerApp(env, kind);
  const body = new URLSearchParams({ ...grant, client_id: clientId, client_secret: clientSecret });
  const response = await fetch(tokenUrl, { method: "POST", body, headers: { accept: "application/json" } });
  return { ...(await response.json<Omit<TokenReply, "ok">>()), ok: response.ok };
}

export interface Sealed {
  ciphertext: ArrayBuffer;
  iv: ArrayBuffer;
}

export function importVaultKey(base64: string): Promise<CryptoKey> {
  return crypto.subtle.importKey("raw", decodeBase64Url(base64), "AES-GCM", false, ["encrypt", "decrypt"]);
}

export async function encrypt(key: CryptoKey, aad: string, plaintext: string): Promise<Sealed> {
  const iv = crypto.getRandomValues(new Uint8Array(AES_GCM_IV_BYTES));
  const ciphertext = await crypto.subtle.encrypt({ name: "AES-GCM", iv, additionalData: new TextEncoder().encode(aad) }, key, new TextEncoder().encode(plaintext));
  return { ciphertext, iv: iv.buffer };
}

export async function decrypt(key: CryptoKey, aad: string, sealed: Sealed): Promise<string> {
  const plaintext = await crypto.subtle.decrypt({ name: "AES-GCM", iv: sealed.iv, additionalData: new TextEncoder().encode(aad) }, key, sealed.ciphertext);
  return new TextDecoder().decode(plaintext);
}

interface AccountRow {
  id: AccountId;
  kind: AccountKind;
  email: string;
  status: AccountStatus;
  refresh_ciphertext: ArrayBuffer;
  refresh_iv: ArrayBuffer;
  access_token: string | null;
  access_expires_at: number | null;
  [column: string]: SqlStorageValue;
}

export class Vault {
  private readonly inflight = new Map<AccountId, Promise<MintResult>>();

  constructor(
    private readonly sql: SqlStorage,
    private readonly env: Env,
    private readonly userKey: () => UserKey,
    private readonly onNeedsReauth: (account: AccountId) => void,
  ) {}

  async hold(kind: AccountKind, email: string, refreshToken: string, codeHash: ArrayBuffer): Promise<AccountId> {
    const id = await accountId(kind, email);
    const sealed = await this.seal(id, refreshToken);
    this.discardExpiredPending(Date.now());
    this.sql.exec(
      "INSERT OR REPLACE INTO pending_accounts (id, kind, email, refresh_ciphertext, refresh_iv, created_at, code_hash) VALUES (?, ?, ?, ?, ?, ?, ?)",
      id,
      kind,
      email,
      sealed.ciphertext,
      sealed.iv,
      Date.now(),
      codeHash,
    );
    return id;
  }

  confirm(id: AccountId, codeHash: ArrayBuffer): boolean {
    const pending = this.sql
      .exec<AccountRow>("DELETE FROM pending_accounts WHERE id = ? AND code_hash = ? AND created_at > ? RETURNING *", id, codeHash, Date.now() - CODE_LIFETIME_MS)
      .toArray()[0];
    if (pending === undefined) return false;
    this.upsert(id, pending.kind, pending.email, { ciphertext: pending.refresh_ciphertext, iv: pending.refresh_iv });
    return true;
  }

  async store(kind: AccountKind, email: string, refreshToken: string): Promise<AccountId> {
    const id = await accountId(kind, email);
    this.upsert(id, kind, email, await this.seal(id, refreshToken));
    return id;
  }

  discardExpiredPending(now: number): void {
    this.sql.exec("DELETE FROM pending_accounts WHERE created_at <= ?", now - CODE_LIFETIME_MS);
  }

  list(): AccountSummary[] {
    return this.sql.exec<AccountSummary & Record<string, SqlStorageValue>>("SELECT id, kind, email, status FROM accounts ORDER BY created_at, id").toArray();
  }

  remove(id: AccountId): void {
    this.sql.exec("DELETE FROM accounts WHERE id = ?", id);
  }

  mint(id: AccountId): Promise<MintResult> {
    const running = this.inflight.get(id);
    if (running !== undefined) return running;
    const started = this.settle(id).finally(() => this.inflight.delete(id));
    this.inflight.set(id, started);
    return started;
  }

  private upsert(id: AccountId, kind: AccountKind, email: string, refresh: Sealed): void {
    this.sql.exec(
      `INSERT INTO accounts (id, kind, email, status, refresh_ciphertext, refresh_iv, created_at) VALUES (?, ?, ?, 'active', ?, ?, ?)
       ON CONFLICT (id) DO UPDATE SET
         email = excluded.email,
         status = 'active',
         refresh_ciphertext = excluded.refresh_ciphertext,
         refresh_iv = excluded.refresh_iv,
         access_token = NULL,
         access_expires_at = NULL`,
      id,
      kind,
      email,
      refresh.ciphertext,
      refresh.iv,
      Date.now(),
    );
  }

  private async settle(id: AccountId): Promise<MintResult> {
    for (;;) {
      const account = this.sql.exec<AccountRow>("SELECT * FROM accounts WHERE id = ?", id).toArray()[0];
      if (account === undefined) return { ok: false, reason: "notFound" };
      if (account.status === "needsReauth") return { ok: false, reason: "needsReauth" };
      const { access_token: accessToken, access_expires_at: expiresAt } = account;
      if (accessToken !== null && expiresAt !== null && expiresAt - Date.now() > REUSE_MARGIN_MS) return { ok: true, token: { accessToken, expiresAt } };
      const refreshed = await this.refresh(account);
      if (refreshed !== "grantReplaced") return refreshed;
    }
  }

  private async refresh(account: AccountRow): Promise<MintResult | "grantReplaced"> {
    const refreshToken = await decrypt(await importVaultKey(this.env.VAULT_KEY), this.aad(account.id), { ciphertext: account.refresh_ciphertext, iv: account.refresh_iv });
    let reply: TokenReply;
    try {
      reply = await requestToken(this.env, account.kind, { grant_type: "refresh_token", refresh_token: refreshToken });
    } catch {
      return { ok: false, reason: "providerUnavailable" };
    }
    if (reply.error === "invalid_grant" || reply.error === "bad_refresh_token") {
      if (!this.updateIfUnchanged(account, "status = 'needsReauth', access_token = NULL, access_expires_at = NULL")) return "grantReplaced";
      this.onNeedsReauth(account.id);
      return { ok: false, reason: "needsReauth" };
    }
    if (!reply.ok || !reply.access_token || !reply.expires_in) return { ok: false, reason: "providerUnavailable" };
    const token = { accessToken: reply.access_token, expiresAt: Date.now() + reply.expires_in * 1000 };
    const rotated = reply.refresh_token ? await this.seal(account.id, reply.refresh_token) : null;
    const set = "access_token = ?, access_expires_at = ?, refresh_ciphertext = COALESCE(?, refresh_ciphertext), refresh_iv = COALESCE(?, refresh_iv)";
    return this.updateIfUnchanged(account, set, token.accessToken, token.expiresAt, rotated?.ciphertext ?? null, rotated?.iv ?? null) ? { ok: true, token } : "grantReplaced";
  }

  private updateIfUnchanged(account: AccountRow, set: string, ...values: SqlStorageValue[]): boolean {
    return this.sql.exec(`UPDATE accounts SET ${set} WHERE id = ? AND refresh_iv = ? RETURNING id`, ...values, account.id, account.refresh_iv).toArray().length === 1;
  }

  private aad(id: AccountId): string {
    return `${this.userKey()}:${id}`;
  }

  private async seal(id: AccountId, plaintext: string): Promise<Sealed> {
    return encrypt(await importVaultKey(this.env.VAULT_KEY), this.aad(id), plaintext);
  }
}

async function accountId(kind: AccountKind, email: string): Promise<AccountId> {
  const digest = await hashSecret(`${kind}:${email.toLowerCase()}`);
  return toHex(digest.slice(0, ACCOUNT_ID_BYTES)) as AccountId;
}
