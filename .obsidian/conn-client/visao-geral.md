# Conexão entre clientes (quadro distribuído)

> Status: **tudo implementado e testado** — protocolo, Lamport, malha,
> eleição de Coordenador. Esta nota é o mapa geral da arquitetura; o
> pipeline completo de código (com trechos e bugs encontrados) está nos
> arquivos por assunto:
>
> | Assunto | Arquivo |
> |---|---|
> | Estado compartilhado do quadro (objetos + locks) | [[board-state]] |
> | Quem hospeda a sala | [[coordinator-server]] |
> | Quem entra numa sala existente + eleição | [[coordnator-client]] |
> | Interface comum entre os dois acima | [[sala-conexao]] |
> | Desempate de seleção sem árbitro (Lamport) | [[exclusao-mutua-lamport]] |
> | Atomicidade de operações de conteúdo (2PC) | [[2pc]] |
> | O que ainda falta (heartbeat ativo) | [[pendencias]] |
>
> Ver também [[../front/visao-geral|front]] e
> [[../conn-back/visao-geral|conn-back]] pro resto do contexto.

## Por que mudou de "coordenador retransmite" pra "cliente broadcasta direto"

Desenho original (descartado): cliente manda a alteração só pro Coordenador,
e o Coordenador retransmite pra todo mundo. Problema: se o Coordenador cair
**no meio** dessa retransmissão (já recebeu, ainda não mandou pra todos), a
alteração se perde parcialmente — alguns clientes ficam com o quadro
desatualizado e não tem como saber disso até a próxima sincronização.

Desenho atual: **malha (mesh)** — cada cliente mantém conexão direta com
todos os outros membros da sala (descobertos via Coordenador, ver abaixo) e
manda a alteração **direto pra cada um**, sem o Coordenador no meio do
caminho. Se o cliente que originou a mudança cair durante o broadcast, o
pior caso é uma inconsistência pontual entre alguns clientes — mas isso já é
um risco aceito no projeto desde que o 2PC foi dispensado (ver `DECISIONS.md`
na raiz do `.context/`), então é consistente com a filosofia já adotada.

## O que continua centralizado no Coordenador

Só o que **precisa** de uma autoridade única:

- **Membresia**: aceitar novas conexões (é quem tem o ip/porta conhecido,
  registrado no Serviço de Nomes), manter a lista de quem está na sala, e
  mandar `MembroEntrouMsg`/`MembroSaiuMsg` quando alguém entra/sai.
- **Sync de quem entra**: o Coordenador espelha o estado do quadro (recebe
  as mesmas mensagens de alteração que todo mundo, só não retransmite) só
  pra poder mandar um `SyncMsg` completo (objetos + membros atuais) pra quem
  acabou de entrar.
- **Eleição (Bully) e heartbeat**: se o Coordenador cair, o resto já tem
  endereço de todos (malha), então a eleição decide quem assume — o
  vencedor sobe seu próprio `coordinator_server.dart` e re-registra a sala
  no Serviço de Nomes ([[../conn-back/visao-geral|conn-back]]).

## O que **não** é mais decidido pelo Coordenador

**Exclusão mútua (seleção de objeto).** Também virou broadcast direto: quando
um cliente seleciona um objeto, ele manda essa intenção pra todo mundo
(inclusive o Coordenador, só como mais um peer) — sem pedir permissão a
ninguém. Cada cliente mantém uma tabela local de "quem está editando o quê"
e, **antes** de deixar o usuário tentar selecionar algo, confere essa tabela
local primeiro. O detalhe de como dois cliques quase simultâneos no mesmo
objeto se resolvem (sem árbitro central) está em [[exclusao-mutua-lamport]].

## Ver também

- [[board-state]] — `BoardState`, o objeto que guarda objetos/locks e que
  tanto `coordinator-server` quanto `coordnator-client` leem/escrevem.
- [[coordinator-server]] — pipeline completo de quem hospeda a sala
  (aceitar conexões, `entrar`/`sair`, atualizar o Serviço de Nomes), com a
  corrida real que existiu entre `remover`/`registrar` na saída do
  Coordenador.
- [[coordnator-client]] — o arquivo mais complexo do projeto: entrada na
  sala, formação da malha, e o pipeline completo da eleição
  (detecção → desempate → promoção → reconexão dos sobreviventes), com a
  lista de 5 bugs já encontrados e corrigidos nele.
- [[sala-conexao]] — a interface comum entre os dois acima.
- [[exclusao-mutua-lamport]] — Lamport timestamp, código, exemplo do
  empate, e o bug do relógio resetado ao reentrar.
- [[pendencias]] — lista do que falta implementar (heartbeat ativo).
