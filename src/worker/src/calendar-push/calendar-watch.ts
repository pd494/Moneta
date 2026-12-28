import { fetchWithTimeout } from "../core/outbound";
import type { AccountId, Refusal, Token } from "../core/protocol";
import type { UserDO } from "../core/user-durable-object";

const RENEW_BEFORE_EXPIRY_MS = 12 * 60 * 60 * 1000;

export type Opened = "opened" | "unwatchable" | "providerUnavailable";

type Watch = { id: string; accountId: AccountId; calendar: string | null };

export abstract class CalendarWatch<Row extends Watch> {
  private tail: Promise<unknown> = Promise.resolve();

  constructor(protected readonly user: UserDO) {}

  protected abstract targets(calendars: readonly string[]): readonly Row["calendar"][];
  protected abstract open(accountId: AccountId, target: Row["calendar"], token: Token): Promise<Opened>;
  protected abstract stop(row: Row, token: Token): Promise<void>;
  protected abstract refresh(old: Row, token: Token): Promise<number | null>;
  protected abstract find(id: Row["id"]): Row | undefined;
  protected abstract forAccount(accountId: AccountId): Row[];
  protected abstract forget(id: Row["id"]): void;
  protected abstract forgetAccount(accountId: AccountId): void;

  watch(accountId: AccountId, calendars: readonly string[]): Promise<string[] | Refusal> {
    return this.serially(async () => {
      const minted = await this.user.vault.mint(accountId);
      if (typeof minted === "string") return minted;
      const wanted = this.targets(calendars);
      const kept = new Set<Row["calendar"]>();
      for (const row of this.forAccount(accountId)) {
        if (wanted.includes(row.calendar)) kept.add(row.calendar);
        else await this.stop(row, minted);
      }
      const watched = wanted.filter((target) => kept.has(target));
      for (const target of wanted) {
        if (kept.has(target)) continue;
        const opened = await this.open(accountId, target, minted);
        if (opened === "providerUnavailable") return opened;
        if (opened === "opened") watched.push(target);
      }
      return watched.filter((target) => target !== null);
    });
  }

  renew(id: Row["id"]): Promise<number | null> {
    return this.serially(async () => {
      const old = this.find(id);
      if (old === undefined) return null;
      const minted = await this.user.vault.mint(old.accountId);
      if (minted === "providerUnavailable") throw new Error(`cannot mint a token to renew ${id}`);
      if (typeof minted === "string") {
        this.forget(id);
        return null;
      }
      return this.refresh(old, minted);
    });
  }

  stopAll(accountId: AccountId): Promise<boolean> {
    return this.serially(async () => {
      const rows = this.forAccount(accountId);
      if (rows.length === 0) return true;
      const minted = await this.user.vault.mint(accountId);
      if (minted === "providerUnavailable") return false;
      if (typeof minted === "string") this.forgetAccount(accountId);
      else await Promise.all(rows.map((row) => this.stop(row, minted)));
      return true;
    });
  }

  protected renewAt(expiresAt: number): number {
    return expiresAt - RENEW_BEFORE_EXPIRY_MS;
  }

  protected async send(url: string, method: "POST" | "PATCH" | "DELETE", token: Token, body?: unknown): Promise<Response | undefined> {
    const init = { method, headers: { authorization: `Bearer ${token.accessToken}`, "content-type": "application/json" }, body: body === undefined ? null : JSON.stringify(body) };
    return fetchWithTimeout(url, init).catch(() => undefined);
  }

  private serially<T>(task: () => Promise<T>): Promise<T> {
    const next = this.tail.then(task);
    this.tail = next.catch(() => undefined);
    return next;
  }
}
