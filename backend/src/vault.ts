import {
  isAccountKind,
  isAccountStatus,
  newSessionSecret,
  type AccessToken,
  type AccountId,
  type AccountKind,
  type AccountStatus,
  type AccountSummary,
  type MintResult,
  type UserKey,
} from "./protocol";
import { toHex } from "./channels";
import { CODE_LIFETIME_MS, hashSecret } from "./link-tickets";
import type { Env } from "./worker";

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
const PENDING_LIFETIME_MS = 10 * 60 * 1000;
const IV_BYTES = 12;
const KEY_BYTES = 32;

export interface ProviderApp {
  tokenUrl: string;
  clientId: string;
  clientSecret: string;
}

export type ProviderApps = Readonly<Record<AccountKind, ProviderApp>>;

export function providerApps(env: Env): ProviderApps {
  return {
    google: { tokenUrl: env.GOOGLE_TOKEN_URL, clientId: env.GOOGLE_CLIENT_ID, clientSecret: env.GOOGLE_CLIENT_SECRET },
    microsoft: { tokenUrl: env.MICROSOFT_TOKEN_URL, clientId: env.MICROSOFT_CLIENT_ID, clientSecret: env.MICROSOFT_CLIENT_SECRET },
    github: { tokenUrl: env.GITHUB_TOKEN_URL, clientId: env.GITHUB_CLIENT_ID, clientSecret: env.GITHUB_CLIENT_SECRET },
    linear: { tokenUrl: env.LINEAR_TOKEN_URL, clientId: env.LINEAR_CLIENT_ID, clientSecret: env.LINEAR_CLIENT_SECRET },
  };
}

export interface Sealed {
  ciphertext: ArrayBuffer;
  iv: ArrayBuffer;
}

export async function importVaultKey(base64: string): Promise<CryptoKey> {
  const bytes = Uint8Array.from(atob(base64), (char) => char.charCodeAt(0));
  if (bytes.length !== KEY_BYTES) throw new Error(`VAULT_KEY must decode to ${KEY_BYTES} bytes`);
  return crypto.subtle.importKey("raw", bytes, "AES-GCM", false, ["encrypt", "decrypt"]);
}

export async function encrypt(key: CryptoKey, aad: string, plaintext: string): Promise<Sealed> {
  const iv = crypto.getRandomValues(new Uint8Array(IV_BYTES));
  const params = { name: "AES-GCM", iv, additionalData: new TextEncoder().encode(aad) };
  const ciphertext = await crypto.subtle.encrypt(params, key, new TextEncoder().encode(plaintext));
  return { ciphertext, iv: iv.buffer };
}

export async function decrypt(key: CryptoKey, aad: string, sealed: Sealed): Promise<string> {
  const params = { name: "AES-GCM", iv: sealed.iv, additionalData: new TextEncoder().encode(aad) };
  return new TextDecoder().decode(await crypto.subtle.decrypt(params, key, sealed.ciphertext));
}

export async function accountIdFor(kind: AccountKind, email: string): Promise<AccountId> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(`${kind}:${email.toLowerCase()}`));
  return toHex(digest.slice(0, 16)) as AccountId;
}

interface StoredAccount {
  id: AccountId;
  kind: AccountKind;
  email: string;
  status: AccountStatus;
  refresh: Sealed;
  cached: AccessToken | null;
}

interface AccountRow {
  id: string;
  kind: string;
  email: string;
  status: string;
  refresh_ciphertext: ArrayBuffer;
  refresh_iv: ArrayBuffer;
  access_token: string | null;
  access_expires_at: number | null;
  [column: string]: SqlStorageValue;
}

function parseAccountRow(row: AccountRow): StoredAccount {
  if (!isAccountKind(row.kind) || !isAccountStatus(row.status)) throw new Error("stored account is malformed");
  const cached = row.access_token === null || row.access_expires_at === null ? null : { accessToken: row.access_token, expiresAt: row.access_expires_at };
  return {
    id: row.id as AccountId,
    kind: row.kind,
    email: row.email,
    status: row.status,
    refresh: { ciphertext: row.refresh_ciphertext, iv: row.refresh_iv },
    cached,
  };
}

