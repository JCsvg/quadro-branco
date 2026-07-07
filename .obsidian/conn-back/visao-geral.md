# Conexão Frontend ↔ Backend (Serviço de Nomes)

> Status: **implementado e funcionando** (ver `test/conexao_test.dart`).
> Esta nota descreve o protocolo final; [[name-service-client]] tem o
> detalhe de implementação.

## Pra que serve

O Serviço de Nomes é um catálogo `(NomeDaSala, IP, Porta, Ativos)`. Ele
**não** participa do quadro em si — quem fala com ele é:

- `view_screen.dart`, pra listar salas ativas via `NameServiceClient.listar()`.
- `create_screen.dart`, pra registrar a sala nova depois de subir o
  `CoordinatorServer` local (ver [[../conn-client/visao-geral|conn-client]]).
- O próprio `CoordinatorServer`, que se re-registra automaticamente a cada
  entrada/saída de membro (`ativos` atualizado) e **remove a sala do
  catálogo quando o Coordenador sai** — ver `coordinator_server.dart`
  (`_atualizarContagemNoServicoDeNomes`/`encerrar`). Sem isso, a sala ficava
  "fantasma" na lista depois que quem a criou saía, sem ninguém escutando
  naquele ip/porta — bug corrigido em 2026-06-26.
- O vencedor de uma eleição (Bully, ainda não implementada), pra
  re-registrar a sala com seu próprio ip/porta — `Catalogo.registrar()` no
  backend já é *upsert* exatamente pra suportar isso.

## Protocolo

```
Cliente -> Serviço:  registrar(nome, ip, porta, ativos=0) | listar() | remover(nome)
Serviço -> Cliente:  ok | salas([{nome, ip, porta, ativos}]) | erro(mensagem)
```

`ativos` é opcional no `registrar` (default 0, compatível com clientes
antigos) — ver [[../back/protocolo|protocolo]] pro código completo.

## Observação de endereço IP

O Serviço de Nomes guarda o IP que o cliente informar no `registrar` — não
descobre sozinho o IP de quem conecta. `TcpClient.ipLocal()` (Dart) resolve
isso via `NetworkInterface.list()`, e
`NameServiceClient.conectarAutomatico()` usa esse mesmo IP pra descobrir o
host do Serviço de Nomes sem precisar de configuração manual (cai pra
`localhost` se falhar).
