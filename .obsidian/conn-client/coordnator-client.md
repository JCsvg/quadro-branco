# `services/coordnator_client.dart` — quem entra numa sala existente

> Arquivo: `frontend/lib/services/coordnator_client.dart` (nome com esse
> typo mesmo — "coordnator" sem o "i" — é o nome original do esqueleto do
> projeto, mantido por consistência em vez de renomear no meio do
> desenvolvimento). Ver [[visao-geral]] (arquitetura geral),
> [[coordinator-server]] (a contraparte), [[board-state]],
> [[exclusao-mutua-lamport]] (a base teórica da eleição e do desempate).
>
> **Este é o arquivo mais complexo do projeto** — junta três
> responsabilidades: entrar na sala, manter a malha de conexões diretas
> entre membros, e eleger um novo Coordenador se o atual cair. Esta nota
> tenta cobrir o pipeline inteiro, mensagem por mensagem, e os bugs que já
> foram encontrados e corrigidos nele.

## Estado interno — o que essa classe guarda e por quê

```dart
class CoordnatorClient extends SalaConexao {
  final BoardState boardState;
  final String _meuId;
  final String meuNome;
  final String nomeSala;

  TcpClient? _coordenador;          // conexão com o Coordenador (entrar/sair/sync)
  ServerSocket? _servidorLocal;     // aceita conexões diretas de outros membros (malha)
  final Map<String, TcpClient> _peers = {}; // conexões de malha já abertas, por id de membro
  List<MembroInfo> _membros = [];
  String _coordenadorId = '';
  final List<String> _notificacoes = [];
  String? _meuIp;
  bool _saiu = false;
  bool _elegendo = false;
  CoordinatorServer? _promovido;
  ...
}
```

A distinção mais importante pra entender o resto do arquivo:
**`_coordenador`** é **uma** conexão especial (com o nó que é o
Coordenador agora), usada pra entrar/sair/sincronizar; **`_peers`** são
**várias** conexões, uma com cada outro membro da sala, usadas só pra
conteúdo do quadro (desenhar/colorir/etc.) indo direto, sem passar pelo
Coordenador. Um cliente normal, numa sala com 4 pessoas (1 Coordenador +
3 membros), mantém: 1 conexão em `_coordenador` + 2 conexões em `_peers`
(uma pra cada outro membro comum — não conta a si mesmo, e a do
Coordenador já está em `_coordenador`, separada).

## Pipeline 1 — Entrando na sala (`entrarNaSala`)

```dart
Future<void> entrarNaSala({required String ipCoordenador, required int portaCoordenador}) async {
  _servidorLocal = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
  _servidorLocal!.listen(_aoReceberConexaoDeMembro);
  _meuIp = await TcpClient.ipLocal();

  await _conectarComoMembro(ipCoordenador, portaCoordenador);
}
```

Passo a passo:

1. **Sobe o próprio `ServerSocket`** (porta `0` = o SO escolhe uma livre)
   **antes** de avisar qualquer outro membro que existe. Isso é
   importante: se anunciasse o próprio endereço antes do socket estar de
   fato escutando, haveria uma janela onde outro peer poderia tentar
   conectar e falhar.
2. **`_aoReceberConexaoDeMembro`** já está registrado como handler — esse
   é o lado "servidor" da malha: outros membros vão se conectar aqui pra
   mandar conteúdo do quadro direto.
3. **Descobre o próprio IP** (`TcpClient.ipLocal()`) — vai ser anunciado
   tanto no `EntrarMsg` (próximo passo) quanto, futuramente, é o que os
   outros vão usar pra abrir conexão de malha com este cliente.
4. **`_conectarComoMembro`** — conecta de fato no Coordenador.

```dart
Future<void> _conectarComoMembro(String ip, int porta) async {
  _coordenador = await TcpClient.conectar(ip, porta);
  _coordenador!.linhas.listen(
    _aoReceberDoCoordenador,
    onDone: _aoCoordenadorCair,
    onError: (_) => _aoCoordenadorCair(),
  );

  boardState.onEnviar = _enviarParaTodos;

  _coordenador!.enviarLinha(codificarMensagem(EntrarMsg(
    nome: meuNome, clienteId: meuId, ip: _meuIp!, porta: _servidorLocal!.port,
  )));
}
```