type ProviderReply =
  | { tag: "granted"; accessToken: string; expiresInSeconds: number; rotatedRefreshToken: string | null }
  | { tag: "invalidGrant" }
  | { tag: "unavailable" };

function parseProviderReply(succeeded: boolean, payload: unknown): ProviderReply {
  if (typeof payload !== "object" || payload === null) return { tag: "unavailable" };
  const { access_token, expires_in, refresh_token, error } = payload as Record<string, unknown>;
  if (error === "invalid_grant" || error === "bad_refresh_token") return { tag: "invalidGrant" };
  if (!succeeded) return { tag: "unavailable" };
  if (typeof access_token !== "string" || access_token === "") return { tag: "unavailable" };
  if (typeof expires_in !== "number" || !Number.isFinite(expires_in) || expires_in <= 0) return { tag: "unavailable" };
  const rotatedRefreshToken = typeof refresh_token === "string" && refresh_token !== "" ? refresh_token : null;
  return { tag: "granted", accessToken: access_token, expiresInSeconds: expires_in, rotatedRefreshToken };
}

export interface VaultOptions {
  storage: DurableObjectStorage;
  userKey: () => UserKey;
  apps: ProviderApps;
  vaultKey: string;
  onNeedsReauth: (account: AccountId) => void;
}

export class Vault {
  private readonly inflight = new Map<AccountId, Promise<MintResult>>();
  private key: Promise<CryptoKey> | undefined;

  constructor(private readonly options: VaultOptions) {}

