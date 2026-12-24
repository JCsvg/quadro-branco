import QRCode from "qrcode";
import { Journal, order, elect, visible } from "./model.js";
import { $, svg, shape, toolbar, download } from "./draw.js";
import { games } from "./games.js";
const uid = () =>
  Array.from(crypto.getRandomValues(new Uint32Array(3)), (x) =>
    x.toString(36),
  ).join("");
const room = /^[\w-]{1,40}$/.test(location.hash.slice(1))
  ? location.hash.slice(1)
  : uid();
history.replaceState(null, "", "#" + room);
const id = uid(),
  key = "quadro/" + room,
  relay = document.documentElement.dataset.host === "relay";
const board = new Journal(),
  lab = new Journal(),
  game = new Journal();
const settings = { kind: "pen", size: 4, color: "#000000" };
let mode = "board",
  book = board,
  panels = [],
  until = null,
  interval,
  hidden = false;
const names = ["Ana", "Beto", "Cris"];
let active = [0, 1, 2],
  leader = 0,
  epoch = 0,
  offline = false;
let name = localStorage.getItem("nome") || "Pessoa " + id.slice(-4);
$("name").value = name;
$("name").onchange = () => {
  name = $("name").value.trim().slice(0, 22) || name;
  localStorage.setItem("nome", name);
  open("board");
};
$("new").onclick = () => {
  location.hash = uid();
  location.reload();
};
window.onhashchange = () => location.reload();
$("invite").onclick = () => {
  $("url").value = location.href;
  $("scope").textContent = relay
    ? "Use o endereço da máquina na rede para conectar outros aparelhos ao servidor."
    : "Demo local. Abra o link em outra aba deste navegador. Para outros aparelhos, execute o servidor do projeto.";
  QRCode.toCanvas($("qr"), location.href);
  $("modal").showModal();
};
$("copy").onclick = async () => {
  try {
    await navigator.clipboard.writeText(location.href);
    $("copy").textContent = "Copiado";
  } catch {
    $("url").select();
  }
};
toolbar(settings);
const current = () => visible(book.list.slice(0, until ?? book.entries.size));
function paint(panel, items = current()) {
  panel.layer.replaceChildren(...items.map(shape));
}
function sync() {
  $("time").max = book.entries.size;
  $("time").value = until ?? book.entries.size;
  $("step").textContent = $("time").value + " / " + book.entries.size;
  for (const p of panels) paint(p);
  if (mode !== "game") {
    const total = book.entries.size;
    ring($("time").value, total ? $("time").value / total : 0);
  }
  if (mode === "board") activity();
}
function stop() {
  clearInterval(interval);
  $("play").textContent = "▷ Replay";
}
function live() {
  stop();
  until = null;
  sync();
}
$("live").onclick = live;
$("time").oninput = () => {
  stop();
  until = Number($("time").value);
  sync();
};
$("play").onclick = () => {
  if (until !== null && $("play").textContent === "Pausar") {
    stop();
    return;
  }
  if (until === null || until >= book.entries.size) until = 0;
  $("play").textContent = "Pausar";
  sync();
  interval = setInterval(() => {
    if (++until >= book.entries.size) live();
    else sync();
  }, 540);
};
$("save").onclick = () => download(current(), $("format").value);
const colors = ["#e4572e", "#7b4fd6", "#1f9e89", "#b98200", "#c2397a"];
let round = null,
  ticker;
