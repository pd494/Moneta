import type { Seq, SocketMessage } from "./protocol";

const PING = "ping";
const PONG = "pong";
const POLICY_VIOLATION = 1008;

export class Sockets {
  constructor(private readonly state: DurableObjectState) {
    state.setWebSocketAutoResponse(new WebSocketRequestResponsePair(PING, PONG));
  }

  accept(seq: Seq): Response {
    const { 0: client, 1: server } = new WebSocketPair();
    this.state.acceptWebSocket(server);
    server.send(encode({ type: "hello", seq }));
    return new Response(null, { status: 101, webSocket: client });
  }

  hasOpen(): boolean {
    return this.state.getWebSockets().length > 0;
  }

  broadcast(message: SocketMessage): void {
    const payload = encode(message);
    for (const socket of this.state.getWebSockets()) {
      try {
        socket.send(payload);
      } catch {
        socket.close(POLICY_VIOLATION, "send failed");
      }
    }
  }

  rejectMessage(socket: WebSocket): void {
    socket.close(POLICY_VIOLATION, "clients send only pings");
  }
}

function encode(message: SocketMessage): string {
  return JSON.stringify(message);
}
