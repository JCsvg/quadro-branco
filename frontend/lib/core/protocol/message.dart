/// Protocolo de mensagens do quadro distribuído.
///
/// Mesma convenção do Serviço de Nomes (`backend/src/protocolo.py`): cada
/// mensagem é um objeto JSON com campo "tipo", em uma linha terminada por
/// '\n'.
///
/// Cliente -> Coordenador (entrada/saída da sala, exigem uma autoridade
/// única que aceita conexões e mantém a lista de membros). `ip`/`porta` em
/// `entrar` são o endereço onde o próprio cliente está escutando, pra
/// outros membros conseguirem abrir conexão direta com ele (malha):
///   {"tipo": "entrar", "nome": "Lucas M.", "clienteId": "...", "ip": "192.168.0.5", "porta": 5001}
///   {"tipo": "sair"}
///
/// Coordenador -> Cliente(s):
///   {"tipo": "sync", "membroId": "...", "coordenadorId": "...", "objetos": [...], "membros": [{"id":..., "nome":..., "ip":..., "porta":...}], "locks": [{"objetoId":..., "donoId":..., "lamport":...}], "lamportAtual": 7}
///   {"tipo": "membroEntrou", "membro": {"id":..., "nome":..., "ip":..., "porta":...}}
///   {"tipo": "membroSaiu", "membroId": "..."}
///
/// Cliente -> TODOS os membros da sala, broadcast direto (sem passar pelo
/// Coordenador — ver `.obsidian/conn-client.md` pro motivo da escolha):
///   {"tipo": "desenhar", "objeto": {...BoardObject}}
///   {"tipo": "colorir", "objetoId": "...", "cor": 4283215696}
///   {"tipo": "preencher", "objetoId": "...", "cor": 4283215696}
///   {"tipo": "remover", "objetoId": "..."}
///   {"tipo": "selecionar", "objetoId": "...", "clienteId": "...", "lamport": 5}
///   {"tipo": "desselecionar", "objetoId": "...", "clienteId": "...", "lamport": 6}
///
/// Novo Coordenador (eleito) -> os membros que já conhecia pela malha,
/// anunciando o novo endereço pra todos reconectarem o vínculo de
/// entrar/sair/sync (ver `services/coordnator_client.dart`, eleição):
///   {"tipo": "novoCoordenador", "coordenadorId": "...", "ip": "...", "porta": 5002}
///
/// 2PC (Two-Phase Commit) para operações de conteúdo do quadro
/// (desenhar/colorir/preencher/remover). `selecionar`/`desselecionar` NÃO
/// passam por 2PC — usam Lamport (ver `.obsidian/conn-client/2pc.md`).
///
/// Fase 1 — originator -> todos os peers:
///   {"tipo": "preparar", "transacaoId": "...", "originadorId": "...", "operacao": {...msg}}
///
/// Fase 1 — peer -> originator (confirmação):
///   {"tipo": "prepararOk", "transacaoId": "..."}
///
/// Fase 2 — originator -> todos os peers (depois de receber todos os prepararOk):
///   {"tipo": "commitar", "transacaoId": "..."}
///
/// Fase 2 alternativa — originator -> todos os peers (timeout ou falha):
///   {"tipo": "abortar", "transacaoId": "..."}
///
/// `selecionar`/`desselecionar` carregam um timestamp lógico de Lamport
/// (`lamport`) + o id de quem mandou, pra cada peer conseguir desempatar de
/// forma determinística duas seleções conflitantes do mesmo objeto sem
/// precisar de um árbitro central (ver [LamportClock]).
///
/// Comuns:
///   {"tipo": "ok"}
///   {"tipo": "erro", "mensagem": "..."}
library;

import 'dart:convert';

import 'package:sdwb/models/board_object.dart';

class ErroProtocolo implements Exception {
  ErroProtocolo(this.mensagem);

  final String mensagem;

  @override
  String toString() => 'ErroProtocolo: $mensagem';
}

class MembroInfo {
  const MembroInfo({
    required this.id,
    required this.nome,
    required this.ip,
    required this.porta,
  });

  final String id;
  final String nome;

  /// Endereço onde esse membro está escutando, pra outros conseguirem
  /// abrir conexão direta com ele (malha).
  final String ip;
  final int porta;

  factory MembroInfo.fromJson(Map<String, dynamic> json) => MembroInfo(
    id: json['id'] as String,
    nome: json['nome'] as String,
    ip: json['ip'] as String,
    porta: json['porta'] as int,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'nome': nome,
    'ip': ip,
    'porta': porta,
  };
}

abstract class BoardMessage {
  const BoardMessage();

  String get tipo;

  Map<String, dynamic> toJson();
}

