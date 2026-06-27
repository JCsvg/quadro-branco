import 'package:flutter_test/flutter_test.dart';
import 'package:sdwb/models/board_object.dart';
import 'package:sdwb/services/coordinator_server.dart';
import 'package:sdwb/services/coordnator_client.dart';
import 'package:sdwb/state/board_state.dart';

Future<void> _aguardarPropagacao() =>
    Future.delayed(const Duration(milliseconds: 300));

void main() {
  test(
    'desenho feito por quem criou a sala chega no membro, e vice-versa',
    () async {
      final boardCoordenador = BoardState(meuClienteId: 'coord-1');
      final coordenador = CoordinatorServer(
        boardState: boardCoordenador,
        meuId: 'coord-1',
        meuNome: 'Ana',
        nomeSala: 'sala-sincronizacao',
      );
      await coordenador.iniciar();
      addTearDown(coordenador.encerrar);

      final boardMembro = BoardState(meuClienteId: 'membro-1');
      final cliente = CoordnatorClient(
        boardState: boardMembro,
        meuId: 'membro-1',
        meuNome: 'Lucas M.',
        nomeSala: 'sala-sincronizacao',
      );
      addTearDown(cliente.sair);

      await cliente.entrarNaSala(
        ipCoordenador: kIpDeTeste,
        portaCoordenador: coordenador.porta,
      );
      await _aguardarPropagacao();

      // Coordenador desenha -> precisa aparecer no membro.
      final quadrado = BoardObject(
        id: 'obj-1',
        tipo: FormaTipo.quadrado,
        pontos: const [PontoXY(0, 0), PontoXY(100, 100)],
        cor: 0xFF000000,
      );
      boardCoordenador.desenharLocal(quadrado);
      await _aguardarPropagacao();

      expect(boardMembro.objeto('obj-1'), isNotNull);

      // Membro desenha -> precisa aparecer no coordenador.
      final circulo = BoardObject(
        id: 'obj-2',
        tipo: FormaTipo.circulo,
        pontos: const [PontoXY(10, 10), PontoXY(50, 50)],
        cor: 0xFFFF0000,
      );
      boardMembro.desenharLocal(circulo);
      await _aguardarPropagacao();

      expect(boardCoordenador.objeto('obj-2'), isNotNull);

      // Membro seleciona e colore -> precisa refletir nos dois lados.
      final selecionou = boardMembro.selecionarLocal('obj-1');
      expect(selecionou, isTrue);
      await _aguardarPropagacao();

      expect(boardCoordenador.donoDe('obj-1'), 'membro-1');

      boardMembro.colorirLocal('obj-1', 0xFF00FF00);
      await _aguardarPropagacao();

      expect(boardCoordenador.objeto('obj-1')!.cor, 0xFF00FF00);

      // Coordenador tenta selecionar o mesmo objeto -> deve ser negado
      // localmente (já travado por outro).
      final coordenadorConseguiuSelecionar = boardCoordenador.selecionarLocal(
        'obj-1',
      );
      expect(coordenadorConseguiuSelecionar, isFalse);
    },
  );

  test(
    'sair da sala com um objeto selecionado libera o lock pros outros',
    () async {
      final boardCoordenador = BoardState(meuClienteId: 'coord-2');
      final coordenador = CoordinatorServer(
        boardState: boardCoordenador,
        meuId: 'coord-2',
        meuNome: 'Ana',
        nomeSala: 'sala-sincronizacao-2',
      );
      await coordenador.iniciar();
      addTearDown(coordenador.encerrar);

      final boardMembro = BoardState(meuClienteId: 'membro-2');
      final cliente = CoordnatorClient(
        boardState: boardMembro,
        meuId: 'membro-2',
        meuNome: 'Lucas M.',
        nomeSala: 'sala-sincronizacao-2',
      );

      await cliente.entrarNaSala(
        ipCoordenador: kIpDeTeste,
        portaCoordenador: coordenador.porta,
      );
      await _aguardarPropagacao();

      final quadrado = BoardObject(
        id: 'obj-x',
        tipo: FormaTipo.quadrado,
        pontos: const [PontoXY(0, 0), PontoXY(100, 100)],
        cor: 0xFF000000,
      );
      boardMembro.desenharLocal(quadrado);
      await _aguardarPropagacao();

      // Membro seleciona o objeto e sai sem desselecionar explicitamente.
      expect(boardMembro.selecionarLocal('obj-x'), isTrue);
      await _aguardarPropagacao();
      expect(boardCoordenador.estaTravado('obj-x'), isTrue);

      await cliente.sair();
      await _aguardarPropagacao();

      // O Coordenador (e qualquer outro que entrasse agora) precisa
      // conseguir selecionar o objeto — o lock não pode ficar pra sempre
      // com quem já foi embora.
      expect(boardCoordenador.estaTravado('obj-x'), isFalse);
      expect(boardCoordenador.selecionarLocal('obj-x'), isTrue);
    },
  );

  test(
    'meu lock sobrevive quando outro membro sai e reentra na sala',
    () async {
      final boardCoordenador = BoardState(meuClienteId: 'coord-3');
      final coordenador = CoordinatorServer(
        boardState: boardCoordenador,
        meuId: 'coord-3',
        meuNome: 'Ana',
        nomeSala: 'sala-sincronizacao-3',
      );
      await coordenador.iniciar();
      addTearDown(coordenador.encerrar);

      final quadrado = BoardObject(
        id: 'obj-y',
        tipo: FormaTipo.quadrado,
        pontos: const [PontoXY(0, 0), PontoXY(100, 100)],
        cor: 0xFF000000,
      );
      boardCoordenador.desenharLocal(quadrado);

      // Eu (Coordenador) seleciono o objeto primeiro.
      expect(boardCoordenador.selecionarLocal('obj-y'), isTrue);

      // Outro membro entra, depois sai, depois reentra (sessão nova —
      // BoardState/relógio de Lamport completamente zerados, como
      // aconteceria de verdade ao reabrir o app ou reconectar).
      final boardB1 = BoardState(meuClienteId: 'membro-b');
      final clienteB1 = CoordnatorClient(
        boardState: boardB1,
        meuId: 'membro-b',
        meuNome: 'Sofia',
        nomeSala: 'sala-sincronizacao-3',
      );
      await clienteB1.entrarNaSala(
        ipCoordenador: kIpDeTeste,
        portaCoordenador: coordenador.porta,
      );
      await _aguardarPropagacao();
      await clienteB1.sair();
      await _aguardarPropagacao();

      final boardB2 = BoardState(meuClienteId: 'membro-b');
      final clienteB2 = CoordnatorClient(
        boardState: boardB2,
        meuId: 'membro-b',
        meuNome: 'Sofia',
        nomeSala: 'sala-sincronizacao-3',
      );
      addTearDown(clienteB2.sair);
      await clienteB2.entrarNaSala(
        ipCoordenador: kIpDeTeste,
        portaCoordenador: coordenador.porta,
      );
      await _aguardarPropagacao();

      // O recém-chegado precisa já saber que 'obj-y' está travado por mim,
      // e não consegue selecionar.
      expect(boardB2.estaTravado('obj-y'), isTrue);
      expect(boardB2.souDonoDe('obj-y'), isFalse);
      expect(boardB2.selecionarLocal('obj-y'), isFalse);

      // E eu continuo conseguindo alterar o objeto que já era meu.
      boardCoordenador.colorirLocal('obj-y', 0xFF00FF00);
      expect(boardCoordenador.objeto('obj-y')!.cor, 0xFF00FF00);
      expect(boardCoordenador.souDonoDe('obj-y'), isTrue);
    },
  );
}

/// 127.0.0.1 — não precisamos do IP de rede real pra esse teste, é tudo na
/// mesma máquina/processo.
const kIpDeTeste = '127.0.0.1';
