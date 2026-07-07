# 2PC — Two-Phase Commit para operações de conteúdo

> Arquivo relevante: `services/coordnator_client.dart` e
> `services/coordinator_server.dart` (ambos atualizados). Ver
> [[visao-geral]] pro contexto geral, [[board-state]] pra entender o
> `BoardState` e [[exclusao-mutua-lamport]] pra entender por que
> `selecionar`/`desselecionar` ficam **fora** do 2PC.

## Por que 2PC aqui

Sem atomicidade, uma operação de conteúdo (desenhar/colorir/preencher/
remover) é fire-and-forget: o originador manda e esquece. Se o processo
cair no meio do broadcast — ou se um peer estava temporariamente
inacessível —, alguns nós recebem a mudança e outros não. O quadro fica
inconsistente **de forma silenciosa** (não tem como saber quem ficou pra
trás sem um protocolo explícito de acordo).

O 2PC garante que ou **todos** os peers aplicam a operação, ou **nenhum**
aplica — tornando cada operação atômica do ponto de vista da rede.

## O que passa pelo 2PC e o que não passa

| Tipo de mensagem | Protocolo usado | Motivo |
|---|---|---|
| `desenhar` | 2PC | conteúdo novo → precisa chegar pra todos |
| `colorir` | 2PC | altera estado de um objeto existente |
| `preencher` | 2PC | altera estado de um objeto existente |
| `remover` | 2PC | apaga objeto → inconsistência é gravíssima |
| `selecionar` | Lamport direto | já tem protocolo de desempate próprio |
| `desselecionar` | Lamport direto | complementar ao `selecionar` |

`selecionar`/`desselecionar` continuam indo pelo broadcast direto
(`_enviarDireto` / `_enviarDiretoParaMembros`) sem 2PC — o relógio de
Lamport já resolve conflitos de forma determinística, e adicionar 2PC
criaria deadlocks circulares (dois nós tentando selecionar o mesmo objeto
ao mesmo tempo ficariam cada um esperando o outro liberar o lock pra
responder PrepararOk).

## Protocolo no fio

```
Originator         Peer A             Peer B
    |                  |                  |
    |-- PrepararMsg --> |                  |
    |-- PrepararMsg ----------------------> |
    |                  |                  |
    | <-- PrepararOk --|                  |
    | <-- PrepararOk ----------------------|
    |                  |                  |
    |-- CommitarMsg --> |  (aplica op)    |
    |-- CommitarMsg ----------------------> |  (aplica op)
```

Se qualquer peer não responder dentro de **2 segundos** (timeout):

```
Originator         Peer A (não respondeu)
    |                  |
    |-- PrepararMsg --> |
    |   [2s timeout]   |
    |-- AbortarMsg ---> |  (descarta op bufferizada)
```

## Mensagens novas no protocolo (`message.dart`)

```dart
// Fase 1 — originator → todos os peers
PrepararMsg {
  transacaoId: String,  // UUID v4 — identifica esta transação
  originadorId: String, // quem iniciou — peers usam pra rotear PrepararOk
  operacao: Map<String, dynamic>, // JSON da op real (ex: DesenharMsg)
}

// Fase 1 — peer → originator (confirmação)
PrepararOkMsg { transacaoId: String }

// Fase 2 — originator → todos (sucesso)
CommitarMsg { transacaoId: String }

// Fase 2 alternativa — originator → todos (timeout)
AbortarMsg { transacaoId: String }
```

`operacao` é o JSON completo da mensagem original (ex:
`{"tipo":"desenhar","objeto":{...}}`). O peer faz
`decodificarMensagem(jsonEncode(msg.operacao))` pra reconstituir a
`BoardMessage` sem precisar de um parser separado.

## Implementação — originator (`_enviarComDoisFases`)

Tanto `CoordnatorClient` quanto `CoordinatorServer` têm este método
definido como `boardState.onEnviar` — todo conteúdo gerado pelo usuário
deste nó passa por aqui.

```dart
static const _kTimeoutPrepare = Duration(seconds: 2);
final Map<String, _TxState> _txPendentes = {};

void _enviarComDoisFases(BoardMessage mensagem) {
  // selecionar/desselecionar usam Lamport, não 2PC
  if (mensagem is SelecionarMsg || mensagem is DesselecionarMsg) {
    _enviarDireto(mensagem);
    return;
  }

  final totalPeers = _peers.length + (_coordenador != null ? 1 : 0);
  if (totalPeers == 0) return; // solo — já aplicou localmente.

  final transacaoId = const Uuid().v4();
  final prepMsg = PrepararMsg(
    transacaoId: transacaoId,
    originadorId: meuId,
    operacao: mensagem.toJson(),
  );

  _txPendentes[transacaoId] = _TxState(total: totalPeers);
  // envia PrepararMsg para todos os peers
  _coordenador?.enviarLinha(codificarMensagem(prepMsg));
  for (final peer in _peers.values) peer.enviarLinha(codificarMensagem(prepMsg));

  // arma o timeout — se não chegar N PrepararOk em 2s, aborta
  _txPendentes[transacaoId]!.timer = Timer(_kTimeoutPrepare, () {
    _abortarTransacao(transacaoId);
  });
}
```

**`_TxState`** é uma classe auxiliar simples:

```dart
class _TxState {
  final int total;    // quantos PrepararOk precisa receber
  int recebidos = 0;
  Timer? timer;
}
```

