# `services/coordinator_server.dart` — o lado de quem hospeda a sala

> Arquivo: `frontend/lib/services/coordinator_server.dart`. Ver
> [[visao-geral]] (arquitetura geral), [[coordnator-client]] (a contraparte
> — quem entra numa sala existente), [[board-state]] (o que ele lê/escreve),
> [[sala-conexao]] (a interface que ele implementa).

## Quando essa classe existe

Duas situações criam um `CoordinatorServer`:

1. **`create_screen.dart`**, quando o usuário clica "Criar Sala" — o
   próprio criador da sala sobe um `CoordinatorServer`.
2. **`CoordnatorClient._tornarNovoCoordenador()`** — quando um membro
   comum vence a eleição depois do Coordenador original cair (ver
   [[coordnator-client]], seção "Eleição"). Nesse caso, quem cria a
   instância não é uma tela, é o próprio `CoordnatorClient`, internamente.

Em ambos os casos, o construtor recebe um `BoardState` **já existente**
(não cria um novo) — é assim que o conteúdo do quadro sobrevive à troca de
papel (membro comum → Coordenador): é o mesmo objeto `BoardState`, só o
`SalaConexao` em volta dele que muda de comportamento.

```dart
class CoordinatorServer extends SalaConexao {
  CoordinatorServer({
    required this.boardState,
    required String meuId,
    required this.meuNome,
    required this.nomeSala,
  }) : _meuId = meuId;

  final BoardState boardState;
  final String _meuId;
  final String meuNome;
  final String nomeSala;

  ServerSocket? _servidor;
  late MembroInfo _meuInfo;
  final Map<String, _MembroConectado> _membros = {};
  final List<String> _notificacoes = [];
  ...
}
```

`nomeSala` existe porque o `CoordinatorServer` precisa falar com o
Serviço de Nomes em dois momentos (atualizar contagem, remover ao sair) —
sem guardar o nome, não saberia qual entrada do catálogo é "a dele".

## `iniciar()` — o pontapé inicial

```dart
Future<void> iniciar({int porta = 0}) async {
  _servidor = await ServerSocket.bind(InternetAddress.anyIPv4, porta);
  final ip = await TcpClient.ipLocal();
  _meuInfo = MembroInfo(id: _meuId, nome: meuNome, ip: ip, porta: _servidor!.port);
  _servidor!.listen(_aoConectar);

  boardState.onEnviar = _enviarParaTodosOsMembros;
}
```

Quatro passos, em ordem:

1. **`ServerSocket.bind(InternetAddress.anyIPv4, porta)`** — abre a porta
   de escuta. `InternetAddress.anyIPv4` é o equivalente Dart do
   `0.0.0.0`/`socket.SOL_SOCKET` do Python: escuta em **todas** as
   interfaces de rede da máquina, não só `localhost`, senão outros
   dispositivos da LAN nunca conseguiriam se conectar. `porta: 0` (o
   default, usado quando `create_screen.dart` não informa uma porta
   específica) pede ao SO pra escolher uma porta livre automaticamente —
   evita conflito de "porta já em uso" sem o usuário ter que adivinhar uma
   livre.
2. **`TcpClient.ipLocal()`** — descobre o próprio IP de rede (ver
   `.obsidian/front/tcp-client.md`). É esse IP que vai pro Serviço de
   Nomes, pra outros conseguirem encontrar a sala.
3. **Monta `_meuInfo`** — a representação de si mesmo como `MembroInfo`.
   Isso é o que resolveu o bug "o Coordenador nunca aparecia na lista de
   membros pra quem entrava" (ver seção de bugs, abaixo): antes,
   `_meuInfo` simplesmente não existia, e `membros` só listava
   `_membros.values` (os que se conectaram via `entrar`).
4. **`boardState.onEnviar = _enviarParaTodosOsMembros`** — a partir desse
   momento, quando o **próprio usuário deste nó** desenha/seleciona/etc.,
   isso vai ser mandado a todos os membros conectados.

### `porta` só fica disponível depois de `iniciar()`

```dart
int get porta => _servidor!.port;
```

O `!` (null-assertion) vai dar um erro em runtime se alguém ler `porta`
antes de chamar `iniciar()` — é proposital, não um descuido: não existe
porta nenhuma antes do bind acontecer, então é melhor falhar alto e claro
do que devolver um valor inventado (como `-1` ou `0`).

