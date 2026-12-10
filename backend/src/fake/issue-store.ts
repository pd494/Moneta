import type { Migration } from "../user-do";

export type FakeProvider = "github" | "linear";
export type FakeIssueState = "open" | "closed";

export interface FakeIssue {
  provider: FakeProvider;
  ref: string;
  title: string;
  state: FakeIssueState;
  version: number;
  [column: string]: SqlStorageValue;
}

export const FAKE_ISSUE_MIGRATIONS: readonly Migration[] = [
  {
    version: 4,
    statements: [
      `CREATE TABLE issues (
         provider TEXT NOT NULL,
         ref TEXT NOT NULL,
         title TEXT NOT NULL,
         state TEXT NOT NULL,
         version INTEGER NOT NULL,
         PRIMARY KEY (provider, ref)
       )`,
      `INSERT INTO issues (provider, ref, title, state, version) VALUES
         ('github', 'acme/widgets#1', 'Fix login redirect', 'open', 1),
         ('github', 'acme/widgets#2', 'Add dark mode', 'open', 1),
         ('github', 'acme/widgets#3', 'Update the docs', 'closed', 1)`,
    ],
  },
  {
    version: 5,
    statements: [
      `INSERT INTO issues (provider, ref, title, state, version) VALUES
         ('linear', 'ENG-41', 'Fix login redirect', 'open', 1),
         ('linear', 'ENG-42', 'Add dark mode', 'open', 1),
         ('linear', 'ENG-43', 'Update the docs', 'closed', 1)`,
    ],
  },
];

export class IssueStore {
  constructor(private readonly sql: SqlStorage) {}

  all(provider: FakeProvider): FakeIssue[] {
    return this.sql.exec<FakeIssue>("SELECT * FROM issues WHERE provider = ? ORDER BY ref", provider).toArray();
  }

  find(provider: FakeProvider, ref: string): FakeIssue | undefined {
    return this.sql.exec<FakeIssue>("SELECT * FROM issues WHERE provider = ? AND ref = ?", provider, ref).toArray()[0];
  }

  update(provider: FakeProvider, ref: string, change: { title?: string; state?: FakeIssueState }): FakeIssue | undefined {
    const current = this.find(provider, ref);
    if (current === undefined) return undefined;
    this.sql.exec(
      "UPDATE issues SET title = ?, state = ?, version = version + 1 WHERE provider = ? AND ref = ?",
      change.title ?? current.title,
      change.state ?? current.state,
      provider,
      ref,
    );
    return this.find(provider, ref);
  }
}

export function controlIssues(store: IssueStore, body: unknown): Response {
  const { provider, ref, title, state } = typeof body === "object" && body !== null ? (body as Record<string, unknown>) : {};
  const stateValid = state === undefined || state === "open" || state === "closed";
  if ((provider !== "github" && provider !== "linear") || typeof ref !== "string" || !stateValid || (title !== undefined && typeof title !== "string")) {
    return Response.json({ error: "provider, ref and optionally title and state are required" }, { status: 400 });
  }
  const updated = store.update(provider, ref, { ...(title === undefined ? {} : { title }), ...(state === undefined ? {} : { state }) });
  return updated === undefined ? Response.json({ error: "no such issue" }, { status: 404 }) : Response.json({ ref, title: updated.title, state: updated.state });
}
