import { z } from "zod";
import { fetchWithTimeout } from "../core/outbound";
import type { TodoBody } from "../core/protocol";
import type { UserDO } from "../core/user-durable-object";
import { McpTools, type Tool } from "./mcp-tools";

const GITHUB_API = "https://api.github.com";
const LINEAR_API = "https://api.linear.app/graphql";
const PROVIDERS = ["github", "linear"] as const;
const PROVIDER_NAMES = { github: "GitHub", linear: "Linear" } as const;
const CLOSED_TYPES = ["completed", "canceled", "duplicate"];
const LINEAR_FIELDS = "identifier title url state { type }";

const GitHubIssue = z.object({ number: z.int(), title: z.string(), state: z.string(), html_url: z.string(), repository_url: z.string() });
const LinearIssue = z.object({ identifier: z.string(), title: z.string(), url: z.string(), state: z.object({ type: z.string() }) });
const LinearReply = z.object({ data: z.unknown(), errors: z.array(z.object({ message: z.string() })).optional() });
const LinearTeamIssue = LinearIssue.extend({
  id: z.string(),
  team: z.object({ states: z.object({ nodes: z.array(z.object({ id: z.string(), type: z.string(), position: z.number() })) }) }),
});

type Provider = (typeof PROVIDERS)[number];
export type Issue = NonNullable<z.infer<typeof TodoBody>["source"]>;

function gitHubIssue(issue: z.infer<typeof GitHubIssue>): Issue {
  const repository = issue.repository_url.split("/").slice(-2).join("/");
  return { provider: "github", ref: `${repository}#${issue.number}`, url: issue.html_url, title: issue.title, state: issue.state === "open" ? "open" : "closed" };
}

function linearIssue(issue: z.infer<typeof LinearIssue>): Issue {
  return { provider: "linear", ref: issue.identifier, url: issue.url, title: issue.title, state: CLOSED_TYPES.includes(issue.state.type) ? "closed" : "open" };
}

