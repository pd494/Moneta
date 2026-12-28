import { z } from "zod";
import { AccountId, SIGN_IN_KINDS, type AccountKind } from "../core/protocol";
import type { UserDO } from "../core/user-durable-object";
import { McpTools, type Tool } from "./mcp-tools";

const hasCalendars = ({ kind }: { kind: AccountKind }) => SIGN_IN_KINDS.some((calendarKind) => calendarKind === kind);

export class Accounts {
  readonly tools: Tool[] = [
    McpTools.tool({
      name: "list_accounts",
      title: "List accounts",
      description: "Lists the accounts linked in Moneta. One with the status needsReauth needs a new sign-in. The user adds accounts and signs in again in the app, under Settings.",
      input: z.object({}),
      annotations: { readOnlyHint: true },
      run: async () => this.all(),
    }),
    McpTools.tool({
      name: "remove_account",
      title: "Remove account",
      description:
        "Unlinks an account. Its calendars or issues leave the app, and nothing is deleted at the provider. Removing a Google account also disconnects every AI app, this one too. Only the user can link it again, so ask them first.",
      input: z.object({ id: AccountId.describe("An id from list_accounts.") }),
      annotations: { destructiveHint: true },
      run: ({ id }) => this.remove(id),
    }),
  ];

  constructor(private readonly user: UserDO) {}

  private all() {
    const accounts = this.user.vault.list();
    const signsIn = accounts.find(({ kind }) => kind === "apple") ?? accounts.find(hasCalendars);
    return accounts.map((account) => ({ ...account, signsIn: account.id === signsIn?.id }));
  }

  private async remove(id: AccountId) {
    const account = this.all().find((candidate) => candidate.id === id);
    if (account === undefined) throw new Error("no such account is in Moneta");
    if (account.signsIn) throw new Error("the user signs in to Moneta with this account, so it stays");
    if ((await this.user.removeAccount(id)) !== "removed") throw new Error("the provider is unavailable: try again later");
    if (hasCalendars(account)) this.user.broadcast({ type: "calendarsDirty", accountId: id, calendars: "list" }, null);
    return { removed: id };
  }
}
