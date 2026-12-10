import { fakeAccountEmail } from "./oauth-provider";
import type { FakeIssue, IssueStore } from "./issue-store";

const ISSUE_PATH = /^repos\/([^/]+\/[^/]+)\/issues\/(\d+)$/;

function wireOf(issue: FakeIssue, origin: string): Record<string, unknown> {
  const [repository = "", number = ""] = issue.ref.split("#");
  return {
    number: Number(number),
    title: issue.title,
    state: issue.state,
    html_url: `https://github.test/${repository}/issues/${number}`,
    repository_url: `${origin}/fake/github/repos/${repository}`,
  };
}

function search(store: IssueStore, query: string, origin: string): Response {
  const text = query
    .split(/\s+/)
    .filter((word) => word !== "" && !word.includes(":"))
    .join(" ")
    .toLowerCase();
  const items = store.all("github").filter((issue) => issue.title.toLowerCase().includes(text));
  return Response.json({ total_count: items.length, items: items.map((issue) => wireOf(issue, origin)) });
}

export async function fakeGithub(store: IssueStore, request: Request, path: string): Promise<Response> {
  if (fakeAccountEmail(request) === null) return Response.json({ message: "Bad credentials" }, { status: 401 });
  const { searchParams, origin } = new URL(request.url);
  if (path === "search/issues") return search(store, searchParams.get("q") ?? "", origin);
  const match = ISSUE_PATH.exec(path);
  const ref = match === null ? undefined : `${match[1]}#${match[2]}`.toLowerCase();
  const issue = ref === undefined ? undefined : store.find("github", ref);
  if (ref === undefined || issue === undefined) return Response.json({ message: "Not Found" }, { status: 404 });
  if (request.method === "PATCH") {
    const body: unknown = await request.json().catch(() => undefined);
    const state = typeof body === "object" && body !== null ? (body as Record<string, unknown>)["state"] : undefined;
    if (state !== "open" && state !== "closed") return Response.json({ message: "Validation Failed" }, { status: 422 });
    const updated = store.update("github", ref, { state });
    return Response.json(wireOf(updated ?? issue, origin));
  }
  const etag = `W/"${issue.version}"`;
  if (request.headers.get("if-none-match") === etag) return new Response(null, { status: 304, headers: { etag } });
  return Response.json(wireOf(issue, origin), { headers: { etag } });
}
