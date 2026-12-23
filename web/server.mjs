import { WebSocketServer } from "ws";
import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import { valid } from "./model.js";
const server = createServer(async (req, res) => {
  const path = new URL(req.url, "http://localhost").pathname;
  const mime = {
    "/": "text/html",
    "/app.js": "text/javascript",
    "/style.css": "text/css",
  }[path];
  if (!mime) {
    res.writeHead(404);
    res.end();
    return;
  }
  const body = await readFile(
    "dist" + (path === "/" ? "/index.html" : path),
    "utf8",
  );
  res.writeHead(200, { "Content-Type": mime + "; charset=utf-8" });
  res.end(
    path === "/"
      ? body.replace('data-host="local"', 'data-host="relay"')
      : body,
  );
});
const rooms = new Map();
const wss = new WebSocketServer({ server, maxPayload: 65536 });
wss.on("connection", (socket, req) => {
  const id = req.url.slice(1);
  if (
    !/^[a-z0-9_-]{1,40}$/i.test(id) ||
    req.headers.origin?.split("://")[1] !== req.headers.host
  ) {
    socket.close();
    return;
  }
  const room = rooms.get(id) ?? { events: new Map(), peers: new Set() };
  rooms.set(id, room);
  clearTimeout(room.expiry);
  room.peers.add(socket);
  for (const event of room.events.values())
    socket.send(JSON.stringify({ event }));
  socket.on("message", (data) => {
    let message;
    try {
      message = JSON.parse(data);
    } catch {
      return;
    }
    if (message?.event) {
      const e = message.event;
      if (!valid(e) || room.events.has(e.id)) return;
      if (room.events.size >= 3000) {
        socket.send(JSON.stringify({ full: true }));
        return;
      }
      room.events.set(e.id, e);
    } else if (!(message?.cursor || message?.hello) || data.length > 512)
      return;
    for (const peer of room.peers)
      if (peer !== socket && peer.readyState === 1) peer.send(data.toString());
  });
  socket.on("error", () => socket.terminate());
  socket.on("close", () => {
    room.peers.delete(socket);
    if (!room.peers.size)
      room.expiry = setTimeout(() => rooms.delete(id), 1800000).unref();
  });
});
server.listen(
  Number(process.env.PORT || 4177),
  process.env.HOST || "127.0.0.1",
  () => console.log("Quadro em", server.address()),
);
