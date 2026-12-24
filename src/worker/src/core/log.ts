export function logError(event: string, context: Record<string, string | number>, error: unknown): void {
  console.error(JSON.stringify({ level: "error", event, ...context, error: error instanceof Error ? error.stack : String(error) }));
}