## `membros` — o getter que junta "eu" com "os outros"

```dart
@override
List<MembroInfo> get membros => [_meuInfo, ..._membros.values.map((m) => m.info)];
```

Reconstrói a lista **toda vez que é lido** (não é cacheada) — pra uma sala
com poucos membros isso é irrelevante em custo, e evita ter que manter
duas estruturas sincronizadas manualmente.

## Aceitar conexões: `_aoConectar` → `_aoReceberLinha`

```dart
void _aoConectar(Socket socket) {
  final tcp = TcpClient.deSocket(socket);
  final conectado = _ConexaoPendente(tcp);

  conectado.sub = tcp.linhas.listen(
    (linha) => _aoReceberLinha(conectado, linha),
    onDone: () => _removerMembro(conectado.membroId),
    onError: (_) => _removerMembro(conectado.membroId),
  );
}
```

Toda conexão aceita começa como `_ConexaoPendente` — um pequeno objeto que
só guarda o `TcpClient`, a `StreamSubscription` (pra poder cancelar depois)
e um `membroId` que começa `null` e só é preenchido quando a conexão manda
`EntrarMsg`. Esse "estado de limbo" existe porque, entre o TCP conectar e o
`EntrarMsg` chegar, o servidor não sabe ainda **quem** é esse socket — se
ele cair nesse meio tempo, `_removerMembro(null)` é chamado, que
simplesmente retorna sem fazer nada (`if (id == null) return;`), porque
não tem nada pra remover ainda.

`onDone`/`onError` no `tcp.linhas.listen` é o que detecta **qualquer**
desconexão — seja um `SairMsg` explícito (tratado dentro de
`_aoReceberLinha`, não aqui) ou o socket simplesmente cair (cliente
fechou o app, perdeu a rede, etc.). Os dois caminhos (`SairMsg` explícito e
queda de conexão) acabam chamando o mesmo `_removerMembro` — é assim que o
servidor trata "saída educada" e "queda abrupta" exatamente da mesma
forma, sem precisar de lógica duplicada.

```dart
void _aoReceberLinha(_ConexaoPendente conectado, String linha) {
  final BoardMessage mensagem;
  try {
    mensagem = decodificarMensagem(linha);
  } catch (_) {
    return; // mensagem malformada — ignora, não derruba a conexão.
  }

  if (mensagem is EntrarMsg) {
    _aoEntrar(conectado, mensagem);
  } else if (mensagem is SairMsg) {
    _removerMembro(conectado.membroId);
  } else {
    boardState.receber(mensagem);
  }
}
```

O `try/catch` em volta de `decodificarMensagem` é uma proteção contra
mensagens malformadas (JSON inválido, campo faltando) — em vez de deixar a
exceção `ErroProtocolo` propagar e potencialmente derrubar a stream
inteira, simplesmente ignora aquela linha e continua escutando. Isso é
consistente com o `protocolo.py` do backend, que também nunca derruba uma
conexão por mensagem malformada — só que lá ele *responde* um erro, aqui
ele só ignora silenciosamente (não tem conceito de "responder" no
protocolo de malha, que é majoritariamente fire-and-forget).

O `else` final é o caminho mais comum no dia a dia: qualquer mensagem que
não seja `entrar`/`sair` é conteúdo do quadro (desenhar, colorir, etc.) —
e o Coordenador só **espelha** isso no `BoardState` local
(`boardState.receber(mensagem)`), **nunca retransmite**. Essa é a decisão
arquitetural central de todo o projeto (mesh em vez de star) — ver
[[visao-geral]] pro racional completo de por quê.

## `_aoEntrar` — o handshake de entrada

```dart
void _aoEntrar(_ConexaoPendente conectado, EntrarMsg msg) {
  final info = MembroInfo(id: msg.clienteId, nome: msg.nome, ip: msg.ip, porta: msg.porta);
  conectado.membroId = info.id;
  _membros[info.id] = _MembroConectado(info: info, tcp: conectado.tcp, sub: conectado.sub);

  conectado.tcp.enviarLinha(codificarMensagem(SyncMsg(
    membroId: info.id,
    coordenadorId: coordenadorId,
    objetos: boardState.objetos,
    membros: membros,
    locks: boardState.locksParaSync,
    lamportAtual: boardState.relogio.valor,
  )));

  _broadcastExceto(info.id, MembroEntrouMsg(membro: info));
  _notificacoes.add('${info.nome} entrou na sala');
  _atualizarContagemNoServicoDeNomes();
  notifyListeners();
}
```

