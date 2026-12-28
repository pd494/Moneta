const PKCE_VERIFIER_BYTES = 32;
const AES_GCM_IV_BYTES = 12;
const encoder = new TextEncoder();

function encodeBase64Url(bytes: ArrayBuffer | Uint8Array): string {
  return btoa(String.fromCharCode(...new Uint8Array(bytes))).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
}

function decodeBase64Url(text: string): Uint8Array<ArrayBuffer> {
  return Uint8Array.from(atob(text.replaceAll("-", "+").replaceAll("_", "/")), (char) => char.charCodeAt(0));
}

export async function newPkce(): Promise<{ verifier: string; challenge: string }> {
  const verifier = encodeBase64Url(crypto.getRandomValues(new Uint8Array(PKCE_VERIFIER_BYTES)));
  const challenge = encodeBase64Url(await crypto.subtle.digest("SHA-256", encoder.encode(verifier)));
  return { verifier, challenge };
}

export async function sealState(vaultKey: string, provider: string, state: unknown): Promise<string> {
  const key = await crypto.subtle.importKey("raw", decodeBase64Url(vaultKey), "AES-GCM", false, ["encrypt"]);
  const iv = crypto.getRandomValues(new Uint8Array(AES_GCM_IV_BYTES));
  const additionalData = encoder.encode(`oauth-state:${provider}`);
  const ciphertext = await crypto.subtle.encrypt({ name: "AES-GCM", iv, additionalData }, key, encoder.encode(JSON.stringify(state)));
  return `${encodeBase64Url(iv)}.${encodeBase64Url(ciphertext)}`;
}