dynamic _exigir(Map<String, dynamic> json, String campo) {
  if (!json.containsKey(campo)) {
    throw ErroProtocolo("campo obrigatório ausente: '$campo'");
  }
  return json[campo];
}

/// Decodifica uma linha de texto recebida do socket em uma [BoardMessage].
BoardMessage decodificarMensagem(String linha) {
  linha = linha.trim();
  if (linha.isEmpty) {
    throw ErroProtocolo('mensagem vazia');
  }

  final Map<String, dynamic> json;
  try {
    json = jsonDecode(linha) as Map<String, dynamic>;
  } on FormatException catch (e) {
    throw ErroProtocolo('JSON inválido: $e');
  }

  final tipo = _exigir(json, 'tipo') as String;
  switch (tipo) {
    case 'entrar':
      return EntrarMsg(
        nome: _exigir(json, 'nome') as String,
        clienteId: _exigir(json, 'clienteId') as String,
        ip: _exigir(json, 'ip') as String,
        porta: _exigir(json, 'porta') as int,
      );
    case 'sair':
      return const SairMsg();
    case 'desenhar':
      return DesenharMsg(
        objeto: BoardObject.fromJson(
          _exigir(json, 'objeto') as Map<String, dynamic>,
        ),
      );
    case 'selecionar':
      return SelecionarMsg(
        objetoId: _exigir(json, 'objetoId') as String,
        clienteId: _exigir(json, 'clienteId') as String,
        lamport: _exigir(json, 'lamport') as int,
      );
    case 'desselecionar':
      return DesselecionarMsg(
        objetoId: _exigir(json, 'objetoId') as String,
        clienteId: _exigir(json, 'clienteId') as String,
        lamport: _exigir(json, 'lamport') as int,
      );
    case 'colorir':
      return ColorirMsg(
        objetoId: _exigir(json, 'objetoId') as String,
        cor: _exigir(json, 'cor') as int,
      );
    case 'preencher':
      return PreencherMsg(
        objetoId: _exigir(json, 'objetoId') as String,
        cor: _exigir(json, 'cor') as int,
      );
    case 'remover':
      return RemoverMsg(objetoId: _exigir(json, 'objetoId') as String);
    case 'sync':
      return SyncMsg(
        membroId: _exigir(json, 'membroId') as String,
        coordenadorId: _exigir(json, 'coordenadorId') as String,
        objetos: (_exigir(json, 'objetos') as List)
            .map((o) => BoardObject.fromJson(o as Map<String, dynamic>))
            .toList(),
        membros: (_exigir(json, 'membros') as List)
            .map((m) => MembroInfo.fromJson(m as Map<String, dynamic>))
            .toList(),
        locks: ((json['locks'] as List?) ?? const [])
            .map((l) => LockInfoMsg.fromJson(l as Map<String, dynamic>))
            .toList(),
        lamportAtual: json['lamportAtual'] as int? ?? 0,
      );
    case 'membroEntrou':
      return MembroEntrouMsg(
        membro: MembroInfo.fromJson(
          _exigir(json, 'membro') as Map<String, dynamic>,
        ),
      );
    case 'membroSaiu':
      return MembroSaiuMsg(membroId: _exigir(json, 'membroId') as String);
    case 'novoCoordenador':
      return NovoCoordenadorMsg(
        coordenadorId: _exigir(json, 'coordenadorId') as String,
        ip: _exigir(json, 'ip') as String,
        porta: _exigir(json, 'porta') as int,
      );
    case 'preparar':
      return PrepararMsg(
        transacaoId: _exigir(json, 'transacaoId') as String,
        originadorId: _exigir(json, 'originadorId') as String,
        operacao: _exigir(json, 'operacao') as Map<String, dynamic>,
      );
    case 'prepararOk':
      return PrepararOkMsg(transacaoId: _exigir(json, 'transacaoId') as String);
    case 'commitar':
      return CommitarMsg(transacaoId: _exigir(json, 'transacaoId') as String);
    case 'abortar':
      return AbortarMsg(transacaoId: _exigir(json, 'transacaoId') as String);
    case 'ok':
      return const OkMsg();
    case 'erro':
      return ErroMsg(mensagem: _exigir(json, 'mensagem') as String);
    default:
      throw ErroProtocolo("tipo desconhecido: '$tipo'");
  }
}

/// Serializa uma [BoardMessage] como linha JSON pronta para o socket.
String codificarMensagem(BoardMessage msg) => '${jsonEncode(msg.toJson())}\n';

// ---- Cliente -> Coordenador ----------------------------------------------

class EntrarMsg extends BoardMessage {
  EntrarMsg({
    required this.nome,
    required this.clienteId,
    required this.ip,
    required this.porta,
  });

  final String nome;
  final String clienteId;

