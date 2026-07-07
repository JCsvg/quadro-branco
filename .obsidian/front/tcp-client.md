# `tcp_client.dart` — wrapper de socket

> Arquivo: `frontend/lib/core/network/tcp_client.dart`. Usado por
> praticamente tudo que fala rede no projeto — `name_service_client.dart`,
> `coordinator_server.dart`, `coordnator_client.dart`. Ver [[visao-geral]] e
> `.obsidian/conn-back/name-service-client.md`.

## Por que existe

`dart:io` já dá um `Socket`/`ServerSocket` cru. `TcpClient` existe só pra
não repetir, em quatro lugares diferentes, a mesma receita de "transformar
bytes crus numa stream de linhas de texto" — que é exatamente o que o
`servidor.py` faz manualmente em Python com um buffer + `split(b"\n")` (ver
`.obsidian/back/servidor.md`). Em Dart, o `dart:convert` já tem um
`LineSplitter` pronto, então a versão Dart é bem mais curta.

```dart
class TcpClient {
  TcpClient._(this._socket) {
    _linhas = _socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .asBroadcastStream();
  }

  final Socket _socket;
  late final Stream<String> _linhas;
  ...
}
```

A cadeia de `.transform()` é um pipeline de streams:
1. `_socket` por si só já é um `Stream<Uint8List>` (bytes crus chegando da
   rede, em pedaços arbitrários — TCP não preserva fronteiras de mensagem).
2. `.cast<List<int>>()` — só satisfaz o tipo que `utf8.decoder` espera
   (`Uint8List` já é um `List<int>`, isso é cosmético pro analisador).
3. `utf8.decoder` — decodifica bytes UTF-8 em `String`, **lidando
   corretamente com multi-byte characters partidos entre dois pacotes TCP**
   (ex: um emoji ou acento cujo byte final só chega no próximo pacote — o
   decoder guarda o byte incompleto internamente até completar).
4. `LineSplitter()` — acumula caracteres até achar `\n`, emite a linha
   completa (sem o `\n`), repete. Isso é o equivalente exato do
   `buffer.split(b"\n", 1)` em loop que o `servidor.py` faz na mão.
5. `.asBroadcastStream()` — **importante**: por padrão, uma `Stream` em
   Dart só aceita **um** listener (é "single-subscription"). Sem isso, se
   dois lugares do código tentassem fazer `tcp.linhas.listen(...)`, o
   segundo daria erro em runtime (`Bad state: Stream has already been
   listened to`). `asBroadcastStream()` converte pra multi-listener. Na
   prática, hoje cada `TcpClient` só tem um único listener mesmo — é mais
   uma garantia defensiva do que algo explorado ativamente.

## Duas formas de criar

```dart
static Future<TcpClient> conectar(String host, int porta, {Duration timeout = ...}) async {
  final socket = await Socket.connect(host, porta, timeout: timeout);
  socket.setOption(SocketOption.tcpNoDelay, true);
  return TcpClient._(socket);
}

factory TcpClient.deSocket(Socket socket) {
  socket.setOption(SocketOption.tcpNoDelay, true);
  return TcpClient._(socket);
}
```

- **`conectar`**: o lado que **inicia** a conexão (`Socket.connect`) — usado
  por quem entra numa sala (`CoordnatorClient` conectando no Coordenador,
  ou conectando direto num peer da malha) e por `NameServiceClient`.
- **`deSocket`**: o lado que **aceita** uma conexão recebida via
  `ServerSocket.listen()` — usado por `CoordinatorServer._aoConectar` e por
  `CoordnatorClient._aoReceberConexaoDeMembro`. O `Socket` já existe (veio
  do `ServerSocket`), só precisa ser envolvido.

Os dois ligam `SocketOption.tcpNoDelay` — desativa o algoritmo de Nagle
(que por padrão tenta agrupar pacotes pequenos antes de mandar, pra
economizar overhead de rede, mas introduz até ~40ms de latência
artificial). Pra esse projeto, cada linha JSON já é "uma mensagem completa"
que queremos entregue o mais rápido possível (ex: um traço sendo desenhado
em tempo real) — esperar o Nagle juntar mensagens não ajuda em nada e só
atrasa.

## API pública

```dart
Stream<String> get linhas => _linhas;
InternetAddress get enderecoRemoto => _socket.remoteAddress;
int get portaRemota => _socket.remotePort;
void enviarLinha(String linha) => _socket.write('$linha\n');
Future<void> fechar() async { await _socket.flush(); await _socket.close(); }
void destruir() => _socket.destroy();
```

- **`enviarLinha`**: adiciona o `\n` automaticamente — quem chama nunca
  precisa lembrar disso (consistente com `codificarMensagem` em
  `message.dart`, que também já inclui o `\n`).
- **`fechar()` vs `destruir()`**: diferença importante.
  - `fechar()` é o **graceful shutdown** — `flush()` garante que qualquer
    byte ainda no buffer de saída é realmente enviado antes de fechar, e
    `close()` faz o handshake TCP de fechamento (FIN). É assíncrono
    (`Future<void>`) porque espera a confirmação do SO.
    Usado quando o cliente está saindo **de propósito** (`sair()` em
    `CoordnatorClient`/`CoordinatorServer.encerrar()`).
  - `destruir()` é **abrupto** — fecha o socket imediatamente, sem
    flush nem handshake limpo (manda RST em vez de FIN, na prática). É
    síncrono (`void`, não precisa esperar nada). Usado quando o socket já é
    considerado "morto" ou descartável de qualquer jeito: ao remover um
    peer da malha, ao destruir conexões antigas durante a eleição, etc. —
    situações onde não importa se o outro lado recebeu os últimos bytes
    "educadamente".

## `ipLocal()` — descoberta do próprio endereço de rede

```dart
static Future<String> ipLocal() async {
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
    includeLoopback: false,
  );
  for (final interface in interfaces) {
    for (final endereco in interface.addresses) {
      if (!endereco.isLoopback) return endereco.address;
    }
  }
  return InternetAddress.loopbackIPv4.address;
}
```

Usado em três lugares: `NameServiceClient.conectarAutomatico()` (pra achar
o Serviço de Nomes), `CoordinatorServer.iniciar()` (pra saber em que IP
anunciar a sala) e `CoordnatorClient.entrarNaSala()` (pra anunciar onde
*esse* cliente está escutando, no `EntrarMsg`).

`NetworkInterface.list()` devolve **todas** as interfaces de rede da
máquina (Wi-Fi, Ethernet, interfaces virtuais de Docker/VPN, etc.). O
código pega a **primeira** que não for loopback (`127.0.0.1`). Numa máquina
com só uma interface de rede real, isso funciona sempre. Numa máquina com
várias (ex: notebook com Wi-Fi + uma interface virtual do Docker, como
`docker0`), a ordem devolvida pelo SO não é garantida — **pode escolher a
interface errada** (ex: a virtual do Docker, que não é alcançável por
outros dispositivos da rede de verdade). Isso não chegou a causar bug
visível no desenvolvimento (testado numa máquina onde a interface real
veio primeiro na lista), mas é uma fragilidade conhecida, não resolvida —
ver "possíveis bugs" em [[../conn-client/coordnator-client|coordnator-client]].

Se **nenhuma** interface não-loopback existir (caso raro — máquina sem
rede nenhuma), cai pra `127.0.0.1`. Isso garante que a função sempre
devolve *algum* IP válido, mas naturalmente um IP de loopback não serve
pra outros dispositivos da rede se conectarem.
