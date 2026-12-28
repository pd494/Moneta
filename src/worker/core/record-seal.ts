import { createCipheriv, createDecipheriv, hkdfSync, randomBytes } from "node:crypto";
import { decodeBase64Url } from "./crypto";
import type { RecordBody, RecordKind, UserKey } from "./protocol";

const CIPHER = "aes-256-gcm";
const KEY_BYTES = 32;
const IV_BYTES = 12;
const TAG_BYTES = 16;

type Place = { kind: RecordKind; id: string };

const associated = ({ kind, id }: Place) => Buffer.from(`${kind}:${id}`);

export class RecordSeal {
  private readonly key: Uint8Array;

  constructor({ vaultKey, userKey }: { vaultKey: string; userKey: UserKey }) {
    this.key = new Uint8Array(hkdfSync("sha256", decodeBase64Url(vaultKey), userKey, "records", KEY_BYTES));
  }

  seal(place: Place, body: RecordBody): string {
    const iv = randomBytes(IV_BYTES);
    const cipher = createCipheriv(CIPHER, this.key, iv).setAAD(associated(place));
    return Buffer.concat([iv, cipher.update(JSON.stringify(body), "utf8"), cipher.final(), cipher.getAuthTag()]).toString("base64");
  }

  open(place: Place, stored: string): RecordBody {
    if (stored.startsWith("{")) return JSON.parse(stored);
    const sealed = Buffer.from(stored, "base64");
    const decipher = createDecipheriv(CIPHER, this.key, sealed.subarray(0, IV_BYTES), { authTagLength: TAG_BYTES }).setAAD(associated(place)).setAuthTag(sealed.subarray(-TAG_BYTES));
    return JSON.parse(decipher.update(sealed.subarray(IV_BYTES, -TAG_BYTES), undefined, "utf8") + decipher.final("utf8"));
  }
}