  /// Endereço onde quem está entrando vai escutar conexões diretas de
  /// outros membros (malha).
  final String ip;
  final int porta;

  @override
  String get tipo => 'entrar';

  @override
  Map<String, dynamic> toJson() => {
    'tipo': tipo,
    'nome': nome,
    'clienteId': clienteId,
    'ip': ip,
    'porta': porta,
  };
}

class SairMsg extends BoardMessage {
  const SairMsg();

  @override
  String get tipo => 'sair';

  @override
  Map<String, dynamic> toJson() => {'tipo': tipo};
}

// ---- Cliente -> todos os membros (broadcast direto) ----------------------

class DesenharMsg extends BoardMessage {
  DesenharMsg({required this.objeto});

  final BoardObject objeto;

  @override
  String get tipo => 'desenhar';

  @override
  Map<String, dynamic> toJson() => {'tipo': tipo, 'objeto': objeto.toJson()};
}

/// Anuncia pra todos que [clienteId] está selecionando [objetoId].
///
/// [lamport] é o relógio lógico de quem mandou (ver [LamportClock]). Cada
/// peer que receber dois `selecionar` conflitantes pro mesmo objeto deve
/// aplicar sempre a mesma regra de desempate: menor [lamport] vence; em
/// caso de empate, menor [clienteId] vence. Assim todos os peers convergem
/// pro mesmo dono, mesmo recebendo as mensagens em ordens diferentes.
class SelecionarMsg extends BoardMessage {
  SelecionarMsg({
    required this.objetoId,
    required this.clienteId,
    required this.lamport,
  });

  final String objetoId;
  final String clienteId;
  final int lamport;

  @override
  String get tipo => 'selecionar';

  @override
  Map<String, dynamic> toJson() => {
    'tipo': tipo,
    'objetoId': objetoId,
    'clienteId': clienteId,
    'lamport': lamport,
  };
}

class DesselecionarMsg extends BoardMessage {
  DesselecionarMsg({
    required this.objetoId,
    required this.clienteId,
    required this.lamport,
  });

  final String objetoId;
  final String clienteId;
  final int lamport;

  @override
  String get tipo => 'desselecionar';

  @override
  Map<String, dynamic> toJson() => {
    'tipo': tipo,
    'objetoId': objetoId,
    'clienteId': clienteId,
    'lamport': lamport,
  };
}

class ColorirMsg extends BoardMessage {
  ColorirMsg({required this.objetoId, required this.cor});

  final String objetoId;
  final int cor;

  @override
  String get tipo => 'colorir';

  @override
  Map<String, dynamic> toJson() => {
    'tipo': tipo,
    'objetoId': objetoId,
    'cor': cor,
  };
}

class PreencherMsg extends BoardMessage {
  PreencherMsg({required this.objetoId, required this.cor});

  final String objetoId;
  final int cor;

  @override
  String get tipo => 'preencher';

  @override
  Map<String, dynamic> toJson() => {
    'tipo': tipo,
    'objetoId': objetoId,
    'cor': cor,
  };
}

class RemoverMsg extends BoardMessage {
  RemoverMsg({required this.objetoId});

  final String objetoId;

  @override
  String get tipo => 'remover';

  @override
  Map<String, dynamic> toJson() => {'tipo': tipo, 'objetoId': objetoId};
}

/// Item da tabela de locks dentro de um [SyncMsg] — quem está com
/// [objetoId] selecionado, e com qual `lamport` essa seleção foi decidida.
/// Sem isso, um cliente que (re)entra começa com a tabela de locks vazia e
/// pode achar que um objeto travado por outro está livre (ver
/// `.obsidian/conn-client/exclusao-mutua-lamport.md`).
class LockInfoMsg {
  const LockInfoMsg({
    required this.objetoId,
    required this.donoId,
    required this.lamport,
  });

  final String objetoId;
  final String donoId;
  final int lamport;

  factory LockInfoMsg.fromJson(Map<String, dynamic> json) => LockInfoMsg(
    objetoId: json['objetoId'] as String,
    donoId: json['donoId'] as String,
    lamport: json['lamport'] as int,
  );

  Map<String, dynamic> toJson() => {
    'objetoId': objetoId,
    'donoId': donoId,
    'lamport': lamport,
  };
}

// ---- Coordenador -> Cliente(s) --------------------------------------------

class SyncMsg extends BoardMessage {
  SyncMsg({
    required this.membroId,
    required this.coordenadorId,
    required this.objetos,
    required this.membros,
    this.locks = const [],
    this.lamportAtual = 0,
  });

  final String membroId;

  /// Id de quem é o Coordenador da sala — pra todo mundo saber quem mostrar
  /// com a coroa no painel de participantes (ver `members_painel.dart`).
  final String coordenadorId;
  final List<BoardObject> objetos;
  final List<MembroInfo> membros;