function gitHubPath(ref: string): string {
  const [, owner, repository, number] = ref.match(/^([\w.-]+)\/([\w.-]+)#(\d+)$/) ?? [];
  if (owner === undefined || repository === undefined || /^\.+$/.test(owner) || /^\.+$/.test(repository)) throw new Error(`${ref} is not a GitHub issue, such as owner/repository#12`);
  return `repos/${owner}/${repository}/issues/${number}`;
}

export const canClose = (issue: Issue) => issue.provider === "linear" || !/\/pull\/\d+/.test(issue.url);

export class Issues {
  readonly tools: Tool[] = [
    McpTools.tool({
      name: "list_issues",
      title: "List issues",
      description: "Lists the user's open GitHub issues, pull requests and Linear issues, from the accounts linked in Moneta. add_todo with an issue makes one a to-do.",
      input: z.object({ provider: z.enum(PROVIDERS).optional(), query: z.string().default("").describe("Text to find.") }),
      annotations: { readOnlyHint: true },
      run: (input) => this.assigned(input),
    }),
  ];

  constructor(private readonly user: UserDO) {}

  async find(ref: string): Promise<Issue> {
    if (ref.includes("#")) return gitHubIssue(GitHubIssue.parse(await this.gitHub("GET", gitHubPath(ref))));
    return linearIssue(await this.linearIssue(ref));
  }

  async setOpen(issue: Issue, open: boolean): Promise<Issue> {
    if (issue.provider === "github") {
      return gitHubIssue(GitHubIssue.parse(await this.gitHub("PATCH", gitHubPath(issue.ref), {}, { state: open ? "open" : "closed" })));
    }
    const current = await this.linearIssue(issue.ref);
    if ((linearIssue(current).state === "open") === open) return linearIssue(current);
    const wanted = open ? "unstarted" : "completed";
    const [target] = current.team.states.nodes.filter(({ type }) => type === wanted).sort((a, b) => a.position - b.position);
    if (target === undefined) throw new Error(`the Linear team has no ${wanted} state`);
    const mutation = `mutation($id: String!, $state: String!) { issueUpdate(id: $id, input: { stateId: $state }) { issue { ${LINEAR_FIELDS} } } }`;
    const reply = z.object({ issueUpdate: z.object({ issue: LinearIssue }) }).parse(await this.linear(mutation, { id: current.id, state: target.id }));
    return linearIssue(reply.issueUpdate.issue);
  }

  private async assigned({ provider, query }: { provider?: Provider | undefined; query: string }): Promise<Issue[]> {
    const linked = PROVIDERS.filter((kind) => (provider === undefined ? this.user.vault.list().some((account) => account.kind === kind) : kind === provider));
    const search = { github: () => this.searchGitHub(query), linear: () => this.searchLinear(query) };
    return (await Promise.all(linked.map((kind) => search[kind]()))).flat();
  }

  private async searchGitHub(query: string): Promise<Issue[]> {
    const found = await Promise.all(
      ["assignee:@me", "is:pr review-requested:@me"].map(async (mine) => {
        const q = `${query} ${mine} is:open`.trim();
        return z.object({ items: z.array(GitHubIssue) }).parse(await this.gitHub("GET", "search/issues", { q, per_page: "100", sort: "updated" })).items;
      }),
    );
    return [...new Map(found.flat().map((issue) => [issue.html_url, gitHubIssue(issue)])).values()];
  }

  private async searchLinear(text: string): Promise<Issue[]> {
    const filter = { assignee: { isMe: { eq: true } }, state: { type: { nin: CLOSED_TYPES } }, ...(text && { searchableContent: { contains: text } }) };
    const query = `query($filter: IssueFilter) { issues(filter: $filter, first: 100) { nodes { ${LINEAR_FIELDS} } } }`;
    const reply = z.object({ issues: z.object({ nodes: z.array(LinearIssue) }) }).parse(await this.linear(query, { filter }));
    return reply.issues.nodes.map(linearIssue);
  }

  private async linearIssue(ref: string) {
    const query = `query($id: String!) { issue(id: $id) { id ${LINEAR_FIELDS} team { states { nodes { id type position } } } } }`;
    return z.object({ issue: LinearTeamIssue }).parse(await this.linear(query, { id: ref })).issue;
  }

  private async gitHub(method: string, path: string, query: Record<string, string> = {}, body?: unknown): Promise<unknown> {
    const headers = { accept: "application/vnd.github+json", "user-agent": "moneta" };
    return this.send("github", `${GITHUB_API}/${path}?${new URLSearchParams(query)}`, { method, headers, ...(body !== undefined && { body: JSON.stringify(body) }) });
  }

  private async linear(query: string, variables: Record<string, unknown>): Promise<unknown> {
    const headers = { "content-type": "application/json" };
    const reply = LinearReply.parse(await this.send("linear", LINEAR_API, { method: "POST", headers, body: JSON.stringify({ query, variables }) }));
    if (reply.errors !== undefined) throw new Error(`Linear answered: ${reply.errors[0]?.message ?? "unknown error"}`);
    return reply.data;
  }

  private async send(kind: Provider, url: string, init: { method: string; headers: Record<string, string>; body?: string }): Promise<unknown> {
    const name = PROVIDER_NAMES[kind];
    const account = this.user.vault.list().find((candidate) => candidate.kind === kind);
    if (account === undefined) throw new Error(`no ${name} account is linked in Moneta`);
    const attempt = async (rejected?: string) => {
      const token = await this.user.vault.mint(account.id, rejected);
      if (typeof token === "string") throw new Error(token === "needsReauth" ? `the ${name} account needs a new sign-in in Moneta` : `${name} is unavailable`);
      return { token: token.accessToken, response: await fetchWithTimeout(url, { ...init, headers: { ...init.headers, authorization: `Bearer ${token.accessToken}` } }) };
    };
    const first = await attempt();
    const { response } = first.response.status === 401 ? await attempt(first.token) : first;
    if (!response.ok) throw new Error(`${name} answered ${response.status}: ${await response.text()}`);
    return response.json();
  }
}