Esse método é **reusado duas vezes**: na entrada inicial, e de novo
durante a eleição quando um sobrevivente precisa reconectar no novo
Coordenador (`_aoReceberNovoCoordenador`, ver mais abaixo) — é por isso que
foi extraído como método separado em vez de ficar inline em
`entrarNaSala`.

**`onDone`/`onError` aqui são o gatilho de toda a eleição.** Essa linha
não existia numa versão anterior do código — era exatamente a ausência
dela que causava o bug "quando o Coordenador sai, ninguém é eleito e o
painel de membros não atualiza" (ver seção de bugs).

`boardState.onEnviar = _enviarParaTodos` — a partir daqui, tudo que o
usuário desta sessão desenha/seleciona vai ser mandado pro Coordenador
**e** pra todos os `_peers` já conhecidos (ver `_enviarParaTodos` abaixo).

O `EntrarMsg` carrega `ip`/`porta` deste cliente — é assim que o
Coordenador (e, por consequência, todo mundo que receber esse `MembroInfo`
via `sync`/`membroEntrou`) sabe onde abrir uma conexão de malha direta com
este novo membro.

## Pipeline 2 — Recebendo do Coordenador (`_aoReceberDoCoordenador`)

```dart
void _aoReceberDoCoordenador(String linha) {
  final mensagem = decodificarMensagem(linha); // (com try/catch real no código)

  if (mensagem is SyncMsg) {
    _membros = mensagem.membros;
    _coordenadorId = mensagem.coordenadorId;
    boardState.receber(mensagem);
    for (final membro in _membros) { _conectarPeer(membro); }
    notifyListeners();
  } else if (mensagem is MembroEntrouMsg) {
    _membros = [..._membros, mensagem.membro];
    _conectarPeer(mensagem.membro);
    _notificacoes.add('${mensagem.membro.nome} entrou na sala');
    notifyListeners();
  } else if (mensagem is MembroSaiuMsg) {
    final idQueSaiu = mensagem.membroId;
    final queSaiu = _membros.where((m) => m.id == idQueSaiu).firstOrNull;
    _membros = _membros.where((m) => m.id != idQueSaiu).toList();
    _peers.remove(idQueSaiu)?.destruir();
    boardState.liberarLocksDe(idQueSaiu);
    if (queSaiu != null) { _notificacoes.add('${queSaiu.nome} saiu da sala'); }
    notifyListeners();
  } else {
    boardState.receber(mensagem);
  }
}
```

Quatro casos, nessa ordem de leitura no código (não de frequência):

### `SyncMsg` — só acontece uma vez, na entrada

Recebido só uma vez, imediatamente após mandar `EntrarMsg`. Quatro coisas
acontecem:
1. `_membros = mensagem.membros` — substitui a lista inteira (não
   incrementa) pelo snapshot completo que o Coordenador mandou.
2. `_coordenadorId = mensagem.coordenadorId` — agora este cliente sabe
   quem é o Coordenador (pra desenhar a coroa, ver
   `.obsidian/conn-client/sala-conexao.md`).
3. `boardState.receber(mensagem)` — delega pro `BoardState` popular
   `_objetos`/`_locks`/`relogio` (ver [[board-state]], método
   `_receberSync`).
4. **`for (final membro in _membros) { _conectarPeer(membro); }`** — esse
   é o momento em que a malha se forma de verdade: pra cada membro que já
   estava na sala (incluindo o próprio Coordenador, que também aparece
   nessa lista desde que o bug "Coordenador invisível" foi corrigido — ver
   seção de bugs), abre uma conexão de malha direta.

### `MembroEntrouMsg` — alguém novo chegou (depois de mim)

