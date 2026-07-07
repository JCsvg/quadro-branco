# Respostas às perguntas do professor — com trechos de código

> Fonte das perguntas: `.others/perguntas-professor.md` (perguntas feitas
> nos trabalhos da Emilly e do Pedro, que o professor tende a repetir na
> nossa bancada). Este arquivo responde **cada pergunta, uma por uma**,
> mostrando o trecho de código real do projeto que sustenta a resposta —
> não é só "o que dizer", é "aqui está exatamente onde isso acontece no
> código, e por quê".
>
> Aplicação: `frontend/lib/` (Flutter/Dart) — cliente e Coordenador rodam
> o mesmo app, o papel muda em runtime. Serviço de Nomes: `backend/src/`
> (Python) — só um catálogo de salas, não participa do quadro.

---

## Parte 1 — Perguntas feitas à Emilly

### 1. "Monitores (quem monitora o cliente)?"

**Resposta curta:** detecção **passiva** via eventos de socket TCP
(`onDone`/`onError`). Não existe ping ativo.

**Onde isso vive no código:** a conexão que um membro comum mantém com o
Coordenador é criada em `_conectarComoMembro`
(`frontend/lib/services/coordnator_client.dart`):

```dart
Future<void> _conectarComoMembro(String ip, int porta) async {
  _coordenador = await TcpClient.conectar(ip, porta);
  _coordenador!.linhas.listen(
    _aoReceberDoCoordenador,
    onDone: _aoCoordenadorCair,
    onError: (_) => _aoCoordenadorCair(),
  );
  ...
}
```

`onDone` dispara quando o outro lado fecha o socket de forma limpa (`FIN`);
`onError` dispara em falha de rede. Quando o processo do Coordenador
morre (ex: `Ctrl+C` no terminal, ou o app fecha), o sistema operacional
fecha o socket automaticamente — e é **esse** fechamento, refletido no
`Stream<String>` do Dart, que aciona `_aoCoordenadorCair()`:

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
(`frontend/lib/services/coordnator_client.dart`)

O mesmo padrão existe do lado do Coordenador para monitorar membros comuns,
em `_aoConectar` (`frontend/lib/services/coordinator_server.dart`):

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

**O que isso NÃO cobre:** um processo que **trava** (deadlock, loop
infinito, CPU 100%) mas mantém o socket TCP aberto — nesse caso nem
`onDone` nem `onError` disparam, porque, do ponto de vista da camada TCP,
a conexão continua "viva" (nenhum FIN, nenhum RST). Isso é uma limitação
documentada explicitamente:

```dart
// services/heartbeat_service.dart: ainda não existe um heartbeat ativo
// (ping periódico) — a detecção de queda hoje é passiva, via onDone/onError
// do socket TCP quando ele fecha. Funciona bem pra "processo morreu"
// (o socket fecha), mas não detecta um processo travado que mantém o
// socket aberto sem responder.
```

**Na bancada:** "a detecção é 100% passiva, via os callbacks nativos do
socket TCP do Dart (`onDone`/`onError`). Não implementamos um heartbeat
ativo (ping/pong periódico) — o arquivo `heartbeat_service.dart` existe no
esqueleto do projeto mas está vazio, é uma pendência conhecida. A
limitação real é: se um processo travar sem fechar o socket, não
detectamos a queda."

---

### 2. "Quantidade de salas?"

**Resposta curta:** ilimitada. Cada sala é uma entrada num `dict` Python
no Serviço de Nomes.

```python
@dataclass(frozen=True)
class Sala:
    nome: str
    ip: str
    porta: int
    ativos: int = 0
    ...

class Catalogo:
    def __init__(self) -> None:
        self._salas: dict[str, Sala] = {}
        self._trava = threading.Lock()

    def registrar(self, nome: str, ip: str, porta: int, ativos: int = 0) -> Sala:
        sala = Sala(nome=nome, ip=ip, porta=porta, ativos=ativos)
        with self._trava:
            self._salas[nome] = sala
        return sala
```
(`backend/src/registro.py`)

Cada sala tem seu próprio Coordenador (um `CoordinatorServer` rodando
dentro do app de quem a criou) e sua própria malha de peers — não existe
limite artificial de número de salas simultâneas, só o limite prático de
memória/portas TCP disponíveis na máquina. Criar uma sala nova é só:
abrir o app → "Criar Sala" → escolher um nome que ainda não exista no
catálogo (o `dict` usa `nome` como chave, então dois registros com o
mesmo nome se sobrescrevem — ver pergunta sobre eleição, é assim que o
re-registro após eleição funciona).

