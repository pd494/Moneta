import { fakeAccountEmail } from "./oauth-provider";
import type { FakeIssue, IssueStore } from "./issue-store";

const COMPLETED_STATE_PREFIX = "state-completed-";

type Variables = Record<string, unknown>;

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null;
}

function nodeOf(issue: FakeIssue): Record<string, unknown> {
  const team = issue.ref.split("-")[0];
  return {
    id: `lin-${issue.ref}`,
    identifier: issue.ref,
    title: issue.title,
    url: `https://linear.test/issue/${issue.ref}`,
    team: { id: `team-${team}` },
    state: { type: issue.state === "closed" ? "completed" : "started" },
  };
}

function matches(issue: FakeIssue, filter: unknown): boolean {
  if (!isRecord(filter)) return true;
  const contains = isRecord(filter["title"]) ? filter["title"]["containsIgnoreCase"] : undefined;
  if (typeof contains === "string" && !issue.title.toLowerCase().includes(contains.toLowerCase())) return false;
  const refs = Array.isArray(filter["or"]) ? filter["or"].filter((term) => isRecord(term) && "team" in term) : [];
  if (refs.length === 0) return true;
  const [team = "", number = ""] = issue.ref.split("-");
  return refs.some((term) => JSON.stringify(term) === JSON.stringify({ team: { key: { eq: team } }, number: { eq: Number(number) } }));
}

function answer(store: IssueStore, operation: string, variables: Variables): unknown {
  switch (operation) {
    case "SearchIssues":
    case "IssuesByRef":
      return { issues: { nodes: store.all("linear").filter((issue) => matches(issue, variables["filter"])).map(nodeOf) } };
    case "Issue": {
      const issue = typeof variables["id"] === "string" ? store.find("linear", variables["id"]) : undefined;
      return { issue: issue === undefined ? null : nodeOf(issue) };
    }
    case "CompletedStates":
      return { workflowStates: { nodes: [{ id: `${COMPLETED_STATE_PREFIX}${String(variables["teamId"])}` }] } };
    case "CloseIssue": {
      const ref = typeof variables["id"] === "string" ? variables["id"].replace(/^lin-/, "") : "";
      const closing = typeof variables["stateId"] === "string" && variables["stateId"].startsWith(COMPLETED_STATE_PREFIX);
      const updated = closing ? store.update("linear", ref, { state: "closed" }) : undefined;
      return { issueUpdate: { success: updated !== undefined } };
    }
    default:
      return undefined;
  }
}

export async function fakeLinear(store: IssueStore, request: Request): Promise<Response> {
  const email = fakeAccountEmail(request);
  if (email === null) return Response.json({ errors: [{ message: "Authentication required", extensions: { code: "AUTHENTICATION_ERROR" } }] }, { status: 401 });
  const body: unknown = await request.json().catch(() => undefined);
  if (!isRecord(body)) return Response.json({ errors: [{ message: "Bad request" }] }, { status: 400 });
  const { operationName, query, variables } = body;
  if (operationName === undefined && typeof query === "string" && query.includes("viewer")) return Response.json({ data: { viewer: { email } } });
  const data = typeof operationName === "string" ? answer(store, operationName, isRecord(variables) ? variables : {}) : undefined;
  return data === undefined ? Response.json({ errors: [{ message: "Unknown operation" }] }, { status: 400 }) : Response.json({ data });
}