Adiciona à lista local e conecta a malha com esse novo membro
(`_conectarPeer`). Simétrico ao que já aconteceu pra mim quando eu
entrei — é assim que a malha permanece **totalmente conectada**
(todo-com-todos) mesmo conforme novos membros entram: cada entrante novo
recebe a lista completa via `sync` e conecta em todo mundo; cada membro já
presente recebe `membroEntrou` e conecta no novo.

### `MembroSaiuMsg` — alguém foi embora

Remove da lista local, destrói a conexão de malha correspondente
(`_peers.remove(idQueSaiu)?.destruir()`) e **libera qualquer lock que esse
membro tivesse** (`boardState.liberarLocksDe`) — essa última linha é a
correção do bug do "lock órfão" (ver [[board-state]]).

### Qualquer outra coisa — conteúdo do quadro vindo do Coordenador

O `else` final é o que faz o Coordenador funcionar como "mais um peer da
malha" do ponto de vista de conteúdo — quando ele desenha algo, manda pela
**mesma conexão** que foi usada pra `entrar`/`sair`/`sync` (não abre uma
conexão de malha separada consigo mesmo, não faria sentido). Esse `else`
não existia numa versão anterior do código — era um bug real, descrito na
seção de bugs.

## Pipeline 3 — A malha (`_conectarPeer`, `_aoReceberConexaoDeMembro`, `_aoReceberDePeer`)

```dart
Future<void> _conectarPeer(MembroInfo info) async {
  if (info.id == meuId || _peers.containsKey(info.id)) return;
  try {
    final tcp = await TcpClient.conectar(info.ip, info.porta);
    _peers[info.id] = tcp;
    tcp.linhas.listen((linha) => _aoReceberDePeer(linha));
  } catch (_) {
    // Peer pode ter caído antes de conseguirmos conectar — sem retry.
  }
}
```

Guarda dupla no início: não conecta em si mesmo (`info.id == meuId`), e
não conecta de novo num peer já conhecido (`_peers.containsKey`) — sem
isso, receber o mesmo `MembroInfo` duas vezes (ex: via `sync` e depois via
`membroEntrou`, embora isso não devesse acontecer no fluxo normal)
abriria conexões duplicadas.

O `try/catch` sem fazer nada no `catch` é uma decisão consciente: se um
peer caiu entre o momento em que alguém mandou o `MembroInfo` dele e o
momento desta tentativa de conectar, **a malha simplesmente fica sem essa
conexão** — não há retry automático. Isso é uma limitação aceita (ver
seção de bugs/limitações).

```dart
void _aoReceberConexaoDeMembro(Socket socket) {
  final tcp = TcpClient.deSocket(socket);
  tcp.linhas.listen((linha) => _aoReceberDePeer(linha));
}
```

O lado "passivo" da malha — outro membro conectou em mim (chamou
`TcpClient.conectar(meuIp, meuPorta)` apontando pro meu
`_servidorLocal`). Note que essa conexão **nunca é guardada** em nenhum
mapa — diferente de `_peers` (que guarda conexões que *eu* abri), as
conexões aceitas aqui são "esquecidas" assim que o listener é registrado.
Isso funciona porque cada par de membros normalmente acaba com **duas**
conexões TCP entre eles (A conecta em B via `_conectarPeer`, E B conecta
em A da mesma forma, já que os dois recebem o `MembroInfo` um do outro) —
redundante, mas simples: cada lado só precisa se preocupar em mandar pelas
conexões que ele mesmo abriu (`_peers`), e em ouvir tudo que chega,
independente de quem abriu a conexão.

```dart
void _aoReceberDePeer(String linha) {
  final mensagem = decodificarMensagem(linha); // com try/catch real

  if (mensagem is NovoCoordenadorMsg) {
    _aoReceberNovoCoordenador(mensagem);
  } else {
    boardState.receber(mensagem);
  }
}
```

Quase tudo que chega de um peer é conteúdo do quadro
(`boardState.receber`). A única exceção é `NovoCoordenadorMsg` — a
mensagem de eleição, tratada separadamente (próxima seção). É justamente
porque a malha já existe entre todos os membros que o anúncio de novo
Coordenador pode ser entregue **sem precisar de nenhuma conexão nova**.

