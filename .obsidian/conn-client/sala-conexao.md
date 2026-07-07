# `sala_conexao.dart` — o contrato entre UI e rede

> Arquivo: `frontend/lib/services/sala_conexao.dart`. Ver [[visao-geral]],
> [[coordinator-server]], [[coordnator-client]].

```dart
abstract class SalaConexao extends ChangeNotifier {
  String get meuId;
  String get coordenadorId;
  List<MembroInfo> get membros;
  List<String> get notificacoes;
  Future<void> sair();
}
```

Cinco membros, e é só isso. A ideia inteira desse arquivo é permitir que
`board_screen.dart` (e os widgets que ele usa — `members_painel.dart` via
`_MembersPainelConectado`, `notifications_button.dart` via
`_NotificationsButtonConectado`) **não precisem saber** se o nó atual é o
Coordenador (`CoordinatorServer`) ou um membro comum
(`CoordnatorClient`) — os dois implementam essa mesma interface, então a
UI só guarda uma referência `SalaConexao? conexao` (vinda de
`RouteEntry.conexao`, ver `.obsidian/front/signals.md`) e chama os mesmos
getters/métodos em ambos os casos.

## Por que `extends ChangeNotifier`

`ChangeNotifier` é a classe do Flutter (`package:flutter/foundation.dart`)
que dá `addListener`/`notifyListeners()`. A UI usa `ListenableBuilder`
(widget nativo do Flutter, não precisa de pacote externo) escutando a
`SalaConexao` pra re-renderizar a lista de membros/notificações sempre que
`notifyListeners()` é chamado em algum dos dois lados (`CoordinatorServer`
ou `CoordnatorClient`). Isso é o mesmo padrão usado em `BoardState` (ver
[[board-state]]) — dois `ChangeNotifier` paralelos e independentes:
`BoardState` pro conteúdo do quadro (objetos/locks), `SalaConexao` pra
membresia/conexão.

## Por que `coordenadorId` é separado de `membros`

Em teoria, dava pra "marcar" o Coordenador dentro da própria
`List<MembroInfo>` (um campo `bool ehCoordenador` em `MembroInfo`, por
exemplo). A escolha de separar foi proposital: `coordenadorId` muda de
"dono" exatamente uma vez por eleição (ver [[coordnator-client]]), enquanto
a lista de `membros` muda a cada entrada/saída — são dois eventos
diferentes, então ficou mais simples ter dois getters independentes do que
ter que re-criar toda a lista de `MembroInfo` só pra marcar/desmarcar um
campo booleano numa entrada.

`board_screen.dart` usa isso assim, em `_MembersPainelConectado`:

```dart
Participante(
  nome: meuNomeSignal.value,
  cor: _coresAvatar[0],
  isVoce: true,
  isCoordenador: conexao.meuId == conexao.coordenadorId,
),
...outros.map((m) => Participante(
  nome: m.nome,
  cor: ...,
  isCoordenador: m.id == conexao.coordenadorId,
)),
```

— uma comparação simples de string, recalculada a cada rebuild.

## As duas implementações (resumo — detalhe completo nos arquivos próprios)

| | [[coordinator-server]] | [[coordnator-client]] |
|---|---|---|
| Quem é | Quem criou a sala (ou venceu uma eleição) | Quem entrou numa sala existente |
| `coordenadorId` | Sempre `meuId` (é sempre ele mesmo) | Vem do `SyncMsg`/`NovoCoordenadorMsg`, ou delega pro `CoordinatorServer` interno se foi promovido |
| `membros` | `[_meuInfo, ...membros conectados]` | Lista recebida via `sync`/`membroEntrou`/`membroSaiu` |
| `sair()` | `encerrar()` — fecha o `ServerSocket`, remove do Serviço de Nomes só se não tinha mais ninguém | Manda `SairMsg`, fecha conexões; se já foi promovido a Coordenador, delega pro `encerrar()` do `CoordinatorServer` interno |

## Um detalhe sutil: `CoordnatorClient` pode "virar" o outro tipo em runtime

Isso é o que há de mais peculiar nessa interface: `CoordnatorClient`
**não troca de classe** quando vence uma eleição — ele continua sendo a
mesma instância de `CoordnatorClient` que `board_screen.dart` já está
escutando, só que por dentro passa a **delegar** todos os getters pra um
`CoordinatorServer` que ele mesmo instancia (`_promovido`). Ver
[[coordnator-client]], seção "Eleição", pra como isso funciona e por que
foi essa a escolha (evita ter que trocar a referência guardada em
`RouteEntry`/`board_screen.dart` no meio da sessão).
