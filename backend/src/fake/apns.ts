import { decodeBase64Url } from "../base64url";
import type { Migration } from "../user-do";

export const FAKE_APNS_PATH = "/fake/apns/";
export const FAKE_APNS_PUSHES_PATH = "/fake/apns/_control/pushes";
export const FAKE_APNS_FAIL_PATH = "/fake/apns/_control/fail";
export const FAKE_APNS_INSTANCE = "_apns";

const DEVICE_PATH = /^\/fake\/apns\/3\/device\/([0-9a-f]+)$/;
const MAX_TOKEN_AGE_SECONDS = 60 * 60;
const SIGNATURE_BYTES = 64;

export const FAKE_APNS_MIGRATIONS: readonly Migration[] = [
  {
    version: 6,
    statements: [
      `CREATE TABLE apns_pushes (
         id INTEGER PRIMARY KEY AUTOINCREMENT,
         token TEXT NOT NULL,
         topic TEXT NOT NULL,
         priority TEXT NOT NULL,
         payload TEXT NOT NULL,
         authorization TEXT NOT NULL
       )`,
      `CREATE TABLE apns_failures (id INTEGER PRIMARY KEY AUTOINCREMENT, token TEXT NOT NULL, status INTEGER NOT NULL)`,
    ],
  },
];

const REASONS: Record<number, string> = { 400: "BadDeviceToken", 410: "Unregistered", 429: "TooManyRequests", 503: "ServiceUnavailable" };

const refusal = (status: number, reason = REASONS[status] ?? "InternalServerError") => Response.json({ reason }, { status });

function readPart(part: string | undefined): Record<string, unknown> | undefined {
  const bytes = part === undefined ? null : decodeBase64Url(part);
  const parsed: unknown = bytes === null ? undefined : JSON.parse(new TextDecoder().decode(bytes));
  return typeof parsed === "object" && parsed !== null ? (parsed as Record<string, unknown>) : undefined;
}

function hasProviderTokenShape(authorization: string | null, now: number): boolean {
  const jwt = authorization?.match(/^bearer (.+)$/i)?.[1];
  const [header, claims, signature, ...rest] = jwt?.split(".") ?? [];
  try {
    const head = readPart(header);
    const body = readPart(claims);
    const issuedAt = body?.["iat"];
    return (
      rest.length === 0 &&
      head?.["alg"] === "ES256" &&
      typeof head["kid"] === "string" &&
      typeof body?.["iss"] === "string" &&
      typeof issuedAt === "number" &&
      now / 1000 - issuedAt < MAX_TOKEN_AGE_SECONDS &&
      decodeBase64Url(signature ?? "")?.length === SIGNATURE_BYTES
    );
  } catch {
    return false;
  }
}

export class FakeApns {
  constructor(private readonly sql: SqlStorage) {}

  async handle(request: Request): Promise<Response> {
    const { pathname } = new URL(request.url);
    if (pathname === FAKE_APNS_PUSHES_PATH) return this.pushes();
    if (pathname === FAKE_APNS_FAIL_PATH) return this.queueFailure(await request.json().catch(() => undefined));
    const token = DEVICE_PATH.exec(pathname)?.[1];
    if (token === undefined || request.method !== "POST") return refusal(404, "BadPath");
    return this.accept(request, token);
  }

  private async accept(request: Request, token: string): Promise<Response> {
    const authorization = request.headers.get("authorization");
    if (!hasProviderTokenShape(authorization, Date.now())) return refusal(403, "InvalidProviderToken");
    const topic = request.headers.get("apns-topic");
    if (topic === null) return refusal(400, "MissingTopic");
    if (request.headers.get("apns-push-type") !== "background") return refusal(400, "InvalidPushType");
    const queued = this.sql.exec<{ id: number; status: number }>("SELECT id, status FROM apns_failures WHERE token = ? ORDER BY id LIMIT 1", token).toArray()[0];
    if (queued !== undefined) {
      this.sql.exec("DELETE FROM apns_failures WHERE id = ?", queued.id);
      return refusal(queued.status);
    }
    this.sql.exec(
      "INSERT INTO apns_pushes (token, topic, priority, payload, authorization) VALUES (?, ?, ?, ?, ?)",
      token,
      topic,
      request.headers.get("apns-priority") ?? "",
      await request.text(),
      authorization ?? "",
    );
    return new Response(null, { status: 200, headers: { "apns-id": crypto.randomUUID() } });
  }

  private pushes(): Response {
    const rows = this.sql.exec<{ token: string; topic: string; priority: string; payload: string; authorization: string }>("SELECT token, topic, priority, payload, authorization FROM apns_pushes ORDER BY id").toArray();
    return Response.json({ pushes: rows.map((row) => ({ ...row, payload: JSON.parse(row.payload) })) });
  }

  private queueFailure(body: unknown): Response {
    const { token, status } = typeof body === "object" && body !== null ? (body as Record<string, unknown>) : {};
    if (typeof token !== "string" || typeof status !== "number" || !Number.isInteger(status) || status < 400 || status > 599) {
      return refusal(400, "BadRequest");
    }
    this.sql.exec("INSERT INTO apns_failures (token, status) VALUES (?, ?)", token, status);
    return Response.json({ queued: status });
  }
}
