# Canvas de desenho — `draing_canvas.dart`

> Arquivo: `frontend/lib/screens/board/widgets/draing_canvas.dart`. Ver
> [[visao-geral]] pro resto do frontend e [[../conn-client/exclusao-mutua-lamport|exclusao-mutua-lamport]]
> pro detalhe do desempate de seleção. **Atualizado em 2026-06-26: ligado de
> verdade ao [[../conn-client/visao-geral|BoardState]]** — o modelo `Stroke`
> local que existia antes foi removido; o canvas desenha direto a partir de
> `BoardObject`s.

## Ferramentas

```dart
enum DrawTool { selecionar, pen, line, circle, square, triangle }

const kFormasFechadas = {DrawTool.square, DrawTool.circle, DrawTool.triangle};

FormaTipo? _formaDe(DrawTool tool) { /* mapeia pra FormaTipo, exceto selecionar */ }
```

`selecionar` (mãozinha) é a ferramenta **padrão** ao abrir o quadro e é a
única sem `FormaTipo` correspondente (não cria objeto, só seleciona um
existente). As outras mapeiam 1:1 pro enum `FormaTipo` de
`models/board_object.dart` (caneta/linha/circulo/quadrado/triangulo) — ver
[[protocolo-modelos]].

## Desenhar: preview local + commit no `BoardState`

`DrawingCanvasState` mantém só `_emAndamento` (um `BoardObject` temporário,
local, enquanto o dedo/mouse está arrastando):

```dart
void _onPanStart(DragStartDetails details) {
  final forma = _formaDe(widget.tool);
  if (forma == null) return; // selecionar não cria objeto

  setState(() {
    _emAndamento = BoardObject(
      id: const Uuid().v4(),
      tipo: forma,
      pontos: [PontoXY(ponto.dx, ponto.dy), PontoXY(ponto.dx, ponto.dy)],
      cor: widget.color.toARGB32(),
    );
  });
}

void _onPanEnd(DragEndDetails details) {
  final objeto = _emAndamento;
  _emAndamento = null;
  if (objeto == null) return;
  widget.boardState.desenharLocal(objeto); // só aqui broadcasta de verdade
}
```

Só ao **soltar** o gesto é que o objeto entra no `BoardState` (e é
broadcastado) — durante o arraste, é puramente local pra não broadcastar a
cada pixel de movimento. O `build()` concatena `boardState.objetos` (o que
veio da rede + meus próprios já confirmados) com `_emAndamento` (meu preview
em andamento) pra desenhar tudo junto.

## Seleção (hit-test sobre `BoardObject`)

```dart
bool _hitTest(BoardObject objeto, Offset ponto) {
  final pontos = objeto.pontos.map((p) => Offset(p.x, p.y)).toList();
  switch (objeto.tipo) {
    case FormaTipo.caneta:
      return pontos.any((p) => (p - ponto).distance < 14);
    case FormaTipo.linha:
      return _distanciaSegmento(ponto, pontos[0], pontos[1]) < 14;
    case FormaTipo.quadrado:
    case FormaTipo.circulo:
    case FormaTipo.triangulo:
      return Rect.fromPoints(pontos[0], pontos[1]).inflate(8).contains(ponto);
  }
}
```

Mesma lógica de antes (distância pra caneta/linha, bounding box pra formas
fechadas), só que lendo de `PontoXY` (rede) em vez de `Offset` (UI) — a
conversão é trivial (`Offset(p.x, p.y)`).

```dart
void _selecionarNoPonto(Offset ponto) {
  // ...acha o objeto sob o ponto em widget.boardState.objetos.reversed...

  if (widget.boardState.estaTravado(encontrado.id) &&
      !widget.boardState.souDonoDe(encontrado.id)) {
    return; // já travado por outro membro — nem tenta.
  }

  final conseguiu = widget.boardState.selecionarLocal(encontrado.id);
  if (conseguiu) {
    setState(() => _meuSelecionadoId = encontrado.id);
    widget.onSelecaoMudou?.call(true);
  }
}
```

`_meuSelecionadoId` é só bookkeeping local ("qual desses é o que EU
selecionei", pra saber o que os botões de ação devem afetar) — a
**autoridade** sobre quem tem o lock é a tabela `_locks` dentro do
`BoardState` (compartilhada e reconciliada via Lamport, ver
[[../conn-client/exclusao-mutua-lamport|exclusao-mutua-lamport]]).
`widget.boardState.selecionarLocal()` devolve `false` se alguém already
tiver o lock — nesse caso a seleção simplesmente não acontece.

## Ações sobre o objeto selecionado

```dart
void removerSelecionado() {
  final id = _meuSelecionadoId;
  if (id == null) return;
  widget.boardState.removerLocal(id);
  _meuSelecionadoId = null;
  widget.onSelecaoMudou?.call(false);
}

void colorirSelecionado(Color cor) {
  final id = _meuSelecionadoId;
  if (id == null) return;
  widget.boardState.colorirLocal(id, cor.toARGB32());
}

void preencherSelecionado(Color cor) {
  final id = _meuSelecionadoId;
  if (id == null) return;
  final objeto = widget.boardState.objeto(id);
  if (objeto == null || !_formaFechada(objeto.tipo)) return;
  widget.boardState.preencherLocal(id, cor.toARGB32());
}
```

Cada uma delas já checa internamente, dentro do `BoardState`
(`souDonoDe`), que só quem tem o lock pode agir — ver
[[../conn-client/visao-geral|conn-client]].

`board_screen.dart` chama `limparSelecao()` sempre que o usuário troca de
ferramenta de desenho (manda `desselecionarLocal` de verdade, não só limpa
visualmente) e desabilita os botões de remover/colorir/preencher via
`widget.onSelecaoMudou`.

## Reagindo a mudanças vindas da rede

```dart
@override
void initState() {
  super.initState();
  widget.boardState.addListener(_aoMudarEstadoCompartilhado);
}

void _aoMudarEstadoCompartilhado() => setState(() {});
```

Como `BoardState` é um `ChangeNotifier`, qualquer mensagem recebida de outro
membro (`receber()`) chama `notifyListeners()`, e o canvas simplesmente
redesenha tudo — não tem diffing nem nada elaborado, o painter sempre
itera `boardState.objetos` do zero (aceitável pro volume de objetos de um
quadro colaborativo de uso normal).

## Status: testado de ponta a ponta

`test/sincronizacao_quadro_test.dart` valida, com sockets reais (sem mock):
desenho do Coordenador chega no membro, desenho do membro chega no
Coordenador, seleção+cor do membro reflete pro Coordenador, e uma segunda
tentativa de seleção do mesmo objeto (pelo Coordenador) é negada
corretamente. Dois bugs foram achados e corrigidos nessa validação — ver
`.obsidian/conn-client/pendencias.md` itens 4 e 5.