`Sala` é `frozen=True` (imutável) — "atualizar" uma sala não edita a
instância, cria uma nova e substitui a entrada no dict. Isso evita bugs de
mutação compartilhada entre as threads que atendem cada conexão.

---

### 3. "Ingressar em mais de uma sala diferente?"

**Resposta curta:** não é suportado hoje, por decisão de interface — não
por limitação da arquitetura.

O app guarda a conexão ativa numa única variável de estado global
(`RouteEntry.conexao`, ver `frontend/lib/core/` — signals de navegação).
Quando o usuário sai de uma sala ou entra em outra, a navegação
(`goTo(RouteEntry(sala: ...))`) descarta a conexão anterior chamando
`sair()` nela antes de criar uma nova `CoordnatorClient`/`CoordinatorServer`.

Tecnicamente, nada no `CoordnatorClient` (`frontend/lib/services/coordnator_client.dart`)
o impede de existir em paralelo com outra instância — cada instância
carrega seu próprio `BoardState`, `_peers`, `_servidorLocal` (porta própria,
já que o bind usa porta `0` = "o SO escolhe uma livre"). A limitação é
puramente de UI: a tela do quadro (`board_screen.dart`) assume "uma
conexão ativa por vez".

**Na bancada:** "uma sala por cliente por vez, por decisão de interface.
A arquitetura distribuída em si suporta múltiplas salas simultâneas no
servidor (o Serviço de Nomes cataloga quantas quiser), mas o app não
expõe múltiplas conexões simultâneas na mesma tela."

---

### 4. "Eleição?"

**Resposta curta:** regra determinística **maior id vence**, sem troca de
mensagens de votação — o Bully "sem o ping-pong do Bully".

```dart
/// Regra determinística: maior id entre os sobreviventes vence. Todo
/// membro aplica a mesma regra sobre (aproximadamente) a mesma lista de
/// sobreviventes, então converge pro mesmo vencedor sem troca de
/// mensagens extra.
Future<void> _eleger() async {
  final candidatos = {meuId, ..._membros.map((m) => m.id)};
  final vencedor = candidatos.reduce((a, b) => a.compareTo(b) >= 0 ? a : b);

  if (vencedor != meuId) {
    // Não sou eu — espero o NovoCoordenadorMsg de quem ganhou, que chega
    // pela conexão de malha que já tenho com ele.
    _elegendo = false;
    return;
  }

  await _tornarNovoCoordenador();
}
```
(`frontend/lib/services/coordnator_client.dart`)

**Por que não precisa de troca de mensagens:** cada membro sobrevivente já
tem (aproximadamente) a mesma lista de membros — recebida ao vivo, durante
toda a sessão, via `SyncMsg` (na entrada) e `MembroEntrouMsg`/`MembroSaiuMsg`
(a cada entrada/saída). Então, no momento em que o Coordenador cai, **cada
um calcula localmente** o mesmo conjunto `candidatos` e a mesma regra
`reduce` — todos convergem no mesmo vencedor sem perguntar nada a ninguém.
Isso é conceitualmente o mesmo princípio do desempate de seleção por
Lamport (ver pergunta 6): a regra é uma função pura sobre um dado
compartilhado, então todo mundo que aplicar a mesma função no mesmo dado
chega no mesmo resultado.

**O que o vencedor faz** (`_tornarNovoCoordenador`):

```dart
Future<void> _tornarNovoCoordenador() async {
  final coordenador = CoordinatorServer(
    boardState: boardState, meuId: meuId, meuNome: meuNome, nomeSala: nomeSala,
  );
  await coordenador.iniciar();          // sobe um ServerSocket de verdade
  coordenador.addListener(notifyListeners);

  final meuIp = _meuIp ?? await TcpClient.ipLocal();
  final nameService = await NameServiceClient.conectarAutomatico();
  await nameService.registrar(nome: nomeSala, ip: meuIp, porta: coordenador.porta, ativos: coordenador.membros.length);

  final anuncio = codificarMensagem(NovoCoordenadorMsg(coordenadorId: meuId, ip: meuIp, porta: coordenador.porta));
  for (final peer in _peers.values) {
    peer.enviarLinha(anuncio);
    peer.destruir();
  }
  _promovido = coordenador; // a partir daqui delega getters pro CoordinatorServer
}
```

