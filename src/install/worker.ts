import icon from "../ui/MonetaApp/Assets.xcassets/AppIcon.appiconset/AppIcon.png";

type Build = { branch: string; change: string; version: string; bundle: string; size: number; builtAt: string };

export default {
  async fetch(request: Request, env: { BUILDS: KVNamespace }): Promise<Response> {
    const { origin, pathname } = new URL(request.url);
    const [token, file = ""] = pathname.slice(1).split("/");
    if (!token || !/^[\w-]{32,}$/.test(token)) return missing();

    const { value, metadata: build } = await env.BUILDS.getWithMetadata<Build>(`${token}/ipa`, "stream");
    if (!value || !build) return missing();
    if (file === "moneta.ipa") {
      return respond(value.pipeThrough(new FixedLengthStream(build.size)), "application/octet-stream");
    }
    await value.cancel();

    if (file === "") return respond(page(build, `${origin}/${token}`), "text/html; charset=utf-8");
    if (file === "manifest.plist") return respond(manifest(build, `${origin}/${token}`), "text/xml; charset=utf-8");
    if (file === "icon.png") return respond(icon, "image/png");
    return missing();
  },
};

const respond = (body: BodyInit, type: string) =>
  new Response(body, {
    headers: {
      "Content-Type": type,
      "Cache-Control": "no-store",
      "Referrer-Policy": "no-referrer",
      "X-Robots-Tag": "noindex, nofollow",
    },
  });

const missing = () => new Response("Not found", { status: 404 });

const escape = (text: string) => text.replace(/[&<>"']/g, (character) => `&#${character.charCodeAt(0)};`);

const manifest = (build: Build, base: string) => `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>items</key><array><dict>
<key>assets</key><array>
<dict><key>kind</key><string>software-package</string><key>url</key><string>${base}/moneta.ipa</string></dict>
<dict><key>kind</key><string>display-image</string><key>url</key><string>${base}/icon.png</string></dict>
</array>
<key>metadata</key><dict>
<key>bundle-identifier</key><string>${escape(build.bundle)}</string>
<key>bundle-version</key><string>${escape(build.version)}</string>
<key>kind</key><string>software</string>
<key>title</key><string>Moneta</string>
</dict></dict></array></dict></plist>`;

const page = (build: Build, base: string) => `<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>Install Moneta</title>
<link rel="apple-touch-icon" href="${base}/icon.png">
<style>
  :root { color-scheme: light dark; font: 17px/1.4 -apple-system, system-ui, sans-serif; }
  body { margin: 0; min-height: 100svh; display: grid; place-content: center; justify-items: center; padding: 24px; box-sizing: border-box; text-align: center; background: light-dark(#fff, #000); color: light-dark(#111, #f5f5f5); }
  img { width: 112px; height: 112px; border-radius: 25px; box-shadow: 0 8px 28px #0002; }
  h1 { font-size: 22px; line-height: 1.25; margin: 24px 0 6px; max-width: 20em; overflow-wrap: anywhere; }
  p { margin: 0; font-size: 15px; color: light-dark(#666, #a0a0a0); overflow-wrap: anywhere; }
  a { margin: 28px 0 16px; padding: 15px 56px; border-radius: 99px; background: light-dark(#111, #fff); color: light-dark(#fff, #111); font-weight: 600; text-decoration: none; }
  a:active { opacity: .7; }
</style>
<img src="${base}/icon.png" alt="">
<h1>${escape(build.change)}</h1>
<p>${escape(build.branch)}</p>
<p><time datetime="${escape(build.builtAt)}"></time></p>
<a href="itms-services://?action=download-manifest&amp;url=${encodeURIComponent(`${base}/manifest.plist`)}">Install</a>
<p id="status" role="status">Build ${escape(build.version)}</p>
<script>
  const time = document.querySelector("time");
  time.textContent = new Date(time.dateTime).toLocaleString([], { weekday: "short", hour: "numeric", minute: "2-digit", month: "short", day: "numeric" });
  document.querySelector("a").addEventListener("click", () => {
    document.querySelector("#status").textContent = "Tap Install in the alert, then go to your Home Screen.";
  });
</script>
</html>`;
