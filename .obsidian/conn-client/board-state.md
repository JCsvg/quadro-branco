# `state/board_state.dart` — o estado compartilhado do quadro

> Arquivo: `frontend/lib/state/board_state.dart`. É a peça **central** de
> todo o resto — `draing_canvas.dart`, `coordinator_server.dart` e
> `coordnator_client.dart` todos leem e escrevem nele. Ver [[visao-geral]],
> [[exclusao-mutua-lamport]] (o algoritmo por trás de `_locks`),
> [[coordinator-server]], [[coordnator-client]].

## O que ele guarda

```dart
class BoardState extends ChangeNotifier {
  BoardState({required this.meuClienteId});

  final String meuClienteId;
  final LamportClock relogio = LamportClock();

  final Map<String, BoardObject> _objetos = {};
  final Map<String, LockInfo> _locks = {};

  void Function(BoardMessage mensagem)? onEnviar;
  ...
}
```

Três coisas: o **conteúdo** do quadro (`_objetos`, um `Map<id, BoardObject>`
— mapa em vez de lista pra busca/atualização O(1) por id, já que praticamente
toda operação é "ache o objeto com esse id"), a **tabela de locks**
(`_locks`, quem está selecionando o quê — ver [[exclusao-mutua-lamport]]) e
o **relógio de Lamport** próprio desse cliente.

## `onEnviar` — o ponto de inversão de dependência

```dart
void Function(BoardMessage mensagem)? onEnviar;
void _enviar(BoardMessage mensagem) => onEnviar?.call(mensagem);
```

Esse é o detalhe de design mais importante do arquivo: `BoardState` **não
sabe nada sobre sockets**. Ele decide *o que* mandar (uma `DesenharMsg`,
uma `SelecionarMsg`, etc.) mas não sabe *como* — quem injeta o "como" é a
camada de rede:

- `CoordinatorServer.iniciar()` faz `boardState.onEnviar = _enviarParaTodosOsMembros;`
- `CoordnatorClient._conectarComoMembro()` faz `boardState.onEnviar = _enviarParaTodos;`

Isso é o que permite o **mesmo** `BoardState`/`draing_canvas.dart` funcionar
tanto no nó Coordenador quanto num membro comum — a UI/lógica de desenho
não muda nada, só troca o que a mensagem faz depois de criada. É também o
que permite testar `BoardState` sozinho sem precisar de socket nenhum (ver
os testes em `test/sincronizacao_quadro_test.dart`, que só usam instâncias
reais de `CoordinatorServer`/`CoordnatorClient` quando querem testar a
malha — vários outros testes poderiam, em teoria, testar `BoardState` com
um `onEnviar` fake que só guarda mensagens numa lista, embora hoje os
testes existentes já vão direto pra rede real).

## Getters — leitura sem mutação

```dart
List<BoardObject> get objetos => _objetos.values.toList(growable: false);
BoardObject? objeto(String objetoId) => _objetos[objetoId];
String? donoDe(String objetoId) => _locks[objetoId]?.donoId;
bool estaTravado(String objetoId) => _locks.containsKey(objetoId);
bool souDonoDe(String objetoId) => donoDe(objetoId) == meuClienteId;
```

`objetos` devolve uma **cópia** da lista (`.toList()`) — quem chama não
pode acidentalmente mutar `_objetos` por fora (ex: fazer
`boardState.objetos.add(...)` não teria efeito nenhum no estado real,
porque seria numa lista descartável). `growable: false` é só uma
micro-otimização (a lista não vai crescer depois de criada, então o Dart
não precisa reservar espaço extra).

`souDonoDe` é o **guarda de toda ação destrutiva/de edição** — todo método
`colorirLocal`/`preencherLocal`/`removerLocal`/`desselecionarLocal` começa
com `if (!souDonoDe(objetoId)) return;`. Sem ter selecionado o objeto
primeiro (e ganho o lock), nenhuma dessas ações faz efeito — é assim que a
exclusão mútua é **aplicada**, não só decidida (a decisão de quem ganha
está em `_reconciliarSelecao`, ver abaixo; a aplicação é aqui).

## Ações locais — o que acontece quando *você* faz algo na UI

Todo método "Local" segue o mesmo padrão de três passos: **aplica** no
próprio estado, **monta e manda** a mensagem de rede correspondente, **avisa**
a UI (`notifyListeners()`):

```dart
void desenharLocal(BoardObject objeto) {
  _objetos[objeto.id] = objeto;
  _enviar(DesenharMsg(objeto: objeto));
  notifyListeners();
}
```