Passo a passo: (1) sobe um `CoordinatorServer` real reaproveitando o
**mesmo `BoardState`** (nada do conteúdo do quadro se perde — é o mesmo
objeto Dart, só ganha um papel novo em volta); (2) re-registra a sala no
Serviço de Nomes com o **mesmo nome**, mas ip/porta novos — o
`Catalogo.registrar` do backend é um *upsert*, então isso simplesmente
sobrescreve a entrada antiga; (3) manda `NovoCoordenadorMsg` usando as
conexões de malha que **já existiam antes** (não abre nada novo pra
avisar); (4) `_promovido = coordenador` — a partir daqui os getters
(`membros`, `coordenadorId`) passam a delegar pro `CoordinatorServer`
interno, então a UI (`board_screen.dart`) nem percebe a troca de papel.

Quem perdeu só espera — recebe o `NovoCoordenadorMsg` pela malha e
reconecta:

```dart
Future<void> _aoReceberNovoCoordenador(NovoCoordenadorMsg msg) async {
  if (_saiu || _promovido != null) return;
  if (_coordenadorId == msg.coordenadorId) return; // idempotente

  for (final peer in _peers.values) { peer.destruir(); }
  _peers.clear();
  await _coordenador?.fechar();

  await _conectarComoMembro(msg.ip, msg.porta); // dispara EntrarMsg normal
}
```

---

### 5. "Envio dos desenhos?"

**Resposta curta:** malha direta (mesh), sem passar pelo Coordenador —
com atomicidade via 2PC.

Quando o Coordenador do lado dele desenha, coloriza etc., o próprio
`boardState.onEnviar` é ligado a `_enviarComDoisFases`:

```dart
Future<void> iniciar({int porta = 0}) async {
  _servidor = await ServerSocket.bind(InternetAddress.anyIPv4, porta);
  ...
  _servidor!.listen(_aoConectar);
  // O Coordenador também é um peer na malha: operações de conteúdo
  // usam 2PC.
  boardState.onEnviar = _enviarComDoisFases;
}
```
(`frontend/lib/services/coordinator_server.dart`)

E do lado de um membro comum, `CoordnatorClient` faz o equivalente,
mandando **direto pra todos os peers da malha e pro Coordenador**, sem
retransmissão intermediária:

```dart
void _enviarComDoisFases(BoardMessage mensagem) {
  if (mensagem is SelecionarMsg || mensagem is DesselecionarMsg) {
    _enviarDireto(mensagem); // Lamport, sem 2PC — ver pergunta 6
    return;
  }
  final totalPeers = _peers.length + (_coordenador != null ? 1 : 0);
  if (totalPeers == 0) return;

  final transacaoId = const Uuid().v4();
  final prepMsg = PrepararMsg(transacaoId: transacaoId, originadorId: meuId, operacao: mensagem.toJson());
  _txPendentes[transacaoId] = _TxState(total: totalPeers);
  _coordenador?.enviarLinha(codificarMensagem(prepMsg));
  for (final peer in _peers.values) { peer.enviarLinha(codificarMensagem(prepMsg)); }

  _txPendentes[transacaoId]!.timer = Timer(const Duration(seconds: 2), () => _abortarTransacao(transacaoId));
}
```
(`frontend/lib/services/coordnator_client.dart`)

O protocolo no fio (`desenhar`/`colorir`/`preencher`/`remover`):

```
Originator         Peer A             Peer B
    |-- PrepararMsg --> |                  |
    |-- PrepararMsg ----------------------> |
    | <-- PrepararOk --|                  |
    | <-- PrepararOk ----------------------|
    |-- CommitarMsg --> |  (aplica op)    |
    |-- CommitarMsg ----------------------> |  (aplica op)
```

Se algum peer não responder em 2s, o originador manda `AbortarMsg` em vez
de `CommitarMsg`, e os peers descartam a operação bufferizada. Do lado de
quem recebe (`resource manager`), a operação **não é aplicada
imediatamente** ao chegar `PrepararMsg` — é só guardada:

```dart
} else if (mensagem is PrepararMsg) {
  boardState.receberPrepare(mensagem.transacaoId, decodificarMensagem(jsonEncode(mensagem.operacao)));
  final ok = codificarMensagem(PrepararOkMsg(transacaoId: mensagem.transacaoId));
  // ... responde direto ao originador (por meuId em originadorId)
}
```

