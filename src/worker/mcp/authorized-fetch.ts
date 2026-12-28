import { fetchWithTimeout } from "../core/outbound";
import type { AccountId } from "../core/protocol";
import type { UserDO } from "../core/user-durable-object";

type Request = { name: string; url: string; method: string; headers: Record<string, string>; body?: unknown };

export class ProviderError extends Error {
  constructor(
    message: string,
    readonly status: number,
  ) {
    super(message);
  }
}

export async function authorizedFetch(user: UserDO, account: AccountId, { name, url, method, headers, body }: Request): Promise<Response> {
  const refusals = { notFound: `the ${name} account is gone`, needsReauth: `the ${name} account needs a new sign-in in Moneta`, providerUnavailable: `${name} is unavailable` };
  const send = async (rejected?: string) => {
    const token = await user.vault.mint(account, rejected);
    if (typeof token === "string") throw new Error(refusals[token]);
    const init = { method, headers: { ...headers, authorization: `Bearer ${token.accessToken}` }, ...(body !== undefined && { body: JSON.stringify(body) }) };
    return { token: token.accessToken, response: await fetchWithTimeout(url, init) };
  };
  const first = await send();
  const { response } = first.response.status === 401 ? await send(first.token) : first;
  if (!response.ok) throw new ProviderError(`${name} answered ${response.status}: ${await response.text()}`, response.status);
  return response;
}
