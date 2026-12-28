import { z } from "zod";
import { fetchWithTimeout } from "../core/outbound";
import type { AccountId } from "../core/protocol";
import type { UserDO } from "../core/user-durable-object";

const CALENDAR_API = "https://www.googleapis.com/calendar/v3";
const REFUSALS = {
  notFound: "the Google account is gone",
  needsReauth: "the Google account needs a new sign-in in Moneta",
  providerUnavailable: "Google is unavailable",
} as const;
const Page = z.object({ items: z.array(z.unknown()).default([]), nextPageToken: z.string().optional() });

export type Account = { id: AccountId; email: string; status: string };
type Query = Record<string, string>;

export const sameEmail = (a: string, b: string) => a.toLowerCase() === b.toLowerCase();

export function segment(id: string): string {
  if (id === "." || id === "..") throw new Error(`"${id}" is not a calendar or event id`);
  return encodeURIComponent(id);
}

export class Google {
  constructor(private readonly user: UserDO) {}

  accounts(): Account[] {
    return this.user.vault.list().filter((account) => account.kind === "google");
  }

  account(email?: string): Account {
    const accounts = this.accounts();
    const account = email === undefined ? accounts[0] : accounts.find((candidate) => sameEmail(candidate.email, email));
    if (account === undefined) throw new Error(email === undefined ? "no Google account is in Moneta" : `no Google account ${email} is in Moneta`);
    return account;
  }

  async list<Item extends z.ZodType>(account: Account, path: string, query: Query, item: Item): Promise<z.output<Item>[]> {
    const items: unknown[] = [];
    let pageToken: string | undefined;
    do {
      const page = Page.parse(await this.call(account, "GET", path, { ...query, ...(pageToken && { pageToken }) }));
      items.push(...page.items);
      pageToken = page.nextPageToken;
    } while (pageToken !== undefined);
    return z.array(item).parse(items);
  }

  async call(account: Account, method: string, path: string, query: Query = {}, body?: unknown, api = CALENDAR_API): Promise<unknown> {
    const url = new URL(`${api}/${path}`);
    for (const [name, value] of Object.entries(query)) url.searchParams.set(name, value);
    const send = async (rejected?: string) => {
      const token = await this.user.vault.mint(account.id, rejected);
      if (typeof token === "string") throw new Error(REFUSALS[token]);
      const headers = { authorization: `Bearer ${token.accessToken}`, "content-type": "application/json" };
      return { token: token.accessToken, response: await fetchWithTimeout(url.href, { method, headers, ...(body !== undefined && { body: JSON.stringify(body) }) }) };
    };
    const first = await send();
    const { response } = first.response.status === 401 ? await send(first.token) : first;
    if (!response.ok) throw new Error(`Google answered ${response.status}: ${await response.text()}`);
    return response.status === 204 ? null : response.json();
  }
}
