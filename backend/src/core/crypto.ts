const encoder = new TextEncoder();
const SECRET_BYTES = 32;
const AES_GCM_IV_BYTES = 12;

export type Sealed = { iv: ArrayBuffer; ciphertext: ArrayBuffer };

export function encodeBase64Url(bytes: ArrayBuffer | Uint8Array): string {
  const view = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
  return btoa(String.fromCharCode(...view)).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
}

export function decodeBase64Url(text: string): Uint8Array<ArrayBuffer> {
  return Uint8Array.from(atob(text.replaceAll("-", "+").replaceAll("_", "/")), (char) => char.charCodeAt(0));
}

export function encodeJson(value: unknown): string {
  return encodeBase64Url(encoder.encode(JSON.stringify(value)));
}

export function randomSecret(): string {
  return encodeBase64Url(crypto.getRandomValues(new Uint8Array(SECRET_BYTES)));
}

export function sha256(text: string): Promise<ArrayBuffer> {
  return crypto.subtle.digest("SHA-256", encoder.encode(text));
}

export function toHex(bytes: ArrayBuffer): string {
  return Array.from(new Uint8Array(bytes), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

export async function hmacHex({ key, message }: { key: string; message: string }): Promise<string> {
  const hmacKey = await crypto.subtle.importKey("raw", encoder.encode(key), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return toHex(await crypto.subtle.sign("HMAC", hmacKey, encoder.encode(message)));
}

export function sameText(given: string, wanted: string): boolean {
  const [givenBytes, wantedBytes] = [encoder.encode(given), encoder.encode(wanted)];
  return givenBytes.length === wantedBytes.length && crypto.subtle.timingSafeEqual(givenBytes, wantedBytes);
}

export async function pkceChallenge(verifier: string): Promise<string> {
  return encodeBase64Url(await sha256(verifier));
}

function vaultKey(base64: string): Promise<CryptoKey> {
  return crypto.subtle.importKey("raw", decodeBase64Url(base64), "AES-GCM", false, ["encrypt", "decrypt"]);
}

export async function seal({ key, aad, text }: { key: string; aad: string; text: string }): Promise<Sealed> {
  const iv = crypto.getRandomValues(new Uint8Array(AES_GCM_IV_BYTES));
  const ciphertext = await crypto.subtle.encrypt({ name: "AES-GCM", iv, additionalData: encoder.encode(aad) }, await vaultKey(key), encoder.encode(text));
  return { iv: iv.buffer, ciphertext };
}

export async function open({ key, aad, sealed }: { key: string; aad: string; sealed: Sealed }): Promise<string> {
  const text = await crypto.subtle.decrypt({ name: "AES-GCM", iv: sealed.iv, additionalData: encoder.encode(aad) }, await vaultKey(key), sealed.ciphertext);
  return new TextDecoder().decode(text);
}