Note que a UI (o `CustomPainter` em `draing_canvas.dart`) já vê o objeto
desenhado **antes** de qualquer round-trip de rede — é só `_objetos[id] =
objeto` local, síncrono. A mensagem de rede é só pra propagar pros outros;
quem desenhou não espera confirmação de ninguém. Isso é o que dá a
sensação de "resposta instantânea" ao desenhar, mesmo numa rede lenta —
só os *outros* peers veem o traço com o delay de rede, não quem desenhou.

```dart
bool selecionarLocal(String objetoId) {
  if (estaTravado(objetoId)) return false;

  final lamport = relogio.tick();
  _locks[objetoId] = LockInfo(donoId: meuClienteId, lamport: lamport);
  _enviar(SelecionarMsg(objetoId: objetoId, clienteId: meuClienteId, lamport: lamport));
  notifyListeners();
  return true;
}
```

Devolve `bool` (diferente dos outros, que são `void`) — é o único método
que pode **falhar visivelmente pra quem chamou**: se já tiver dono,
devolve `false` sem fazer nada (nem manda mensagem, nem chama
`notifyListeners`). `draing_canvas.dart` usa esse retorno pra decidir se
marca aquele objeto como "selecionado por mim" no estado local do widget.

`relogio.tick()` é chamado **antes** de gravar o lock — o valor do tick é
o que vai tanto na tabela local (`_locks[objetoId] = LockInfo(...)`) quanto
na mensagem de rede (`SelecionarMsg(..., lamport: lamport)`). Os dois
*precisam* ser o mesmo valor: se a tabela local guardasse um lamport
diferente do que foi mandado pra rede, esse próprio cliente discordaria de
si mesmo sobre quando fez a seleção.

```dart
void desselecionarLocal(String objetoId) {
  if (!souDonoDe(objetoId)) return;
  final lamport = relogio.tick();
  _locks.remove(objetoId);
  _enviar(DesselecionarMsg(...));
  notifyListeners();
}
```

Note que `desselecionarLocal` também faz `relogio.tick()` — mesmo sendo
uma "remoção", ainda é um evento que precisa de um timestamp lógico, pelo
mesmo motivo (outros peers recebendo isso vão chamar `relogio.observar()`
com esse valor).

## `liberarLocksDe` — limpeza ao alguém sair da sala

```dart
void liberarLocksDe(String donoId) {
  final travados = _locks.entries
      .where((e) => e.value.donoId == donoId)
      .map((e) => e.key)
      .toList();
  if (travados.isEmpty) return;

  for (final objetoId in travados) {
    _locks.remove(objetoId);
  }
  notifyListeners();
}
```

