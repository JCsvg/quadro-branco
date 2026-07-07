# Frontend — Flutter (cliente + Coordenador)

> Todo nó roda o mesmo app Flutter; o que muda é o cargo (membro ou
> coordenador), definido em runtime. Telas, rede e sincronização do quadro
> estão todas implementadas e testadas (ver `.context/PROGRESS.md`) — esta
> nota é só o mapa geral, com link pra um arquivo detalhado de cada parte.

## Mapa de arquivos

| Assunto | Arquivo de detalhe |
|---|---|
| Navegação por signals, tema, paleta de cores, nome de usuário | [[signals]] |
| `ColorScheme.fromSeed`, `AppTheme`, `SdwbAppBar` | [[tema]] |
| `models/sala.dart` (e `board_object.dart`, ver abaixo) | [[modelos]] |
| `BoardObject`/`message.dart` (protocolo + modelos de rede) | [[protocolo-modelos]] |
| `draing_canvas.dart` (ferramentas, seleção, painter) | [[canvas-desenho]] |
| `core/network/tcp_client.dart` (wrapper de socket) | [[tcp-client]] |
| Tudo de conexão entre clientes (Coordenador, malha, eleição) | `.obsidian/conn-client/` |
| Tudo de conexão com o Serviço de Nomes | `.obsidian/conn-back/` |

## Telas (resumo — sem doc dedicado, são só composição de widgets)

- `home_screen.dart`: seletor de paleta (ver [[signals]]), campo de nome de
  usuário (botões "Jogar"/"Criar Sala" só habilitam com nome preenchido).
- `view_screen.dart` + `screens/view/widgets/sala_card_widget.dart`: lista
  de salas reais (via `NameServiceClient.listar()`, ver
  `.obsidian/conn-back/`), botão "Entrar" cria um `CoordnatorClient` e
  navega pro board.
- `create_screen.dart`: formulário (nome da sala, porta), sobe um
  `CoordinatorServer` de verdade e registra no Serviço de Nomes.
- `board_screen.dart` — o whiteboard:
  - Barra superior custom (`_BoardAppBar`): home, tema, status da sala,
    nome+IP, `notifications_button.dart` (popover com log real de
    entradas/saídas, ver `SalaConexao.notificacoes`), botão "Sair" (chama
    `conexao.sair()`).
  - `screens/board/widgets/members_painel.dart`: lista de participantes
    real (`Participante.isCoordenador` desenha a coroa), atualizada via
    `ListenableBuilder` escutando a `SalaConexao`.
  - `screens/board/widgets/draing_canvas.dart`: canvas de desenho
    sincronizado entre clientes — ver [[canvas-desenho]].
  - Fundo do canvas é sempre branco (`ClipRect` evita o traço vazar
    visualmente pra fora da área branca durante o arraste), independente
    do tema claro/escuro do app.

## Esqueletos ainda vazios (0 bytes)

- `state/cargo.dart`
- `services/election_service.dart` (a eleição foi implementada dentro de
  `coordnator_client.dart` — ver `.obsidian/conn-client/coordnator-client.md`)
- `services/heartbeat_service.dart` (detecção de queda hoje é passiva, via
  fechamento de socket — não tem ping/pong ativo ainda)
