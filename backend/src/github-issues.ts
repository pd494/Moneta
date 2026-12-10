import { MAX_ISSUE_TITLE_LENGTH, type IssueRef, type IssueSnapshot, type IssueSource, type Outcome, type Refreshed } from "./protocol";

const SEARCH_LIMIT = 25;

type Reply = { status: number; etag: string | null; payload: unknown };

function snapshotOf(wire: unknown, ref: IssueRef): IssueSnapshot | undefined {
  if (typeof wire !== "object" || wire === null) return undefined;
  const { title, state, html_url: url } = wire as Record<string, unknown>;
  if (typeof title !== "string" || typeof url !== "string" || (state !== "open" && state !== "closed")) return undefined;
  return { ref, url, title: title.slice(0, MAX_ISSUE_TITLE_LENGTH), state };
}

function refOfSearchItem(wire: unknown): IssueRef | undefined {
  if (typeof wire !== "object" || wire === null) return undefined;
  const { number, repository_url: repositoryUrl } = wire as Record<string, unknown>;
  const [owner, repo] = typeof repositoryUrl === "string" ? repositoryUrl.split("/").slice(-2) : [];
  return typeof number === "number" && owner !== undefined && repo !== undefined ? (`${owner}/${repo}#${number}`.toLowerCase() as IssueRef) : undefined;
}

function pathOf(ref: IssueRef): string {
  const [repository = "", number = ""] = ref.split("#");
  return `/repos/${repository}/issues/${number}`;
}

function outcomeOf<T>(reply: Reply | undefined, read: (payload: unknown) => T | undefined): Outcome<T> {
  if (reply === undefined) return { tag: "unavailable" };
  if (reply.status === 401) return { tag: "unauthorized" };
  if (reply.status === 404) return { tag: "notFound" };
  const value = reply.status >= 200 && reply.status < 300 ? read(reply.payload) : undefined;
  return value === undefined ? { tag: "unavailable" } : { tag: "ok", value };
}

export function githubIssues(apiBase: string, fetcher: typeof fetch): IssueSource {
  async function call(token: string, path: string, init: RequestInit = {}, extra: Record<string, string> = {}): Promise<Reply | undefined> {
    const headers = { authorization: `Bearer ${token}`, accept: "application/vnd.github+json", "user-agent": "moneta", ...extra };
    try {
      const response = await fetcher(`${apiBase}${path}`, { ...init, headers });
      return { status: response.status, etag: response.headers.get("etag"), payload: await response.json().catch(() => undefined) };
    } catch {
      return undefined;
    }
  }

  return {
    async search(token, query) {
      const q = `${query} is:issue involves:@me`.trim();
      const reply = await call(token, `/search/issues?${new URLSearchParams({ q, per_page: String(SEARCH_LIMIT) })}`);
      return outcomeOf(reply, (payload) => {
        const items = (payload as { items?: unknown } | undefined)?.items;
        if (!Array.isArray(items)) return undefined;
        return items.flatMap((item: unknown) => {
          const ref = refOfSearchItem(item);
          const snapshot = ref === undefined ? undefined : snapshotOf(item, ref);
          return snapshot === undefined ? [] : [snapshot];
        });
      });
    },

    async find(token, ref) {
      return outcomeOf(await call(token, pathOf(ref)), (payload) => snapshotOf(payload, ref));
    },

    async refresh(token, targets) {
      const refreshed: Refreshed[] = [];
      for (const { ref, etag } of targets) {
        const reply = await call(token, pathOf(ref), {}, etag === null ? {} : { "if-none-match": etag });
        if (reply?.status === 401) return { tag: "unauthorized" };
        if (reply?.status === 304) continue;
        const found = outcomeOf(reply, (payload) => snapshotOf(payload, ref));
        if (found.tag === "ok") refreshed.push({ ref, etag: reply?.etag ?? null, snapshot: found.value });
      }
      return { tag: "ok", value: refreshed };
    },

    async close(token, ref) {
      const reply = await call(token, pathOf(ref), { method: "PATCH", body: JSON.stringify({ state: "closed", state_reason: "completed" }) });
      return outcomeOf(reply, () => null);
    },
  };
}
