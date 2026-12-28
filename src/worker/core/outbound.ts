const OUTBOUND_TIMEOUT_MS = 20_000;

export async function fetchWithTimeout(url: string, init: RequestInit, timeoutMs = OUTBOUND_TIMEOUT_MS): Promise<Response> {
  const response = await fetch(url, { ...init, signal: AbortSignal.timeout(timeoutMs) });
  return new Response(response.body && (await response.arrayBuffer()), response);
}
