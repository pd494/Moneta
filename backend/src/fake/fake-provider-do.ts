import { DurableObject } from "cloudflare:workers";
import { runMigrations } from "../user-do";
import { outboundFetch } from "../outbound";
import type { Env } from "../worker";
import { fakeGithub } from "./github";
import { FAKE_APNS_MIGRATIONS, FAKE_APNS_PATH, FakeApns } from "./apns";
import { GoogleCalendarApi } from "./google-api";
import { FakeChannels, type Ping } from "./google-channels";
import { CalendarStore, FAKE_GOOGLE_MIGRATIONS } from "./google-store";
import { GraphApi } from "./graph-api";
import { FakeSubscriptions } from "./graph-subscriptions";
import { FAKE_GRAPH_MIGRATIONS, GraphStore } from "./graph-store";
import { errorResponse as graphErrorResponse, unauthorized } from "./graph-wire";
import { GoogleError, badRequest, bearerToken, errorResponse, isRecord } from "./google-wire";
import { FAKE_ISSUE_MIGRATIONS, IssueStore, controlIssues } from "./issue-store";
import { fakeLinear } from "./linear";

export const FAKE_GOOGLE_CALENDAR_PATH = "/fake/google/calendar/v3/";
export const FAKE_GRAPH_PATH = "/fake/graph/v1.0/";
export const FAKE_GOOGLE_FAIL_NEXT_PATH = "/fake/google/_control/fail-next";
export const FAKE_ISSUES_CONTROL_PATH = "/fake/issues/_control/update";
const FAKE_GITHUB_PATH = "/fake/github/";
const FAKE_LINEAR_PATH = "/fake/linear/graphql";
export const FAKE_ISSUE_API_PATHS = [`${FAKE_GITHUB_PATH}search/`, `${FAKE_GITHUB_PATH}repos/`, FAKE_LINEAR_PATH];

function accountEmail(token: string): string {
  return `${token.toLowerCase().replace(/[^a-z0-9]+/g, ".")}@fake.moneta.test`;
}

export class FakeProviderDO extends DurableObject<Env> {
  private readonly api: GoogleCalendarApi;
  private readonly store: CalendarStore;
  private readonly channels: FakeChannels;
  private readonly graph: GraphApi;
  private readonly issues: IssueStore;
  private readonly apns: FakeApns;
  private readonly queuedFailures: number[] = [];

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.store = new CalendarStore(ctx.storage);
    this.channels = new FakeChannels(ctx.storage.sql);
    this.issues = new IssueStore(ctx.storage.sql);
    this.apns = new FakeApns(ctx.storage.sql);
    this.api = new GoogleCalendarApi(this.store, this.channels);
    const graphStore = new GraphStore(ctx.storage);
    const fetcher = outboundFetch(env);
    this.graph = new GraphApi(graphStore, new FakeSubscriptions(graphStore, fetcher), `${env.PUBLIC_BASE}${FAKE_GRAPH_PATH.slice(0, -1)}`, fetcher);
    ctx.blockConcurrencyWhile(async () => {
      runMigrations(ctx.storage, [...FAKE_GOOGLE_MIGRATIONS, ...FAKE_GRAPH_MIGRATIONS, ...FAKE_ISSUE_MIGRATIONS, ...FAKE_APNS_MIGRATIONS]);
    });
  }

  override async fetch(request: Request): Promise<Response> {
    const { pathname } = new URL(request.url);
    if (pathname.startsWith(FAKE_APNS_PATH)) return this.apns.handle(request);
    if (pathname === FAKE_ISSUES_CONTROL_PATH) return controlIssues(this.issues, await request.json().catch(() => undefined));
    if (pathname.startsWith(FAKE_GITHUB_PATH)) return fakeGithub(this.issues, request, pathname.slice(FAKE_GITHUB_PATH.length));
    if (pathname.startsWith(FAKE_GRAPH_PATH)) return this.fetchGraph(request, pathname.slice(FAKE_GRAPH_PATH.length));
    if (pathname === FAKE_LINEAR_PATH) return fakeLinear(this.issues, request);
    if (pathname === FAKE_GOOGLE_FAIL_NEXT_PATH) return this.queueFailure(await request.json().catch(() => undefined));
    const token = bearerToken(request);
    if (token === undefined) return errorResponse(GoogleError.injected(401));
    this.api.seed(accountEmail(token));
    this.store.drainTouched();
    const failure = this.queuedFailures.shift();
    if (failure !== undefined) return errorResponse(GoogleError.injected(failure));
    try {
      return await this.api.handle(request, pathname.slice(FAKE_GOOGLE_CALENDAR_PATH.length));
    } finally {
      this.deliver(this.channels.collect(this.store.drainTouched()));
    }
  }

  private async fetchGraph(request: Request, path: string): Promise<Response> {
    const token = bearerToken(request);
    if (token === undefined) return graphErrorResponse(unauthorized());
    this.graph.seed(accountEmail(token));
    try {
      return await this.graph.handle(request, path);
    } finally {
      this.ctx.waitUntil(this.graph.flush());
    }
  }

  private deliver(pings: Ping[]): void {
    this.ctx.waitUntil(Promise.allSettled(pings.map(({ address, headers }) => outboundFetch(this.env)(address, { method: "POST", headers }))));
  }

  private queueFailure(body: unknown): Response {
    const status = isRecord(body) ? body["status"] : undefined;
    if (typeof status !== "number" || !Number.isInteger(status) || status < 400 || status > 599) {
      return errorResponse(badRequest("status must be an integer from 400 to 599."));
    }
    this.queuedFailures.push(status);
    return Response.json({ queued: status });
  }
}
