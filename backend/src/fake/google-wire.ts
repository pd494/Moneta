export type JsonObject = Record<string, unknown>;

const FAILURES = new Map<number, { reason: string; message: string }>([
  [400, { reason: "badRequest", message: "Bad Request" }],
  [401, { reason: "authError", message: "Invalid Credentials" }],
  [403, { reason: "forbidden", message: "Forbidden" }],
  [404, { reason: "notFound", message: "Not Found" }],
  [409, { reason: "duplicate", message: "The requested identifier already exists." }],
  [410, { reason: "fullSyncRequired", message: "Sync token is no longer valid, a full sync is required." }],
  [429, { reason: "rateLimitExceeded", message: "Rate Limit Exceeded" }],
  [500, { reason: "backendError", message: "Backend Error" }],
  [503, { reason: "backendError", message: "Service Unavailable" }],
]);

export class GoogleError extends Error {
  constructor(
    readonly status: number,
    readonly reason: string,
    message: string,
  ) {
    super(message);
  }

  static injected(status: number): GoogleError {
    const failure = FAILURES.get(status) ?? FAILURES.get(500)!;
    return new GoogleError(status, failure.reason, failure.message);
  }
}

export const badRequest = (message: string, reason = "invalid") => new GoogleError(400, reason, message);
export const notFound = () => GoogleError.injected(404);
export const duplicate = () => GoogleError.injected(409);
export const fullSyncRequired = () => GoogleError.injected(410);
export const deleted = () => new GoogleError(410, "deleted", "Resource has been deleted");

export function errorResponse(error: GoogleError): Response {
  const detail = { message: error.message, domain: "global", reason: error.reason };
  return Response.json({ error: { code: error.status, message: error.message, errors: [detail] } }, { status: error.status });
}

export function isRecord(value: unknown): value is JsonObject {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

export function bearerToken(request: Request): string | undefined {
  return /^Bearer\s+(\S{1,256})$/i.exec(request.headers.get("authorization") ?? "")?.[1];
}

const BASE32HEX = "0123456789abcdefghijklmnopqrstuv";
export const EVENT_ID_PATTERN = /^[a-v0-9]{5,1024}$/;

export function randomId(length = 26): string {
  return Array.from(crypto.getRandomValues(new Uint8Array(length)), (byte) => BASE32HEX[byte % 32]).join("");
}

export function omit(source: JsonObject, keys: readonly string[]): JsonObject {
  return Object.fromEntries(Object.entries(source).filter(([key]) => !keys.includes(key)));
}

export function pick(source: JsonObject, keys: readonly string[]): JsonObject {
  return Object.fromEntries(Object.entries(source).filter(([key]) => keys.includes(key)));
}
