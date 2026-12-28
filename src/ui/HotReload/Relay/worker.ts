import { DurableObject } from "cloudflare:workers";
import { timingSafeEqual } from "node:crypto";

interface Env {
  RELAY: DurableObjectNamespace<Relay>;
  /** Only the Mac has this one. It may send. */
  MAC_TOKEN: string;
  /** Built into the app. It may only listen. */
  PHONE_TOKEN: string;
}

const CHUNK = 4 * 1024 * 1024;

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const { pathname } = new URL(request.url);
    // iOS downloads an install without headers, so the random build id in its path is the key.
    if (!pathname.startsWith("/install/")) {
      const token = pathname === "/phone" ? env.PHONE_TOKEN : env.MAC_TOKEN;
      const given = new TextEncoder().encode(request.headers.get("Authorization") ?? "");
      const wanted = new TextEncoder().encode(`Bearer ${token}`);
      if (!token || given.length !== wanted.length || !timingSafeEqual(given, wanted)) return new Response(null, { status: 404 });
    }
    return env.RELAY.getByName("moneta").fetch(request);
  },
};

/** Passes messages from the Mac to the phone, and the phone's answers back. The Mac signs its messages and the app checks them, so nobody can slip in code here. */
export class Relay extends DurableObject<Env> {
  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    ctx.storage.sql.exec("CREATE TABLE IF NOT EXISTS chunk (name TEXT, part INTEGER, bytes BLOB, PRIMARY KEY (name, part))");
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("ping", "pong"));
  }

  override async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);
    const build = this.ctx.storage.kv.get<string>("build");
    switch (`${request.method} ${url.pathname}`) {
      case "GET /mac":
        return this.accept("mac");
      case "GET /phone":
        return this.accept("phone", Number(url.searchParams.get("seq")), url.searchParams.get("build"));
      case "POST /build":
        this.ctx.storage.sql.exec("DELETE FROM chunk");
        this.ctx.storage.kv.put("build", url.searchParams.get("build")!);
        this.ctx.storage.kv.put("seq", 0);
        return new Response();
      case "POST /step":
        this.send("phone", await request.arrayBuffer());
        return Response.json({ phones: this.ctx.getWebSockets("phone").length });
      case "POST /all":
        this.store("all", await request.arrayBuffer());
        this.ctx.storage.kv.put("seq", Number(url.searchParams.get("seq")));
        return new Response();
      case "POST /app":
        this.store("app", await request.arrayBuffer());
        return new Response();
      case `GET /install/${build}/manifest.plist`:
        return new Response(manifest(`${url.origin}/install/${build}/app.ipa`, url.searchParams.get("bundle") ?? ""), { headers: { "Content-Type": "text/xml" } });
      case `GET /install/${build}/app.ipa`:
        return new Response(this.load("app"), { headers: { "Content-Type": "application/octet-stream" } });
      default:
        return new Response(null, { status: 404 });
    }
  }

  override webSocketMessage(socket: WebSocket, message: string | ArrayBuffer): void {
    this.send(this.ctx.getTags(socket)[0] === "phone" ? "mac" : "phone", message);
  }

  override webSocketClose(socket: WebSocket): void {
    this.announce(socket);
  }

  override webSocketError(socket: WebSocket): void {
    this.announce(socket);
  }

  private accept(who: "mac" | "phone", seq = 0, build: string | null = null): Response {
    const { 0: client, 1: server } = new WebSocketPair();
    this.ctx.acceptWebSocket(server, [who]);
    if (who === "phone" && build === this.ctx.storage.kv.get("build")) {
      // It is installed, so the download can go.
      this.ctx.storage.sql.exec("DELETE FROM chunk WHERE name = 'app'");
      if (seq < (this.ctx.storage.kv.get<number>("seq") ?? 0)) server.send(this.load("all"));
    }
    this.announce();
    return new Response(null, { status: 101, webSocket: client });
  }

  /** The Mac checks for new commits often only while a phone is listening. */
  private announce(closed?: WebSocket): void {
    const phones = this.ctx.getWebSockets("phone").filter((socket) => socket !== closed).length;
    this.send("mac", JSON.stringify({ phones }));
  }

  private send(who: "mac" | "phone", message: string | ArrayBuffer): void {
    for (const socket of this.ctx.getWebSockets(who)) {
      try {
        socket.send(message);
      } catch {
        // It is closing, and gets what it missed when it connects again.
      }
    }
  }

  private store(name: string, bytes: ArrayBuffer): void {
    this.ctx.storage.transactionSync(() => {
      this.ctx.storage.sql.exec("DELETE FROM chunk WHERE name = ?", name);
      for (let part = 0; part * CHUNK < bytes.byteLength; part++) {
        this.ctx.storage.sql.exec("INSERT INTO chunk VALUES (?, ?, ?)", name, part, bytes.slice(part * CHUNK, (part + 1) * CHUNK));
      }
    });
  }

  private load(name: string): ArrayBuffer {
    const parts = this.ctx.storage.sql.exec<{ bytes: ArrayBuffer }>("SELECT bytes FROM chunk WHERE name = ? ORDER BY part", name).toArray();
    const all = new Uint8Array(parts.reduce((size, { bytes }) => size + bytes.byteLength, 0));
    let offset = 0;
    for (const { bytes } of parts) {
      all.set(new Uint8Array(bytes), offset);
      offset += bytes.byteLength;
    }
    return all.buffer;
  }
}

const manifest = (ipa: string, bundle: string) => `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>items</key><array><dict>
<key>assets</key><array><dict><key>kind</key><string>software-package</string><key>url</key><string>${ipa}</string></dict></array>
<key>metadata</key><dict><key>bundle-identifier</key><string>${bundle.replace(/[^\w.-]/g, "")}</string><key>bundle-version</key><string>1.0</string><key>kind</key><string>software</string><key>title</key><string>Moneta Dev</string></dict>
</dict></array></dict></plist>
`;
