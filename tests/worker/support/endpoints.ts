export const ORIGIN = "https://moneta.test";
export const RETURN_URL = "http://127.0.0.1:9999/cb";

export const ACCOUNT_KINDS = ["google", "microsoft", "zoom"] as const;
export type AccountKind = (typeof ACCOUNT_KINDS)[number];

export const TOKEN_ENDPOINT = {
  google: "POST https://oauth2.googleapis.com/token",
  microsoft: "POST https://login.microsoftonline.com/common/oauth2/v2.0/token",
  zoom: "POST https://zoom.us/oauth/token",
} as const satisfies Record<AccountKind, string>;

export const APPLE_TOKEN = "POST https://appleid.apple.com/auth/token";
export const APPLE_REVOKE = "POST https://appleid.apple.com/auth/revoke";
export const GOOGLE_REVOKE = "POST https://oauth2.googleapis.com/revoke";
export const ZOOM_REVOKE = "POST https://zoom.us/oauth/revoke";
export const ZOOM_USER = "GET https://api.zoom.us/v2/users/me";

export const GOOGLE_CALENDAR = "https://www.googleapis.com/calendar/v3";
export const GRAPH = "https://graph.microsoft.com/v1.0";
export const APNS_SANDBOX = "https://api.sandbox.push.apple.com";
export const APNS_PRODUCTION = "https://api.push.apple.com";
