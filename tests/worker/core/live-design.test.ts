import { env } from "cloudflare:workers";
import { afterEach, beforeEach, expect, it } from "vitest";
import { signIn } from "../support/accounts";
import { send, userKeyOf } from "../support/http";
import { connectGreeted } from "../support/socket";

const SECRET = "D".repeat(43);

async function hashed(text: string): Promise<string> {
  const bytes = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text)));
  return Array.from(bytes, (byte) => byte.toString(16).padStart(2, "0")).join("");
}

let session: string;
let key: string;

beforeEach(async () => {
  session = await signIn();
  key = `${userKeyOf(session)}.${SECRET}`;
  env.DESIGN_KEY_HASH = await hashed(key);
});

afterEach(() => {
  delete env.DESIGN_KEY_HASH;
});

const change = (changes: unknown, bearer = key) => send("/v1/design", { method: "POST", headers: { authorization: `Bearer ${bearer}` }, body: JSON.stringify(changes) });

it("sends a change to the owner's open app at once and to nobody else", async () => {
  const app = await connectGreeted(session);
  const other = await signIn();
  const response = await change({ canvas: { dark: "#101012" }, Divider: 2 });
  expect(await response.json()).toEqual({ values: { canvas: { dark: "#101012" }, Divider: 2 }, openApps: 1 });

  const message = await app.next();
  expect(message).toMatchObject({ type: "records", records: [{ kind: "setting", id: "design.canvas" }, { kind: "setting", id: "design.Divider" }] });
  app.close();

  const theirs = await send("/v1/records?since=0", { headers: { authorization: `Bearer ${other}` } });
  expect(await theirs.json()).toMatchObject({ records: [] });
});

it("goes back to the built-in value and can change it again", async () => {
  await change({ canvas: "#FFFFFF", fade: 0.3 });
  expect(await (await change({ canvas: null })).json()).toMatchObject({ values: { fade: 0.3 } });
  expect(await (await change({ canvas: "#000000" })).json()).toMatchObject({ values: { canvas: "#000000", fade: 0.3 } });
});

it("refuses values that are not a color or a number, and changes none of them", async () => {
  for (const bad of [{ canvas: "red" }, { canvas: { light: "#12" } }, { fade: "1" }, { "a b": 1 }, { fade: 1, canvas: "#GGGGGG" }]) expect((await change(bad)).status).toBe(400);
  expect(await (await change({})).json()).toMatchObject({ values: {} });
});

it("refuses every other key, a session, and all keys when none is set up", async () => {
  const other = `${userKeyOf(await signIn())}.${SECRET}`;
  for (const wrong of ["", "nope", session, other, `${key.slice(0, -1)}E`]) expect((await change({ fade: 1 }, wrong)).status).toBe(401);
  delete env.DESIGN_KEY_HASH;
  expect((await change({ fade: 1 })).status).toBe(401);
});
