import { escape } from "../auth/consent-page";
import { randomSecret } from "./crypto";

const STYLE = `
:root { color-scheme: light dark; --page: #fbfaf8; --ink: #1f1d2b; --soft: #77747f; --line: #1f1d2b14; --accent: #6f63d9; --wash: #6f63d91a; }
@media (prefers-color-scheme: dark) { :root { --page: #161519; --ink: #f3f1f6; --soft: #a09da8; --line: #ffffff1a; --accent: #a79ef5; --wash: #a79ef526; } }
* { box-sizing: border-box; }
body { margin: 0; background: var(--page); color: var(--ink); font: 400 16px/1.45 ui-rounded, -apple-system, system-ui, sans-serif; -webkit-text-size-adjust: 100%; }
main { max-width: 440px; margin: 0 auto; padding: max(40px, env(safe-area-inset-top)) 20px 64px; }
h1 { margin: 0; font-size: 28px; line-height: 1.2; letter-spacing: -.01em; overflow-wrap: anywhere; }
h2 { margin: 32px 0 10px; font-size: 14px; font-weight: 600; color: var(--soft); }
p { margin: 6px 0 0; color: var(--soft); overflow-wrap: anywhere; }
.times { display: grid; grid-template-columns: repeat(auto-fill, minmax(100px, 1fr)); gap: 8px; }
button, .button { min-height: 44px; padding: 0 16px; border: 0; border-radius: 22px; background: var(--wash); color: var(--accent); font: inherit; font-weight: 600; cursor: pointer; transition: transform .12s ease-out; touch-action: manipulation; }
button:active, .button:active { transform: scale(.97); }
button:focus-visible, .button:focus-visible, input:focus-visible, textarea:focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }
.main { width: 100%; min-height: 50px; border-radius: 25px; background: #6f63d9; color: #fff; }
.main:disabled { opacity: .5; }
.quiet { padding: 0; background: none; color: var(--soft); }
.button { display: inline-flex; align-items: center; justify-content: center; text-decoration: none; }
label { display: block; margin-top: 18px; font-size: 14px; font-weight: 600; color: var(--soft); }
input, textarea { width: 100%; margin-top: 6px; padding: 12px 14px; border: 1px solid var(--line); border-radius: 14px; background: none; color: inherit; font: inherit; }
textarea { min-height: 88px; resize: vertical; }
form .main { margin-top: 24px; }
.links { display: flex; flex-wrap: wrap; gap: 8px; margin-top: 28px; }
[hidden] { display: none !important; }
@media (prefers-reduced-motion: reduce) { * { transition: none !important; } }`;

export function page(title: string, body: string, status = 200, script = ""): Response {
  const nonce = randomSecret();
  const html = `<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="robots" content="noindex">
<title>${escape(title)}</title>
<style nonce="${nonce}">${STYLE}</style>
<main>${body}</main>
${script && `<script nonce="${nonce}">${script}</script>`}
</html>`;
  return new Response(html, {
    status,
    headers: {
      "content-type": "text/html; charset=utf-8",
      "cache-control": "no-store",
      "referrer-policy": "no-referrer",
      "x-content-type-options": "nosniff",
      "content-security-policy": `default-src 'none'; style-src 'nonce-${nonce}'; script-src 'nonce-${nonce}'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'`,
    },
  });
}
