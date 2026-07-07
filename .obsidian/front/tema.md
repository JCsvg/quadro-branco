# Tema — `theme_palette.dart` + `app_theme.dart` + `app_bar.dart`

> Ver [[visao-geral]] e [[signals]] (onde fica o estado reativo que essas
> peças leem).

## `theme_palette.dart` — as cores disponíveis

```dart
class ThemePalette {
  final String name;
  final Color seedColor;
  const ThemePalette({required this.name, required this.seedColor});
}

const kThemePalettes = <ThemePalette>[
  ThemePalette(name: 'Sakura', seedColor: Color(0xFFE0729E)),
  ThemePalette(name: 'Sereno', seedColor: Color(0xFF5B8DEF)),
  ThemePalette(name: 'Menta', seedColor: Color(0xFF4FAE8E)),
  ThemePalette(name: 'Lavanda', seedColor: Color(0xFF8B7FE8)),
  ThemePalette(name: 'Sunset', seedColor: Color(0xFFE0915F)),
];
```

Cada paleta é só **uma cor** (`seedColor`) — não uma paleta completa de
verdade (não tem `primary`/`secondary`/etc. definidos manualmente pra cada
uma). É o `ColorScheme.fromSeed` do Material 3 (ver abaixo) quem deriva
toda a paleta de tons a partir dessa única cor. Isso é o que torna trivial
adicionar uma 6ª opção de cor: só adicionar uma linha na lista, sem precisar
desenhar um esquema de cores inteiro à mão.

## `app_theme.dart` — de uma cor pra um `ThemeData` completo

```dart
abstract class AppTheme {
  static ThemeData build(Color seedColor, Brightness brightness) {
    var colorScheme = ColorScheme.fromSeed(seedColor: seedColor, brightness: brightness);

    if (brightness == Brightness.light) {
      colorScheme = colorScheme.copyWith(
        primary: seedColor,
        onPrimary: Colors.white,
        secondaryContainer: Color.lerp(seedColor, Colors.white, 0.65),
        onSecondaryContainer: Color.lerp(seedColor, Colors.black, 0.35),
        outline: Color.lerp(seedColor, Colors.black, 0.1),
      );
    }

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: colorScheme.surfaceContainerLowest,
      ...
    );
  }
}
```

`ColorScheme.fromSeed` é uma função do próprio Flutter (Material 3) que
recebe **uma cor** e devolve um `ColorScheme` inteiro (umas 30 cores
diferentes: `primary`, `onPrimary`, `surfaceContainerHighest`,
`errorContainer`, etc.), todas matematicamente derivadas daquela cor-base
seguindo o algoritmo de design tonal do Material You. É por isso que
`AppTheme.build` não precisa (nem tenta) escolher manualmente cada cor —
só passa o `seedColor` e o `brightness` e recebe o esquema completo de
volta.

### O `if (brightness == Brightness.light)` — ajuste manual

Esse bloco existe porque o `ColorScheme.fromSeed` no modo **claro** tende a
gerar um `primary` mais pastel/suave do que a cor-semente original (parte
do algoritmo do Material You é justamente suavizar tons pra acessibilidade
em fundos claros). Pro visual que o projeto queria (cores vivas, saturadas,
ver o pedido original "rosa sakura" e a correção posterior "deixe as cores
mais fortes no tema claro"), isso foi sobrescrito manualmente:
- `primary`/`onPrimary` voltam a ser a cor-semente em força total + branco.
- `secondaryContainer` (usado no botão "Jogar" da home e nos badges) é a
  cor-semente misturada 65% com branco — um tom claro mas ainda
  perceptível.
- `outline` (usado nas bordas não-selecionadas das bolinhas de cor e do
  card de tema) é a cor-semente misturada 10% com preto — quase a cor
  original, só um pouco escurecida pra servir de contorno.

No modo **escuro**, nada é sobrescrito — o `ColorScheme.fromSeed` com
`brightness: Brightness.dark` já gera tons escuros derivados da mesma cor
automaticamente (é exatamente esse comportamento que faz o "dark mode ser
a variante escura da cor escolhida, não preto fixo", um requisito explícito
do projeto).

### Resto do `ThemeData`

`cardTheme`, `inputDecorationTheme`, `elevatedButtonTheme`,
`outlinedButtonTheme`, `textTheme` — todos definidos uma vez aqui e
aplicados globalmente, em vez de cada `Card`/`TextField`/`ElevatedButton`
do app definir seu próprio estilo. Isso é o que garante visual consistente
entre todas as telas (cantos arredondados em 12-16px em todo lugar, mesma
fonte/peso de texto, etc.) sem repetir código.

## `app_bar.dart` — a barra de topo compartilhada

```dart
class SdwbAppBar extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  final bool showHome;
  final List<Widget>? actions;
  ...
}
```

Usada em `home_screen.dart`, `view_screen.dart`, `create_screen.dart` (não
em `board_screen.dart`, que tem sua própria `_BoardAppBar` privada — ver
`.obsidian/front/canvas-desenho.md`/`board_screen.dart`, porque a barra do
board precisa mostrar nome/endereço da sala e o botão "Sair", coisas que
não fazem sentido nas outras telas).

```dart
final currentTheme = themeModeControll.watch(context);
```

Cada vez que `SdwbAppBar` é construída, ela escuta `themeModeControll` —
é por isso que o ícone de sol/lua (`FontAwesomeIcons.solidSun`/`solidMoon`)
muda instantaneamente em **toda tela que usa essa app bar** assim que o
usuário clica em alternar o tema em qualquer uma delas (o signal é global,
não por instância de widget).

`showHome` controla se aparece o ícone de casa (`Icons.home_outlined`) que
chama `goTo(AppRoute.home)` — fica `false` só na própria `home_screen.dart`
(não faz sentido ter um botão "ir pra home" estando já na home).

`actions` é uma lista opcional pra cada tela adicionar botões extras à
direita, sem precisar reimplementar a app bar inteira — nenhuma tela usa
isso hoje (`view_screen.dart`/`create_screen.dart` chamam só
`const SdwbAppBar()`; o botão de "Atualizar" da lista de salas, por
exemplo, fica dentro do corpo da `view_screen.dart`, não na app bar), mas o
parâmetro existe pronto pra quando alguma tela precisar.