Só quando `CommitarMsg` chega é que `receberCommit` aplica de fato no
`BoardState` local, sem re-broadcastar (a operação já foi acordada pela
rede). **`selecionar`/`desselecionar` ficam fora do 2PC** de propósito —
ver próxima pergunta.

**O Coordenador nunca retransmite conteúdo** — ele só espelha (aplica no
seu próprio `BoardState`, pra poder montar o `SyncMsg` de quem entra
depois), mas quem originou a mensagem já mandou direto pra todos.

---

### 6. "Travar os objetos também?"

**Resposta curta:** sim, lock **por objeto**, resolvido com relógio de
Lamport — sem árbitro central.

```dart
class LamportClock {
  int _relogio = 0;
  int get valor => _relogio;

  int tick() {
    _relogio += 1;
    return _relogio;
  }

  void observar(int recebido) {
    if (recebido > _relogio) { _relogio = recebido; }
  }
}
```
(`frontend/lib/core/protocol/lamport_clock.dart`)

Regra de uso: **todo envio** chama `tick()` antes de mandar a mensagem;
**toda recepção** chama `observar()` com o lamport recebido — isso mantém
o relógio de cada cliente sempre "adiante" de qualquer coisa que ele já
viu passar pela rede.

Ao selecionar um objeto (`BoardState.selecionarLocal`):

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
(`frontend/lib/state/board_state.dart`)

O desempate, aplicado por **todo peer** que recebe a mensagem de seleção
(inclusive quem já achava que tinha ganho):

```dart
int compararReivindicacoes({required int lamportA, required String clienteA, required int lamportB, required String clienteB}) {
  if (lamportA != lamportB) return lamportA - lamportB;
  return clienteA.compareTo(clienteB);
}

void _reconciliarSelecao(String objetoId, String clienteId, int lamport) {
  final atual = _locks[objetoId];
  if (atual == null) { _locks[objetoId] = LockInfo(donoId: clienteId, lamport: lamport); return; }
  if (atual.donoId == clienteId) return;

  final novaVence = compararReivindicacoes(
    lamportA: lamport, clienteA: clienteId,
    lamportB: atual.lamport, clienteB: atual.donoId,
  ) < 0;

  if (novaVence) { _locks[objetoId] = LockInfo(donoId: clienteId, lamport: lamport); }
}
```

Regra: **menor lamport vence**; empate exato desempata por `clienteId` em
ordem léxica. O ponto-chave: essa função olha só o **conteúdo** das duas
reivindicações (nunca a ordem em que chegaram pela rede) — então **todo**
peer que aplicar essa mesma comparação chega no mesmo resultado, mesmo
recebendo as mensagens conflitantes em ordens diferentes (exemplo
completo, com Ana/Lucas/Sofia/Mateus, em
`.obsidian/conn-client/exclusao-mutua-lamport.md`).

**Todo método de edição é protegido pelo lock:**

```dart
bool souDonoDe(String objetoId) => donoDe(objetoId) == meuClienteId;
```

`colorirLocal`/`preencherLocal`/`removerLocal`/`desselecionarLocal` todos
começam com `if (!souDonoDe(objetoId)) return;` — sem ter ganho a
seleção primeiro, nenhuma dessas ações tem efeito algum.

**Lock órfão ao alguém sair:**

```dart
void liberarLocksDe(String donoId) {
  final travados = _locks.entries.where((e) => e.value.donoId == donoId).map((e) => e.key).toList();
  if (travados.isEmpty) return;
  for (final objetoId in travados) { _locks.remove(objetoId); }
  notifyListeners();
}
```

Chamado tanto em `CoordinatorServer._removerMembro` quanto em
`CoordnatorClient` (ao receber `MembroSaiuMsg`, e na queda do próprio
Coordenador) — assim, um objeto travado por quem saiu não fica preso pra
sempre; a liberação é derivada do mesmo evento de membresia que já
chegaria de qualquer forma, sem mensagem de rede nova.

---

## Parte 2 — Perguntas do Pedro

### Arquitetura e inicialização

**"O que precisa ser iniciado na máquina?"**

1. Serviço de Nomes (`backend/src/main.py`, ou via Docker
   `docker/docker-compose.yml`) — uma vez, em qualquer máquina acessível
   pela rede.