Ordem importa aqui:

1. **Registra o membro primeiro** (`_membros[info.id] = ...`) — é só
   *depois* disso que `membros` (o getter) já inclui o novo membro. Isso é
   crucial porque o passo 2 usa esse mesmo getter (`membros: membros,` no
   `SyncMsg`) — se a ordem fosse invertida, o próprio recém-chegado não se
   veria na lista que ele mesmo recebe.
2. **Manda o `SyncMsg` só pra quem entrou** (`conectado.tcp.enviarLinha`,
   não broadcast) — é o snapshot completo: todos os objetos do quadro,
   todos os membros (incluindo ele mesmo e o Coordenador), toda a tabela
   de locks, e o relógio de Lamport atual. Ver [[board-state]] pro porquê
   de `locks`/`lamportAtual` serem necessários (bug histórico).
3. **Broadcast `MembroEntrouMsg` pros outros, exceto o novo** —
   `_broadcastExceto(info.id, ...)`. É assim que os membros já existentes
   ficam sabendo do novo e abrem conexão de malha direta com ele
   (`_conectarPeer` do lado deles, ver [[coordnator-client]]).
4. **Notificação + atualização do Serviço de Nomes** — efeitos colaterais,
   não afetam a lógica de entrada em si.

## `_removerMembro` — saída/queda

```dart
void _removerMembro(String? id) {
  if (id == null) return;
  final removido = _membros.remove(id);
  if (removido != null) {
    _broadcastExceto(id, MembroSaiuMsg(membroId: id));
    _notificacoes.add('${removido.info.nome} saiu da sala');
    boardState.liberarLocksDe(id);
    _atualizarContagemNoServicoDeNomes();
    notifyListeners();
  }
}
```

`_membros.remove(id)` devolve o valor removido (ou `null` se não existia)
— é assim que o código sabe se realmente havia algo a remover (evita
notificar/broadcastar "saiu" duas vezes se `_removerMembro` for chamado
mais de uma vez pro mesmo id, o que pode acontecer já que tanto `onDone`
quanto `onError` da mesma stream podem, em teoria, disparar).

`boardState.liberarLocksDe(id)` é a correção do bug "lock órfão" (ver
[[board-state]] e [[exclusao-mutua-lamport]]) — sem essa linha, um objeto
selecionado por alguém que sai ficaria travado pra sempre.

## `_atualizarContagemNoServicoDeNomes` — mantendo o catálogo vivo

```dart
Future<void> _atualizarContagemNoServicoDeNomes() async {
  try {
    final nameService = await NameServiceClient.conectarAutomatico();
    try {
      await nameService.registrar(nome: nomeSala, ip: _meuInfo.ip, porta: _meuInfo.porta, ativos: membros.length);
    } finally {
      await nameService.fechar();
    }
  } catch (_) {
    // Serviço de Nomes pode estar temporariamente inacessível.
  }
}
```

Chamado a cada entrada/saída — não é só "registrar uma vez ao criar a
sala", é um **re-registro contínuo**. O `try/finally` interno garante que
a conexão TCP com o Serviço de Nomes é fechada mesmo se `registrar` falhar
no meio (lançar exceção) — sem isso, uma falha no meio do `registrar`
deixaria o socket aberto pra sempre (leak de conexão). O `try/catch`
externo é o que permite que uma falha de rede aqui (Serviço de Nomes fora
do ar, por exemplo) não derrube a sala inteira — só fica com a contagem
desatualizada até a próxima tentativa.

## `sair()`/`encerrar()` — e a corrida que existiu de verdade

```dart
@override
Future<void> sair() => encerrar();

Future<void> encerrar() async {
  if (_encerrado) return;
  _encerrado = true;

  final tinhaMembros = _membros.isNotEmpty;

  for (final m in _membros.values) {
    await m.sub?.cancel();
    m.tcp.destruir();
  }
  _membros.clear();
  await _servidor?.close();

  if (tinhaMembros) return;

  try {
    final nameService = await NameServiceClient.conectarAutomatico();
    try {
      await nameService.remover(nomeSala);
    } finally {
      await nameService.fechar();
    }
  } catch (_) {}
}
```

