/// Interface comum entre [CoordinatorServer] (quem criou a sala) e
/// [CoordnatorClient] (quem entrou numa sala existente), pra a UI
/// (`board_screen.dart`, `members_painel.dart`) tratar os dois casos da
/// mesma forma — ela não precisa saber se este nó é o Coordenador ou não.
library;

import 'package:flutter/foundation.dart';
import 'package:sdwb/core/protocol/message.dart';

abstract class SalaConexao extends ChangeNotifier {
  /// Id deste cliente na sala.
  String get meuId;

  /// Id de quem é o Coordenador da sala (pra mostrar a coroa no painel de
  /// participantes — ver `members_painel.dart`).
  String get coordenadorId;

  /// Lista de membros atualmente na sala — inclui o Coordenador.
  List<MembroInfo> get membros;

  /// Log cronológico de "X entrou na sala"/"X saiu da sala", mais recente
  /// por último. Usado em `notifications_button.dart`.
  List<String> get notificacoes;

  /// Sai da sala de forma organizada (manda `sair`/encerra conexões).
  Future<void> sair();
}
