export type ProviderCall = { key: string; url: URL; headers: Headers; body: string };
export type ProviderReply = (call: ProviderCall) => Response | Promise<Response>;
export type ProviderReplies = Record<string, ProviderReply>;

const replies = new Map<string, ProviderReply>();
const unexpected: string[] = [];

function abortOf(signal: AbortSignal | null | undefined): Promise<never> {
  return new Promise((_resolve, reject) => {
    if (signal?.aborted) reject(signal.reason);
    signal?.addEventListener("abort", () => reject(signal.reason));
  });
}

export async function answerProviderCall(input: RequestInfo | URL, init?: RequestInit): Promise<Response> {
  const request = new Request(input, init);
  const url = new URL(request.url);
  const key = `${request.method} ${url.origin}${url.pathname}`;
  const reply = replies.get(key);
  if (reply === undefined) {
    unexpected.push(key);
    throw new Error(`unexpected provider call: ${key}`);
  }
  const answer = reply({ key, url, headers: request.headers, body: await request.text() });
  return Promise.race([answer, abortOf(init?.signal)]);
}

export function fakeProviders(handlers: ProviderReplies): ProviderCall[] {
  const calls: ProviderCall[] = [];
  for (const [key, reply] of Object.entries(handlers)) {
    replies.set(key, (call) => {
      calls.push(call);
      return reply(call);
    });
  }
  return calls;
}

export async function withProviders<T>(handlers: ProviderReplies, run: () => Promise<T>): Promise<T> {
  const previous = Object.keys(handlers).map((key) => [key, replies.get(key)] as const);
  fakeProviders(handlers);
  try {
    return await run();
  } finally {
    for (const [key, reply] of previous) {
      if (reply === undefined) replies.delete(key);
      else replies.set(key, reply);
    }
  }
}

export function resetProviders(): string[] {
  replies.clear();
  return unexpected.splice(0);
}

export function gate(): { opened: Promise<void>; open: () => void } {
  let open = () => {};
  const opened = new Promise<void>((resolve) => {
    open = resolve;
  });
  return { opened, open: () => open() };
}

export function formOf(call: ProviderCall | undefined): URLSearchParams {
  return new URLSearchParams(call?.body ?? "");
}

export function jsonOf<T>(call: ProviderCall | undefined): T {
  const parsed: T = JSON.parse(call?.body ?? "null");
  return parsed;
}

export function callsTo(calls: readonly ProviderCall[], key: string): ProviderCall[] {
  return calls.filter((call) => call.key === key);
}