  /// Tabela de locks de seleção no momento do sync — ver [LockInfoMsg].
  final List<LockInfoMsg> locks;

  /// Relógio de Lamport de quem mandou o sync. Quem recebe precisa
  /// `observar` esse valor pra não começar "atrasado" — um relógio zerado
  /// faria qualquer seleção nova parecer mais antiga que travas já
  /// existentes, fazendo o recém-chegado vencer disputas que não devia.
  final int lamportAtual;

  @override
  String get tipo => 'sync';

  @override
  Map<String, dynamic> toJson() => {
    'tipo': tipo,
    'membroId': membroId,
    'coordenadorId': coordenadorId,
    'objetos': objetos.map((o) => o.toJson()).toList(),
    'membros': membros.map((m) => m.toJson()).toList(),
    'locks': locks.map((l) => l.toJson()).toList(),
    'lamportAtual': lamportAtual,
  };
}

class MembroEntrouMsg extends BoardMessage {
  MembroEntrouMsg({required this.membro});

  final MembroInfo membro;

  @override
  String get tipo => 'membroEntrou';

  @override
  Map<String, dynamic> toJson() => {'tipo': tipo, 'membro': membro.toJson()};
}

class MembroSaiuMsg extends BoardMessage {
  MembroSaiuMsg({required this.membroId});

  final String membroId;

  @override
  String get tipo => 'membroSaiu';

  @override
  Map<String, dynamic> toJson() => {'tipo': tipo, 'membroId': membroId};
}

/// Mandado pelo membro recém-eleito Coordenador (ver eleição em
/// `coordnator_client.dart`) direto pros peers que já conhecia pela malha —
/// não tem mais um Coordenador antigo vivo pra centralizar esse aviso.
class NovoCoordenadorMsg extends BoardMessage {
  NovoCoordenadorMsg({
    required this.coordenadorId,
    required this.ip,
    required this.porta,
  });

  final String coordenadorId;
  final String ip;
  final int porta;

  @override
  String get tipo => 'novoCoordenador';

  @override
  Map<String, dynamic> toJson() => {
    'tipo': tipo,
    'coordenadorId': coordenadorId,
    'ip': ip,
    'porta': porta,
  };
}

// ---- 2PC (Two-Phase Commit) -----------------------------------------------

/// Fase 1 — originator pede a todos se podem receber [operacao].
/// [operacao] é o JSON da mensagem real (desenhar/colorir/preencher/remover).
/// [originadorId] identifica quem deve receber [PrepararOkMsg] de volta.
class PrepararMsg extends BoardMessage {
  PrepararMsg({
    required this.transacaoId,
    required this.originadorId,
    required this.operacao,
  });

  final String transacaoId;
  final String originadorId;
  final Map<String, dynamic> operacao;

  @override
  String get tipo => 'preparar';

  @override
  Map<String, dynamic> toJson() => {
    'tipo': tipo,
    'transacaoId': transacaoId,
    'originadorId': originadorId,
    'operacao': operacao,
  };
}

/// Resposta de um peer ao [PrepararMsg] — "estou pronto pra commitar".
class PrepararOkMsg extends BoardMessage {
  PrepararOkMsg({required this.transacaoId});

  final String transacaoId;

  @override
  String get tipo => 'prepararOk';

  @override
  Map<String, dynamic> toJson() => {'tipo': tipo, 'transacaoId': transacaoId};
}

/// Fase 2 — originator confirma: todos os peers devem aplicar a operação.
class CommitarMsg extends BoardMessage {
  CommitarMsg({required this.transacaoId});

  final String transacaoId;

  @override
  String get tipo => 'commitar';

  @override
  Map<String, dynamic> toJson() => {'tipo': tipo, 'transacaoId': transacaoId};
}

/// Fase 2 alternativa — originator cancela (timeout ou peer não respondeu).
/// Todos os peers devem descartar a operação bufferizada.
class AbortarMsg extends BoardMessage {
  AbortarMsg({required this.transacaoId});

  final String transacaoId;

  @override
  String get tipo => 'abortar';

  @override
  Map<String, dynamic> toJson() => {'tipo': tipo, 'transacaoId': transacaoId};
}

// ---- Comuns ----------------------------------------------------------------

class OkMsg extends BoardMessage {
  const OkMsg();

  @override
  String get tipo => 'ok';

  @override
  Map<String, dynamic> toJson() => {'tipo': tipo};
}

class ErroMsg extends BoardMessage {
  ErroMsg({required this.mensagem});

  final String mensagem;

  @override
  String get tipo => 'erro';

  @override
  Map<String, dynamic> toJson() => {'tipo': tipo, 'mensagem': mensagem};
}
