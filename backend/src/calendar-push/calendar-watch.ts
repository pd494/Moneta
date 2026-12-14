import type { Token } from "../core/protocol";
import type { UserDO } from "../core/user-durable-object";

const RENEW_BEFORE_EXPIRY_MS = 12 * 60 * 60 * 1000;

export type Opened = "opened" | "unwatchable" | "providerUnavailable";

export abstract class CalendarWatch {
  private tail: Promise<unknown> = Promise.resolve();

  constructor(protected readonly user: UserDO) {}

  protected serially<T>(task: () => Promise<T>): Promise<T> {
    const next = this.tail.then(task);
    this.tail = next.catch(() => undefined);
    return next;
  }

  protected renewAt(expiresAt: number): number {
    return expiresAt - RENEW_BEFORE_EXPIRY_MS;
  }

  protected async send(url: string, method: "POST" | "PATCH" | "DELETE", token: Token, body?: unknown): Promise<Response | undefined> {
    const init = { method, headers: { authorization: `Bearer ${token.accessToken}`, "content-type": "application/json" }, body: body === undefined ? null : JSON.stringify(body) };
    return fetch(url, init).catch(() => undefined);
  }

  protected async reconcile<Target, Watch extends { calendar: Target }>(
    held: readonly Watch[],
    wanted: readonly Target[],
    open: (target: Target) => Promise<Opened>,
    close: (watch: Watch) => Promise<unknown>,
  ): Promise<Target[] | "providerUnavailable"> {
    const kept = new Set<Target>();
    for (const watch of held) {
      if (wanted.includes(watch.calendar)) kept.add(watch.calendar);
      else await close(watch);
    }
    const watched = wanted.filter((target) => kept.has(target));
    for (const target of wanted) {
      if (kept.has(target)) continue;
      const opened = await open(target);
      if (opened === "providerUnavailable") return opened;
      if (opened === "opened") watched.push(target);
    }
    return watched;
  }
}