Quando `PrepararOkMsg` chega (via `_aoReceberDoCoordenador` ou
`_aoReceberDePeer`):

```dart
void _aoReceberPrepararOk(String transacaoId) {
  final tx = _txPendentes[transacaoId];
  if (tx == null) return;
  tx.recebidos++;
  if (tx.recebidos >= tx.total) {
    tx.timer?.cancel();
    _txPendentes.remove(transacaoId);
    _commitarTransacao(transacaoId); // envia CommitarMsg pra todos
  }
}
```

## Implementação — resource manager (peer que recebe)

Quando um peer recebe `PrepararMsg`:

```dart
// em _aoReceberDePeer / _aoReceberDoCoordenador / _aoReceberLinha
} else if (mensagem is PrepararMsg) {
  // bufferiza a op sem aplicar
  boardState.receberPrepare(
    mensagem.transacaoId,
    decodificarMensagem(jsonEncode(mensagem.operacao)),
  );
  // responde PrepararOk diretamente ao originator
  final okMsg = codificarMensagem(PrepararOkMsg(transacaoId: mensagem.transacaoId));
  _peers[mensagem.originadorId]?.enviarLinha(okMsg); // ou _coordenador se for ele
}
```

`boardState.receberPrepare` apenas guarda a operação num
`Map<String, BoardMessage> _transacoesPendentes` — **não aplica nada
ainda**. Só aplica quando `CommitarMsg` chega:

```dart
void receberCommit(String transacaoId) {
  final op = _transacoesPendentes.remove(transacaoId);
  if (op == null) return;
  _aplicarDiretamente(op); // aplica sem chamar onEnviar (sem re-broadcast)
  notifyListeners();
}
```

`_aplicarDiretamente` é o equivalente interno de `receber()`, mas sem
chamar `onEnviar` — o peer não deve re-emitir a operação, ela já foi
acordada pela rede.

## Roteamento do PrepararOk

O `PrepararOkMsg` precisa ir direto ao originator, não ao coordenador da
sala. Como `_aoReceberDePeer` não sabe quem mandou a mensagem (é só uma
stream de linhas), o `PrepararMsg` inclui `originadorId` — o peer usa
isso pra escolher o canal de saída correto:

```dart
final okMsg = codificarMensagem(PrepararOkMsg(transacaoId: ...));
if (mensagem.originadorId == _coordenadorId) {
  _coordenador?.enviarLinha(okMsg);   // originator é o coordenador da sala
} else {
  _peers[mensagem.originadorId]?.enviarLinha(okMsg); // originator é outro membro
}
```

No `CoordinatorServer`, quem recebe `PrepararMsg` é `_aoReceberLinha`
que já tem `conectado.tcp` — o canal de volta pro membro que mandou — e
simplesmente responde por ele.

## Aplicação otimista no originator (limitação conhecida)

O originator chama `boardState.desenharLocal(obj)` (ou similar) **antes**
de iniciar o 2PC — a operação já está aplicada localmente quando
`_enviarComDoisFases` é chamado. Isso garante feedback imediato na UI
(o traço aparece na tela na hora, sem esperar 2 rounds de rede).

A consequência: se a transação abortar (timeout), os peers descartam a
operação mas o originator **já aplicou localmente**. O estado diverge até:

1. Alguém entrar na sala → recebe um `SyncMsg` com o estado correto do
   Coordenador (que também abortou) → estado reconciliado.
2. O originator sair e entrar de volta → recebe `SyncMsg` → reconciliado.

Na prática, timeout de 2PC num sistema local/LAN é raro (seria sinal de
nó morto, que a detecção passiva já trataria). Mas é uma limitação real e
está documentada aqui.

Uma alternativa seria só aplicar localmente após o Commit (aplicação
pessimista) — sem feedback imediato na UI, mas com consistência garantida.
Não foi implementada por piora de UX, mas é trivial de adicionar: remover
a chamada de `_aplicarDiretamente` do `*Local()` no `BoardState` e
chamar `boardState.receberCommit(transacaoId)` também para o originator
em `_commitarTransacao`.

## Interação com eleição

Se o Coordenador cair no meio de uma transação 2PC:

- **Como originator**: o timer vai expirar (2s) e `_abortarTransacao` é
  chamado — os peers descartam. O originator ficou com a op localmente
  (limitação acima), que vai ser perdida no próximo sync. Aceitável —
  se o Coordenador estava no meio de uma operação quando morreu, é
  esperado perder esse conteúdo.

- **Como resource manager**: o peer tem a op bufferizada e nunca recebe
  `CommitarMsg`. Não tem timer do lado do resource manager — a operação
  fica em `_transacoesPendentes` indefinidamente. Na prática isso é
  inofensivo (é um `Map` pequeno que nunca vai crescer muito), mas é uma
  limitação do protocolo sem Recovery Coordinator.

## Ver também

- [[board-state]] — `receberPrepare`, `receberCommit`, `receberAbort`,
  `_aplicarDiretamente`
- [[coordinator-server]] — `_enviarComDoisFases`, `_aoReceberLinha` (2PC)
- [[coordnator-client]] — `_enviarComDoisFases`, `_aoReceberDePeer` (2PC)
- [[exclusao-mutua-lamport]] — por que `selecionar` não usa 2PC
- [[pendencias]] — heartbeat (ainda pendente)
