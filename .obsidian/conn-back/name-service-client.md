# `name_service_client.dart` — fala a língua do Serviço de Nomes

> Arquivo: `frontend/lib/services/name_service_client.dart`. Implementado e
> testado (`test/conexao_test.dart`). Ver [[visao-geral]] pro contexto,
> `.obsidian/front/tcp-client.md` pro `TcpClient` que ele usa por baixo, e
> [[../back/protocolo|protocolo]] pro lado Python que ele fala com.

## Conectar — duas formas

```dart
const kPortaServicoDeNomes = 9000;

class NameServiceClient {
  NameServiceClient(this._tcp);
  final TcpClient _tcp;

  static Future<NameServiceClient> conectar(String host, {int porta = kPortaServicoDeNomes}) async {
    final tcp = await TcpClient.conectar(host, porta);
    return NameServiceClient(tcp);
  }

  static Future<NameServiceClient> conectarAutomatico({int porta = kPortaServicoDeNomes, String? hostManual}) async {
    if (hostManual != null) return conectar(hostManual, porta: porta);

    final ipLocal = await TcpClient.ipLocal();
    try {
      return await conectar(ipLocal, porta: porta);
    } catch (_) {
      return conectar('localhost', porta: porta);
    }
  }
  ...
}
```

`conectar(host, porta)` é o construtor "cru" — precisa saber o host de
antemão. `conectarAutomatico()` existe pra eliminar a necessidade de
configurar esse host manualmente no código: tenta primeiro o **próprio
IP de rede** desta máquina (via `TcpClient.ipLocal()`), e só cai pra
`localhost` se isso falhar.

**Por que tentar o próprio IP primeiro funciona** mesmo testando tudo numa
máquina só: o backend, ao subir, faz `bind` em `0.0.0.0` (todas as
interfaces — ver `.obsidian/back/servidor.md`), então ele também está
escutando na interface de rede "real" da máquina, não só em `127.0.0.1`.
Conectar no próprio IP de rede (em vez de `localhost`) funciona
normalmente no Linux/Windows/macOS — não é um caso especial. Isso foi
**confirmado manualmente** durante o desenvolvimento (conexão de teste
direta num script, não só inferido).

Essa não é descoberta de serviço de verdade (sem broadcast/mDNS) — só
elimina a necessidade de hardcodar um host fixo pro caso comum de testar
localmente. Pra rodar em máquinas de fato diferentes na rede sem que o
backend rode em nenhuma delas, ainda precisaria do parâmetro
`hostManual` preenchido com o IP de quem hospeda o backend.

## As três operações

```dart
Future<void> registrar({required String nome, required String ip, required int porta, int ativos = 0}) async {
  final resposta = await _enviarEReceber({'tipo': 'registrar', 'nome': nome, 'ip': ip, 'porta': porta, 'ativos': ativos});
  _verificarErro(resposta);
}

Future<List<Sala>> listar() async {
  final resposta = await _enviarEReceber({'tipo': 'listar'});
  _verificarErro(resposta);
  return (resposta['salas'] as List)
      .map((s) => Sala(nome: s['nome'] as String, ip: s['ip'] as String, porta: s['porta'] as int, ativos: s['ativos'] as int? ?? 0))
      .toList();
}

Future<void> remover(String nome) async {
  final resposta = await _enviarEReceber({'tipo': 'remover', 'nome': nome});
  _verificarErro(resposta);
}
```

Espelham 1:1 as três mensagens do protocolo Python (ver
[[../back/protocolo|protocolo]]) — `registrar`/`listar`/`remover`. `ativos`
em `registrar` tem default `0` (consistente com o backend, que também
trata como opcional).

`listar()` faz `s['ativos'] as int? ?? 0` — o `?? 0` é defensivo: se por
algum motivo o backend devolver uma sala sem esse campo (ex: versão antiga
do protocolo, ou um registro feito antes do campo existir), o parse não
quebra, só assume zero.

## `_enviarEReceber` — a primitiva de request/response

```dart
Future<Map<String, dynamic>> _enviarEReceber(Map<String, dynamic> mensagem) async {
  _tcp.enviarLinha(jsonEncode(mensagem));
  final linha = await _tcp.linhas.first;
  return jsonDecode(linha) as Map<String, dynamic>;
}
```

`_tcp.linhas.first` — pega a **próxima** linha que chegar na stream e
encerra a escuta (`.first` numa `Stream` é só açúcar sintático pra "escute,
pegue o primeiro evento, cancele a subscription"). Isso funciona aqui
porque o protocolo do Serviço de Nomes é estritamente **um request, uma
response** — nunca manda nada não solicitado, então "a próxima linha que
chegar" é garantidamente a resposta da mensagem que acabou de ser
mandada. Esse padrão **não funcionaria** no protocolo de malha
(`message.dart`) porque lá o Coordenador/peers mandam mensagens não
solicitadas o tempo todo (ex: `MembroEntrouMsg` chega sem nenhum pedido
correspondente) — por isso `coordnator_client.dart`/`coordinator_server.dart`
usam `.listen(...)` contínuo em vez de `.first`.

## `_verificarErro` — tratamento uniforme de erro

```dart
void _verificarErro(Map<String, dynamic> resposta) {
  if (resposta['tipo'] == 'erro') {
    throw Exception(resposta['mensagem'] as String?);
  }
}
```

Toda resposta de erro do backend (`{"tipo": "erro", "mensagem": "..."}`)
se transforma numa `Exception` Dart — é assim que `create_screen.dart`/
`view_screen.dart` conseguem usar `try/catch` normal em volta de
`registrar()`/`listar()` pra mostrar mensagem de erro na UI, sem precisar
checar manualmente o campo `tipo` em cada chamada.

## Onde isso é usado

1. **`view_screen.dart`** — `initState` chama
   `NameServiceClient.conectarAutomatico()` e depois `.listar()` pra
   popular a lista de "Salas Ativas" (substituindo o mock original).
2. **`create_screen.dart`** — depois de subir o `CoordinatorServer` local
   e descobrir em que porta ele ficou escutando, chama `.registrar(...)`
   com o nome da sala + o IP/porta reais.
3. **`coordinator_server.dart`** — chama `.registrar(...)` de novo a cada
   entrada/saída de membro (atualizar `ativos`) e `.remover(...)` ao
   encerrar (se não tinha mais membros) — ver
   [[../conn-client/coordinator-server|coordinator-server]].
4. **`coordnator_client.dart`** — o vencedor de uma eleição chama
   `.registrar(...)` com o endereço novo — ver
   [[../conn-client/coordnator-client|coordnator-client]].
