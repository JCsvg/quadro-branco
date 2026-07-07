# Exclusão mútua sem árbitro — Lamport timestamp

> Implementado em `core/protocol/lamport_clock.dart`,
> `core/protocol/message.dart` (campos `clienteId`/`lamport`) e
> `state/board_state.dart` (tabela `_locks` + reconciliação). Ver
> [[visao-geral]] pro porquê da arquitetura em malha.

## O problema

Sem um Coordenador decidindo quem ganha a seleção, dois cliques quase
simultâneos no mesmo objeto geram dois broadcasts conflitantes:

```
Ana   -> todos: "selecionei o quadrado1"
Lucas -> todos: "selecionei o quadrado1"
```

TCP não garante que todo mundo receba essas duas mensagens **na mesma
ordem**. Sofia pode receber a da Ana primeiro; Mateus pode receber a do
Lucas primeiro. Se a regra fosse "quem eu vi primeiro, ganhou", Sofia e
Mateus discordariam sobre quem é o dono — e nada corrigiria isso depois.

## A ideia do relógio de Lamport

Não é hora de relógio de parede (não depende de sincronização entre
máquinas). É um **contador lógico** que cada cliente mantém, e que captura
uma ordem causal: "isso aconteceu antes daquilo, na minha visão do sistema".

```dart
class LamportClock {
  int _relogio = 0;

  int get valor => _relogio;

  /// Chamar antes de mandar uma mensagem própria. Incrementa e devolve o
  /// novo valor, que vai anexado na mensagem.
  int tick() {
    _relogio += 1;
    return _relogio;
  }

  /// Chamar ao receber uma mensagem de outro peer com o relógio dele
  /// (`recebido`). Alinha o relógio local pra ficar sempre adiante de
  /// qualquer relógio já visto na rede.
  void observar(int recebido) {
    if (recebido > _relogio) {
      _relogio = recebido;
    }
  }
}
```

Regra de uso: **todo** envio de mensagem chama `tick()` antes; **toda**
recepção chama `observar(lamportDaMensagem)`. Isso garante que o contador de
cada cliente nunca fique "atrasado" em relação a nada que ele já viu
passar pela rede.

## O desempate

```dart
/// Retorna negativo se `a` vence, positivo se `b` vence, 0 só se forem do
/// mesmo cliente (mesma reivindicação).
int compararReivindicacoes({
  required int lamportA,
  required String clienteA,
  required int lamportB,
  required String clienteB,
}) {
  if (lamportA != lamportB) return lamportA - lamportB;
  return clienteA.compareTo(clienteB);
}
```

Regra: **menor `lamport` vence**; em empate exato de lamport (raro — só
acontece se nenhum dos dois clientes tinha visto mensagem um do outro
antes), desempata por `clienteId` em ordem léxica.

O ponto-chave: essa função olha só o **conteúdo** das duas mensagens
(`lamport` + `clienteId` de cada uma), nunca a ordem em que chegaram. Então
**todo peer que aplicar essa mesma função chega no mesmo resultado**,
mesmo recebendo as duas mensagens em ordens diferentes.

## Exemplo completo

```
1. Ana clica em selecionar quadrado1.
   - Ana.tick() -> 5  (relógio da Ana foi pra 5)
   - Ana broadcasta: selecionar(quadrado1, clienteId="ana", lamport=5)

2. Quase ao mesmo tempo, Lucas clica em selecionar quadrado1.
   - Lucas.tick() -> 5  (coincidência, relógio do Lucas também tava em 4)
   - Lucas broadcasta: selecionar(quadrado1, clienteId="lucas", lamport=5)

3. Sofia recebe a mensagem da Ana primeiro:
   - Sofia.observar(5); tabela local: quadrado1 -> dono "ana" (lamport=5)
   Depois recebe a do Lucas:
   - Sofia vê conflito: já tem "ana"@5 guardado pra esse objeto.
   - compararReivindicacoes(lamportA=5, "ana", lamportB=5, "lucas")
     -> "ana" < "lucas" lexicamente -> Ana vence, mantém "ana" como dono.

4. Mateus recebe a do Lucas primeiro:
   - Mateus.observar(5); tabela local: quadrado1 -> dono "lucas" (lamport=5)
   Depois recebe a da Ana:
   - Mateus vê conflito: já tem "lucas"@5 guardado.
   - Mesma comparação -> Ana vence -> Mateus CORRIGE a tabela local pra "ana".

Resultado: Sofia e Mateus, mesmo tendo recebido as mensagens em ordens
opostas, convergem pro mesmo dono ("ana") depois de verem as duas.
```