2. O app Flutter, em cada máquina participante — **não** existe um
   processo "servidor" separado a instalar: o próprio app, dependendo de
   quem clica "Criar Sala", sobe o `CoordinatorServer` internamente.

```python
def executar(self) -> None:
    self._socket = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    self._socket.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    self._socket.bind((self.cfg.endereco, self.cfg.porta))
    self._socket.listen(self.cfg.fila_conexoes)
    while not self._parar.is_set():
        conexao, origem = self._socket.accept()
        threading.Thread(target=self._atender, args=(conexao, origem), daemon=True).start()
```
(`backend/src/servidor.py`)

**"Quando inicia o cliente, marca de alguma forma 'quero ser
coordenador', ou o primeiro cliente vira automaticamente?"**

Não tem flag nenhuma — **quem cria a sala** (`create_screen.dart`, botão
"Criar Sala") é quem instancia um `CoordinatorServer` diretamente:

```dart
Future<void> iniciar({int porta = 0}) async {
  _servidor = await ServerSocket.bind(InternetAddress.anyIPv4, porta);
  final ip = await TcpClient.ipLocal();
  _meuInfo = MembroInfo(id: _meuId, nome: meuNome, ip: ip, porta: _servidor!.port);
  _servidor!.listen(_aoConectar);
  boardState.onEnviar = _enviarComDoisFases;
}
```

Quem entra numa sala existente (`view_screen.dart`, botão "Entrar")
instancia um `CoordnatorClient` em vez disso. Não existe "eleição do
primeiro" — o papel é decidido pela **ação da UI**, não por um protocolo
de descoberta. `InternetAddress.anyIPv4` é o `0.0.0.0` do Dart — escuta em
todas as interfaces de rede, não só `localhost`, senão ninguém de fora
conseguiria se conectar.

**"Único quadro ou vários? Como se cria um quadro novo?"**

Vários — cada sala tem seu próprio `BoardState`. O Serviço de Nomes
cataloga todas: `Catalogo._salas: dict[str, Sala]`. Criar um quadro novo é
criar uma sala nova, com um nome que ainda não exista no catálogo.

---

### Comunicação

**"Qual protocolo de comunicação vocês usaram?"**

TCP puro (`socket.SOCK_STREAM` no Python, `Socket`/`ServerSocket` no
Dart), com **JSON por linha**: cada mensagem é um objeto JSON terminado
por `\n`. Isso resolve o problema de TCP não preservar fronteiras de
mensagem (um `recv()`/pacote pode conter meia mensagem, uma mensagem
inteira, ou várias coladas).

Do lado Python (`backend/src/servidor.py`), isso é feito manualmente com
um buffer de bytes:

```python
buffer = b""
while not self._parar.is_set():
    pedaco = conexao.recv(4096)
    if not pedaco:
        break
    buffer += pedaco
    while b"\n" in buffer:
        linha, buffer = buffer.split(b"\n", 1)
        resposta = self._processar(linha.decode("utf-8", "replace"))
        conexao.sendall(codificar(resposta))
```

Do lado Dart (`frontend/lib/core/network/tcp_client.dart`), o mesmo
padrão, só que usando o `LineSplitter` pronto do `dart:convert`:

```dart
_linhas = _socket
    .cast<List<int>>()
    .transform(utf8.decoder)   // lida com multi-byte UTF-8 partido entre pacotes
    .transform(const LineSplitter())  // acumula até achar \n, emite a linha
    .asBroadcastStream();
```

O `utf8.decoder` merece nota: se um caractere multi-byte (acento, emoji)
for cortado ao meio entre dois pacotes TCP, ele guarda o byte incompleto
internamente até completar — sem isso, o parse JSON quebraria
esporadicamente em mensagens com acentuação, dependendo de como o SO
fragmentou os pacotes.

Os dois lados também desativam o algoritmo de Nagle:

```dart
socket.setOption(SocketOption.tcpNoDelay, true);
```

Sem isso, o SO tentaria agrupar pacotes pequenos antes de mandar (até
~40ms de espera) — ruim pra um traço de desenho que precisa aparecer em
tempo real nos outros clientes.

---

### Recuperação e heartbeat

**"Como fizeram a recuperação quando cai o coordenador do quadro?"**
Eleição determinística (ver pergunta 4 da Emilly) — nenhuma mensagem
extra de votação, porque a lista de membros já está compartilhada via
malha.

**"Por que implementaram o heartbeat assim? O que queriam fazer com
ele?"**