function players(list) {
  $("players").replaceChildren(
    ...list.map(([who, note], i) => {
      const row = document.createElement("div"),
        avatar = document.createElement("u"),
        label = document.createElement("span"),
        detail = document.createElement("small");
      row.className = "j";
      avatar.style.background = colors[i % colors.length];
      avatar.textContent = (
        [...who.replace("Pessoa ", "")][0] || "?"
      ).toUpperCase();
      detail.textContent = note;
      label.append(who, detail);
      row.append("#" + (i + 1), avatar, label);
      return row;
    }),
  );
}
function ring(value, fraction) {
  $("ringn").textContent = value;
  $("ring").style.setProperty("--f", Math.round(fraction * 100) + "%");
}
function word(text, kind = "") {
  $("word").textContent = text;
  $("word").className = kind || (text.length > 24 ? "long" : "");
}
const actions = {
  pen: "desenhou à mão",
  line: "traçou uma linha",
  arrow: "traçou uma seta",
  rect: "desenhou uma caixa",
  circle: "desenhou uma elipse",
  text: "escreveu um texto",
  note: "colou uma nota",
  erase: "apagou um objeto",
  clear: "limpou o quadro",
};
// Quem já mexeu no quadro e o que foi feito, na ordem de Lamport.
function activity() {
  const counts = new Map([[name, 0]]);
  for (const e of board.list) counts.set(e.name, (counts.get(e.name) || 0) + 1);
  players(
    [...counts].map(([who, n]) => [
      who,
      (who === name ? "você, " : "") + n + (n === 1 ? " ação" : " ações"),
    ]),
  );
  $("chat").replaceChildren();
  for (const e of board.list.slice(-50)) say(e.name + " " + actions[e.kind]);
}
function say(text, ok) {
  const line = document.createElement("p");
  line.textContent = text;
  if (ok) line.className = "ok";
  $("chat").append(line);
  $("chat").scrollTop = $("chat").scrollHeight;
}
function view(state) {
  round = state;
  clearInterval(ticker);
  const { stage, mode: kind, turn, players: total } = state;
  const doing = {
    pass: "com o aparelho",
    draw: "desenhando",
    guess: "chutando",
    write: "escrevendo",
  }[stage];
  players(
    Array.from({ length: total }, (_, i) => [
      "Pessoa " + (i + 1),
      i < turn ? "já jogou" : i === turn && doing ? doing : "aguardando",
    ]),
  );
  const now = Math.min(turn + 1, total);
  $("turn").textContent =
    kind === 4 ? "Rodada única" : "Vez " + now + " de " + total;
  ring(now, now / total);
  if (stage === "draw")
    word(
      kind === 1 ? state.phrase : kind === 2 ? "Complete" : state.word,
      kind === 0 || kind === 3 || kind === 4 ? "spaced" : "",
    );
  else if (stage === "guess") {
    word(state.word.replace(/\p{L}/gu, "_"), "spaced");
    const tick = () => {
      const left = Math.max(
        1,
        60 - Math.floor((Date.now() - state.started) / 1000),
      );
      ring(left, left / 60);
    };
    tick();
    ticker = setInterval(tick, 500);
  } else if (stage === "end") word(kind === 1 ? "Álbum" : state.word);
  else word(stage === "write" ? "Escreva" : "Próxima pessoa");
}
const gamesUI = games({
  view,
  say,
  items: current,
  clear: () => {
    game.entries.clear();
    live();
  },
  cover: (value) => {
    hidden = value;
    $("boards").hidden = value;
  },
});
function store() {
  try {
    localStorage.setItem(key, JSON.stringify(board.list));
  } catch {
    $("tip").textContent = "Armazenamento cheio. Exporte uma cópia do quadro.";
  }
}
function cursor(panel, who, [x, y], label) {
  if (
    !panel ||
    typeof label !== "string" ||
    !Number.isFinite(x) ||
    !Number.isFinite(y)
  )
    return;
  const old = panel.cursors.get(who);
  old?.remove();
  const g = svg("g", {
    transform: "translate(" + x + " " + y + ")",
    fill: "#7a35a8",
    "pointer-events": "none",
  });
  g.append(
    svg("path", { d: "M0 0L5 22L10 13L21 9Z" }),
    svg("text", { x: 12, y: 29, "font-size": 17 }, label.slice(0, 22)),
  );
  panel.el.append(g);
  panel.cursors.set(who, g);
  setTimeout(() => {
    g.remove();
    if (panel.cursors.get(who) === g) panel.cursors.delete(who);
  }, 1200);
}
let socket, channel;
function send(data) {
  if (channel) channel.postMessage(data);
  if (socket?.readyState === 1) socket.send(JSON.stringify(data));
}
function receive(m) {
  if (!m) return;
  if (m.full) {
    $("tip").textContent = "Sala cheia. Exporte o quadro e crie outra sala.";
    return;
  }
  if (m.hello && channel) {
    for (const event of board.list) send({ event });
  }
  if (m.event && board.receive(m.event)) {
    store();
    if (mode === "board") sync();
  }
  if (mode === "board" && Array.isArray(m.cursor))
    cursor(panels[0], m.id, m.cursor, m.name);
}
for (const e of JSON.parse(localStorage.getItem(key) || "[]")) board.receive(e);
function connect() {
  if (!relay) {
    channel = new BroadcastChannel(key);
    channel.onmessage = (e) => receive(e.data);
    send({ hello: true });
    return;
  }
  socket = new WebSocket(
    (location.protocol === "https:" ? "wss" : "ws") +
      "://" +
      location.host +
      "/" +
      room,
  );
  socket.onopen = () => {
    offline = false;
    status();
    for (const event of board.list) send({ event });
  };
  socket.onmessage = (e) => receive(JSON.parse(e.data));
  socket.onclose = () => {
    offline = true;
    status();
    setTimeout(connect, 1800);
  };
}
function status() {
  $("status").textContent =
    mode === "board"
      ? (relay
          ? offline
            ? "Reconectando"
            : "Sala em rede"
          : "Sala entre abas") +
        " • " +
        room.slice(-6)
      : mode === "lab"
        ? "Experimento • 3 participantes"
        : "Multijogador local";
  if (mode !== "game") {
    $("turn").textContent =
      mode === "board" ? "Sala " + room.slice(-6) : "3 participantes";
    $("score").textContent = "";
  }
}
function event(kind, text, points, who) {
  return {
    ...settings,
    kind,
    text,
    points,
    name: who,
    id: uid(),
    t: book.clock + 1,
  };
}
function log(text) {
  const item = document.createElement("li");
  item.textContent = text;
  $("log").prepend(item);
  if ($("log").children.length > 30) $("log").lastChild.remove();
}
function commit(e, source = 0) {
  if (!book.receive(e, true)) return;
  stop();
  until = null;
  if (mode === "board") {
    store();
    send({ event: e });
  }
  if (mode !== "lab") {
    sync();
    return;
  }
  const batch = epoch;
  const entries = current();
  paint(panels[source], entries);
  $("time").max = book.entries.size;
  $("time").value = book.entries.size;
  ring(book.entries.size, 1);
  $("step").textContent = book.entries.size + " / " + book.entries.size;
  const delay = Number($("latency").value);
  log("T" + e.t + " · " + e.name + " enviou " + e.kind);
  setTimeout(() => {
    if (mode !== "lab" || epoch !== batch || until !== null) return;
    for (const panel of panels) if (panel !== panels[source]) paint(panel);
    lab.clock++;
    log("T" + lab.clock + " · Réplicas atualizadas");
  }, delay);
}
$("reset").onclick = () => {
  if (current().length) commit(event("clear", "", [[0, 0]], name));
};
$("back").onclick = () => {
  const last = current().at(-1);
  if (last) commit(event("erase", last.id, [[0, 0]], name));
};
function panel(label, i) {
  const box = document.createElement("article"),
    h = document.createElement("header"),
    strong = document.createElement("b"),
    detail = document.createElement("span");
  strong.textContent = label;
  detail.textContent =
    mode === "lab"
      ? active[i] === leader
        ? "★ Coordenação"
        : "Participante"
      : mode === "board"
        ? "● Você"
        : "Rodada local";
  h.append(strong, detail);
  const el = svg("svg", {
    viewBox: "0 0 900 500",
    "aria-label": "Área de desenho de " + label,
    role: "img",
  });
  const layer = svg("g"),
    preview = svg("g");
  el.append(layer, preview);
  box.append(h, el);
  $("boards").append(box);
  const p = { el, layer, cursors: new Map() };
  let stroke = null,
    last = 0;
  const point = (e) => {
    const a = new DOMPoint(e.clientX, e.clientY).matrixTransform(
      el.getScreenCTM().inverse(),
    );
    return [Math.round(a.x), Math.round(a.y)];
  };
  el.onpointerdown = (e) => {
    if (stroke || e.button !== 0 || (mode === "game" && !gamesUI.canDraw()))
      return;
    if (until !== null) live();
    const kind = settings.kind;
    let text = "";
    if (kind === "erase") {
      text = e.target.closest("[data-id]")?.dataset.id;
      if (!text) return;
    }
    if (kind === "note" || kind === "text") {
      text = prompt("Texto de até 64 caracteres")?.trim().slice(0, 64);
      if (!text) return;
    }
    stroke = event(kind, text, [point(e)], label);
    el.setPointerCapture(e.pointerId);
  };
  el.onpointermove = (e) => {
    const pos = point(e);
    if (Date.now() - last > 60) {
      last = Date.now();
      if (mode === "board") send({ cursor: pos, name, id });
      if (mode === "lab") cursor(panels[1 - i], i, pos, label);
    }
    if (!stroke || !el.hasPointerCapture(e.pointerId)) return;
    if (stroke.kind === "pen") {
      if (stroke.points.length < 2048) stroke.points.push(pos);
    } else stroke.points[1] = pos;
    preview.replaceChildren(shape(stroke));
  };
  el.onpointerup = (e) => {
    if (!stroke || !el.hasPointerCapture(e.pointerId)) return;
    stroke.t = book.clock + 1;
    commit(stroke, i);
    if (mode === "game" && gamesUI.mirror() && stroke.kind !== "erase")
      commit({
        ...stroke,
        id: uid(),
        t: book.clock + 1,
        points: stroke.points.map(([x, y]) => [900 - x, y]),
      });
    stroke = null;
    preview.replaceChildren();
  };
  el.onpointercancel = () => {
    stroke = null;
    preview.replaceChildren();
  };
  return p;
}
function graph() {
  const coords = [
    [48, 75],
    [160, 23],
    [272, 75],
  ];
  const g = $("graph");
  g.replaceChildren();
  for (const i of active)
    for (const j of active)
      if (i < j)
        g.append(
          svg("line", {
            x1: coords[i][0],
            y1: coords[i][1],
            x2: coords[j][0],
            y2: coords[j][1],
            stroke: "#1c1d21",
            "stroke-width": 2.5,
            "stroke-linecap": "round",
          }),
        );
  coords.forEach(([x, y], i) => {
    g.append(
      svg("circle", {
        cx: x,
        cy: y,
        r: 21,
        fill: active.includes(i)
          ? leader === i
            ? "#d2302c"
            : "#1c49c2"
          : "#9aa0a6",
      }),
      svg(
        "text",
        {
          x,
          y: y + 5,
          "text-anchor": "middle",
          fill: "white",
          "font-size": 12,
        },
        names[i],
      ),
    );
  });
}
function open(next) {
  epoch++;
  mode = next;
  status();
  book = { board, game, lab }[next];
  document
    .querySelectorAll("nav button")
    .forEach((b) => b.classList.toggle("active", b.dataset.mode === mode));
  clearInterval(ticker);
  document.body.className = next;
  $("title").textContent = {
    board: "Quadro compartilhado",
    game: "Jogos de desenho",
    lab: "Dois quadros, uma sala",
  }[next];
  word(
    next === "lab"
      ? "Ordem de Lamport"
      : next === "board"
        ? "Desenhe junto"
        : "",
  );
  $("sidetitle").textContent = {
    board: "Atividade",
    game: "Palpites",
    lab: "Eventos de Lamport",
  }[next];
  $("chat").hidden = next === "lab";
  $("log").hidden = next !== "lab";
  $("chat").replaceChildren();
  $("album").replaceChildren();
  for (const e of ["hint", "answer", "next"]) $(e).hidden = next !== "game";
  $("message").textContent = "";
  $("boards").replaceChildren();
  $("boards").hidden = false;
  $("games").hidden = mode !== "game";
  $("network").hidden = mode !== "lab";
  $("invite").hidden = mode !== "board";
  if (next === "lab")
    players(
      names.map((who, i) => [
        who,
        !active.includes(i)
          ? "desconectado"
          : i === leader
            ? "coordenação"
            : "participante",
      ]),
    );
  document.querySelector(".timeline").hidden = mode === "game";
  for (const b of ["reset", "back", "save", "format"])
    $(b).hidden = mode === "game";
  panels = (
    mode === "lab"
      ? active.slice(0, 2).map((i) => names[i])
      : [mode === "board" ? name : "Papel e tinta"]
  ).map(panel);
  $("tip").textContent = {
    board:
      "Escolha uma ferramenta e arraste. Para apagar, toque no objeto com a borracha. O PDF usa a opção Salvar como PDF da impressão.",
    lab: "A terceira pessoa participa da eleição. Teste um atraso e desenhe em qualquer uma das duas telas.",
    game: "Passe o aparelho entre os participantes. Esta rodada não altera o quadro compartilhado.",
  }[mode];
  if (mode === "game") gamesUI.start();
  if (mode === "lab") graph();
  live();
}
$("drop").onclick = () => {
  if (active.length === 3) {
    const old = leader;
    active = active.filter((x) => x !== old);
    leader = elect(active, old);
    $("drop").textContent = "Reconectar";
    $("result").textContent =
      names[old] +
      " saiu. " +
      names[leader] +
      " tem o maior ID ativo e assume a sala.";
  } else {
    active = [0, 1, 2];
    $("drop").textContent = "Desconectar líder";
    $("result").textContent =
      "Reconexão concluída. O histórico foi recuperado.";
  }
  log($("result").textContent);
  open("lab");
};
$("race").onclick = () => {
  const t = ++lab.clock;
  const requests = active
    .slice(0, 2)
    .map((i) => ({ id: String(i), t, name: names[i] }))
    .sort(order);
  $("result").textContent =
    requests
      .map((r) => r.name + " (T" + r.t + ", ID " + r.id + ")")
      .join(" × ") +
    ". Empate no relógio. " +
    requests[0].name +
    " seleciona pelo menor ID.";
  log("T" + t + " · Seleção de " + requests[0].name);
};
$("theme").onclick = () => {
  const root = document.documentElement;
  root.dataset.t = root.dataset.t === "dark" ? "light" : "dark";
};
$("latency").oninput = (e) => ($("ms").textContent = e.target.value + " ms");
for (const b of document.querySelectorAll("nav button"))
  b.onclick = () => open(b.dataset.mode);
open("board");
connect();