```dart
void _enviarParaTodos(BoardMessage mensagem) {
  final linha = codificarMensagem(mensagem);
  _coordenador?.enviarLinha(linha);
  for (final peer in _peers.values) { peer.enviarLinha(linha); }
}
```

É isso que está plugado em `boardState.onEnviar`. Manda pro Coordenador
**e** pra todos os peers — redundante de propósito (o Coordenador também
está, efetivamente, em `_peers` do ponto de vista conceitual, mas
fisicamente é uma conexão separada, `_coordenador`, por isso o código trata
os dois grupos distintamente em vez de unificar num só mapa).

## Pipeline 4 — Eleição: o que acontece quando o Coordenador cai

Esta é a parte mais elaborada do arquivo. Documentado em mais detalhe
teórico em [[exclusao-mutua-lamport]] (o espírito é o mesmo: convergência
determinística sem troca de mensagens extra) — aqui é o pipeline de código
de fato.

### Passo 1 — Detectar a queda

```dart
void _aoCoordenadorCair() {
  if (_saiu || _promovido != null || _elegendo) return;
  _elegendo = true;

  final coordenadorAntigoId = _coordenadorId;
  _membros = _membros.where((m) => m.id != coordenadorAntigoId).toList();
  _coordenadorId = '';
  boardState.liberarLocksDe(coordenadorAntigoId);
  notifyListeners();

  _eleger();
}
```

Chamado pelo `onDone`/`onError` da conexão `_coordenador` (ver Pipeline 1).
As três guardas no início evitam disparar a eleição mais de uma vez: se
**eu já saí** (`_saiu`), se **eu já fui promovido** (`_promovido != null`
— nesse caso eu *sou* o Coordenador agora, não faz sentido eleger de
novo), ou se **já estou no meio de uma eleição** (`_elegendo` — proteção
contra `onDone` e `onError` disparando os dois pra mesma conexão).

Três efeitos imediatos, **antes** de qualquer lógica de eleição: remove o
Coordenador morto da lista de membros, libera os locks que ele tivesse, e
chama `notifyListeners()` — é assim que o painel de participantes
atualiza **na hora**, mesmo que a eleição em si demore alguns
milissegundos pra resolver.

### Passo 2 — Decidir o vencedor, sem trocar nenhuma mensagem

```dart
Future<void> _eleger() async {
  final candidatos = {meuId, ..._membros.map((m) => m.id)};
  final vencedor = candidatos.reduce((a, b) => a.compareTo(b) >= 0 ? a : b);

  if (vencedor != meuId) {
    _elegendo = false;
    return;
  }

  await _tornarNovoCoordenador();
}
```

A regra é **"maior id (string) vence"** — não tem round de votação, não
tem troca de "quem está vivo?" mensagens (que é como o Bully clássico
funciona de verdade). A ideia é: como todo sobrevivente já tem
(aproximadamente) a mesma lista de membros — recebida via
`sync`/`membroEntrou` ao longo da sessão — cada um pode calcular o mesmo
resultado **localmente**, de forma independente, e todos vão chegar no
mesmo vencedor sem precisar perguntar nada a ninguém. É o mesmo princípio
do desempate de seleção por Lamport (mesma regra aplicada por todo mundo,
olhando o mesmo dado, converge sem comunicação extra) — só que aqui não
precisa nem de timestamp, porque não há uma "corrida em tempo real"
acontecendo (o evento de queda já é conhecido por todos antes da decisão).

Se eu não ganhei, só **espero** — `_elegendo = false` e `return`. O que
acontece depois é passivo: confio que o vencedor vai me avisar via
`NovoCoordenadorMsg` pela conexão de malha que **já tenho** com ele (não
preciso abrir nada novo).

### Passo 3 — Se eu ganhei: virar Coordenador de verdade

