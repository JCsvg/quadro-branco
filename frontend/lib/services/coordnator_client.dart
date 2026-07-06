/// Lado de quem ENTRA numa sala existente (não é o Coordenador original).
///
/// Conecta no Coordenador pra entrar/sair e receber a lista de membros
/// (`sync`/`membroEntrou`/`membroSaiu`); sobe seu próprio `ServerSocket` pra
/// aceitar conexões diretas de outros membros (malha); ao saber de um novo
/// membro (via sync ou `membroEntrou`), conecta direto nele também. Todo
/// conteúdo do quadro (desenhar/colorir/etc) é mandado direto pra todos
/// esses peers, sem passar pelo Coordenador — ver
/// `.obsidian/conn-client/visao-geral.md` pro racional completo.
///
/// **Eleição**: se a conexão com o Coordenador cair, todo membro sobrevivente
/// roda a mesma regra determinística (maior id entre quem resta vence — ver
/// `_eleger`) e converge pro mesmo vencedor sem precisar troca de mensagens
/// extra. O vencedor sobe um [CoordinatorServer] de verdade e este objeto
/// passa a delegar pra ele (mesma identidade de [SalaConexao], a UI não
/// precisa saber que o papel mudou). Os demais esperam o
/// [NovoCoordenadorMsg] (mandado pelo vencedor direto pela malha que já
/// existia) e reconectam o vínculo de entrar/sair pro novo endereço.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sdwb/core/network/tcp_client.dart';
import 'package:sdwb/core/protocol/message.dart';
import 'package:sdwb/services/coordinator_server.dart';
import 'package:sdwb/services/name_service_client.dart';
import 'package:sdwb/services/sala_conexao.dart';
import 'package:sdwb/state/board_state.dart';
import 'package:uuid/uuid.dart';

/// Estado de uma transação 2PC em andamento (lado do originator).
class _TxState {
  _TxState({required this.total});

  final int total;
  int recebidos = 0;
  Timer? timer;
}

class CoordnatorClient extends SalaConexao {
  CoordnatorClient({
    required this.boardState,
    required String meuId,
    required this.meuNome,
    required this.nomeSala,
  }) : _meuId = meuId;

  final BoardState boardState;
  final String _meuId;
  final String meuNome;

  /// Nome da sala no Serviço de Nomes — necessário pra, em caso de eleição,
  /// o vencedor re-registrar a sala com seu próprio endereço.
  final String nomeSala;

  TcpClient? _coordenador;
  ServerSocket? _servidorLocal;
  final Map<String, TcpClient> _peers = {};
  List<MembroInfo> _membros = [];
  String _coordenadorId = '';
  final List<String> _notificacoes = [];
  String? _meuIp;
  bool _saiu = false;
  bool _elegendo = false;

  /// Transações 2PC iniciadas por este nó que ainda aguardam todos os
  /// [PrepararOkMsg] (ou timeout). Chave = transacaoId.
  final Map<String, _TxState> _txPendentes = {};

  /// Quando este nó é eleito Coordenador, passa a delegar pra um
  /// [CoordinatorServer] de verdade — mantendo a mesma identidade de
  /// [SalaConexao] que a UI já está escutando.
  CoordinatorServer? _promovido;

  @override
  String get meuId => _meuId;

  @override
  String get coordenadorId => _promovido?.coordenadorId ?? _coordenadorId;

  @override
  List<MembroInfo> get membros =>
      _promovido?.membros ?? List.unmodifiable(_membros);

  @override
  List<String> get notificacoes =>
      _promovido?.notificacoes ?? List.unmodifiable(_notificacoes);

  /// Conecta no Coordenador em [ipCoordenador]:[portaCoordenador] e entra
  /// na sala. Sobe um `ServerSocket` próprio antes de mandar `entrar`, pra
  /// já anunciar onde os outros membros podem te encontrar.
  Future<void> entrarNaSala({
    required String ipCoordenador,
    required int portaCoordenador,
  }) async {
    _servidorLocal = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
    _servidorLocal!.listen(_aoReceberConexaoDeMembro);
    _meuIp = await TcpClient.ipLocal();

    await _conectarComoMembro(ipCoordenador, portaCoordenador);
  }

  Future<void> _conectarComoMembro(String ip, int porta) async {
    _coordenador = await TcpClient.conectar(ip, porta);
    _coordenador!.linhas.listen(
      _aoReceberDoCoordenador,
      onDone: _aoCoordenadorCair,
      onError: (_) => _aoCoordenadorCair(),
    );

    boardState.onEnviar = _enviarComDoisFases;

    _coordenador!.enviarLinha(
      codificarMensagem(
        EntrarMsg(
          nome: meuNome,
          clienteId: meuId,
          ip: _meuIp!,
          porta: _servidorLocal!.port,
        ),
      ),
    );
  }

