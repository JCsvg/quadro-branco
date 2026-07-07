# Pendências — conexão entre clientes

> Ver [[visao-geral]] pro desenho geral e [[exclusao-mutua-lamport]] pro
> detalhe do desempate. Itens 1-5 estão implementados e testados
> (`test/conexao_test.dart` + `test/sincronizacao_quadro_test.dart`).

1. ~~Adicionar lamport timestamp + id do cliente nas mensagens de seleção~~ —
   **feito** (`message.dart` + `lamport_clock.dart`, ver
   [[../front/protocolo-modelos|protocolo-modelos]] e [[exclusao-mutua-lamport]]).
2. ~~`tcp_client.dart` suportar múltiplas conexões simultâneas~~ — **feito**.
   `TcpClient` é só o wrapper de uma conexão; quem mantém várias é
   `CoordnatorClient._peers` (`Map<String, TcpClient>`, uma por membro).
3. ~~`services/coordnator_client.dart`~~ — **feito**. Conecta no
   Coordenador, sobe `ServerSocket` próprio, conecta direto em cada membro
   conhecido (via `sync`/`membroEntrou`), manda conteúdo via `onEnviar`.
4. ~~`services/coordinator_server.dart`~~ — **feito**. Aceita `entrar`,
   manda `sync`, broadcasta `membroEntrou`/`membroSaiu`, espelha conteúdo.
   **Bug corrigido em 2026-06-26**: o Coordenador também precisa broadcastar
   o que o *seu próprio* usuário desenha (não só espelhar o que recebe dos
   outros) — `boardState.onEnviar` agora é ligado em `iniciar()`.
5. ~~`state/board_state.dart`~~ — **feito**, e agora ligado de fato ao
   `draing_canvas.dart` (antes só tinha estado local em `_strokes`/`Stroke`
   próprio do widget — esse modelo foi removido, o canvas desenha
   diretamente a partir de `BoardObject`s do `BoardState`). O campo
   `donoId` saiu de `BoardObject` (lock vive só na tabela `_locks` do
   `BoardState`, como planejado).
   - **Bug corrigido em 2026-06-26**: `CoordnatorClient._aoReceberDoCoordenador`
     só tratava `sync`/`membroEntrou`/`membroSaiu` — mensagens de conteúdo
     (desenhar/colorir/etc) vindas pela mesma conexão com o Coordenador
     eram descartadas silenciosamente. Agora cai num `else` que chama
     `boardState.receber(mensagem)`.
6. ~~**Eleição (Bully) + reaproveitar `coordinator_server.dart` no nó
   vencedor**~~ — **feito em 2026-06-26**, implementada **dentro de**
   `coordnator_client.dart` em vez de um `election_service.dart` separado
   (o arquivo `services/election_service.dart` continua vazio — a lógica
   acabou cabendo melhor junto da detecção de queda, que já precisa estar
   ali). Ver detalhe completo abaixo.
7. ~~**Transações 2PC**~~ — **feito**. `PrepararMsg`/`PrepararOkMsg`/
   `CommitarMsg`/`AbortarMsg` adicionados ao protocolo. Operações de
   conteúdo (desenhar/colorir/preencher/remover) passam por 2PC;
   selecionar/desselecionar continuam com Lamport direto. Timeout de 2s
   no originator. Limitação: aplicação otimista no originator (diverge se
   abortar). Detalhe completo em [[2pc]].
8. **`services/heartbeat_service.dart`**: ainda não existe um heartbeat
   ativo (ping periódico) — a detecção de queda hoje é **passiva**, via
   `onDone`/`onError` do socket TCP quando ele fecha. Funciona bem pra
   "Coordenador saiu/processo morreu" (o socket fecha), mas não detecta um
   processo travado que mantém o socket aberto sem responder. Um heartbeat
   de verdade (ping/pong periódico com timeout) cobriria esse caso.
8. ~~**Lock "órfão" ao alguém sair com um objeto selecionado**~~ — **feito**.
   `BoardState.liberarLocksDe(donoId)`, chamado em todo evento de
   membresia. Detalhe completo em [[board-state]] e
   [[exclusao-mutua-lamport]].
9. ~~**Corrida entre `remover`/`registrar` apagava a sala mesmo com
   eleição**~~ — **feito**. `CoordinatorServer.encerrar()` só remove do
   Serviço de Nomes se não tinha membros. Detalhe completo (com o diagrama
   da corrida) em [[coordinator-server]].
10. ~~**`SyncMsg` sem locks/relógio derrubava seleções legítimas ao
    reentrar**~~ — **feito**. `SyncMsg` ganhou `locks`/`lamportAtual`.
    Detalhe completo (com o relato do bug) em [[board-state]] e
    [[exclusao-mutua-lamport]].

Ver pipeline completo de código (com todos os trechos) em
[[coordinator-server]] e [[coordnator-client]] — esta nota é só o
checklist histórico.

## Eleição — como funciona (implementado em `coordnator_client.dart`)

Quando a conexão de um membro com o Coordenador cai (`onDone`/`onError` no
`TcpClient` da conexão `entrar`/`sair`):

1. Remove o Coordenador morto da lista local de membros, notifica a UI
   (painel de participantes atualiza imediatamente, mesmo antes da eleição
   terminar).
2. Calcula o vencedor com uma regra **determinística sem troca de
   mensagens**: maior `id` entre `{meuId} ∪ membros sobreviventes`. Como
   todo sobrevivente aplica a mesma regra sobre a mesma lista, todo mundo
   converge pro mesmo vencedor de forma independente — mesmo espírito do
   desempate de seleção por Lamport (ver [[exclusao-mutua-lamport]]), só
   que aqui nem precisa de timestamp porque não há concorrência de tempo
   real envolvida (a lista de membros já é compartilhada).
3. **Se eu ganhei**: subo um `CoordinatorServer` de verdade (mesmo
   `BoardState`, então nada do quadro se perde), re-registro a sala no
   Serviço de Nomes (mesmo nome, endereço novo) e mando `NovoCoordenadorMsg`
   pros peers que eu já tinha na malha (conexão direta que já existia antes
   do Coordenador cair — não preciso de conexão nova pra avisar).
   `CoordnatorClient` passa a **delegar** `membros`/`coordenadorId`/
   `notificacoes` pro `CoordinatorServer` recém-criado (mesma identidade de
   objeto pra UI, ela não percebe a troca de papel).
4. **Se eu perdi**: só espero. O `NovoCoordenadorMsg` chega pela conexão de
   malha que eu já tinha com o vencedor; ao receber, descarto minha malha
   antiga e reconecto o vínculo de entrar/sair pro endereço novo (que dispara
   um `EntrarMsg` normal — o `sync` resultante só confirma o estado que eu já
   tinha localmente, sem perda).
5. Se **ninguém** sobrar (Coordenador saiu e a sala estava vazia), não tem
   eleição — a sala simplesmente é removida do Serviço de Nomes
   (`CoordinatorServer.encerrar()`).

Testado em `test/conexao_test.dart` (Coordenador + 2 membros; Coordenador
morre; o de maior id vence; o outro reconecta; sala continua registrada com
endereço novo) e no caso trivial (Coordenador sozinho; morre; sala some).
