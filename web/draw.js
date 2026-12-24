export const $ = (id) => document.getElementById(id);
export function svg(tag, attributes = {}, text) {
  const node = document.createElementNS("http://www.w3.org/2000/svg", tag);
  for (const [k, v] of Object.entries(attributes)) node.setAttribute(k, v);
  if (text !== undefined) node.textContent = text;
  return node;
}
export function shape({ kind, points, color, size, text, id }) {
  const [x, y] = points[0],
    [a, b] = points.at(-1);
  const g = svg("g", {
    "data-id": id,
    stroke: color,
    "stroke-width": size,
    "stroke-linecap": "round",
    "stroke-linejoin": "round",
    fill: "none",
  });
  if (kind === "pen")
    g.append(
      svg("polyline", {
        points: points.length === 1 ? [points[0], [x + 0.01, y]] : points,
      }),
    );
  if (kind === "line" || kind === "arrow") {
    g.append(svg("line", { x1: x, y1: y, x2: a, y2: b }));
    if (kind === "arrow")
      g.append(
        svg("path", {
          d: "M-14 -8 L0 0 L-14 8",
          transform:
            "translate(" +
            a +
            " " +
            b +
            ") rotate(" +
            (Math.atan2(b - y, a - x) * 180) / Math.PI +
            ")",
        }),
      );
  }
  if (kind === "rect")
    g.append(
      svg("rect", {
        x: Math.min(x, a),
        y: Math.min(y, b),
        width: Math.abs(x - a),
        height: Math.abs(y - b),
        rx: 8,
      }),
    );
  if (kind === "circle")
    g.append(
      svg("ellipse", {
        cx: (a + x) / 2,
        cy: (b + y) / 2,
        rx: Math.abs(a - x) / 2,
        ry: Math.abs(b - y) / 2,
      }),
    );
  if (kind === "note")
    g.append(
      svg("rect", {
        x: x - 10,
        y: y - 26,
        width: 172,
        height: 100,
        fill: "#ffe45c",
        stroke: "none",
        rx: 5,
      }),
    );
  if (kind === "note" || kind === "text")
    for (const [i, s] of (text.match(/.{1,16}/gu) || []).entries())
      g.append(
        svg(
          "text",
          {
            x,
            y: y + i * 20,
            fill: kind === "note" ? "#332b39" : color,
            stroke: "none",
            "font-size": 17,
          },
          s,
        ),
      );
  return g;
}
export function download(nodes, format) {
  if (format === "PDF") return window.print();
  const doc = svg("svg", { width: 900, height: 500, viewBox: "0 0 900 500" });
  doc.append(
    svg("rect", { width: 900, height: 500, fill: "white" }),
    ...nodes.map(shape),
  );
  const link = document.createElement("a");
  link.download = "quadro." + format.toLowerCase();
  const url = URL.createObjectURL(
    new Blob([new XMLSerializer().serializeToString(doc)], {
      type: "image/svg+xml",
    }),
  );
  if (format === "SVG") {
    link.href = url;
    link.click();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
    return;
  }
  const img = new Image();
  img.onload = () => {
    const canvas = document.createElement("canvas");
    canvas.width = 1800;
    canvas.height = 1000;
    canvas.getContext("2d").drawImage(img, 0, 0, 1800, 1000);
    link.href = canvas.toDataURL();
    link.click();
    URL.revokeObjectURL(url);
  };
  img.src = url;
}
export function toolbar(settings) {
  const icons = [
    ["pen", "Lápis", "M4 20l5-1L21 7l-4-4L5 15zM14 6l4 4"],
    ["line", "Linha", "M4 20L20 4"],
    ["arrow", "Seta", "M4 20L20 4M10 4h10v10"],
    ["rect", "Caixa", "M3 4h18v16H3z"],
    ["circle", "Elipse", "M3 12a9 8 0 1 0 18 0a9 8 0 1 0 -18 0"],
    ["text", "Texto", "M4 6V4h16v2M12 4v16m-4 0h8"],
    ["note", "Nota", "M3 3h18v12l-6 6H3zM15 21v-6h6"],
    ["erase", "Borracha", "M3 14L14 3l7 7-10 10H9zM8 9l8 8M10 20h11"],
  ];
  function button(key, value, label, parent = "tools") {
    const el = document.createElement("button");
    el.title = label;
    el.setAttribute("aria-label", label);
    el.dataset.key = key;
    el.ariaPressed = String(settings[key] === value);
    el.onclick = () => {
      settings[key] = value;
      for (const b of $(parent).querySelectorAll("button"))
        b.ariaPressed = String(el === b);
    };
    $(parent).append(el);
    return el;
  }
  for (const [id, name, d] of icons) {
    const b = button("kind", id, name);
    const icon = svg("svg", {
      viewBox: "0 0 24 24",
      stroke: "currentColor",
      "stroke-width": 2,
      fill: "none",
    });
    icon.append(svg("path", { d }));
    const span = document.createElement("span");
    span.textContent = name;
    b.append(icon, span);
  }
  const size = $("size");
  for (const n of [2, 4, 8, 14])
    size.add(new Option(n + " px", n, false, n === settings.size));
  size.onchange = () => (settings.size = Number(size.value));
  for (const [color, name] of Object.entries({
    "#000000": "Preto",
    "#ffffff": "Branco",
    "#888888": "Cinza",
    "#ee3333": "Vermelho",
    "#ff8800": "Laranja",
    "#ffdd00": "Amarelo",
    "#33aa33": "Verde",
    "#00aaee": "Azul-claro",
    "#2244cc": "Azul",
    "#8822cc": "Roxo",
    "#ee66aa": "Rosa",
    "#885522": "Marrom",
    "#555555": "Cinza-escuro",
    "#bbbbbb": "Cinza-claro",
    "#770000": "Vinho",
    "#006644": "Verde-escuro",
  }))
    button("color", color, name, "colors").style.setProperty("--c", color);
}
