import { env, exports } from "cloudflare:workers";
import { runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { afterEach, describe, expect, it, vi } from "vitest";

const ORIGIN = "https://moneta.test";
const POLL_INTERVAL_MS = 10 * 60 * 1000;

type Provider = "github" | "linear";

interface Setup {
  session: string;
  userKey: string;
  accountId: string;
  email: string;
  token: string;
}

interface Todo {
  id: string;
  body: Record<string, unknown> & { source: { state: string; title: string; closeOnDone: boolean } };
  deletedAt: number | null;
}

interface Call {
  method: string;
  path: string;
  status: number;
}

const FIRST = { github: "acme/widgets#1" } as const;
const SECOND = { github: "acme/widgets#2" } as const;

function recordFakeCalls(): Call[] {
  const calls: Call[] = [];
  vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
    const request = new Request(input, init);
    const response = await exports.default.fetch(request);
    calls.push({ method: request.method, path: new URL(request.url).pathname, status: response.status });
    return response;
  });
  return calls;
}

afterEach(() => vi.restoreAllMocks());

function authed(session: string, path: string, method = "GET", body?: unknown): Promise<Response> {
  return exports.default.fetch(`${ORIGIN}${path}`, {
    method,
    headers: { authorization: `Bearer ${session}` },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
}

let counter = 0;

async function setup(kind: Provider, grant?: string): Promise<Setup> {
  counter += 1;
  const signedIn = await exports.default.fetch(`${ORIGIN}/v1/dev/session`, { method: "POST", body: JSON.stringify({ identity: `dev:issues-${counter}` }) });
  const { session } = (await signedIn.json()) as { session: string };
  const email = `issues-${counter}@example.com`;
  const token = grant ?? `fake-access:${email}`;
  const linked = await authed(session, "/v1/dev/accounts", "POST", { kind, email, refreshToken: token });
  const { id: accountId } = (await linked.json()) as { id: string };
  return { session, userKey: session.slice("mt_".length).split(".")[0] ?? "", accountId, email, token };
}

const search = (user: Setup, q: string) => authed(user.session, `/v1/issues/search?account=${user.accountId}&q=${encodeURIComponent(q)}`);
const importIssue = (user: Setup, ref: string) => authed(user.session, "/v1/issues/import", "POST", { account: user.accountId, ref });
const patchRecords = (user: Setup, patches: unknown[]) => authed(user.session, "/v1/records/patches", "POST", { patches });
let patchCounter = 0;
const patch = (user: Setup, id: string, set: Record<string, unknown>, kind = "todo") =>
  patchRecords(user, [{ patchId: `issues-test-${(patchCounter += 1)}`, kind, id, set }]);

async function todos(user: Setup): Promise<Todo[]> {
  const { records } = (await (await authed(user.session, "/v1/records?since=0")).json()) as { records: (Todo & { kind: string })[] };
  return records.filter((record) => record.kind === "todo");
}

async function imported(user: Setup, ref: string): Promise<Todo> {
  const response = await importIssue(user, ref);
  expect(response.status).toBe(200);
  return (await response.json()) as Todo;
}

const currentTodo = async (user: Setup, id: string): Promise<Todo> => (await todos(user)).find((todo) => todo.id === id)!;

function changeUpstream(user: Setup, provider: Provider, ref: string, change: { title?: string; state?: "open" | "closed" }): Promise<Response> {
  return exports.default.fetch(`${ORIGIN}/fake/issues/_control/update`, {
    method: "POST",
    headers: { authorization: `Bearer ${user.token}` },
    body: JSON.stringify({ provider, ref, ...change }),
  });
}

const upstreamState = (user: Setup, ref: string) =>
  runInDurableObject(env.FAKE_PROVIDER!.getByName(user.token), (_instance, state) =>
    state.storage.sql.exec<{ state: string }>("SELECT state FROM issues WHERE ref = ?", ref).one().state,
  );

const pollJobs = (user: Setup) =>
  runInDurableObject(env.USER.getByName(user.userKey), (_instance, state) =>
    state.storage.sql.exec<{ run_at: number }>("SELECT run_at FROM jobs WHERE kind = 'pollIssues'").toArray(),
  );

async function runJob(user: Setup, kind: "pollIssues" | "closeIssue"): Promise<void> {
  const stub = env.USER.getByName(user.userKey);
  await runInDurableObject(stub, (_instance, state) => {
    state.storage.sql.exec("UPDATE jobs SET run_at = 1 WHERE kind = ?", kind);
  });
  await runDurableObjectAlarm(stub);
}

const enableCloseOnDone = (user: Setup) => patch(user, "user", { closeIssueOnDone: true }, "settings");

describe("issue search", () => {
  it.each(["github"] as const)("lists matching %s issues for the picker", async (provider) => {
    const user = await setup(provider);
    recordFakeCalls();
    const response = await search(user, "dark");
    expect(response.status).toBe(200);
    const { issues } = (await response.json()) as { issues: { ref: string; title: string; state: string }[] };
    expect(issues.map((issue) => [issue.ref, issue.title, issue.state])).toEqual([[SECOND[provider], "Add dark mode", "open"]]);
  });

  it("lists every involved issue for an empty query", async () => {
    const user = await setup("github");
    recordFakeCalls();
    const { issues } = (await (await search(user, "")).json()) as { issues: unknown[] };
    expect(issues).toHaveLength(3);
  });

  it("answers 400 for a provider without an adapter yet", async () => {
    const user = await setup("linear");
    recordFakeCalls();
    expect((await search(user, "dark")).status).toBe(400);
    expect((await importIssue(user, "ENG-42")).status).toBe(400);
  });

  it("rejects an account that is not a GitHub or Linear account", async () => {
    const user = await setup("github");
    const google = await authed(user.session, "/v1/dev/accounts", "POST", { kind: "google", email: "g@example.com", refreshToken: "refresh" });
    const { id } = (await google.json()) as { id: string };
    expect((await authed(user.session, `/v1/issues/search?account=${id}&q=x`)).status).toBe(400);
  });
});

describe("issue import", () => {
  it.each(["github"] as const)("creates a todo with a source from a %s issue", async (provider) => {
    const user = await setup(provider);
    recordFakeCalls();
    const todo = await imported(user, FIRST[provider]);
    expect(todo.body).toMatchObject({
      title: "Fix login redirect",
      listId: "inbox",
      completedAt: null,
      source: { provider, ref: FIRST[provider], title: "Fix login redirect", state: "open", closeOnDone: false },
    });
    expect(await todos(user)).toHaveLength(1);
  });

  it("returns the existing todo when the same ref is imported twice", async () => {
    const user = await setup("github");
    recordFakeCalls();
    const first = await imported(user, "acme/widgets#1");
    const second = await imported(user, "ACME/Widgets#1");
    expect(second.id).toBe(first.id);
    expect(await todos(user)).toHaveLength(1);
  });

  it("copies the close-issue-on-done setting into the source", async () => {
    const user = await setup("github");
    recordFakeCalls();
    await enableCloseOnDone(user);
    expect((await imported(user, "acme/widgets#1")).body.source.closeOnDone).toBe(true);
  });

  it("marks the todo done when the issue is already closed", async () => {
    const user = await setup("github");
    recordFakeCalls();
    expect((await imported(user, "acme/widgets#3")).body).toMatchObject({ source: { state: "closed" }, completedAt: expect.any(Number) });
  });

  it("answers 404 for a missing issue and 400 for a malformed ref", async () => {
    const user = await setup("github");
    recordFakeCalls();
    expect((await importIssue(user, "acme/widgets#99")).status).toBe(404);
    expect((await importIssue(user, "ENG-42")).status).toBe(400);
  });
});

describe("closing on completion", () => {
  it.each(["github"] as const)("closes the %s issue when the todo becomes done", async (provider) => {
    const user = await setup(provider);
    recordFakeCalls();
    await enableCloseOnDone(user);
    const todo = await imported(user, FIRST[provider]);
    await patch(user, todo.id, { completedAt: Date.now() });
    await runDurableObjectAlarm(env.USER.getByName(user.userKey));
    expect(await upstreamState(user, FIRST[provider])).toBe("closed");
    expect((await currentTodo(user, todo.id)).body.source.state).toBe("closed");
  });

  it("leaves the issue open without closeOnDone", async () => {
    const user = await setup("github");
    const calls = recordFakeCalls();
    const todo = await imported(user, "acme/widgets#1");
    await patch(user, todo.id, { completedAt: Date.now() });
    await runDurableObjectAlarm(env.USER.getByName(user.userKey));
    expect(await upstreamState(user, "acme/widgets#1")).toBe("open");
    expect(calls.filter((call) => call.method === "PATCH")).toEqual([]);
  });

  it("does not reopen the issue when the todo is reopened", async () => {
    const user = await setup("github");
    recordFakeCalls();
    await enableCloseOnDone(user);
    const todo = await imported(user, "acme/widgets#1");
    await patch(user, todo.id, { completedAt: Date.now() });
    await runDurableObjectAlarm(env.USER.getByName(user.userKey));
    await patch(user, todo.id, { completedAt: null });
    await runDurableObjectAlarm(env.USER.getByName(user.userKey));
    expect(await upstreamState(user, "acme/widgets#1")).toBe("closed");
  });

  it("retries the close after the provider fails", async () => {
    const user = await setup("github");
    await enableCloseOnDone(user);
    recordFakeCalls();
    const todo = await imported(user, "acme/widgets#1");
    vi.spyOn(globalThis, "fetch").mockRejectedValueOnce(new Error("offline"));
    await patch(user, todo.id, { completedAt: Date.now() });
    await runDurableObjectAlarm(env.USER.getByName(user.userKey));
    expect(await upstreamState(user, "acme/widgets#1")).toBe("open");
    await runJob(user, "closeIssue");
    expect(await upstreamState(user, "acme/widgets#1")).toBe("closed");
  });
});

describe("polling linked issues", () => {
  it.each(["github"] as const)("picks up a title change, a close and a reopen on %s", async (provider) => {
    const user = await setup(provider);
    recordFakeCalls();
    const todo = await imported(user, FIRST[provider]);
    expect(await pollJobs(user)).toHaveLength(1);

    await changeUpstream(user, provider, FIRST[provider], { title: "Fix the login redirect loop" });
    await runJob(user, "pollIssues");
    expect((await currentTodo(user, todo.id)).body).toMatchObject({ title: "Fix the login redirect loop", source: { title: "Fix the login redirect loop" } });

    await changeUpstream(user, provider, FIRST[provider], { state: "closed" });
    await runJob(user, "pollIssues");
    expect((await currentTodo(user, todo.id)).body).toMatchObject({ completedAt: expect.any(Number), source: { state: "closed" } });

    await changeUpstream(user, provider, FIRST[provider], { state: "open" });
    await runJob(user, "pollIssues");
    expect((await currentTodo(user, todo.id)).body.source.state).toBe("open");
  });

  it("keeps a title the user edited until the issue title changes", async () => {
    const user = await setup("github");
    recordFakeCalls();
    const todo = await imported(user, "acme/widgets#1");
    await patch(user, todo.id, { title: "My own wording" });
    await runJob(user, "pollIssues");
    expect((await currentTodo(user, todo.id)).body.title).toBe("My own wording");
  });

  it("reschedules itself and sends If-None-Match for unchanged GitHub issues", async () => {
    const user = await setup("github");
    const calls = recordFakeCalls();
    await imported(user, "acme/widgets#1");
    await runJob(user, "pollIssues");
    await runJob(user, "pollIssues");
    const reads = calls.filter((call) => call.path === "/fake/github/repos/acme/widgets/issues/1");
    expect(reads.map((call) => call.status)).toEqual([200, 200, 304]);
    const [job] = await pollJobs(user);
    expect(job?.run_at).toBeGreaterThan(Date.now() + POLL_INTERVAL_MS - 60_000);
  });

  it("stops when no linked issue remains", async () => {
    const user = await setup("github");
    recordFakeCalls();
    const todo = await imported(user, "acme/widgets#1");
    await patchRecords(user, [{ patchId: "issues-test-delete", kind: "todo", id: todo.id, delete: true }]);
    await runJob(user, "pollIssues");
    expect(await pollJobs(user)).toEqual([]);
  });

  it("stops polling the issues of a removed account", async () => {
    const user = await setup("github");
    recordFakeCalls();
    await imported(user, "acme/widgets#1");
    await authed(user.session, `/v1/accounts/${user.accountId}`, "DELETE");
    await runJob(user, "pollIssues");
    expect(await pollJobs(user)).toEqual([]);
  });
});

describe("revoked tokens", () => {
  it("marks the account for reauth when search is rejected", async () => {
    const user = await setup("github", "revoked-token");
    recordFakeCalls();
    const response = await search(user, "dark");
    expect(response.status).toBe(409);
    expect(await response.json()).toEqual({ reason: "needsReauth" });
    const { accounts } = (await (await authed(user.session, "/v1/me")).json()) as { accounts: { status: string }[] };
    expect(accounts.map((account) => account.status)).toEqual(["needsReauth"]);
  });

  it("marks the account for reauth when the poll is rejected, and does not call the provider again", async () => {
    const user = await setup("github");
    const calls = recordFakeCalls();
    await imported(user, "acme/widgets#1");
    await authed(user.session, "/v1/dev/accounts", "POST", { kind: "github", email: user.email, refreshToken: "revoked-token" });
    const me = async () => ((await (await authed(user.session, "/v1/me")).json()) as { accounts: { status: string }[] }).accounts[0]?.status;
    await runJob(user, "pollIssues");
    expect(await me()).toBe("needsReauth");
    const before = calls.length;
    await runJob(user, "pollIssues");
    expect(calls.length).toBe(before);
    expect((await importIssue(user, "acme/widgets#2")).status).toBe(409);
  });
});