O passo 4 é o pulo do gato: a tabela de locks não pode só "travar no
primeiro que chegou" — precisa, ao receber um claim novo pro mesmo objeto,
**comparar com o que já está guardado** e trocar se o novo vencer pela
regra. Essa parte (a tabela em si + a lógica de reconciliação) está em
`BoardState._reconciliarSelecao`.

## Lock "órfão" — o que acontece se quem selecionou sai da sala

Lamport resolve o empate de **quem ganha** uma seleção, mas não resolve um
problema diferente: e se quem ganhou simplesmente **sair da sala** sem
soltar o objeto (saída normal, ou a conexão cai)? Sem cuidado nenhum, o
objeto ficaria travado pra sempre — ninguém mais conseguiria selecioná-lo,
porque `souDonoDe()` nunca seria verdade de novo pra ninguém.

Solução: `BoardState.liberarLocksDe(donoId)` — remove todo lock cujo dono é
esse id. Não precisa de mensagem de rede nova pra isso: todo peer **já**
recebe um evento de "esse membro saiu" de algum jeito (via `MembroSaiuMsg`
do Coordenador, ou ao detectar a queda do próprio Coordenador na eleição —
ver [[pendencias]]), e cada um chama `liberarLocksDe` na própria cópia ao
processar esse evento. Resultado: todo mundo libera o lock de forma
independente, no mesmo momento em que já estava atualizando a lista de
membros — sem coordenação extra, mesmo espírito de "derivar do evento que
já chega" usado no resto do protocolo.

## Bug real: relógio resetado ao (re)entrar derrubava locks legítimos

Achado em 2026-06-26: o `SyncMsg` (mandado pelo Coordenador a quem
entra/reentra) só levava `objetos` e `membros` — **não levava a tabela de
locks nem o relógio de Lamport atual**. Consequência:

1. Quem (re)entra começa com `BoardState._locks` **vazio** — não sabe que
   um objeto já está travado por outra pessoa, e tenta selecioná-lo achando
   que está livre.
2. Pior: o `LamportClock` de quem (re)entra também começa do zero. Quando
   esse cliente seleciona algo, o `tick()` dele gera um lamport baixo
   (1, 2, 3...). Se esse lamport baixo colidir com o de um lock **já
   estabelecido** há tempo (lamport mais alto, ex. 5), a regra "menor
   lamport vence" faz a reivindicação nova — que na real é mais recente —
   vencer por engano, **derrubando o lock de quem já tinha selecionado
   antes** (era o sintoma relatado: "eu seleciono algo, alguém sai e
   reentra, ele consegue selecionar e eu não consigo mais alterar nada").

Esse é exatamente o tipo de problema que motivou o relógio de Lamport (ver
seção acima) — só que aqui o próprio relógio estava sendo usado de forma
inconsistente: um peer "atrasado" (reiniciado) tinha prioridade artificial
sobre quem já estava na disputa há mais tempo.

**Correção**: `SyncMsg` ganhou dois campos —
- `locks: List<LockInfoMsg>` (`objetoId`/`donoId`/`lamport` de cada lock
  ativo) — `BoardState.locksParaSync` monta isso a partir de `_locks`, e
  `_receberSync` agora popula `_locks` com esses dados em vez de só limpar.
- `lamportAtual: int` — o relógio do Coordenador no momento do sync.
  `_receberSync` chama `relogio.observar(lamportAtual)`, alinhando o
  relógio do recém-chegado pra cima, igual já acontecia a cada mensagem
  individual recebida.

Com os dois, quem (re)entra já sabe o que está travado (nem tenta
selecionar) e, mesmo que tentasse selecionar outra coisa, o relógio dele já
estaria adiante do que já existia no sistema — sem essa correção, o
recém-chegado vencia disputas que não devia só por ter um relógio mais
baixo, não por ter "chegado primeiro" de verdade.

Testado em `test/sincronizacao_quadro_test.dart` ("meu lock sobrevive
quando outro membro sai e reentra na sala").

## Por que não usar 2PC/consenso de verdade aqui

O projeto já dispensou 2PC (ver `DECISIONS.md` na raiz do `.context/`) — o
Lamport timestamp não é consenso forte (não garante, por exemplo, que todo
mundo decida *ao mesmo tempo*), só garante **convergência eventual** pro
mesmo resultado. Pra um quadro colaborativo isso é suficiente: a janela de
inconsistência é da ordem de uma mensagem de rede (milissegundos), e o
"errado" se corrige sozinho assim que a segunda mensagem chega — sem
precisar de um coordenador vivo decidindo nada.
