# Modelos e protocolo do quadro — `board_object.dart` + `message.dart`

> Arquivos: `frontend/lib/models/board_object.dart` e
> `frontend/lib/core/protocol/message.dart`. Ver [[visao-geral]] e
> [[../conn-client/visao-geral|conn-client]] (decisão de arquitetura) e
> [[../conn-client/exclusao-mutua-lamport|exclusao-mutua-lamport]] (detalhe do Lamport).

## `board_object.dart` — representação de um objeto, sem Flutter

Propositalmente **sem `import 'package:flutter/...'`**, pra poder ser usado
tanto pelo cliente (que tem UI) quanto pelo Coordenador (que é o mesmo app,
mas a parte de rede/estado não devia depender de widgets):

```dart
enum FormaTipo { caneta, linha, circulo, quadrado, triangulo }

class PontoXY {
  const PontoXY(this.x, this.y);
  final double x;
  final double y;
}

class BoardObject {
  BoardObject({
    required this.id,
    required this.tipo,
    required this.pontos,
    required this.cor,
    this.corPreenchimento,
    this.donoId,
  });

  final String id;            // uuid gerado pelo cliente que criou
  final FormaTipo tipo;
  final List<PontoXY> pontos;
  int cor;                     // ARGB (Color.value no Flutter)
  int? corPreenchimento;       // só formas fechadas
  String? donoId;              // quem tem o lock, se houver
}
```

`cor`/`corPreenchimento` são `int` (ARGB), não `Color` do Flutter — é só um
inteiro, então atravessa o protocolo JSON sem conversão especial
(`Color.value` de um lado, `Color(valor)` do outro).

`donoId` existia pensando no desenho antigo (Coordenador arbitrando lock).
Com a decisão de exclusão mútua via Lamport (ver
[[../conn-client/exclusao-mutua-lamport|exclusao-mutua-lamport]]), esse
campo provavelmente vai sair do objeto persistido e virar só uma entrada na
tabela de locks local de cada cliente — ainda não foi removido, é uma
pendência de revisão quando `state/board_state.dart` for escrito.

## `message.dart` — protocolo cliente↔coordenador↔malha

Mesma convenção do `protocolo.py` do backend ([[../back/protocolo|protocolo]]):
JSON + `\n`, campo `"tipo"` faz o dispatch.

```dart
abstract class BoardMessage {
  const BoardMessage();
  String get tipo;
  Map<String, dynamic> toJson();
}

BoardMessage decodificarMensagem(String linha) { /* switch em json['tipo'] */ }
String codificarMensagem(BoardMessage msg) => '${jsonEncode(msg.toJson())}\n';
```

### Cliente → Coordenador (só entrada/saída, exige autoridade única)

- `EntrarMsg{ nome }`
- `SairMsg{}`

### Cliente → **todos os membros** (broadcast direto, sem Coordenador no meio)

- `DesenharMsg{ objeto: BoardObject }`
- `ColorirMsg{ objetoId, cor }`
- `PreencherMsg{ objetoId, cor }`
- `RemoverMsg{ objetoId }`
- `SelecionarMsg{ objetoId, clienteId, lamport }`
- `DesselecionarMsg{ objetoId, clienteId, lamport }`

Os dois últimos carregam o timestamp lógico de Lamport — ver
[[../conn-client/exclusao-mutua-lamport|exclusao-mutua-lamport]] pro porquê e
como funciona o desempate.

### Coordenador → Cliente(s)

- `SyncMsg{ membroId, objetos: [BoardObject], membros: [MembroInfo] }`
- `MembroEntrouMsg{ membro: MembroInfo }`
- `MembroSaiuMsg{ membroId }`

### Comuns

- `OkMsg{}` / `ErroMsg{ mensagem }`

### O que existia antes e foi removido

`SelecaoConcedidaMsg`/`SelecaoNegadaMsg` (o Coordenador decidindo quem ganha
um lock) e `ObjetoCriadoMsg`/`ObjetoAtualizadoMsg`/`ObjetoRemovidoMsg` (o
"evento" que o Coordenador mandava depois de aplicar uma ação recebida) —
ambos pares deixaram de existir quando o desenho virou broadcast direto:
não tem mais "pedido pro coordenador" vs. "evento pros outros", é a mesma
mensagem indo pra todo mundo de uma vez.
