const [url] = process.argv.slice(2);
if (url === undefined) {
  console.error("usage: bun socket.ts <ws-url>");
  process.exit(2);
}

const socket = new WebSocket(url);
socket.addEventListener("message", (event) => console.log(String(event.data)));
socket.addEventListener("error", () => {
  console.error("socket error");
  process.exit(1);
});
socket.addEventListener("close", () => process.exit(0));
