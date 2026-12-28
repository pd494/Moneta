import { env } from "cloudflare:workers";

const PKCE_VERIFIER_BYTES = 32;
const AES_GCM_IV_BYTES = 12;
const CLIENT_STATE_MAC_LENGTH = 32;
const encoder = new TextEncoder();

export function encodeBase64Url(bytes: ArrayBuffer | Uint8Array): string {
  return btoa(String.fromCharCode(...new Uint8Array(bytes))).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
}

export function decodeBase64Url(text: string): Uint8Array<ArrayBuffer> {
  return Uint8Array.from(atob(text.replaceAll("-", "+").replaceAll("_", "/")), (char) => char.charCodeAt(0));
}

export function decodeJsonPart<T = unknown>(part: string): T {
  const parsed: T = JSON.parse(new TextDecoder().decode(decodeBase64Url(part)));
  return parsed;
}

function encodeJsonPart(value: unknown): string {
  return encodeBase64Url(encoder.encode(JSON.stringify(value)));
}

export function unsignedJwt(claims: Record<string, unknown>): string {
  return `${encodeJsonPart({ alg: "none" })}.${encodeJsonPart(claims)}.`;
}

export async function verifiedJwt(jwt: string) {
  const [header = "", claims = "", signature = ""] = jwt.split(".");
  const jwk: JsonWebKey = JSON.parse(env.APNS_PUBLIC_KEY);
  const key = await crypto.subtle.importKey("jwk", jwk, { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
  const genuine = await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, key, decodeBase64Url(signature), encoder.encode(`${header}.${claims}`));
  if (!genuine) throw new Error("the signature does not match");
  return { header: decodeJsonPart(header), claims: decodeJsonPart<Record<string, unknown> & { iat: number }>(claims) };
}

export async function hmacHex(key: string, message: string): Promise<string> {
  const hmacKey = await crypto.subtle.importKey("raw", encoder.encode(key), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const mac = await crypto.subtle.sign("HMAC", hmacKey, encoder.encode(message));
  return Array.from(new Uint8Array(mac), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

export async function newPkce(): Promise<{ verifier: string; challenge: string }> {
  const verifier = encodeBase64Url(crypto.getRandomValues(new Uint8Array(PKCE_VERIFIER_BYTES)));
  const challenge = encodeBase64Url(await crypto.subtle.digest("SHA-256", encoder.encode(verifier)));
  return { verifier, challenge };
}

export async function channelToken(userKey: string, channelId: string): Promise<string> {
  return `${userKey}.${await hmacHex(env.ROUTING_KEY, `${userKey}:${channelId}`)}`;
}

export async function graphClientState(userKey: string): Promise<string> {
  const mac = await hmacHex(env.ROUTING_KEY, `${userKey}:graph`);
  return `${userKey}.${mac.slice(0, CLIENT_STATE_MAC_LENGTH)}`;
}

export async function sealState(vaultKey: string, provider: string, state: unknown): Promise<string> {
  const key = await crypto.subtle.importKey("raw", decodeBase64Url(vaultKey), "AES-GCM", false, ["encrypt"]);
  const iv = crypto.getRandomValues(new Uint8Array(AES_GCM_IV_BYTES));
  const additionalData = encoder.encode(`oauth-state:${provider}`);
  const ciphertext = await crypto.subtle.encrypt({ name: "AES-GCM", iv, additionalData }, key, encoder.encode(JSON.stringify(state)));
  return `${encodeBase64Url(iv)}.${encodeBase64Url(ciphertext)}`;
}
