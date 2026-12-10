import { exports } from "cloudflare:workers";

const ORIGIN = "https://moneta.test";
export const GRAPH = `${ORIGIN}/fake/graph/v1.0`;

export type Body = { [key: string]: unknown };

export async function graph(token: string, method: string, path: string, body?: unknown, headers: Record<string, string> = {}): Promise<{ status: number; body: Body }> {
  const response = await exports.default.fetch(path.startsWith("http") ? path : `${GRAPH}${path}`, {
    method,
    headers: { authorization: `Bearer ${token}`, ...headers },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
  const text = await response.text();
  return { status: response.status, body: text === "" ? {} : (JSON.parse(text) as Body) };
}

export async function defaultCalendarId(token: string): Promise<string> {
  const { body } = await graph(token, "GET", "/me/calendars");
  const calendars = body["value"] as { id: string; isDefaultCalendar: boolean }[];
  return calendars.find((calendar) => calendar.isDefaultCalendar)!.id;
}
