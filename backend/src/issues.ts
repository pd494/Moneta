import type { Jobs } from "./jobs";
import {
  parseIssueRef,
  type AccountId,
  type IssueImportRequest,
  type IssueKind,
  type IssueRef,
  type IssueSearchRequest,
  type IssueSnapshot,
  type IssueSource,
  type IssueState,
  type Json,
  type Outcome,
  type PatchAck,
  type PatchId,
  type RecordPatch,
  type StoredRecord,
} from "./protocol";
import type { Records } from "./records";
import type { BearerResult, Vault } from "./vault";

export const ISSUE_MIGRATION_STATEMENTS: readonly string[] = [
  `CREATE TABLE issue_links (
     todo_id TEXT PRIMARY KEY,
     account_id TEXT NOT NULL,
     ref TEXT NOT NULL,
     etag TEXT,
     UNIQUE (account_id, ref)
   )`,
];

export const ISSUE_POLL_INTERVAL_MS = 10 * 60 * 1000;

export type IssueFailure = "badRef" | "accountNotFound" | "notAnIssueAccount" | "needsReauth" | "issueNotFound" | "providerUnavailable" | "unsupportedProvider";
export type IssueResult<T> = { ok: true; value: T } | { ok: false; reason: IssueFailure };

type Session = Extract<BearerResult, { ok: true }> & { source: IssueSource };

type Source = {
  provider: IssueKind;
  ref: string;
  url: string;
  title: string;
  state: IssueState;
  closeOnDone: boolean;
};

interface LinkRow {
  todo_id: string;
  account_id: string;
  ref: string;
  etag: string | null;
  [column: string]: SqlStorageValue;
}

const bearerFailures: Record<Extract<BearerResult, { ok: false }>["reason"], IssueFailure> = {
  notFound: "accountNotFound",
  needsReauth: "needsReauth",
  notBearer: "notAnIssueAccount",
};

function readSource(record: StoredRecord | undefined): Source | undefined {
  const source = record === undefined || record.deletedAt !== null ? undefined : record.body["source"];
  if (typeof source !== "object" || source === null || Array.isArray(source)) return undefined;
  const { provider, ref, url, title, state, closeOnDone } = source;
  const valid =
    (provider === "github" || provider === "linear") &&
    typeof ref === "string" &&
    typeof url === "string" &&
    typeof title === "string" &&
    (state === "open" || state === "closed") &&
    typeof closeOnDone === "boolean";
  return valid ? { provider, ref, url, title, state, closeOnDone } : undefined;
}

function isDone(record: StoredRecord | undefined): boolean {
  return typeof record?.body["completedAt"] === "number";
}

export interface IssuesOptions {
  storage: DurableObjectStorage;
  records: Records;
  jobs: Jobs;
  vault: Pick<Vault, "bearer">;
  sources: Readonly<Partial<Record<IssueKind, IssueSource>>>;
  commit: (patches: RecordPatch[]) => PatchAck[];
}

export class Issues {
  private readonly sql: SqlStorage;

  constructor(private readonly options: IssuesOptions) {
    this.sql = options.storage.sql;
  }

  async search(request: IssueSearchRequest): Promise<IssueResult<IssueSnapshot[]>> {
    const session = await this.session(request.account);
    if (!session.ok) return session;
    const found = await session.value.source.search(session.value.token, request.query);
    return found.tag === "ok" ? { ok: true, value: found.value } : { ok: false, reason: this.failure(found, session.value) };
  }

  async import(request: IssueImportRequest): Promise<IssueResult<StoredRecord>> {
    const session = await this.session(request.account);
    if (!session.ok) return session;
    const { kind, token, source } = session.value;
    const ref = parseIssueRef(kind, request.ref);
    if (!ref.ok) return { ok: false, reason: "badRef" };
    const imported = this.importedTodo(request.account, ref.value);
    if (imported !== undefined) return { ok: true, value: imported };
    const found = await source.find(token, ref.value);
    if (found.tag !== "ok") return { ok: false, reason: this.failure(found, session.value) };
    const concurrent = this.importedTodo(request.account, ref.value);
    if (concurrent !== undefined) return { ok: true, value: concurrent };
    const todo = this.createTodo(request, kind, found.value);
    await this.options.jobs.schedule("pollIssues", Date.now() + ISSUE_POLL_INTERVAL_MS, {});
    return { ok: true, value: todo };
  }

  async todosCompleted(patches: readonly RecordPatch[]): Promise<void> {
    for (const patch of patches) {
      const completes = patch.kind === "todo" && "set" in patch && typeof patch.set["completedAt"] === "number";
      if (completes && this.link(patch.id) !== undefined) await this.options.jobs.schedule("closeIssue", Date.now(), { todoId: patch.id });
    }
  }

  async closeUpstream(todoId: string): Promise<number | null> {
    const link = this.link(todoId);
    const record = this.options.records.get("todo", todoId);
    const source = readSource(record);
    if (link === undefined || source === undefined || !source.closeOnDone || source.state === "closed" || !isDone(record)) return null;
    const session = await this.session(link.account_id as AccountId);
    if (!session.ok) return null;
    const closed = await session.value.source.close(session.value.token, link.ref as IssueRef);
    if (closed.tag === "unavailable") throw new Error(`cannot close ${link.ref} upstream`);
    if (closed.tag === "ok") this.markClosed(todoId);
    else this.failure(closed, session.value);
    return null;
  }