Não implementamos heartbeat ativo — a resposta honesta é que a detecção é
inteiramente passiva (`onDone`/`onError`, ver pergunta 1). O arquivo
`frontend/lib/services/heartbeat_service.dart` existe no esqueleto do
projeto mas está **vazio (0 bytes)** — é uma pendência documentada, não
algo escondido.

**"Por que o coordenador precisa pingar os clientes?"** — no nosso
projeto, ele **não pinga**. O mecanismo é o inverso: o **membro** detecta
a queda do Coordenador (via `_aoCoordenadorCair`), não o Coordenador que
monitora os membros com ping. O Coordenador também detecta queda de
membros, mas via o mesmo mecanismo passivo (`onDone`/`onError` na conexão
aceita, não ping ativo):

```dart
conectado.sub = tcp.linhas.listen(
  (linha) => _aoReceberLinha(conectado, linha),
  onDone: () => _removerMembro(conectado.membroId),
  onError: (_) => _removerMembro(conectado.membroId),
);
```

A limpeza de locks de quem caiu é disparada por esse mesmo evento
(`_removerMembro` → `boardState.liberarLocksDe(id)`), não por um ping
separado.

---

### Escala

**"Isso não escala mal?"**

Reconhecemos: **malha O(n²)** de conexões TCP — cada membro abre conexão
direta com todos os outros (`_peers: Map<String, TcpClient>`, uma por
membro). Com `n` membros na sala, o total de conexões na malha é da ordem
de `n(n-1)/2`. Pra dezenas de usuários no mesmo quadro isso fica
impraticável (centenas de sockets abertos por processo). A escolha foi
consciente: o tradeoff aceito foi "sem ponto único de falha no
**relay de conteúdo**" (se o Coordenador retransmitisse tudo e caísse no
meio, o conteúdo se perderia parcialmente) **em troca de** pior escala de
conexões.

```dart
Future<void> _conectarPeer(MembroInfo info) async {
  if (info.id == meuId || _peers.containsKey(info.id)) return;
  final tcp = await TcpClient.conectar(info.ip, info.porta);
  _peers[info.id] = tcp;
  tcp.linhas.listen((linha) => _aoReceberDePeer(linha));
}
```
(`frontend/lib/services/coordnator_client.dart`) — chamado uma vez pra
cada membro conhecido, tanto na entrada (`SyncMsg`) quanto quando alguém
novo chega (`MembroEntrouMsg`).

**"Quando faz um risco, para onde vai a informação?"** — todo cliente
tem uma cópia completa e sempre atualizada do quadro (o `BoardState` é um
espelho em cada nó) — vantagem clara na eleição (não precisa transferir
o quadro pro novo Coordenador, ele já tem tudo), desvantagem na escala
(cada alteração precisa ser mandada `n-1` vezes pelo originador, uma por
peer).

---

### Fluxo do desenho (broadcast)

**"Quando faço um risco, vai para quem? Para o coordenador?"**

Direto pra **todos**, mesh — o Coordenador recebe uma cópia só como "mais
um peer" (pra manter seu `BoardState` sincronizado, poder montar o próximo
`SyncMsg`), mas não participa da entrega aos demais.

**"O coordenador irradia o quê: só a alteração, ou o quadro inteiro?"**

O Coordenador **não irradia conteúdo nenhum** — quem irradia é sempre
quem originou a ação, direto pra malha. O Coordenador só irradia eventos
de **membresia**:

```dart
void _aoEntrar(_ConexaoPendente conectado, EntrarMsg msg) {
  ...
  conectado.tcp.enviarLinha(codificarMensagem(SyncMsg(
    membroId: info.id, coordenadorId: coordenadorId,
    objetos: boardState.objetos, membros: membros,
    locks: boardState.locksParaSync, lamportAtual: boardState.relogio.valor,
  )));
  _broadcastExceto(info.id, MembroEntrouMsg(membro: info));
  ...
}
```

`SyncMsg` (quadro inteiro) só vai **pra quem acabou de entrar**, uma vez.
`MembroEntrouMsg`/`MembroSaiuMsg` (só o evento de entrada/saída, não o
quadro) vão pra todos os outros já presentes.

---

### Eleição e o `self-lock` (ponto mais cobrado no colega)

**"De onde vem a cópia do quadro quando o coordenador cai e alguém
assume?"**

