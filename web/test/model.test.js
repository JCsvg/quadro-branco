import { test } from "node:test";
import assert from "node:assert/strict";
import { Journal, visible, elect, normalize, valid } from "../model.js";
const stroke = {
  kind: "pen",
  color: "#20233d",
  name: "Ana",
  text: "",
  size: 2,
  t: 1,
  id: "aaa",
  points: [[10, 15]],
};
test("eventos em ordens diferentes convergem e duplicatas são ignoradas", () => {
  const a = new Journal(),
    b = new Journal();
  const events = [
    stroke,
    { ...stroke, id: "bbb" },
    { ...stroke, id: "ccc", kind: "erase", t: 2, text: "aaa" },
  ];
  events.forEach((e) => a.receive(e));
  events.reverse().forEach((e) => b.receive(e));
  assert.deepEqual(a.list, b.list);
  assert.equal(b.receive(stroke), false);
  assert.deepEqual(
    visible(b.list).map((e) => e.id),
    ["bbb"],
  );
  assert.equal(visible(b.list.slice(0, 2)).length, 2);
  assert.ok(b.clock > 2);
});
test("pacotes inválidos não entram no quadro", () => {
  for (const v of [
    null,
    {},
    { ...stroke, points: [[Infinity, 0]] },
    { ...stroke, color: "url(x)" },
    { ...stroke, kind: "script" },
  ])
    assert.equal(Boolean(valid(v)), false);
});
test("o retorno de um participante não retira a liderança do sucessor", () => {
  assert.equal(elect([1, 2], 0), 2);
  assert.equal(elect([0, 1, 2], 2), 2);
});
test("aceita palpites com ou sem acento", () =>
  assert.equal(normalize(" AVIÃO "), "aviao"));
