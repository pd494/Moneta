import { encodeBase64Url } from "./base64url";

export interface ApnsCredentials {
  teamId: string;
  keyId: string;
  privateKey: string;
}

export const APNS_TOKEN_LIFETIME_MS = 50 * 60 * 1000;

const SIGNING = { name: "ECDSA", hash: "SHA-256" } as const;

export class ApnsAuth {
  private cached: { jwt: string; issuedAt: number } | undefined;

  constructor(
    private readonly credentials: ApnsCredentials,
    private readonly now: () => number,
  ) {}

  async token(): Promise<string> {
    const now = this.now();
    if (this.cached !== undefined && now - this.cached.issuedAt < APNS_TOKEN_LIFETIME_MS) return this.cached.jwt;
    const jwt = await this.sign(now);
    this.cached = { jwt, issuedAt: now };
    return jwt;
  }

  private async sign(now: number): Promise<string> {
    const { teamId, keyId, privateKey } = this.credentials;
    const header = encodePart({ alg: "ES256", kid: keyId });
    const claims = encodePart({ iss: teamId, iat: Math.floor(now / 1000) });
    const key = await importPrivateKey(privateKey);
    const signature = await crypto.subtle.sign(SIGNING, key, new TextEncoder().encode(`${header}.${claims}`));
    return `${header}.${claims}.${encodeBase64Url(signature)}`;
  }
}

function encodePart(part: Record<string, string | number>): string {
  return encodeBase64Url(new TextEncoder().encode(JSON.stringify(part)));
}

function importPrivateKey(pem: string): Promise<CryptoKey> {
  const body = pem.replace(/-----[A-Z ]+-----/g, "").replace(/\s+/g, "");
  const der = Uint8Array.from(atob(body), (char) => char.charCodeAt(0));
  return crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
}