  async hold(kind: AccountKind, email: string, refreshToken: string, codeHash: ArrayBuffer): Promise<AccountId> {
    const id = await accountIdFor(kind, email);
    const sealed = await this.seal(id, refreshToken);
    this.discardExpiredPending(Date.now());
    this.options.storage.sql.exec(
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
    const { sql } = this.options.storage;
    const moved = sql
      .exec(
        `INSERT INTO accounts (id, kind, email, status, refresh_ciphertext, refresh_iv, created_at)
         SELECT id, kind, email, 'active', refresh_ciphertext, refresh_iv, ? FROM pending_accounts WHERE id = ? AND code_hash = ? AND created_at > ?
         ON CONFLICT (id) DO UPDATE SET
           email = excluded.email,
           status = 'active',
           refresh_ciphertext = excluded.refresh_ciphertext,
           refresh_iv = excluded.refresh_iv,
           access_token = NULL,
           access_expires_at = NULL
         RETURNING id`,
        Date.now(),
        id,
        codeHash,
        Date.now() - CODE_LIFETIME_MS,
      )
      .toArray();
    if (moved.length === 1) sql.exec("DELETE FROM pending_accounts WHERE id = ?", id);
    return moved.length === 1;
  }

  async store(kind: AccountKind, email: string, refreshToken: string): Promise<AccountId> {
    const codeHash = await hashSecret(newSessionSecret());
    const id = await this.hold(kind, email, refreshToken, codeHash);
    this.confirm(id, codeHash);
    return id;
  }

  discardExpiredPending(now: number): void {
    this.options.storage.sql.exec("DELETE FROM pending_accounts WHERE created_at < ?", now - PENDING_LIFETIME_MS);
  }

  list(): AccountSummary[] {
    return this.options.storage.sql
      .exec<AccountRow>("SELECT * FROM accounts ORDER BY created_at, id")
      .toArray()
      .map(parseAccountRow)
      .map(({ id, kind, email, status }) => ({ id, kind, email, status }));
  }

  remove(id: AccountId): void {
    this.options.storage.sql.exec("DELETE FROM accounts WHERE id = ?", id);
  }

  mint(id: AccountId): Promise<MintResult> {
    const running = this.inflight.get(id);
    if (running !== undefined) return running;
    const started = this.settle(id).finally(() => this.inflight.delete(id));
    this.inflight.set(id, started);
    return started;
  }

  private async settle(id: AccountId): Promise<MintResult> {
    for (;;) {
      const account = this.find(id);
      if (account === null) return { ok: false, reason: "notFound" };
      if (account.status === "needsReauth") return { ok: false, reason: "needsReauth" };
      if (account.cached !== null && account.cached.expiresAt - Date.now() > REUSE_MARGIN_MS) return { ok: true, token: account.cached };
      const exchange = await this.exchange(account);
      if (exchange !== "grantReplaced") return exchange;
    }
  }

  private async exchange(account: StoredAccount): Promise<MintResult | "grantReplaced"> {
    const refreshToken = await decrypt(await this.cryptoKey(), this.aad(account.id), account.refresh);
    const reply = await this.callProvider(this.options.apps[account.kind], refreshToken);
    if (reply.tag === "unavailable") return { ok: false, reason: "providerUnavailable" };
    if (reply.tag === "invalidGrant") {
      if (!this.markNeedsReauth(account)) return "grantReplaced";
      this.options.onNeedsReauth(account.id);
      return { ok: false, reason: "needsReauth" };
    }
    const rotated = reply.rotatedRefreshToken === null ? null : await this.seal(account.id, reply.rotatedRefreshToken);
    const token = { accessToken: reply.accessToken, expiresAt: Date.now() + reply.expiresInSeconds * 1000 };
    return this.commitGrant(account, token, rotated) ? { ok: true, token } : "grantReplaced";
  }

  private async callProvider(app: ProviderApp, refreshToken: string): Promise<ProviderReply> {
    const body = new URLSearchParams({
      grant_type: "refresh_token",
      refresh_token: refreshToken,
      client_id: app.clientId,
      client_secret: app.clientSecret,
    });
    try {
      const response = await fetch(app.tokenUrl, { method: "POST", body, headers: { accept: "application/json" } });
      const payload: unknown = await response.json().catch(() => undefined);
      return parseProviderReply(response.ok, payload);
    } catch {
      return { tag: "unavailable" };
    }
  }

  private commitGrant(account: StoredAccount, token: AccessToken, rotated: Sealed | null): boolean {
    const updated = this.options.storage.sql
      .exec(
        `UPDATE accounts SET
           access_token = ?,
           access_expires_at = ?,
           refresh_ciphertext = COALESCE(?, refresh_ciphertext),
           refresh_iv = COALESCE(?, refresh_iv)
         WHERE id = ? AND refresh_iv = ?
         RETURNING id`,
        token.accessToken,
        token.expiresAt,
        rotated?.ciphertext ?? null,
        rotated?.iv ?? null,
        account.id,
        account.refresh.iv,
      )
      .toArray();
    return updated.length === 1;
  }

  private markNeedsReauth(account: StoredAccount): boolean {
    const updated = this.options.storage.sql
      .exec(
        `UPDATE accounts SET status = 'needsReauth', access_token = NULL, access_expires_at = NULL
         WHERE id = ? AND refresh_iv = ? RETURNING id`,
        account.id,
        account.refresh.iv,
      )
      .toArray();
    return updated.length === 1;
  }

  private find(id: AccountId): StoredAccount | null {
    const row = this.options.storage.sql.exec<AccountRow>("SELECT * FROM accounts WHERE id = ?", id).toArray()[0];
    return row === undefined ? null : parseAccountRow(row);
  }

  private aad(id: AccountId): string {
    return `${this.options.userKey()}:${id}`;
  }

  private async cryptoKey(): Promise<CryptoKey> {
    this.key ??= importVaultKey(this.options.vaultKey);
    return this.key;
  }

  private async seal(id: AccountId, plaintext: string): Promise<Sealed> {
    return encrypt(await this.cryptoKey(), this.aad(id), plaintext);
  }
}
