import { MAX_ISSUE_TITLE_LENGTH, type IssueRef, type IssueSnapshot, type IssueSource, type Outcome, type Refreshed } from "./protocol";

const SEARCH_LIMIT = 25;
const REFRESH_BATCH = 50;
const CLOSED_STATE_TYPES: readonly string[] = ["completed", "canceled"];
const FIELDS = "id identifier title url team { id } state { type }";

const SEARCH = `query SearchIssues($filter: IssueFilter) { issues(filter: $filter, first: ${SEARCH_LIMIT}) { nodes { ${FIELDS} } } }`;
const BY_REF = `query IssuesByRef($filter: IssueFilter) { issues(filter: $filter, first: ${REFRESH_BATCH}, includeArchived: true) { nodes { ${FIELDS} } } }`;
const ISSUE = `query Issue($id: String!) { issue(id: $id) { ${FIELDS} } }`;
const COMPLETED_STATES = `query CompletedStates($teamId: ID!) { workflowStates(filter: { team: { id: { eq: $teamId } }, type: { eq: "completed" } }) { nodes { id } } }`;
const CLOSE = `mutation CloseIssue($id: String!, $stateId: String!) { issueUpdate(id: $id, input: { stateId: $stateId }) { success } }`;

interface LinearIssue {
  id: string;
  teamId: string;
  snapshot: IssueSnapshot;
}

type Reply = { status: number; data: unknown; authenticationFailed: boolean };

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null;
}

function issueOf(wire: unknown): LinearIssue | undefined {
  if (!isRecord(wire)) return undefined;
  const { id, identifier, title, url, team, state } = wire;
  if (typeof id !== "string" || typeof identifier !== "string" || typeof title !== "string" || typeof url !== "string") return undefined;
  if (!isRecord(team) || typeof team["id"] !== "string" || !isRecord(state) || typeof state["type"] !== "string") return undefined;
  const closed = CLOSED_STATE_TYPES.includes(state["type"]);
  return { id, teamId: team["id"], snapshot: { ref: identifier.toUpperCase() as IssueRef, url, title: title.slice(0, MAX_ISSUE_TITLE_LENGTH), state: closed ? "closed" : "open" } };
}

function nodesOf(data: unknown, field: string): unknown[] | undefined {
  const connection = isRecord(data) && isRecord(data[field]) ? data[field] : undefined;
  const nodes = connection?.["nodes"];
  return Array.isArray(nodes) ? nodes : undefined;
}

function outcomeOf<T>(reply: Reply | undefined, read: (data: unknown) => T | undefined): Outcome<T> {
  if (reply === undefined) return { tag: "unavailable" };
  if (reply.status === 401 || reply.authenticationFailed) return { tag: "unauthorized" };
  const value = reply.status === 200 ? read(reply.data) : undefined;
  return value === undefined ? { tag: "unavailable" } : { tag: "ok", value };
}

function splitRef(ref: IssueRef): { team: string; number: number } {
  const [team = "", number = ""] = ref.split("-");
  return { team, number: Number(number) };
}

export function linearIssues(apiUrl: string, fetcher: typeof fetch): IssueSource {
  async function call(token: string, operationName: string, query: string, variables: Record<string, unknown>): Promise<Reply | undefined> {
    try {
      const response = await fetcher(apiUrl, {
        method: "POST",
        headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
        body: JSON.stringify({ operationName, query, variables }),
      });
      const payload: unknown = await response.json().catch(() => undefined);
      const errors = isRecord(payload) && Array.isArray(payload["errors"]) ? payload["errors"] : [];
      const authenticationFailed = errors.some((error) => isRecord(error) && isRecord(error["extensions"]) && error["extensions"]["code"] === "AUTHENTICATION_ERROR");
      return { status: response.status, data: isRecord(payload) ? payload["data"] : undefined, authenticationFailed };
    } catch {
      return undefined;
    }
  }

  async function findIssue(token: string, ref: IssueRef): Promise<Outcome<LinearIssue>> {
    const reply = await call(token, "Issue", ISSUE, { id: ref });
    if (reply?.status === 200 && isRecord(reply.data) && reply.data["issue"] === null) return { tag: "notFound" };
    return outcomeOf(reply, (data) => (isRecord(data) ? issueOf(data["issue"]) : undefined));
  }

  return {
    async search(token, query) {
      const involved = [{ assignee: { isMe: { eq: true } } }, { creator: { isMe: { eq: true } } }];
      const filter = { or: involved, ...(query === "" ? {} : { title: { containsIgnoreCase: query } }) };
      const reply = await call(token, "SearchIssues", SEARCH, { filter });
      return outcomeOf(reply, (data) => nodesOf(data, "issues")?.flatMap((node) => issueOf(node)?.snapshot ?? []));
    },

    async find(token, ref) {
      const found = await findIssue(token, ref);
      return found.tag === "ok" ? { tag: "ok", value: found.value.snapshot } : found;
    },

    async refresh(token, targets) {
      const refreshed: Refreshed[] = [];
      for (let start = 0; start < targets.length; start += REFRESH_BATCH) {
        const batch = targets.slice(start, start + REFRESH_BATCH);
        const filter = { or: batch.map(({ ref }) => ({ team: { key: { eq: splitRef(ref).team } }, number: { eq: splitRef(ref).number } })) };
        const reply = await call(token, "IssuesByRef", BY_REF, { filter });
        const nodes = outcomeOf(reply, (data) => nodesOf(data, "issues"));
        if (nodes.tag === "unauthorized") return nodes;
        if (nodes.tag !== "ok") continue;
        for (const node of nodes.value) {
          const issue = issueOf(node);
          if (issue !== undefined) refreshed.push({ ref: issue.snapshot.ref, etag: null, snapshot: issue.snapshot });
        }
      }
      return { tag: "ok", value: refreshed };
    },

    async close(token, ref) {
      const found = await findIssue(token, ref);
      if (found.tag !== "ok") return found;
      if (found.value.snapshot.state === "closed") return { tag: "ok", value: null };
      const states = await call(token, "CompletedStates", COMPLETED_STATES, { teamId: found.value.teamId });
      const stateId = outcomeOf(states, (data) => nodesOf(data, "workflowStates")?.flatMap((node) => (isRecord(node) && typeof node["id"] === "string" ? [node["id"]] : []))[0]);
      if (stateId.tag !== "ok") return stateId;
      const updated = await call(token, "CloseIssue", CLOSE, { id: found.value.id, stateId: stateId.value });
      return outcomeOf(updated, (data) => (isRecord(data) && isRecord(data["issueUpdate"]) && data["issueUpdate"]["success"] === true ? null : undefined));
    },
  };
}
