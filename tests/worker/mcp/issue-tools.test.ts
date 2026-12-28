import { beforeEach, describe, expect, it } from "vitest";
import { grantFor, linkAccount, signIn } from "../support/accounts";
import { connectAgent, type Agent } from "../support/agent";
import { events, googleCalendar } from "../support/calendars";
import { LINEAR_VIEWER, TOKEN_ENDPOINT } from "../support/endpoints";
import { callsTo, fakeProviders, jsonOf, type ProviderCall } from "../support/providers";

const GITHUB = "https://api.github.com";
const ISSUE = "repos/pd494/moneta/issues/12";
const issue = (state = "open") => ({ number: 12, title: "Fix the tab bar", state, html_url: "https://github.com/pd494/moneta/issues/12", repository_url: `${GITHUB}/repos/pd494/moneta` });
const pull = { ...issue(), number: 13, title: "Tab bar", html_url: "https://github.com/pd494/moneta/pull/13" };
const linear = (type: string) => ({
  id: "uuid",
  identifier: "ENG-7",
  title: "Plan",
  url: "https://linear.app/x/issue/ENG-7",
  state: { type },
  team: { states: { nodes: [{ id: "late", type: "completed", position: 5 }, { id: "done", type: "completed", position: 2 }, { id: "todo", type: "unstarted", position: 1 }] } },
});

let session: string;
let agent: Agent;
let calls: ProviderCall[];

beforeEach(async () => {
  const grant = grantFor();
  session = await signIn(grant);
  await linkAccount(session, "github", { email: "me@example.com", refreshToken: "github-refresh" });
  agent = await connectAgent(grant);
  calls = fakeProviders({
    ...googleCalendar(),
    [TOKEN_ENDPOINT.github]: () => Response.json({ access_token: "github-access", expires_in: 3600 }),
    [`GET ${GITHUB}/${ISSUE}`]: () => Response.json(issue()),
    [`PATCH ${GITHUB}/${ISSUE}`]: (call) => Response.json(issue(jsonOf<{ state: string }>(call).state)),
  });
});

describe("GitHub issues", () => {
  it("lists your issues and pull requests", async () => {
    fakeProviders({ [`GET ${GITHUB}/search/issues`]: ({ url }) => Response.json({ items: url.searchParams.get("q")?.startsWith("is:pr") ? [pull] : [issue()] }) });
    const issues = await agent.result<{ ref: string }[]>("list_issues");
    expect(issues.map(({ ref }) => ref)).toEqual(["pd494/moneta#13", "pd494/moneta#12"]);
  });

  it("searches for the words, not for GitHub's own search terms", async () => {
    const calls = fakeProviders({ [`GET ${GITHUB}/search/issues`]: () => Response.json({ items: [] }) });
    await agent.result("list_issues", { provider: "github", query: 'tab OR repo:a/b "bar' });
    expect(calls.at(-1)?.url.searchParams.get("q")).toMatch(/^"tab" "OR" "repo:a\/b" "bar" is:/);
  });

  it("becomes one to-do, and closes and opens with it", async () => {
    const added = await agent.result<{ id: string }>("add_todo", { issue: "pd494/moneta#12" });
    expect(added).toMatchObject({ title: "Fix the tab bar", issue: { state: "open" } });
    expect(await agent.result("add_todo", { issue: "pd494/moneta#12" })).toMatchObject({ id: added.id });
    expect(await agent.result("complete_todo", { id: added.id })).toMatchObject({ completed: true, issue: { state: "closed" } });
    expect(await agent.result("complete_todo", { id: added.id, completed: false })).toMatchObject({ completed: false, issue: { state: "open" } });
    expect(callsTo(calls, `PATCH ${GITHUB}/${ISSUE}`).map((call) => jsonOf(call))).toEqual([{ state: "closed" }, { state: "open" }]);
  });

  it("keeps the to-do open when GitHub refuses", async () => {
    const { id } = await agent.result<{ id: string }>("add_todo", { issue: "pd494/moneta#12" });
    fakeProviders({ [`PATCH ${GITHUB}/${ISSUE}`]: () => new Response("no", { status: 403 }) });
    expect((await agent.call("complete_todo", { id })).isError).toBe(true);
    const { todos } = await agent.result<{ todos: { id: string }[] }>("list_todos");
    expect(todos.map((todo) => todo.id)).toEqual([id]);
  });

  it("completes a to-do whose issue is gone", async () => {
    const { id } = await agent.result<{ id: string }>("add_todo", { issue: "pd494/moneta#12" });
    fakeProviders({ [`PATCH ${GITHUB}/${ISSUE}`]: () => new Response("gone", { status: 404 }) });
    expect(await agent.result("complete_todo", { id })).toMatchObject({ completed: true });
  });

  it("leaves the issue open when Google fails first", async () => {
    const { id } = await agent.result<{ id: string }>("add_todo", { issue: "pd494/moneta#12" });
    fakeProviders({ [events("GET")]: () => new Response("down", { status: 503 }) });
    expect((await agent.call("complete_todo", { id })).isError).toBe(true);
    expect(callsTo(calls, `PATCH ${GITHUB}/${ISSUE}`)).toEqual([]);
  });

  it("does not close a pull request", async () => {
    fakeProviders({ [`GET ${GITHUB}/repos/pd494/moneta/issues/13`]: () => Response.json(pull) });
    const { id } = await agent.result<{ id: string }>("add_todo", { issue: "pd494/moneta#13" });
    expect(await agent.result("complete_todo", { id })).toMatchObject({ completed: true, issue: { state: "open" } });
  });

  it.each(["../moneta#12", "pd494/..#12"])("refuses the ref %s", async (ref) => {
    expect((await agent.call("add_todo", { issue: ref })).isError).toBe(true);
  });
});

describe("Linear issues", () => {
  it("says when no Linear account is linked", async () => {
    expect(await agent.call("add_todo", { issue: "ENG-7" })).toEqual({ isError: true, text: "no Linear account is linked in Moneta" });
  });

  it("moves the issue to the team's first completed state", async () => {
    await linkAccount(session, "linear", { email: "me@example.com", refreshToken: "linear-refresh" });
    const sent = fakeProviders({
      [TOKEN_ENDPOINT.linear]: () => Response.json({ access_token: "linear-access", expires_in: 3600 }),
      [LINEAR_VIEWER]: (call) => Response.json({ data: call.body.includes("issueUpdate") ? { issueUpdate: { issue: linear("completed") } } : { issue: linear("started") } }),
    });
    const { id } = await agent.result<{ id: string }>("add_todo", { issue: "ENG-7" });
    expect(await agent.result("complete_todo", { id })).toMatchObject({ completed: true, issue: { state: "closed" } });
    expect(jsonOf(callsTo(sent, LINEAR_VIEWER).at(-1))).toMatchObject({ variables: { id: "uuid", state: "done" } });
  });
});
