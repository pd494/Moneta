import type { JsonObject } from "./google-wire";
import { GraphError, invalidRequest, itemNotFound } from "./graph-wire";
import type { GraphStore } from "./graph-store";

export const MAX_EVENT_SUBSCRIPTION_MINUTES = 4230;
const MAX_CLIENT_STATE_LENGTH = 128;
const CHANGE_TYPES = ["created", "updated", "deleted"];

export type ChangeType = "created" | "updated" | "deleted";

export interface Touch {
  calendarId: string;
  eventId: string;
  changeType: ChangeType;
}

export interface Notification {
  address: string;
  body: JsonObject;
}

function checkedExpiry(raw: unknown): number {
  const expiresAt = typeof raw === "string" ? Date.parse(raw) : Number.NaN;
  if (Number.isNaN(expiresAt)) throw invalidRequest("expirationDateTime is required.", "ValidationError");
  const now = Date.now();
  if (expiresAt <= now) throw invalidRequest("Subscription expiration can only be in the future.", "ValidationError");
  if (expiresAt > now + MAX_EVENT_SUBSCRIPTION_MINUTES * 60_000) {
    throw invalidRequest(`Subscription expiration can only be ${MAX_EVENT_SUBSCRIPTION_MINUTES} minutes in the future.`, "ValidationError");
  }
  return expiresAt;
}

async function completeHandshake(fetcher: typeof fetch, address: string): Promise<void> {
  const token = crypto.randomUUID();
  const url = new URL(address);
  url.searchParams.set("validationToken", token);
  const reply = await fetcher(url, { method: "POST", headers: { "content-type": "text/plain" } }).catch(() => undefined);
  if (reply === undefined || reply.status !== 200 || (await reply.text()) !== token) {
    throw invalidRequest("Subscription validation request failed. Notification endpoint must respond with 200 OK to validation request.", "ValidationError");
  }
}

export class FakeSubscriptions {
  constructor(
    private readonly store: GraphStore,
    private readonly fetcher: typeof fetch,
  ) {}

  async create(input: JsonObject, calendarId: string): Promise<JsonObject> {
    const { changeType, notificationUrl, clientState, resource, lifecycleNotificationUrl } = input;
    const types = typeof changeType === "string" ? changeType.split(",") : [];
    if (types.length === 0 || !types.every((type) => CHANGE_TYPES.includes(type))) throw invalidRequest("changeType is invalid.", "ValidationError");
    if (typeof notificationUrl !== "string" || !URL.canParse(notificationUrl)) throw invalidRequest("notificationUrl is invalid.", "ValidationError");
    if (clientState !== undefined && (typeof clientState !== "string" || clientState.length > MAX_CLIENT_STATE_LENGTH)) {
      throw invalidRequest(`clientState must be at most ${MAX_CLIENT_STATE_LENGTH} characters.`, "ValidationError");
    }
    const expiresAt = checkedExpiry(input["expirationDateTime"]);
    await completeHandshake(this.fetcher, notificationUrl);
    const id = crypto.randomUUID();
    const body: JsonObject = {
      "@odata.context": "https://graph.microsoft.com/v1.0/$metadata#subscriptions/$entity",
      id,
      resource,
      applicationId: crypto.randomUUID(),
      changeType,
      clientState: clientState ?? null,
      notificationUrl,
      lifecycleNotificationUrl: lifecycleNotificationUrl ?? null,
      expirationDateTime: new Date(expiresAt).toISOString(),
      creatorId: crypto.randomUUID(),
      latestSupportedTlsVersion: "v1_2",
      notificationContentType: "application/json",
    };
    this.store.saveSubscription({ id, calendarId, body, expiresAt });
    return body;
  }

  renew(id: string, input: JsonObject): JsonObject {
    const stored = this.store.subscription(id);
    if (stored === undefined || stored.expiresAt <= Date.now()) throw itemNotFound();
    const expiresAt = checkedExpiry(input["expirationDateTime"]);
    const body = { ...stored.body, expirationDateTime: new Date(expiresAt).toISOString() };
    this.store.saveSubscription({ ...stored, body, expiresAt });
    return body;
  }

  remove(id: string): void {
    if (!this.store.deleteSubscription(id)) throw new GraphError(404, "ResourceNotFound", "The subscription was not found.");
  }

  notificationsFor(touches: readonly Touch[]): Notification[] {
    const owner = this.store.owner();
    return touches.flatMap(({ calendarId, eventId, changeType }) =>
      this.store
        .liveSubscriptions(calendarId, Date.now())
        .filter((subscription) => String(subscription.body["changeType"]).split(",").includes(changeType))
        .map(({ id, body }) => {
          const resource = `Users/${owner}/Events/${eventId}`;
          const value = {
            subscriptionId: id,
            subscriptionExpirationDateTime: body["expirationDateTime"],
            changeType,
            resource,
            resourceData: { "@odata.type": "#Microsoft.Graph.Event", "@odata.id": resource, id: eventId },
            clientState: body["clientState"],
            tenantId: crypto.randomUUID(),
          };
          return { address: String(body["notificationUrl"]), body: { value: [value] } };
        }),
    );
  }
}
