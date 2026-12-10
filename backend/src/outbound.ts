export interface OutboundEnv {
  PUBLIC_BASE: string;
  SELF?: Fetcher;
}

export function outboundFetch(env: OutboundEnv): typeof fetch {
  const self = env.SELF;
  if (self === undefined) return (input, init) => fetch(input, init);
  const ownOrigin = new URL(env.PUBLIC_BASE).origin;
  return (input, init) => {
    const request = new Request(input, init);
    return new URL(request.url).origin === ownOrigin ? self.fetch(request) : fetch(request);
  };
}
