# Signals — estado reativo global

> Arquivos: `core/signals/router_signals.dart`,
> `core/signals/theme_controll_signals.dart`,
> `core/signals/theme_palette_signals.dart`,
> `core/signals/usuario_signals.dart`. Ver [[visao-geral]].

O projeto usa o pacote `signals` (não `Provider`/`Bloc`/`Riverpod`) pra
estado **global e simples** — coisas que várias telas/widgets não
relacionados precisam ler ou escrever, sem precisar passar por construtor
nem por `InheritedWidget`. Cada arquivo aqui é só um `final algumSignal =
signal(valorInicial);` solto — não tem classe, não tem `Provider`. Um
widget lê o valor reativamente com `.watch(context)` (rebuilda
automaticamente quando o valor muda) e escreve com `algumSignal.value =
novoValor`.

Estado mais "local" (vale só dentro de uma sala/sessão de board) **não**
usa signals — vive em `BoardState`/`SalaConexao`, que são objetos comuns
passados explicitamente via `RouteEntry` (ver abaixo). A escolha de usar
signal vs. objeto comum segue essa regra: se o dado é "global do app
inteiro, enquanto ele estiver aberto" (tema, nome de usuário, rota atual),
é signal; se o dado é "específico de uma sala", é um objeto criado quando
entra na sala e descartado quando sai.

## `router_signals.dart` — navegação sem `Navigator`

```dart
enum AppRoute { home, view, board, create }

class RouteEntry {
  final AppRoute route;
  final Sala? sala;
  final BoardState? boardState;
  final SalaConexao? conexao;

  const RouteEntry(this.route, {this.sala, this.boardState, this.conexao});
}

final currentRoute = signal<RouteEntry>(const RouteEntry(AppRoute.home));
final List<RouteEntry> _routeHistory = [];

void goTo(AppRoute route, {Sala? sala, BoardState? boardState, SalaConexao? conexao}) {
  _routeHistory.add(currentRoute.value);
  currentRoute.value = RouteEntry(route, sala: sala, boardState: boardState, conexao: conexao);
}

void goBack() {
  if (_routeHistory.isNotEmpty) {
    currentRoute.value = _routeHistory.removeLast();
  }
}
```

`main.dart` (`_AppRouterView`) faz `currentRoute.watch(context)` e troca de
tela via `switch (entry.route)`. Não existe uma pilha de `Navigator` de
verdade — `_routeHistory` é uma lista manual que guarda o `RouteEntry`
anterior cada vez que `goTo` é chamado, e `goBack` faz o pop. Isso significa
que **toda navegação no app passa por aqui**, inclusive pra dentro do
board (`goTo(AppRoute.board, sala:, boardState:, conexao:)`) — é assim que
`board_screen.dart` recebe o `BoardState`/`SalaConexao` da sala que acabou
de ser criada/entrada em `create_screen.dart`/`view_screen.dart`, sem
precisar de um construtor de rota tipado.

**Detalhe de ciclo de vida**: `BoardState`/`SalaConexao` não são
descartados automaticamente ao sair da tela do board — se o usuário voltar
pra `view_screen.dart` e entrar em outra sala, um `BoardState`/`SalaConexao`
**novo** é criado (em `_entrarNaSala`), e o antigo só é coletado pelo
garbage collector quando nada mais referenciar ele. `widget.conexao?.sair()`
em `board_screen.dart` é quem fecha os sockets de verdade antes de navegar
pra fora — sem isso, sockets ficariam abertos "pra sempre" (até o processo
do app encerrar) mesmo depois de sair da tela.

## `theme_controll_signals.dart` — claro/escuro

```dart
final themeModeControll = signal(1);
```

Um `int` em vez de um `enum Brightness` — `0` = claro, `1` = escuro
(default). `main.dart` lê esse valor pra escolher `ThemeMode.light` ou
`ThemeMode.dark`. O nome (`themeModeControll`, com dois "l") e o tipo `int`
em vez de `bool`/`enum` são herança de uma versão anterior do código — não
foi refatorado porque não há motivo funcional pra mudar agora, mas é uma
pequena inconsistência de estilo em relação ao resto do projeto, que usa
nomes em português e tipos mais expressivos.

## `theme_palette_signals.dart` — qual cor-semente

```dart
final selectedPaletteIndex = signal(0);
```

Índice dentro de `kThemePalettes` (ver `core/theme/theme_palette.dart`,
documentado em [[tema]]). `0` = Sakura, a paleta padrão. `home_screen.dart`
escreve esse valor quando o usuário clica numa bolinha de cor;
`main.dart` lê pra escolher o `seedColor` passado a `AppTheme.build(...)`.

## `usuario_signals.dart` — nome de quem está usando o app

```dart
final meuNomeSignal = signal('Você');
```

Escrito em `home_screen.dart` (a cada caractere digitado no campo "Nome de
usuário" — ver `onChanged` do `TextField`). Lido em `create_screen.dart`
(pra criar o `CoordinatorServer` com `meuNome: meuNomeSignal.value`) e em
`view_screen.dart`/`board_screen.dart` (pra criar o `CoordnatorClient`, e
pra montar a entrada "você" no painel de participantes).

**Por que um signal global, e não um parâmetro passado entre telas?**
Porque o nome de usuário é "global da sessão do app" — não pertence a
nenhuma sala específica, e várias telas distintas precisam dele sem
necessariamente estarem na mesma árvore de widgets uma da outra (a home
não é ancestral direta do board na árvore — a navegação troca a árvore
inteira via `currentRoute`, ver acima). Um signal evita ter que carregar
esse valor manualmente em toda chamada de `goTo`.

## Por que `signals` e não `setState`/`Provider` pra essas coisas

`setState` exigiria que esses estados vivessem dentro de algum widget
ancestral comum — mas tema, nome de usuário e rota atual precisam ser
lidos de telas que não têm relação de ancestralidade direta entre si (ex:
`home_screen.dart` e `board_screen.dart` não são pai/filho). `Provider`
resolveria isso também, mas exigiria envolver o `MaterialApp` num
`MultiProvider` e cada leitura precisaria de `context.watch<T>()` — o
pacote `signals` foi a escolha já estabelecida no projeto antes dessas
adições (ver decisão registrada quando a navegação foi migrada de
`Navigator` pra signals), então as adições posteriores seguiram o mesmo
padrão por consistência.
