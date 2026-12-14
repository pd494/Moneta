export const RENEW_BEFORE_EXPIRY_MS = 12 * 60 * 60 * 1000;

export type Opened = "opened" | "unwatchable" | "providerUnavailable";

export function serialQueue(): <T>(task: () => Promise<T>) => Promise<T> {
  let tail: Promise<unknown> = Promise.resolve();
  return (task) => {
    const next = tail.then(task);
    tail = next.catch(() => undefined);
    return next;
  };
}

export async function sendJson(url: string, method: "POST" | "PATCH" | "DELETE", accessToken: string, body?: unknown): Promise<Response | undefined> {
  const init = { method, headers: { authorization: `Bearer ${accessToken}`, "content-type": "application/json" }, body: body === undefined ? null : JSON.stringify(body) };
  return fetch(url, init).catch(() => undefined);
}

export async function reconcile<Target, Watch extends { calendar: Target }>(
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
