const { ASC_KEY_ID, ASC_ISSUER_ID, ASC_PRIVATE_KEY, IPHONE_UDID } = process.env as Record<string, string>;

const encode = (value: object) => Buffer.from(JSON.stringify(value)).toString("base64url");
const now = Math.floor(Date.now() / 1000);
const claims = `${encode({ alg: "ES256", kid: ASC_KEY_ID, typ: "JWT" })}.${encode({ iss: ASC_ISSUER_ID, iat: now, exp: now + 600, aud: "appstoreconnect-v1" })}`;
const key = await crypto.subtle.importKey(
  "pkcs8",
  Buffer.from(ASC_PRIVATE_KEY!.replace(/-----[^-]+-----|\s/g, ""), "base64"),
  { name: "ECDSA", namedCurve: "P-256" },
  false,
  ["sign"],
);
const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, Buffer.from(claims));

const devices = async (query: string, init?: { method: string; body: string }) => {
  const response = await fetch(`https://api.appstoreconnect.apple.com/v1/devices${query}`, {
    ...init,
    headers: {
      Authorization: `Bearer ${claims}.${Buffer.from(signature).toString("base64url")}`,
      "Content-Type": "application/json",
    },
  });
  if (!response.ok) throw new Error(`Apple refused the request with HTTP ${response.status}`);
  return (await response.json()) as { data: { attributes: { status: string } }[] };
};

const { data } = await devices(`?filter[udid]=${IPHONE_UDID}`);
if (data[0]) {
  console.log(`The iPhone is already registered: ${data[0].attributes.status}`);
} else {
  const attributes = { name: "iPhone", platform: "IOS", udid: IPHONE_UDID };
  await devices("", { method: "POST", body: JSON.stringify({ data: { type: "devices", attributes } }) });
  console.log("Registered the iPhone");
}
