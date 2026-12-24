import { $, shape, svg } from "./draw.js";
import { normalize } from "./model.js";
const words = [
  "farol",
  "gato de botas de chuva",
  "pinguim",
  "castelo",
  "café",
  "polvo",
  "foguete",
  "árvore",
  "avião",
  "girassol",
  "pizza",
  "elefante",
  "dragão",
  "tartaruga",
  "ônibus",
  "violinista",
  "vulcão",
  "pipa",
  "cachoeira",
  "bicicleta",
];
export function games({ clear, items, cover, view, say }) {
  let stage = "",
    mode,
    players,
    turn,
    word,
    chain = [],
    points = 0,
    started;
  const show = () =>
    view({
      stage,
      mode,
      turn,
      players,
      word,
      phrase: mode === 1 ? chain.at(-1) : "",
      started,
    });
  const msg = (hint, label = "", input = "") => {
    $("hint").textContent = hint;
    $("next").textContent = label;
    $("next").hidden = !label;
    $("answer").hidden = !input;
    $("answer").placeholder = input;
    $("answer").value = "";
    $("message").textContent = "";
    show();
  };
  function finish(text) {
    stage = "end";
    cover(false);
    msg(text);
    for (const [i, value] of chain.entries()) {
      const fig = document.createElement("figure");
      fig.textContent = i + 1 + ". ";
      if (typeof value === "string") fig.append(value);
      else {
        const preview = svg("svg", { viewBox: "0 0 900 500" });
        preview.append(...value.map(shape));
        fig.append(preview);
      }
      $("album").append(fig);
    }
  }
  function pass() {
    cover(true);
    stage = "pass";
    msg(
      "Passe o aparelho para a pessoa " + (turn + 1) + " de " + players + ".",
      "Estou pronto",
    );
  }
  function start() {
    mode = $("game").selectedIndex;
    players = Math.max(
      2,
      Math.min(8, Math.trunc(Number($("count").value)) || 2),
    );
    turn = 0;
    chain = [];
    word = words[Math.floor(Math.random() * words.length)];
    $("album").replaceChildren();
    $("chat").replaceChildren();
    stage = "";
    started = undefined;
    clear();
    pass();
  }
  $("start").onclick = start;
  $("game").onchange = start;
  $("answer").onkeydown = (e) => {
    if (e.key === "Enter") $("next").click();
  };
  $("next").onclick = () => {
    if (stage === "pass") {
      if (mode === 1 && turn % 2 === 0) {
        stage = "write";
        cover(turn === 0);
        msg(
          turn
            ? "Descreva o desenho anterior."
            : "Escreva uma frase para a próxima pessoa desenhar.",
          "Entregar",
          "Frase",
        );
        return;
      }
      if ((mode === 0 || mode === 3) && turn > 0) {
        stage = "guess";
        cover(false);
        started = Date.now();
        msg("O que está desenhado?", "Adivinhar", "Seu palpite");
        return;
      }
      if (mode === 1) clear();
      stage = "draw";
      cover(false);
      msg(
        mode === 1
          ? "Desenhe: " + chain.at(-1)
          : mode === 2
            ? "Acrescente um detalhe ao desenho."
            : (mode === 3
                ? "Use somente uma linha contínua. "
                : mode === 4
                  ? "Desenhe em espelho. "
                  : "") +
              "Desenhe: " +
              word,
        "Entregar desenho",
      );
      return;
    }
    if (stage === "guess" || stage === "write") {
      const value = $("answer").value.trim();
      if (!value) return;
      if (stage === "guess") {
        if (normalize(value) !== normalize(word)) {
          say("Pessoa " + (turn + 1) + ": " + value);
          $("answer").value = "";
          $("message").textContent = "Tente outra vez.";
          return;
        }
        const gain = Math.max(
          1,
          60 - Math.floor((Date.now() - started) / 1000),
        );
        points += gain;
        $("score").textContent = points + " pontos";
        say("Pessoa " + (turn + 1) + ": " + value);
        say("Pessoa " + (turn + 1) + " acertou!", true);
        finish("Acertou! +" + gain + " pontos. A palavra era " + word + ".");
        return;
      }
      chain.push(value);
      say("Pessoa " + (turn + 1) + " escreveu a frase", true);
    } else if (stage === "draw") {
      if (!items().length) {
        $("message").textContent = "Faça um desenho primeiro.";
        return;
      }
      chain.push(items());
      say("Pessoa " + (turn + 1) + " entregou o desenho", true);
    }
    if (++turn === players || mode === 4)
      finish("Rodada concluída. Veja como ficou.");
    else pass();
  };
  return {
    start,
    canDraw: () => stage === "draw" && (mode !== 3 || items().length === 0),
    mirror: () => mode === 4,
    playing: () => stage !== "end",
  };
}
