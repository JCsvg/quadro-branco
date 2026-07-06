/// Coordenador do Quadro — roda no cliente que criou a sala (cargo
/// migrante, ver `.obsidian/conn-client/visao-geral.md`).
///
/// Aceita conexões de novos membros (`entrar`/`sair`), manda o snapshot do
/// quadro (`sync`) pra quem entra e avisa os outros membros quando alguém
/// entra/sai. Mensagens de conteúdo do quadro (desenhar/colorir/etc) que
/// chegarem por essas conexões são só espelhadas no [BoardState] local — o
/// Coordenador NÃO retransmite, porque a propagação é em malha (cada
/// cliente já manda direto pra todo mundo, ver `.obsidian/conn-client/`).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sdwb/core/network/tcp_client.dart';
import 'package:sdwb/core/protocol/message.dart';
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

class _MembroConectado {
  _MembroConectado({required this.info, required this.tcp, this.sub});

  final MembroInfo info;
  final TcpClient tcp;
  StreamSubscription<String>? sub;
}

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

  /// Nome da sala no Serviço de Nomes — usado pra manter a contagem de
  /// `ativos` atualizada e remover o registro quando a sala fecha.
  final String nomeSala;

  ServerSocket? _servidor;
  late MembroInfo _meuInfo;
  final Map<String, _MembroConectado> _membros = {};
  final List<String> _notificacoes = [];

  /// Transações 2PC iniciadas por este nó (Coordenador como originator).
  final Map<String, _TxState> _txPendentes = {};

  @override
  String get meuId => _meuId;

  /// O Coordenador é sempre o Coordenador — não muda até existir eleição.
  @override
  String get coordenadorId => _meuId;

  /// Porta onde o Coordenador está escutando — só disponível depois de
  /// [iniciar]. É o valor que vai pro Serviço de Nomes.
  int get porta => _servidor!.port;

  @override
  List<MembroInfo> get membros => [
    _meuInfo,
    ..._membros.values.map((m) => m.info),
  ];

  @override
  List<String> get notificacoes => List.unmodifiable(_notificacoes);

  /// Sobe o `ServerSocket`. Se [porta] for 0 (padrão), o sistema escolhe
  /// uma porta livre automaticamente.
  Future<void> iniciar({int porta = 0}) async {
    _servidor = await ServerSocket.bind(InternetAddress.anyIPv4, porta);
    final ip = await TcpClient.ipLocal();
    _meuInfo = MembroInfo(
      id: _meuId,
      nome: meuNome,
      ip: ip,
      porta: _servidor!.port,
    );
    _servidor!.listen(_aoConectar);

    // O Coordenador também é um peer na malha: quando o usuário deste nó
    // desenha/seleciona/etc, isso precisa chegar nos outros membros direto,
    // do mesmo jeito que `coordnator_client.dart` faz pro lado de quem
    // entrou numa sala existente. Operações de conteúdo usam 2PC.
    boardState.onEnviar = _enviarComDoisFases;
  }

  static const _kTimeoutPrepare = Duration(seconds: 2);

  /// Envia operações de conteúdo com 2PC; selecionar/desselecionar vão
  /// direto (usam Lamport, não precisam de atomicidade transacional).
  void _enviarComDoisFases(BoardMessage mensagem) {
    if (mensagem is SelecionarMsg || mensagem is DesselecionarMsg) {
      _enviarDiretoParaMembros(mensagem);
      return;
    }

    final total = _membros.length;
    if (total == 0) return; // só eu, já apliquei localmente.

    final transacaoId = const Uuid().v4();
    final prepMsg = codificarMensagem(
      PrepararMsg(
        transacaoId: transacaoId,
        originadorId: meuId,
        operacao: mensagem.toJson(),
      ),
    );

    _txPendentes[transacaoId] = _TxState(total: total);
    for (final m in _membros.values) {
      m.tcp.enviarLinha(prepMsg);
    }

    _txPendentes[transacaoId]!.timer = Timer(_kTimeoutPrepare, () {
      _abortarTransacao(transacaoId);
    });
  }

  void _aoReceberPrepararOkDoMembro(String transacaoId) {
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
    for (final m in _membros.values) {
      m.tcp.enviarLinha(msg);
    }
  }

  void _abortarTransacao(String transacaoId) {
    _txPendentes.remove(transacaoId);
    final msg = codificarMensagem(AbortarMsg(transacaoId: transacaoId));
    for (final m in _membros.values) {
      m.tcp.enviarLinha(msg);
    }
  }

  void _enviarDiretoParaMembros(BoardMessage mensagem) {
    final linha = codificarMensagem(mensagem);
    for (final m in _membros.values) {
      m.tcp.enviarLinha(linha);
    }
  }

  void _aoConectar(Socket socket) {
    final tcp = TcpClient.deSocket(socket);
    final conectado = _ConexaoPendente(tcp);

    conectado.sub = tcp.linhas.listen(
      (linha) => _aoReceberLinha(conectado, linha),
      onDone: () => _removerMembro(conectado.membroId),
      onError: (_) => _removerMembro(conectado.membroId),
    );
  }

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
    // ---- 2PC: coordenador como resource manager --------------------------
    } else if (mensagem is PrepararMsg) {
      boardState.receberPrepare(
        mensagem.transacaoId,
        decodificarMensagem(jsonEncode(mensagem.operacao)),
      );
      conectado.tcp.enviarLinha(
        codificarMensagem(PrepararOkMsg(transacaoId: mensagem.transacaoId)),
      );
    } else if (mensagem is CommitarMsg) {
      boardState.receberCommit(mensagem.transacaoId);
    } else if (mensagem is AbortarMsg) {
      boardState.receberAbort(mensagem.transacaoId);
    // ---- 2PC: coordenador como originator --------------------------------
    } else if (mensagem is PrepararOkMsg) {
      _aoReceberPrepararOkDoMembro(mensagem.transacaoId);
    } else {
      // Conteúdo do quadro (desenhar/colorir/preencher/remover/selecionar/
      // desselecionar): só espelha no estado local, sem retransmitir.
      boardState.receber(mensagem);
    }
  }

  void _aoEntrar(_ConexaoPendente conectado, EntrarMsg msg) {
    final info = MembroInfo(
      id: msg.clienteId,
      nome: msg.nome,
      ip: msg.ip,
      porta: msg.porta,
    );
    conectado.membroId = info.id;
    _membros[info.id] = _MembroConectado(
      info: info,
      tcp: conectado.tcp,
      sub: conectado.sub,
    );

    conectado.tcp.enviarLinha(
      codificarMensagem(
        SyncMsg(
          membroId: info.id,
          coordenadorId: coordenadorId,
          objetos: boardState.objetos,
          membros: membros,
          locks: boardState.locksParaSync,
          lamportAtual: boardState.relogio.valor,
        ),
      ),
    );

    _broadcastExceto(info.id, MembroEntrouMsg(membro: info));
    _notificacoes.add('${info.nome} entrou na sala');
    _atualizarContagemNoServicoDeNomes();
    notifyListeners();
  }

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

  /// Re-registra a sala com a contagem atual de membros — chamado a cada
  /// entrada/saída, pra `view_screen.dart` mostrar o número certo.
  Future<void> _atualizarContagemNoServicoDeNomes() async {
    try {
      final nameService = await NameServiceClient.conectarAutomatico();
      try {
        await nameService.registrar(
          nome: nomeSala,
          ip: _meuInfo.ip,
          porta: _meuInfo.porta,
          ativos: membros.length,
        );
      } finally {
        await nameService.fechar();
      }
    } catch (_) {
      // Serviço de Nomes pode estar temporariamente inacessível — a
      // contagem só fica desatualizada, não é crítico.
    }
  }

  void _broadcastExceto(String idExcluido, BoardMessage mensagem) {
    final linha = codificarMensagem(mensagem);
    for (final m in _membros.values) {
      if (m.info.id != idExcluido) m.tcp.enviarLinha(linha);
    }
  }

  @override
  Future<void> sair() => encerrar();

  bool _encerrado = false;

  /// Encerra o servidor e todas as conexões — usado quando o cliente que
  /// criou a sala sai.
  ///
  /// Se ainda tinha membros, **não remove a sala do Serviço de Nomes** —
  /// destruir as conexões dispara a eleição em cada um deles (ver
  /// `coordnator_client.dart`), e é o vencedor quem vai re-registrar a sala
  /// com o endereço novo. Se removêssemos aqui, haveria uma corrida real
  /// entre esse `remover` e o `registrar` do novo Coordenador — dependendo
  /// de qual chegasse depois no Serviço de Nomes, a sala podia desaparecer
  /// da lista mesmo com gente ainda dentro (bug visto em produção).
  /// Só remove de verdade se não tinha mais ninguém pra eleger.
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
    } catch (_) {
      // Serviço de Nomes pode estar inacessível — a sala fica "fantasma"
      // até alguém tentar entrar e falhar, mas não impede o cliente de sair.
    }
  }
}

/// Conexão aceita mas que ainda não mandou `entrar` — guarda a subscription
/// pra poder cancelar e o id do membro assim que ele se identificar.
class _ConexaoPendente {
  _ConexaoPendente(this.tcp);

  final TcpClient tcp;
  StreamSubscription<String>? sub;
  String? membroId;
}