`_encerrado` é uma flag de idempotência — chamar `encerrar()` duas vezes
(ex: uma vez pelo botão "Sair", outra por algum `addTearDown` de teste) não
deve tentar fechar os mesmos sockets duas vezes nem mandar `remover` duas
vezes.

**`tinhaMembros` é capturado *antes* de `_membros.clear()`** — esse é o
ponto mais importante do método, e existiu uma versão anterior **sem**
essa checagem que causou um bug real, relatado pelo usuário em produção:

> "quando um coordenador saiu da sala, ela não apareceu na lista, foi como
> se ela tivesse sido excluída, mesmo tendo gente"

### A corrida (bug histórico, corrigido)

A versão antiga **sempre** chamava `nameService.remover(nomeSala)` no
final de `encerrar()`, mesmo com membros restantes. O problema: destruir
os sockets dos membros (`m.tcp.destruir()`) dispara, em cada um deles, a
detecção de queda + eleição (`CoordnatorClient._aoCoordenadorCair`, ver
[[coordnator-client]]) — e o vencedor da eleição chama
`nameService.registrar(...)` com o **novo** endereço, pra mesma
`nomeSala`. Isso cria uma corrida real entre dois clientes diferentes
escrevendo a mesma chave no catálogo do Serviço de Nomes:

```
Coordenador antigo:  destrói sockets → fecha servidor → conecta no
                     Serviço de Nomes → remover(nomeSala)
Novo Coordenador:    detecta queda  → elege a si mesmo → sobe servidor
                     novo → conecta no Serviço de Nomes → registrar(nomeSala, ip novo, porta nova)
```

Se o `remover` do antigo chegasse no backend **depois** do `registrar` do
novo (timing de rede, não há garantia de ordem entre duas conexões TCP
independentes), o `remover` apagava o registro que tinha acabado de ser
atualizado — a sala desaparecia da lista, mesmo com gente ainda dentro e
um Coordenador novo perfeitamente funcional escutando em outra porta.

**A correção**: só chamar `remover` se `_membros` estava vazio no momento
da saída — ou seja, só se **não havia ninguém pra eleger**. Se havia
membros, a remoção nem é tentada: a única escrita no Serviço de Nomes pra
aquela sala, depois da queda, é o `registrar` do vencedor da eleição —
elimina a corrida por completo (não é "torná-la rara", é remover uma das
duas partes que competiam).

Esse bug não tinha aparecido nos testes automatizados originais
(`test/conexao_test.dart`) porque, no timing da máquina onde os testes
corriam, o `registrar` da eleição sempre terminava antes do `remover` —
osó foi reproduzido de verdade em uso manual (provavelmente duas janelas
do app, com latência de rede/scheduling de processo diferente do ambiente
de teste). Depois da correção, o teste foi rodado 5x em sequência sem
falha — não prova que a corrida não existe mais (corridas, por definição,
não são 100% determinísticas), mas a correção estrutural (não escrever
quando não deveria) garante que ela não pode mais acontecer, independente
de timing.

## Possíveis bugs / limitações conhecidas (não corrigidas)

- **`ipLocal()` pode escolher a interface de rede errada** numa máquina
  com várias interfaces (ex: Wi-Fi real + interface virtual do Docker) —
  ver `.obsidian/front/tcp-client.md`. Se isso acontecer, `_meuInfo.ip`
  fica errado e ninguém de fora consegue se conectar nessa sala, mesmo
  que o `bind` em `0.0.0.0` esteja correto.
- **Sem heartbeat ativo**: a detecção de queda de um membro comum é
  totalmente passiva (`onDone`/`onError` do socket). Um processo
  travado/com a CPU 100% ocupada, que mantém o socket TCP aberto mas para
  de responder, **não é detectado** — o membro continua aparecendo como
  conectado pra sempre, e nenhuma eleição é disparada se for o Coordenador
  que travar dessa forma (só se ele cair de verdade, fechando o socket).
- **`_atualizarContagemNoServicoDeNomes` não tem retry**: se o Serviço de
  Nomes estiver fora do ar num momento de entrada/saída, a contagem fica
  desatualizada até o **próximo** evento de membresia (não há nenhum timer
  ou nova tentativa automática) — só se corrige na próxima vez que alguém
  entrar ou sair.
