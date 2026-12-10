export class GraphError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    message: string,
  ) {
    super(message);
  }
}

export const invalidRequest = (message: string, code = "ErrorInvalidRequest") => new GraphError(400, code, message);
export const unauthorized = () => new GraphError(401, "InvalidAuthenticationToken", "Access token is empty.");
export const itemNotFound = () => new GraphError(404, "ErrorItemNotFound", "The specified object was not found in the store.");
export const syncStateNotFound = () => new GraphError(410, "SyncStateNotFound", "The sync state generation is not found.");

export function errorResponse(error: GraphError): Response {
  const innerError = { date: new Date().toISOString(), "request-id": crypto.randomUUID(), "client-request-id": crypto.randomUUID() };
  return Response.json({ error: { code: error.code, message: error.message, innerError } }, { status: error.status });
}
