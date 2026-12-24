import type { ConsentDescription } from "@cloudflare/workers-oauth-provider";

const escape = (value: string) => value.replace(/[&<>"']/g, (char) => `&#${char.charCodeAt(0)};`);

export function consentPage(details: ConsentDescription, handle: string): string {
  const name = escape(details.clientName);
  const loopback = details.redirectIsLoopback ? "<p>This sends access to an app on your computer. Continue only if you just started from it.</p>" : "";
  return `<!doctype html>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Allow ${name}?</title>
<h1>Allow ${name} to use your Moneta calendar and to-dos?</h1>
<p>Access goes to <strong>${escape(details.redirectHost)}</strong>. This app named itself. Moneta has not checked the name.</p>
${loopback}
<form method="post">
  <input type="hidden" name="handle" value="${escape(handle)}">
  <button name="decision" value="approve">Allow</button>
  <button name="decision" value="deny">Cancel</button>
</form>`;
}