Todos os membros já têm a cópia completa — cada alteração de conteúdo
chega em todo mundo via a malha (2PC garante isso atomicamente). O
`BoardState` de cada nó já é um espelho completo antes mesmo da eleição
acontecer. Quando o vencedor sobe seu `CoordinatorServer`, ele passa o
**mesmo** `BoardState` que já tinha como membro comum:

```dart
final coordenador = CoordinatorServer(
  boardState: boardState, // o MESMO objeto, não um novo
  meuId: meuId, meuNome: meuNome, nomeSala: nomeSala,
);
```

**"Precisa desse `self-lock` na eleição? Deu erro alguma vez?"**

**Não — e é justamente esse o ponto que o professor criticou no
colega.** No nosso projeto, a eleição não usa nenhum lock. Como mostrado
na pergunta 4, a regra `max(id)` é uma função pura sobre um conjunto de
candidatos que todo sobrevivente já conhece — não há seção crítica pra
proteger, porque não há um recurso compartilhado sendo disputado em tempo
real (o "recurso" é a decisão em si, e ela é determinística: dado o mesmo
input, todo mundo produz o mesmo output, sem precisar de exclusão mútua
nem de comunicação extra).

**Edge case honesto (documentado, não escondido):** se dois nós
iniciarem a eleição simultaneamente com listas de membros levemente
diferentes (ex: uma mensagem `MembroSaiuMsg` ainda não chegou a um
deles), no pior caso dois `CoordinatorServer` sobem ao mesmo tempo — um
deles falha ao tentar se registrar no Serviço de Nomes (`registrar` é
upsert, então na verdade não "falha", só perde a corrida: o `dict` fica
com o último a escrever), e os peers acabam recebendo dois
`NovoCoordenadorMsg` e ficam com o último que chegar. É um edge case
aceitável, sem lock nenhum envolvido.

---

### Lock por objeto

**"Como implementaram o lock? Está travando por objeto?"**

Sim — travamento **por objeto individual** (`Map<String objetoId,
LockInfo> _locks`), não um conceito global de "seleção". Ver pergunta 6
(Emilly) para o código completo com Lamport clock.

---

### Bug observado na demonstração do colega — aplicado ao nosso projeto

**"Após a eleição, o estado de quem está segurando o quê não é
transferido"**

Esse bug **foi identificado e corrigido** neste projeto antes da entrega
(em 2026-06-26). Causa raiz: o `SyncMsg` (mandado pelo Coordenador a quem
entra/reentra) só levava `objetos` e `membros` — **não** levava a tabela
de locks nem o relógio de Lamport atual.

**Sintoma antes da correção:** quem (re)entrava (inclusive um sobrevivente
reconectando no novo Coordenador após a eleição) começava com `_locks`
vazio e `LamportClock` zerado. Como o desempate usa "menor lamport
vence", o relógio zerado fazia a próxima seleção desse cliente **ganhar
por engano** contra locks legítimos e mais antigos — o sintoma relatado
era literalmente "eu seleciono algo, alguém sai e reentra, ele consegue
selecionar o mesmo objeto e eu não consigo mais editar".

**Correção** — `SyncMsg` ganhou dois campos:

```dart
SyncMsg(
  membroId: info.id,
  coordenadorId: coordenadorId,
  objetos: boardState.objetos,
  membros: membros,
  locks: boardState.locksParaSync,      // <- adicionado
  lamportAtual: boardState.relogio.valor, // <- adicionado
)
```

E `_receberSync`, do lado de quem entra, passou a **popular** em vez de só
limpar:

```dart
void _receberSync(SyncMsg mensagem) {
  _objetos..clear()..addEntries(mensagem.objetos.map((o) => MapEntry(o.id, o)));
  _locks..clear()..addEntries(mensagem.locks.map((l) =>
      MapEntry(l.objetoId, LockInfo(donoId: l.donoId, lamport: l.lamport))));
  relogio.observar(mensagem.lamportAtual);
}
```
(`frontend/lib/state/board_state.dart`)

Com isso, quem (re)entra já sabe o que está travado (nem tenta
selecionar) e o relógio dele já está adiante do que já existia no
sistema — nenhuma seleção legítima é mais derrubada por um relógio
"atrasado". Testado em `frontend/test/sincronizacao_quadro_test.dart`
("meu lock sobrevive quando outro membro sai e reentra na sala").

---

### Concorrência e fila no coordenador