Esse método **não** é chamado a partir de uma mensagem de rede dedicada —
é chamado diretamente por `CoordinatorServer._removerMembro` e por
`CoordnatorClient` (ao receber `MembroSaiuMsg`, e na queda do próprio
Coordenador) como parte de processar um evento de membresia que já chega
por outro caminho. Foi adicionado depois de um bug relatado pelo usuário
("seleciono um objeto e saio da sala, ele continua selecionado pra
sempre") — ver [[exclusao-mutua-lamport]] pro relato completo. Antes
disso, **não existia limpeza nenhuma** de lock ao alguém sair — era um
buraco real na lógica original.

## `receber` — o dispatcher de mensagens da rede

```dart
void receber(BoardMessage mensagem) {
  switch (mensagem) {
    case DesenharMsg(): _objetos[mensagem.objeto.id] = mensagem.objeto;
    case ColorirMsg(): _objetos[mensagem.objetoId]?.cor = mensagem.cor;
    case PreencherMsg(): _objetos[mensagem.objetoId]?.corPreenchimento = mensagem.cor;
    case RemoverMsg():
      _objetos.remove(mensagem.objetoId);
      _locks.remove(mensagem.objetoId);
    case SelecionarMsg():
      relogio.observar(mensagem.lamport);
      _reconciliarSelecao(mensagem.objetoId, mensagem.clienteId, mensagem.lamport);
    case DesselecionarMsg():
      relogio.observar(mensagem.lamport);
      _receberDesselecionar(mensagem.objetoId, mensagem.clienteId);
    case SyncMsg(): _receberSync(mensagem);
    default: break; // EntrarMsg/SairMsg/MembroEntrouMsg/MembroSaiu/OkMsg/ErroMsg
  }
  notifyListeners();
}
```

Usa **pattern matching de classe** do Dart 3 (`case DesenharMsg():` — testa
o tipo runtime de `mensagem` e, dentro daquele `case`, o compilador já sabe
que `mensagem` é daquele tipo específico, sem precisar de `as DesenharMsg`
manual). `BoardMessage` não é uma classe `sealed`, então o `switch` não é
exaustivo de verdade (por isso o `default`) — mas isso é proposital: o
`default` cobre justamente as mensagens que **não** são conteúdo do quadro
(entrada/saída/sync de membresia), que são tratadas em outra camada
(`coordnator_client.dart`/`coordinator_server.dart`), não aqui.

Note a **assimetria** entre `ColorirMsg`/`PreencherMsg` (usam `?.`, ignoram
silenciosamente se o objeto não existir) e `DesenharMsg` (sempre cria/
sobrescreve, sem checar nada). Isso é proposital: colorir/preencher um
objeto que esse peer ainda não conhece (ex: mensagens chegando fora de
ordem, ou um peer entrando no meio de uma sequência de ações) não deveria
nunca acontecer na prática (porque o objeto sempre é criado por
`DesenharMsg` antes de poder ser colorido), mas se acontecer por alguma
race de rede, o `?.` evita um crash — só perde silenciosamente aquela
atualização de cor. Não há nenhum mecanismo de "pedir o objeto que falta"
— é uma limitação aceita, consistente com a filosofia geral do projeto
(ver [[exclusao-mutua-lamport]], seção "Por que não usar 2PC").

`relogio.observar(mensagem.lamport)` aparece em `SelecionarMsg` e
`DesselecionarMsg`, mas **não** em `DesenharMsg`/`ColorirMsg`/etc. — porque
só `selecionar`/`desselecionar` carregam um campo `lamport` no protocolo
(ver `.obsidian/front/protocolo-modelos.md`). As outras mensagens não
precisam de ordenação causal porque não têm disputa de "quem ganha" — só
acontecem.

## `_reconciliarSelecao` — o coração do desempate sem árbitro

Documentado em detalhe, com exemplo passo a passo, em
[[exclusao-mutua-lamport]]. Resumo: compara o `lamport`/`clienteId` da
reivindicação que chegou com o que já está guardado, e troca o dono local
se a nova reivindicação "vence" pela regra (menor lamport, depois menor
id). Isso roda **em todo peer que receber a mensagem**, inclusive em quem
já achava que tinha ganho — é assim que todos convergem pro mesmo
resultado mesmo recebendo mensagens conflitantes em ordens diferentes.

## `_receberSync` — o ponto que tinha um bug real

```dart
void _receberSync(SyncMsg mensagem) {
  _objetos
    ..clear()
    ..addEntries(mensagem.objetos.map((o) => MapEntry(o.id, o)));
  _locks
    ..clear()
    ..addEntries(mensagem.locks.map((l) =>
        MapEntry(l.objetoId, LockInfo(donoId: l.donoId, lamport: l.lamport))));
  relogio.observar(mensagem.lamportAtual);
}
```

Esse método é chamado uma vez por cliente, exatamente quando ele
entra/reentra numa sala (`SyncMsg` é a resposta do Coordenador a um
`EntrarMsg`, ver [[coordinator-server]]). **Versão antiga** (até
2026-06-26) só fazia `_objetos.clear()+addEntries(...)` e depois
`_locks.clear()` — sem popular `_locks` com nada, e sem tocar no relógio.
Isso causava exatamente o bug relatado pelo usuário: quem reentra começa
sem saber de nenhum lock existente (podia selecionar algo já travado por
outro) **e** com o relógio de Lamport zerado, fazendo a próxima seleção
dele "ganhar" disputas contra locks legítimos mais antigos só por ter um
número de lamport artificialmente baixo. A correção foi propagar
`locksParaSync`/`lamportAtual` no `SyncMsg` (ver
`.obsidian/front/protocolo-modelos.md`) e usá-los aqui pra **inicializar**
`_locks` e **alinhar** `relogio` em vez de zerá-los. Detalhe completo do
bug e da correção em [[exclusao-mutua-lamport]].

## `locksParaSync` — o espelho de `_locks` pro protocolo

```dart
List<LockInfoMsg> get locksParaSync => _locks.entries
    .map((e) => LockInfoMsg(objetoId: e.key, donoId: e.value.donoId, lamport: e.value.lamport))
    .toList();
```

Só usado por `CoordinatorServer._aoEntrar` ao montar o `SyncMsg` pra um
novo membro. Existe como getter separado (em vez de expor `_locks`
diretamente) pra manter `_locks` privado — quem está fora de `BoardState`
só vê a representação "pronta pra rede" (`LockInfoMsg`, de
`message.dart`), nunca o `LockInfo` interno.