  void _aoReceberDoCoordenador(String linha) {
    final BoardMessage mensagem;
    try {
      mensagem = decodificarMensagem(linha);
    } catch (_) {
      return;
    }

    if (mensagem is SyncMsg) {
      _membros = mensagem.membros;
      _coordenadorId = mensagem.coordenadorId;
      boardState.receber(mensagem);
      for (final membro in _membros) {
        _conectarPeer(membro);
      }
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
      if (queSaiu != null) {
        _notificacoes.add('${queSaiu.nome} saiu da sala');
      }
      notifyListeners();
    // ---- 2PC: coordenador como originator --------------------------------
    } else if (mensagem is PrepararMsg) {
      boardState.receberPrepare(
        mensagem.transacaoId,
        decodificarMensagem(jsonEncode(mensagem.operacao)),
      );
      _coordenador?.enviarLinha(
        codificarMensagem(PrepararOkMsg(transacaoId: mensagem.transacaoId)),
      );
    } else if (mensagem is CommitarMsg) {
      boardState.receberCommit(mensagem.transacaoId);
    } else if (mensagem is AbortarMsg) {
      boardState.receberAbort(mensagem.transacaoId);
    } else if (mensagem is PrepararOkMsg) {
      _aoReceberPrepararOk(mensagem.transacaoId);
    } else {
      // Conteúdo do quadro (desenhar/colorir/preencher/remover/selecionar/
      // desselecionar) — o Coordenador também é um peer da malha, então
      // pode mandar isso pela mesma conexão usada pra entrar/sair.
      boardState.receber(mensagem);
    }
  }

  /// O vínculo com o Coordenador caiu (ele saiu da sala ou travou). Dispara
  /// a eleição — ver doc da classe.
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

  /// Regra determinística: maior id entre os sobreviventes vence. Todo
  /// membro aplica a mesma regra sobre (aproximadamente) a mesma lista de
  /// sobreviventes, então converge pro mesmo vencedor sem troca de
  /// mensagens extra — mesmo espírito do desempate de seleção por Lamport
  /// (ver `.obsidian/conn-client/exclusao-mutua-lamport.md`).
  Future<void> _eleger() async {
    final candidatos = {meuId, ..._membros.map((m) => m.id)};
    final vencedor = candidatos.reduce((a, b) => a.compareTo(b) >= 0 ? a : b);

    if (vencedor != meuId) {
      // Não sou eu — espero o [NovoCoordenadorMsg] de quem ganhou, que
      // chega pela conexão de malha que já tenho com ele.
      _elegendo = false;
      return;
    }

    await _tornarNovoCoordenador();
  }

