import { RpcTarget } from "cloudflare:workers";
import { eq } from "drizzle-orm";
import { sha256 } from "./crypto";
import { formatTicket, type AccountId, type OAuthKind, type Device, type DeviceToken, type Patch, type Refusal, type SessionId, type TodoKeyId } from "./protocol";
import { sessions } from "./schema";
import type { UserDO } from "./user-durable-object";

export class Session extends RpcTarget {
  constructor(
    private readonly user: UserDO,
    private readonly id: SessionId,
  ) {
    super();
  }

  me() {
    return { ...this.user.owner(), accounts: this.user.vault.list() };
  }

  signOut(): void {
    this.user.endSessions(eq(sessions.id, this.id));
  }

  signOutEverywhere(): void {
    this.user.endSessions();
  }

  deleteUser(): Promise<void> {
    return this.user.deleteUser();
  }

  async issueLinkTicket(provider: OAuthKind): Promise<string> {
    return formatTicket(this.user.userKey(), await this.user.tickets.issue(provider));
  }

  async confirmAccount(accountId: AccountId, secret: string): Promise<boolean> {
    return this.user.vault.confirm(accountId, await sha256(secret));
  }

  mintToken(accountId: AccountId, rejected?: string) {
    return this.user.vault.mint(accountId, rejected);
  }

  async removeAccount(accountId: AccountId): Promise<"removed" | Refusal> {
    if (this.user.vault.find(accountId)?.kind === "apple") return "signsIn";
    if (!(await this.user.stopWatching(accountId))) return "providerUnavailable";
    this.user.vault.remove(accountId);
    return "removed";
  }

  async watch(accountId: AccountId, calendars: string[]): Promise<string[] | Refusal> {
    const account = this.user.vault.find(accountId);
    if (account === undefined) return "notFound";
    switch (account.kind) {
      case "google":
        return this.user.channels.watch(accountId, calendars);
      case "microsoft":
        return this.user.subscriptions.watch(accountId, calendars);
      case "github":
      case "linear":
      case "apple":
        return "notCalendar";
      default: {
        const _exhaustive: never = account.kind;
        return _exhaustive;
      }
    }
  }

  applyPatches(patches: Patch[], key: TodoKeyId | null) {
    return this.user.records.apply(patches, Date.now(), this.id, key);
  }

  todoKey() {
    return this.user.records.lockStatus();
  }

  lockTodos(id: TodoKeyId) {
    this.user.records.lock(id);
    return this.user.records.lockStatus();
  }

  startTodosOver(id: TodoKeyId): boolean {
    return this.user.records.startOver(id, Date.now(), this.id);
  }

  changesSince(since: number, key: TodoKeyId | null) {
    if (key !== this.user.records.key()) return "locked";
    return this.user.records.since(since);
  }

  registerDevice(device: Device): Promise<boolean> {
    return this.user.push.register(device, this.id);
  }

  removeDevice(token: DeviceToken): void {
    this.user.push.unregister(token);
  }
}
