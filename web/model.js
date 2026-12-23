export function order(a, b) {
  return a.t - b.t || a.id.localeCompare(b.id);
}
export function elect(peers, previous) {
  return peers.includes(previous) ? previous : [...peers].sort().at(-1);
}
export const normalize = (s) =>
  s.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase().trim();
export const tools = [
  "pen",
  "line",
  "rect",
  "circle",
  "note",
  "text",
  "arrow",
  "erase",
  "clear",
];
export function valid(e) {
  return (
    e &&
    typeof e.id === "string" &&
    e.id.length <= 96 &&
    typeof e.name === "string" &&
    e.name.length <= 32 &&
    Number.isSafeInteger(e.t) &&
    e.t > 0 &&
    e.t < 1e12 &&
    tools.includes(e.kind) &&
    /^#[0-9a-f]{6}$/i.test(e.color) &&
    [2, 4, 8, 14].includes(e.size) &&
    typeof e.text === "string" &&
    e.text.length <= 96 &&
    Array.isArray(e.points) &&
    e.points.length > 0 &&
    e.points.length <= 2048 &&
    e.points.every(
      (p) =>
        Array.isArray(p) &&
        p.length === 2 &&
        p.every((x) => Number.isFinite(x) && Math.abs(x) < 2000),
    )
  );
}
export function visible(events) {
  const items = new Map();
  for (const e of events) {
    if (e.kind === "clear") items.clear();
    else if (e.kind === "erase") items.delete(e.text);
    else items.set(e.id, e);
  }
  return [...items.values()];
}
export class Journal {
  clock = 0;
  entries = new Map();
  receive(e, local = false) {
    if (!valid(e) || this.entries.has(e.id)) return false;
    this.clock = Math.max(this.clock, e.t) + (local ? 0 : 1);
    this.entries.set(e.id, e);
    return true;
  }
  get list() {
    return [...this.entries.values()].sort(order);
  }
}
