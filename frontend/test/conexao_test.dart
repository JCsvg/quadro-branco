import 'package:flutter_test/flutter_test.dart';
import 'package:sdwb/core/network/tcp_client.dart';
import 'package:sdwb/services/coordinator_server.dart';
import 'package:sdwb/services/coordnator_client.dart';
import 'package:sdwb/services/name_service_client.dart';
import 'package:sdwb/state/board_state.dart';

void main() {
  test('criar sala, registrar no Serviço de Nomes e outro cliente entrar', () async {
    final boardCoordenador = BoardState(meuClienteId: 'coord-1');
    final coordenador = CoordinatorServer(
      boardState: boardCoordenador,
      meuId: 'coord-1',
      meuNome: 'Ana',
      nomeSala: 'sala-teste',
    );
    await coordenador.iniciar();
    addTearDown(coordenador.encerrar);

    final ip = await TcpClient.ipLocal();

    final nameService = await NameServiceClient.conectarAutomatico();
    await nameService.registrar(
      nome: 'sala-teste',
      ip: ip,
      porta: coordenador.porta,
    );

    final salas = await nameService.listar();
    await nameService.fechar();

    expect(salas.any((s) => s.nome == 'sala-teste'), isTrue);

    final boardMembro = BoardState(meuClienteId: 'membro-1');
    final cliente = CoordnatorClient(
      boardState: boardMembro,
      meuId: 'membro-1',
      meuNome: 'Lucas M.',
      nomeSala: 'sala-teste',
    );
    addTearDown(cliente.sair);

    await cliente.entrarNaSala(
      ipCoordenador: ip,
      portaCoordenador: coordenador.porta,
    );

    await Future.delayed(const Duration(milliseconds: 300));

    expect(cliente.membros.any((m) => m.id == 'membro-1'), isTrue);
    expect(coordenador.membros.any((m) => m.id == 'membro-1'), isTrue);

    // Quem entra precisa ver o Coordenador desde o início (não só quem
    // entrar depois) — e saber que ele é o Coordenador.
    expect(cliente.membros.any((m) => m.id == 'coord-1'), isTrue);
    expect(cliente.coordenadorId, 'coord-1');
    expect(coordenador.coordenadorId, 'coord-1');

    await cliente.sair();
    await Future.delayed(const Duration(milliseconds: 300));

    expect(coordenador.membros.any((m) => m.id == 'membro-1'), isFalse);
  });

  test('um segundo membro vê quem já estava na sala, incluindo o Coordenador', () async {
    final boardCoordenador = BoardState(meuClienteId: 'coord-2');
    final coordenador = CoordinatorServer(
      boardState: boardCoordenador,
      meuId: 'coord-2',
      meuNome: 'Ana',
      nomeSala: 'sala-teste-2',
    );
    await coordenador.iniciar();
    addTearDown(coordenador.encerrar);

    final ip = await TcpClient.ipLocal();

    final boardA = BoardState(meuClienteId: 'membro-a');
    final clienteA = CoordnatorClient(
      boardState: boardA,
      meuId: 'membro-a',
      meuNome: 'Lucas',
      nomeSala: 'sala-teste-2',
    );
    addTearDown(clienteA.sair);
    await clienteA.entrarNaSala(ipCoordenador: ip, portaCoordenador: coordenador.porta);
    await Future.delayed(const Duration(milliseconds: 300));

    final boardB = BoardState(meuClienteId: 'membro-b');
    final clienteB = CoordnatorClient(
      boardState: boardB,
      meuId: 'membro-b',
      meuNome: 'Sofia',
      nomeSala: 'sala-teste-2',
    );
    addTearDown(clienteB.sair);
    await clienteB.entrarNaSala(ipCoordenador: ip, portaCoordenador: coordenador.porta);
    await Future.delayed(const Duration(milliseconds: 300));

    // B entrou depois de A e do Coordenador — precisa ver os dois.
    expect(clienteB.membros.any((m) => m.id == 'coord-2'), isTrue);
    expect(clienteB.membros.any((m) => m.id == 'membro-a'), isTrue);
  });

  test(
    'contagem de ativos atualiza, e sala some quando o Coordenador sai SEM ninguém pra eleger',
    () async {
      final boardCoordenador = BoardState(meuClienteId: 'coord-3');
      final coordenador = CoordinatorServer(
        boardState: boardCoordenador,
        meuId: 'coord-3',
        meuNome: 'Ana',
        nomeSala: 'sala-teste-3',
      );
      await coordenador.iniciar();

      final ip = await TcpClient.ipLocal();
      final nameService = await NameServiceClient.conectarAutomatico();
      await nameService.registrar(
        nome: 'sala-teste-3',
        ip: ip,
        porta: coordenador.porta,
        ativos: coordenador.membros.length,
      );

      // Só o Coordenador por enquanto.
      var salas = await nameService.listar();
      expect(salas.firstWhere((s) => s.nome == 'sala-teste-3').ativos, 1);

      // Coordenador sai sozinho na sala -> ninguém pra eleger -> sala some.
      await coordenador.encerrar();
      await Future.delayed(const Duration(milliseconds: 300));

      salas = await nameService.listar();
      expect(salas.any((s) => s.nome == 'sala-teste-3'), isFalse);

      await nameService.fechar();
    },
  );

  test(
    'quando o Coordenador sai com gente na sala, um membro é eleito e a sala continua',
    () async {
      final boardCoordenador = BoardState(meuClienteId: 'coord-4');
      final coordenador = CoordinatorServer(
        boardState: boardCoordenador,
        meuId: 'coord-4',
        meuNome: 'Ana',
        nomeSala: 'sala-teste-4',
      );
      await coordenador.iniciar();

      final ip = await TcpClient.ipLocal();
      final nameService = await NameServiceClient.conectarAutomatico();
      await nameService.registrar(
        nome: 'sala-teste-4',
        ip: ip,
        porta: coordenador.porta,
        ativos: coordenador.membros.length,
      );

      final boardA = BoardState(meuClienteId: 'aaa');
      final clienteA = CoordnatorClient(
        boardState: boardA,
        meuId: 'aaa',
        meuNome: 'Lucas',
        nomeSala: 'sala-teste-4',
      );
      addTearDown(clienteA.sair);
      await clienteA.entrarNaSala(
        ipCoordenador: ip,
        portaCoordenador: coordenador.porta,
      );

      final boardB = BoardState(meuClienteId: 'zzz');
      final clienteB = CoordnatorClient(
        boardState: boardB,
        meuId: 'zzz',
        meuNome: 'Sofia',
        nomeSala: 'sala-teste-4',
      );
      addTearDown(clienteB.sair);
      await clienteB.entrarNaSala(
        ipCoordenador: ip,
        portaCoordenador: coordenador.porta,
      );
      await Future.delayed(const Duration(milliseconds: 300));

      // Coordenador morre.
      await coordenador.encerrar();
      await Future.delayed(const Duration(milliseconds: 500));

      // Regra do desempate é "maior id vence" -> 'zzz' > 'aaa' > 'coord-4'.
      expect(clienteB.coordenadorId, 'zzz');
      expect(clienteA.coordenadorId, 'zzz');

      // O Coordenador morto não aparece mais pra ninguém, e os dois
      // sobreviventes se veem.
      expect(clienteA.membros.any((m) => m.id == 'coord-4'), isFalse);
      expect(clienteB.membros.any((m) => m.id == 'coord-4'), isFalse);
      expect(clienteA.membros.any((m) => m.id == 'zzz'), isTrue);
      expect(clienteB.membros.any((m) => m.id == 'aaa'), isTrue);

      // A sala continua existindo no Serviço de Nomes, só que agora
      // apontando pro endereço do novo Coordenador.
      final salas = await nameService.listar();
      final sala = salas.firstWhere((s) => s.nome == 'sala-teste-4');
      expect(sala.porta, isNot(coordenador.porta));

      await nameService.fechar();
    },
  );
}