  async poll(): Promise<number | null> {
    const byAccount = new Map<string, LinkRow[]>();
    for (const link of this.sql.exec<LinkRow>("SELECT * FROM issue_links ORDER BY todo_id")) byAccount.set(link.account_id, [...(byAccount.get(link.account_id) ?? []), link]);
    for (const [account, links] of byAccount) await this.refreshAccount(account as AccountId, links);
    const { remaining } = this.sql.exec<{ remaining: number }>("SELECT COUNT(*) AS remaining FROM issue_links").one();
    return remaining === 0 ? null : Date.now() + ISSUE_POLL_INTERVAL_MS;
  }

  private async refreshAccount(account: AccountId, links: readonly LinkRow[]): Promise<void> {
    const session = await this.session(account);
    if (!session.ok) {
      if (session.reason !== "needsReauth") this.sql.exec("DELETE FROM issue_links WHERE account_id = ?", account);
      return;
    }
    const refreshed = await session.value.source.refresh(
      session.value.token,
      links.map((link) => ({ ref: link.ref as IssueRef, etag: link.etag })),
    );
    if (refreshed.tag !== "ok") {
      this.failure(refreshed, session.value);
      return;
    }
    const patches: RecordPatch[] = [];
    for (const { ref, etag, snapshot } of refreshed.value) {
      const link = links.find((candidate) => candidate.ref === ref);
      if (link === undefined) continue;
      this.sql.exec("UPDATE issue_links SET etag = ? WHERE todo_id = ?", etag, link.todo_id);
      const record = this.options.records.get("todo", link.todo_id);
      const source = readSource(record);
      if (source === undefined) {
        this.sql.exec("DELETE FROM issue_links WHERE todo_id = ?", link.todo_id);
        continue;
      }
      const next: Source = { ...source, title: snapshot.title, url: snapshot.url, state: snapshot.state };
      if (JSON.stringify(next) === JSON.stringify(source)) continue;
      const set: Record<string, Json> = { source: next };
      if (next.title !== source.title) set["title"] = next.title;
      if (source.state === "open" && next.state === "closed" && !isDone(record)) set["completedAt"] = Date.now();
      patches.push({ patchId: newPatchId("poll"), kind: "todo", id: link.todo_id, set });
    }
    if (patches.length > 0) this.options.commit(patches);
  }

  private async session(account: AccountId): Promise<IssueResult<Session>> {
    const bearer = await this.options.vault.bearer(account);
    if (!bearer.ok) return { ok: false, reason: bearerFailures[bearer.reason] };
    const source = this.options.sources[bearer.kind];
    return source === undefined ? { ok: false, reason: "unsupportedProvider" } : { ok: true, value: { ...bearer, source } };
  }

  private failure(outcome: Outcome<never>, session: Session): IssueFailure {
    if (outcome.tag === "unauthorized") {
      session.reject();
      return "needsReauth";
    }
    return outcome.tag === "notFound" ? "issueNotFound" : "providerUnavailable";
  }

  private link(todoId: string): LinkRow | undefined {
    return this.sql.exec<LinkRow>("SELECT * FROM issue_links WHERE todo_id = ?", todoId).toArray()[0];
  }

  private importedTodo(account: AccountId, ref: IssueRef): StoredRecord | undefined {
    const row = this.sql.exec<LinkRow>("SELECT * FROM issue_links WHERE account_id = ? AND ref = ?", account, ref).toArray()[0];
    const record = row === undefined ? undefined : this.options.records.get("todo", row.todo_id);
    if (readSource(record) !== undefined) return record;
    if (row !== undefined) this.sql.exec("DELETE FROM issue_links WHERE todo_id = ?", row.todo_id);
    return undefined;
  }

  private createTodo(request: IssueImportRequest, provider: IssueKind, issue: IssueSnapshot): StoredRecord {
    const todoId = crypto.randomUUID();
    const closeOnDone = this.options.records.get("settings", "user")?.body["closeIssueOnDone"] === true;
    const source: Source = { provider, ref: issue.ref, url: issue.url, title: issue.title, state: issue.state, closeOnDone };
    const set: Record<string, Json> = {
      title: issue.title,
      notes: "",
      listId: request.listId,
      orderKey: Date.now().toString(36),
      due: null,
      estimateMinutes: null,
      completedAt: issue.state === "closed" ? Date.now() : null,
      repeat: null,
      source,
    };
    this.options.storage.transactionSync(() => {
      this.sql.exec("INSERT INTO issue_links (todo_id, account_id, ref) VALUES (?, ?, ?)", todoId, request.account, issue.ref);
      this.options.commit([{ patchId: newPatchId("import"), kind: "todo", id: todoId, set }]);
    });
    const created = this.options.records.get("todo", todoId);
    if (created === undefined) throw new Error("imported todo is missing");
    return created;
  }

  private markClosed(todoId: string): void {
    const source = readSource(this.options.records.get("todo", todoId));
    if (source !== undefined) this.options.commit([{ patchId: newPatchId("close"), kind: "todo", id: todoId, set: { source: { ...source, state: "closed" } } }]);
  }
}

function newPatchId(origin: string): PatchId {
  return `${origin}-${crypto.randomUUID()}` as PatchId;
}