```dart
Future<void> _tornarNovoCoordenador() async {
  final coordenador = CoordinatorServer(
    boardState: boardState, meuId: meuId, meuNome: meuNome, nomeSala: nomeSala,
  );
  await coordenador.iniciar();
  coordenador.addListener(notifyListeners);

  final meuIp = _meuIp ?? await TcpClient.ipLocal();

  try {
    final nameService = await NameServiceClient.conectarAutomatico();
    try {
      await nameService.registrar(nome: nomeSala, ip: meuIp, porta: coordenador.porta, ativos: coordenador.membros.length);
    } finally { await nameService.fechar(); }
  } catch (_) {}

  final anuncio = codificarMensagem(NovoCoordenadorMsg(coordenadorId: meuId, ip: meuIp, porta: coordenador.porta));
  for (final peer in _peers.values) {
    peer.enviarLinha(anuncio);
    peer.destruir();
  }
  _peers.clear();
  await _coordenador?.fechar();

  _promovido = coordenador;
  _elegendo = false;
  notifyListeners();
}
```

Passo a passo:

1. **Cria e inicia um `CoordinatorServer` de verdade**, passando o
   **mesmo** `boardState` — nenhum conteúdo do quadro se perde nessa
   transição, porque é literalmente o mesmo objeto, só ganha um novo
   `ServerSocket`/papel em volta.
2. **`coordenador.addListener(notifyListeners)`** — daqui em diante,
   sempre que o `CoordinatorServer` interno chamar `notifyListeners()` (ex:
   alguém entrou/saiu), isso é repassado pros listeners do
   `CoordnatorClient` (que é o objeto que `board_screen.dart` está
   realmente escutando). É essa linha que faz o "disfarce" funcionar sem
   precisar trocar a referência guardada na UI.
3. **Re-registra a sala no Serviço de Nomes**, com o ip/porta novos —
   essa é a **única** escrita no catálogo depois da queda (ver
   [[coordinator-server]], seção da corrida corrigida).
4. **Manda `NovoCoordenadorMsg` pra cada peer que eu já tinha conectado**
   — usando as conexões de malha que **já existiam antes da eleição**
   (não abre nada novo pra fazer esse anúncio). Depois de mandar, destrói
   cada uma dessas conexões — elas vão ser refeitas naturalmente quando
   cada sobrevivente reconectar como membro formal do novo Coordenador
   (ver Passo 4).
5. **`_promovido = coordenador`** — a partir daqui, os getters
   (`coordenadorId`/`membros`/`notificacoes`, ver [[sala-conexao]]) passam
   a delegar pro `CoordinatorServer` interno.

### Passo 4 — Se eu NÃO ganhei: reconectar no vencedor

```dart
Future<void> _aoReceberNovoCoordenador(NovoCoordenadorMsg msg) async {
  if (_saiu || _promovido != null) return;
  if (_coordenadorId == msg.coordenadorId) return; // já sei, idempotente

  _elegendo = false;

  for (final peer in _peers.values) { peer.destruir(); }
  _peers.clear();
  await _coordenador?.fechar();

  await _conectarComoMembro(msg.ip, msg.porta);
}
```

Recebido via `_aoReceberDePeer` (ver Pipeline 3) — chega pela conexão de
malha que este sobrevivente já tinha com o vencedor (a mesma que o
vencedor usou pra mandar o anúncio, antes de destruí-la no Passo 3.4 — ou
seja, a mensagem **chega antes** do socket terminar de fechar do lado de
quem mandou, já que `enviarLinha` seguido de `destruir` ainda dá tempo do
TCP entregar o último pacote escrito).

Descarta toda a malha antiga (já não serve, o cenário mudou) e chama
`_conectarComoMembro` de novo — **o mesmo método usado na entrada
original** (Pipeline 1), o que dispara um `EntrarMsg` normal pro novo
Coordenador. O `SyncMsg` que volta disso só **confirma** o estado que este
cliente já tinha localmente (já tinha os mesmos objetos/locks, recebidos
ao vivo durante a sessão) — não há perda de dados, é mais uma formalidade
de "agora eu sou oficialmente membro do novo Coordenador" do que uma
sincronização de conteúdo real.