  Future<void> _tornarNovoCoordenador() async {
    final coordenador = CoordinatorServer(
      boardState: boardState,
      meuId: meuId,
      meuNome: meuNome,
      nomeSala: nomeSala,
    );
    await coordenador.iniciar();
    coordenador.addListener(notifyListeners);

    final meuIp = _meuIp ?? await TcpClient.ipLocal();

    try {
      final nameService = await NameServiceClient.conectarAutomatico();
      try {
        await nameService.registrar(
          nome: nomeSala,
          ip: meuIp,
          porta: coordenador.porta,
          ativos: coordenador.membros.length,
        );
      } finally {
        await nameService.fechar();
      }
    } catch (_) {
      // Serviço de Nomes inacessível — a sala fica com o endereço antigo
      // registrado por mais tempo, mas a malha já está usando o novo.
    }

    final anuncio = codificarMensagem(
      NovoCoordenadorMsg(coordenadorId: meuId, ip: meuIp, porta: coordenador.porta),
    );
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

  Future<void> _aoReceberNovoCoordenador(NovoCoordenadorMsg msg) async {
    if (_saiu || _promovido != null) return;
    if (_coordenadorId == msg.coordenadorId) return; // já sei, idempotente

    _elegendo = false;

    for (final peer in _peers.values) {
      peer.destruir();
    }
    _peers.clear();
    await _coordenador?.fechar();

    await _conectarComoMembro(msg.ip, msg.porta);
  }

  Future<void> _conectarPeer(MembroInfo info) async {
    if (info.id == meuId || _peers.containsKey(info.id)) return;
    try {
      final tcp = await TcpClient.conectar(info.ip, info.porta);
      _peers[info.id] = tcp;
      tcp.linhas.listen((linha) => _aoReceberDePeer(linha));
    } catch (_) {
      // Peer pode ter caído antes de conseguirmos conectar — sem retry por
      // ora (fica pra quando o heartbeat existir).
    }
  }

  void _aoReceberConexaoDeMembro(Socket socket) {
    final tcp = TcpClient.deSocket(socket);
    tcp.linhas.listen((linha) => _aoReceberDePeer(linha));
  }

  void _aoReceberDePeer(String linha) {
    final BoardMessage mensagem;
    try {
      mensagem = decodificarMensagem(linha);
    } catch (_) {
      return; // mensagem malformada — ignora, não derruba a conexão.
    }

    if (mensagem is NovoCoordenadorMsg) {
      _aoReceberNovoCoordenador(mensagem);
    // ---- 2PC: peer como resource manager ---------------------------------
    } else if (mensagem is PrepararMsg) {
      boardState.receberPrepare(
        mensagem.transacaoId,
        decodificarMensagem(jsonEncode(mensagem.operacao)),
      );
      // responde ao originator pelo canal de saída correto
      final okMsg = codificarMensagem(
        PrepararOkMsg(transacaoId: mensagem.transacaoId),
      );
      if (mensagem.originadorId == _coordenadorId) {
        _coordenador?.enviarLinha(okMsg);
      } else {
        _peers[mensagem.originadorId]?.enviarLinha(okMsg);
      }
    } else if (mensagem is CommitarMsg) {
      boardState.receberCommit(mensagem.transacaoId);
    } else if (mensagem is AbortarMsg) {
      boardState.receberAbort(mensagem.transacaoId);
    // ---- 2PC: este nó como originator ------------------------------------
    } else if (mensagem is PrepararOkMsg) {
      _aoReceberPrepararOk(mensagem.transacaoId);
    } else {
      boardState.receber(mensagem);
    }
  }

  // ---- 2PC — originator --------------------------------------------------

  static const _kTimeoutPrepare = Duration(seconds: 2);

  /// Envia operações de conteúdo com 2PC; selecionar/desselecionar vão
  /// direto (usam Lamport, não precisam de atomicidade transacional).
  void _enviarComDoisFases(BoardMessage mensagem) {
    if (mensagem is SelecionarMsg || mensagem is DesselecionarMsg) {
      _enviarDireto(mensagem);
      return;
    }

    final totalPeers = _peers.length + (_coordenador != null ? 1 : 0);
    if (totalPeers == 0) return; // solo — já aplicou localmente, sem peers.

    final transacaoId = const Uuid().v4();
    final prepMsg = codificarMensagem(
      PrepararMsg(
        transacaoId: transacaoId,
        originadorId: meuId,
        operacao: mensagem.toJson(),
      ),
    );

    _txPendentes[transacaoId] = _TxState(total: totalPeers);
    _coordenador?.enviarLinha(prepMsg);
    for (final peer in _peers.values) {
      peer.enviarLinha(prepMsg);
    }

    _txPendentes[transacaoId]!.timer = Timer(_kTimeoutPrepare, () {
      _abortarTransacao(transacaoId);
    });
  }

  void _aoReceberPrepararOk(String transacaoId) {
    final tx = _txPendentes[transacaoId];
    if (tx == null) return;
    tx.recebidos++;
    if (tx.recebidos >= tx.total) {
      tx.timer?.cancel();
      _txPendentes.remove(transacaoId);
      _commitarTransacao(transacaoId);
    }
  }

  void _commitarTransacao(String transacaoId) {
    final msg = codificarMensagem(CommitarMsg(transacaoId: transacaoId));
    _coordenador?.enviarLinha(msg);
    for (final peer in _peers.values) {
      peer.enviarLinha(msg);
    }
    // originator já aplicou localmente em *Local() — sem ação adicional.
  }

  void _abortarTransacao(String transacaoId) {
    _txPendentes.remove(transacaoId);
    final msg = codificarMensagem(AbortarMsg(transacaoId: transacaoId));
    _coordenador?.enviarLinha(msg);
    for (final peer in _peers.values) {
      peer.enviarLinha(msg);
    }
    // Limitação conhecida: estado local do originator diverge até o próximo
    // SyncMsg (ver .obsidian/conn-client/2pc.md).
  }

  /// Broadcast fire-and-forget — usado para selecionar/desselecionar e
  /// mensagens internas que não passam pelo 2PC.
  void _enviarDireto(BoardMessage mensagem) {
    final linha = codificarMensagem(mensagem);
    _coordenador?.enviarLinha(linha);
    for (final peer in _peers.values) {
      peer.enviarLinha(linha);
    }
  }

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
    } catch (_) {
      // conexão com o Coordenador já pode ter caído — tudo bem, estamos saindo.
    }
    for (final peer in _peers.values) {
      peer.destruir();
    }
    _peers.clear();
    await _servidorLocal?.close();
  }
}
