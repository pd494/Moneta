import { z } from "zod";
import type { UserDO } from "../core/user-durable-object";
import type { Account } from "./google";
import { McpTools, type Tool } from "./mcp-tools";

const PEOPLE_API = "https://people.googleapis.com/v1";
const SAVED = "people:searchContacts";
const OTHERS = "otherContacts:search";
const DIRECTORY = "people:searchDirectoryPeople?sources=DIRECTORY_SOURCE_TYPE_DOMAIN_PROFILE&sources=DIRECTORY_SOURCE_TYPE_DOMAIN_CONTACT";

const Person = z.object({
  names: z.array(z.object({ displayName: z.string().optional() })).optional(),
  emailAddresses: z.array(z.object({ value: z.string() })).optional(),
});
const Matches = z.object({ results: z.array(z.object({ person: Person })).optional(), people: z.array(Person).optional() });

export class Contacts {
  private readonly warm = new Set<string>();

  readonly tools: Tool[] = [
    McpTools.tool({
      name: "find_contacts",
      title: "Find contacts",
      description: "Finds the names and emails of the user's Google contacts, people they emailed and people at their company.",
      input: z.object({ query: z.string().trim().min(1).describe("The start of a name or an email.") }),
      annotations: { readOnlyHint: true },
      run: (input) => this.find(input.query),
    }),
  ];

  constructor(private readonly user: UserDO) {}

  private async find(query: string) {
    const accounts = this.user.google.accounts().filter(({ status }) => status === "active");
    const people = (await Promise.all(accounts.map((account) => this.search(account, query)))).flat();
    const found = new Map<string, { name: string | undefined; email: string }>();
    for (const { names, emailAddresses } of people) {
      for (const { value } of emailAddresses ?? []) {
        if (!found.has(value.toLowerCase())) found.set(value.toLowerCase(), { name: names?.[0]?.displayName, email: value });
      }
    }
    return [...found.values()];
  }

  private async search(account: Account, query: string) {
    if (!this.warm.has(account.id)) {
      await Promise.all([SAVED, OTHERS].map((path) => this.people(account, path, "")));
      this.warm.add(account.id);
    }
    const directory = this.people(account, DIRECTORY, query).catch((error: unknown) => {
      if (error instanceof Error && error.message.includes("FAILED_PRECONDITION")) return [];
      throw error;
    });
    return (await Promise.all([this.people(account, SAVED, query), directory, this.people(account, OTHERS, query)])).flat();
  }

  private async people(account: Account, path: string, query: string) {
    const matches = Matches.parse(await this.user.google.call(account, "GET", path, { query, readMask: "names,emailAddresses", pageSize: "30" }, undefined, PEOPLE_API));
    return matches.people ?? matches.results?.map(({ person }) => person) ?? [];
  }
}
