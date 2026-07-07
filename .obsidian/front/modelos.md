# `models/sala.dart` — o modelo de uma sala na UI

> Ver [[visao-geral]]. `models/board_object.dart` (o outro modelo do
> projeto) já está documentado em [[protocolo-modelos]], junto do
> protocolo que ele serializa — aqui é só `Sala`.

```dart
class Sala {
  String _nome;
  String _ip;
  int _porta;

  Sala({
    required String nome,
    required String ip,
    required int porta,
    required this.ativos,
  }) : _nome = nome, _ip = ip, _porta = porta;

  int ativos;

  String get nome => _nome;
  String get ip => _ip;
  int get porta => _porta;
}
```

Representa uma linha da lista "Salas Ativas" (`view_screen.dart`) e a sala
atual no `board_screen.dart` (via `RouteEntry.sala`). É o equivalente, no
lado Dart, do `Sala` (`registro.py`) do backend — mas só com os campos que
a **UI** precisa mostrar (nome, endereço, contagem), sem nada de lógica de
catálogo.

## Por que os campos são privados com getter, mas sem setter

`_nome`/`_ip`/`_porta` são privados e só tem getter — não dá pra fazer
`sala.nome = 'outro'` de fora da classe. `ativos`, ao contrário, é público
e mutável (`int ativos;`, sem underscore). Isso reflete a intenção: nome,
IP e porta são a **identidade** de uma sala (não deviam mudar depois de
criada a instância — se o endereço muda de verdade, ex. depois de uma
eleição, cria-se uma `Sala` nova, não se edita a existente), enquanto
`ativos` é um dado que **varia com frequência** e não faz sentido recriar o
objeto só pra atualizar a contagem.

Na prática, hoje **nada no código muta `ativos` depois de criado** — toda
vez que o valor muda (ex: alguém entra/sai da sala), uma nova instância de
`Sala` é construída em `name_service_client.dart` (`listar()`) ou em
`create_screen.dart`/`view_screen.dart`. O campo mutável existe mais como
"a classe permite", não como um padrão ativamente usado — não é um bug,
só uma decisão de design que não foi totalmente explorada ainda.

## Por que isso é diferente do registro no backend

O `Sala` do `registro.py` (ver `.obsidian/back/registro.md`) é uma
`@dataclass(frozen=True)` — totalmente imutável, porque ali a regra de
"atualizar = substituir a entrada no dict" é seguida rigorosamente. O
`Sala` do Dart não segue o mesmo rigor (`ativos` é mutável), mas isso não
causa inconsistência porque os dois nunca compartilham a mesma instância —
são objetos completamente separados, conectados só pela serialização JSON
que passa entre eles (`Sala.toJson`-equivalente é feito manualmente em
`NameServiceClient.registrar`/`.listar`, não há um método `toJson` na
classe `Sala` do Dart).

## Import desnecessário

`import 'package:flutter/material.dart';` no topo do arquivo não é usado
em nada (a classe não referencia `Color`, `Widget` nem nada do Flutter) —
aparece como warning no `flutter analyze`
(`unused_import`). Não foi removido porque não causa nenhum problema
funcional, só faz o build ser marginalmente mais lento por compilar uma
dependência desnecessária — fica registrado aqui como uma pequena dívida
técnica, não um bug.