## `sair()` — considerando os dois papéis possíveis

```dart
@override
Future<void> sair() async {
  if (_saiu) return;
  _saiu = true;

  final promovido = _promovido;
  if (promovido != null) {
    await promovido.encerrar();
    return;
  }

  try {
    _coordenador?.enviarLinha(codificarMensagem(const SairMsg()));
    await _coordenador?.fechar();
  } catch (_) {}
  for (final peer in _peers.values) { peer.destruir(); }
  _peers.clear();
  await _servidorLocal?.close();
}
```

Se este cliente já foi promovido (`_promovido != null`), `sair()` delega
inteiramente pro `encerrar()` do `CoordinatorServer` interno — que já
sabe lidar com a lógica de "tinha membros? não remove do catálogo" (ver
[[coordinator-server]]). Senão, é o caminho normal: avisa o Coordenador
(`SairMsg`), fecha a conexão com ele, destrói toda a malha, fecha o
próprio `ServerSocket`.

## Bugs encontrados e corrigidos neste arquivo (histórico completo)

1. **Coordenador nunca aparecia na lista de membros pra quem entrava
   depois.** Causa: o Coordenador não se incluía na própria lista de
   `membros` (corrigido em `coordinator_server.dart`, mas o efeito
   visível era aqui — `_membros` recebido via `sync` nunca tinha o
   Coordenador). Corrigido junto com a introdução de `_meuInfo` no
   `CoordinatorServer`.
2. **Conteúdo do quadro vindo do Coordenador era descartado.**
   `_aoReceberDoCoordenador` só tratava `SyncMsg`/`MembroEntrouMsg`/
   `MembroSaiuMsg` — não tinha o `else` final. Mensagens de
   desenhar/colorir/etc. mandadas pelo Coordenador pela mesma conexão de
   entrar/sair eram simplesmente ignoradas.
3. **Sem detecção de queda do Coordenador, sem eleição.** Não havia
   `onDone`/`onError` na conexão `_coordenador` — a sala ficava "morta"
   (ninguém assumia) mesmo com gente presente, e o painel de membros não
   atualizava porque nenhum evento disparava `notifyListeners()`.
4. **Lock órfão ao um membro sair.** `MembroSaiuMsg` não chamava
   `boardState.liberarLocksDe` — um objeto selecionado por quem saiu
   ficava travado pra sempre.
5. **Relógio de Lamport resetado ao (re)entrar derrubava locks
   legítimos.** `SyncMsg` não levava a tabela de locks nem o relógio do
   Coordenador — quem (re)entrava começava com `_locks` vazio e
   `LamportClock` zerado, o que fazia a próxima seleção dele "ganhar"
   disputas contra locks mais antigos só por ter um número de lamport
   artificialmente baixo. Corrigido propagando `locks`/`lamportAtual` no
   `SyncMsg` (ver [[board-state]] e [[exclusao-mutua-lamport]] pro
   relato completo com exemplo).

## Limitações conhecidas (não são bugs corrigíveis sem mais trabalho)

- **Sem retry de conexão de malha** (`_conectarPeer`): se um peer estava
  caindo bem no momento em que outro tentava conectar nele, essa conexão
  de malha específica simplesmente não se forma, sem nenhuma tentativa
  posterior.
- **Eleição assume listas de membros consistentes entre sobreviventes.**
  Se dois membros tivessem visões levemente diferentes da lista (ex: uma
  mensagem `membroEntrou` ainda não tinha chegado a um deles no momento
  exato da queda do Coordenador), cada um poderia calcular um "vencedor"
  diferente — não há nenhuma reconciliação posterior pra esse caso raro de
  falhas quase-simultâneas.
- **Sem heartbeat ativo** — mesma limitação documentada em
  [[coordinator-server]]: só detecta queda quando o socket TCP realmente
  fecha, não quando o processo do outro lado trava sem fechar a conexão.