**"Se dois clientes fizerem alterações ao mesmo tempo, o que
acontece?"**

Dois mecanismos diferentes, dependendo do tipo de operação:

1. **Conteúdo (`desenhar`/`colorir`/`preencher`/`remover`):** 2PC garante
   atomicidade — a operação chega em todos os peers ou é abortada em
   todos (ver pergunta 5). Não há ordenação global entre operações
   concorrentes de objetos diferentes (não precisa: são independentes).
2. **Seleção do mesmo objeto:** Lamport + desempate determinístico
   (pergunta 6) — não precisa de fila, porque a "ordem" que importa é
   causal (lamport), não a ordem de chegada no Coordenador.

**"Vocês não estão implementando fila no coordenador, né? Estão só
confiando no TCP?"**

Correto, não temos fila explícita — mas isso não é um problema da forma
que foi no colega, porque **o Coordenador não é árbitro de conteúdo**:
ele só recebe como mais um peer (`boardState.receber(mensagem)`, nunca
retransmite). A "fila implícita" que existe é a garantia de ordem do TCP
**dentro de uma única conexão** — suficiente para eventos de membresia
(`entrar`/`sair`), que realmente só o Coordenador processa e que
precisam ser vistos em ordem.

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
(`frontend/lib/services/coordinator_server.dart`)

---

### Teste distribuído

**"Chegaram a testar com dois computadores separados?"**

Não foi testado com máquinas fisicamente separadas — mas o código **já
suporta isso** sem mudança estrutural. O ponto de configuração é
`NameServiceClient.conectarAutomatico(hostManual: 'IP')`:

```dart
static Future<NameServiceClient> conectarAutomatico({int porta = kPortaServicoDeNomes, String? hostManual}) async {
  if (hostManual != null) return conectar(hostManual, porta: porta);

  final ipLocal = await TcpClient.ipLocal();
  try {
    return await conectar(ipLocal, porta: porta);
  } catch (_) {
    return conectar('localhost', porta: porta);
  }
}
```

E a descoberta de IP não usa `localhost` fixo:

```dart
static Future<String> ipLocal() async {
  final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
  for (final interface in interfaces) {
    for (final endereco in interface.addresses) {
      if (!endereco.isLoopback) return endereco.address;
    }
  }
  return InternetAddress.loopbackIPv4.address;
}
```
(`frontend/lib/core/network/tcp_client.dart`)

E os binds usam `0.0.0.0` (todas as interfaces), não `127.0.0.1`:

```dart
_servidor = await ServerSocket.bind(InternetAddress.anyIPv4, porta);
```

O que faltaria pra testar de verdade em duas máquinas: passar
`hostManual` com o IP real de quem hospeda o Serviço de Nomes (não é
descoberta de serviço de verdade — sem broadcast/mDNS — só elimina a
necessidade de hardcodar host pra teste local). A crítica do professor ao
colega foi "IPs fixos em `localhost`" — **esse não é o caso aqui**: a
descoberta automática via `ipLocal()` foi testada manualmente (conexão
direta pelo IP de rede real da máquina, não só `127.0.0.1`), então o
código está pronto pra rede real, só não foi verificado em hardware
fisicamente separado.

---

### Roteiro de demonstração (o que o professor tende a pedir na bancada)

1. Subir o Serviço de Nomes (`python backend/src/main.py` ou
   `docker compose up` em `docker/`).
2. Abrir 2+ instâncias do app Flutter, criar uma sala numa (`create_screen`),
   entrar nas outras (`view_screen` → lista real vinda de
   `NameServiceClient.listar()`).
3. Desenhar em um cliente, mostrar que aparece em tempo real nos outros
   (mesh — sem passar pelo Coordenador, ver pergunta 5).
4. Simular queda do Coordenador (fechar o processo/`Ctrl+C`) e mostrar a
   eleição automática: o membro de maior `id` assume, sala continua
   registrada no Serviço de Nomes com o endereço novo (`registrar` é
   upsert — mesma chave, ip/porta atualizados).
5. Testar o lock: selecionar um objeto num cliente, derrubar esse
   cliente, mostrar que o objeto é liberado no resto (`liberarLocksDe`)
   e pode ser selecionado por outro.
6. (Se pedido) Mostrar o 2PC: um `PrepararMsg`/`CommitarMsg` pode ser
   seguido em log/print, ou explicar verbalmente o timeout de 2s se um
   peer não responder.
