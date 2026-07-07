# Perguntas do professor — avaliação dos colegas

> Fonte: `.others/perguntas-professor.md`. Esta nota cruza cada pergunta
> feita nos trabalhos dos colegas com o que está documentado/implementado
> neste projeto, pra você saber exatamente o que responder na bancada.

---

## Perguntas da Emilly

### 1. "Monitores (quem monitora o cliente)"

**Nossa resposta:** detecção **passiva** via `onDone`/`onError` do socket TCP.
Quando um processo morre ou fecha a conexão, o socket fecha e Dart dispara
esses callbacks — é onde vivem `_aoCoordenadorCair` (no membro) e
`_removerMembro` (no coordenador). **Não existe ping ativo** — se um
processo travar mas manter o socket aberto, não detectamos. Isso é a
limitação do heartbeat documentada em [[conn-client/pendencias]] (item 8).

Documentado em: [[conn-client/coordnator-client]] (seção `_aoCoordenadorCair`),
[[conn-client/coordinator-server]] (seção `_removerMembro`).

**Na bancada diga:** "a detecção é passiva via eventos do socket TCP. Quando
o processo morre, o socket fecha e o callback `onDone` dispara a limpeza.
Não implementamos heartbeat ativo, o que seria necessário pra detectar um
processo travado que mantém o socket aberto."

---

### 2. "Quantidade de salas"

**Nossa resposta:** ilimitada. O Serviço de Nomes (`registro.py`) guarda um
`dict` de salas indexado por nome — quantas quiser, cada uma com seu próprio
Coordenador e malha. Criar nova sala = abrir o app, "Criar Sala", dar um nome
diferente.

Documentado em: [[back/registro]], [[back/visao-geral]].

---

### 3. "Ingressar em mais de uma sala diferente"

**Nossa resposta:** **não é suportado** na interface atual. O app entra em
uma sala por vez (a navegação usa `goTo(RouteEntry(sala: X))` e quando você
sai ou entra em outra, a conexão anterior é encerrada). Tecnicamente o
`CoordnatorClient` poderia existir em paralelo, mas a UI não expõe isso.

**Na bancada:** "uma sala por cliente por vez, por decisão de interface.
A arquitetura distribuída suporta múltiplas salas simultâneas no servidor,
mas não na UI do cliente."

---

### 4. "Eleição"

**Nossa resposta:** quando o Coordenador cai, cada membro sobrevivente roda
a **mesma regra determinística**: maior `id` entre os que restam vence — sem
troca de mensagens de votação. Todos convergem pro mesmo vencedor de forma
independente. O vencedor sobe um `CoordinatorServer` real, re-registra a
sala e manda `NovoCoordenadorMsg` pelos peers já existentes. Os perdedores
reconectam no novo endereço.

Documentado **com código** em: [[conn-client/coordnator-client]]
(seção "Pipeline 4 — Eleição"). É o arquivo mais detalhado do projeto.

---

### 5. "Envio dos desenhos"

**Nossa resposta:** **malha direta (mesh)** — cada cliente mantém conexão
TCP direta com todos os outros membros da sala (descobertos via `SyncMsg` e
`MembroEntrouMsg`). Um desenho vai para **todos** diretamente, sem passar
pelo Coordenador. A partir do 2PC implementado, cada operação de conteúdo
(desenhar/colorir/preencher/remover) vai como `PrepararMsg`, espera
`PrepararOkMsg` de todos, e só então `CommitarMsg` — garantindo que todos
recebem ou ninguém recebe.

Documentado em: [[conn-client/visao-geral]] (decisão mesh vs relay),
[[conn-client/2pc]] (protocolo completo).

---

### 6. "Travar os objetos também"

**Nossa resposta:** sim, travamento **por objeto** via Lamport clocks. Quando
você seleciona um objeto, envia `SelecionarMsg{objetoId, clienteId, lamport}`
pra todos. Cada peer guarda numa tabela local quem tem o lock de qual objeto.
Se dois clientes tentarem selecionar o mesmo objeto ao mesmo tempo, o menor
timestamp Lamport vence (empate: menor `clienteId`). Não precisa de árbitro
central — a regra é determinística e todos convergem pro mesmo resultado.

Documentado em: [[conn-client/board-state]], [[conn-client/exclusao-mutua-lamport]].

---

## Perguntas do Pedro

### Arquitetura e inicialização

**"O que precisa ser iniciado?"**
1. Serviço de Nomes (backend Python ou Docker) — uma vez, em qualquer máquina acessível
2. App Flutter em cada máquina participante — sem instalação de servidor separado

**"Quem define quem é Coordenador?"**
O primeiro cliente a criar a sala **é** o Coordenador — ele levanta o
`CoordinatorServer` localmente quando clica em "Criar". Não existe processo
coordenador separado. O app de quem cria a sala é o servidor.

**"Único quadro ou vários?"**
Vários — cada sala tem seu próprio quadro. O Serviço de Nomes cataloga
todas as salas ativas. Criar quadro novo = criar uma sala nova.

Documentado em: [[front/visao-geral]], [[conn-client/coordinator-server]]
(seção `iniciar`), README.

---

### Comunicação

**"Qual protocolo?"**
TCP + JSON-per-line: cada mensagem é um objeto JSON terminado por `\n`.
`LineSplitter` no stream Dart garante que mensagens fragmentadas pelo TCP
sejam remontadas corretamente antes de processar.

Documentado em: [[front/tcp-client]], [[conn-back/name-service-client]],
`core/protocol/message.dart`.

---

### Recuperação e heartbeat

**"Como fizeram a recuperação quando o coordenador cai?"**
Eleição determinística (ver Emilly #4). Nenhuma mensagem extra de votação —
a lista de membros já é compartilhada via malha.

**"Por que implementaram o heartbeat assim?"**
**Não implementamos heartbeat ativo** — está documentado como pendência
([[conn-client/pendencias]] item 8). Nossa detecção é passiva via TCP
`onDone`/`onError`. Isso nos protege contra saídas normais e kills de
processo (que fecham sockets), mas **não** contra processos travados que
mantêm o socket aberto.

**"Por que o Coordenador precisa pingar os clientes?"** *(crítica do Pedro ao trabalho do colega)*
No nosso projeto, o **Coordenador não pinga** — foi o colega que fez isso.
No SDWB o mecanismo inverso é que acontece: o membro detecta a queda do
Coordenador (não o contrário). A limpeza de locks quando um membro sai é
disparada pelo evento de socket do Coordenador (`_removerMembro` → `liberarLocksDe`).

---

### Escala

**"Não escala mal?"**
Sim, reconhecemos: malha O(n²) de conexões. Cada membro conecta em todos os
outros. Pra dezenas de usuários no mesmo quadro fica impraticável. A escolha
foi consciente (documentada em [[conn-client/visao-geral]] — tradeoff
aceito em favor de não ter ponto único de falha no relay de conteúdo).

---

### Fluxo do desenho

**"Quando faço um risco, vai pra quem?"**
Direto pra todos via malha. **Não passa pelo Coordenador** pra chegar nos
outros (o Coordenador recebe uma cópia como mais um peer, só pra manter
o estado sincronizado pro próximo `SyncMsg`).

**"O Coordenador irradia o quê?"**
O Coordenador **não irradia conteúdo** — isso é responsabilidade do
originador. O Coordenador só irradia eventos de membresia
(`MembroEntrouMsg`/`MembroSaiuMsg`) e o `SyncMsg` inicial pra quem entra.

---

### Eleição e `self-lock` *(ponto mais cobrado no colega)*

**"De onde vem a cópia do quadro quando o Coordenador cai?"**
Todos os membros já têm a cópia completa — a malha faz cada alteração
chegar em todos. O `BoardState` de cada nó é um espelho completo.

**"Precisa de lock na eleição?"**
**Não** — e esse foi um ponto que o professor criticou no colega. Nossa
eleição não usa nenhum lock. A regra `max(id)` é determinística: dado o
mesmo conjunto de sobreviventes, todos chegam ao mesmo resultado sem
precisar de exclusão mútua. Não tem estado compartilhado que precise
proteger.

Se dois nós iniciarem a eleição simultaneamente com listas ligeiramente
diferentes (race de `MembroSaiuMsg`), no pior caso dois `CoordinatorServer`
sobem ao mesmo tempo — um deles vai falhar ao tentar se registrar no
Serviço de Nomes, e os peers vão receber dois `NovoCoordenadorMsg` e ficar
com o último. É um edge case aceitável documentado em
[[conn-client/coordnator-client]].

---

### Lock por objeto *(colega criticado)*

**Nossa implementação:** idêntica ao que o professor aprovou — travamento por
**objeto** (não por "seleção" como um conceito global), com Lamport clock.
Ver [[conn-client/exclusao-mutua-lamport]].

---

### Bug observado na demonstração do colega

**"Após eleição, o estado de quem está segurando o quê não é transferido"**

**Esse bug foi identificado e corrigido** neste projeto antes da entrega.

O problema: `SyncMsg` enviado pelo novo Coordenador a quem entra após a
eleição não incluía a tabela de locks nem o relógio Lamport atual. Um
cliente que entrava após uma eleição via o quadro mas não sabia quais
objetos estavam travados.

A correção: `SyncMsg` agora carrega `locks: List<LockInfoMsg>` e
`lamportAtual: int`. O `_receberSync` no novo membro repopula a tabela de
locks e calibra o relógio antes de qualquer interação.

Documentado em detalhes em: [[conn-client/board-state]] (seção `_receberSync`)
e [[conn-client/pendencias]] (item 10).

---

### Concorrência e fila no Coordenador

**"Vocês não têm fila no Coordenador?"**

Não temos fila explícita — mas como o Coordenador **não é árbitro de
conteúdo** (ele só recebe como peer), isso não é um problema da forma que
foi no colega. No SDWB a ordenação de conteúdo é feita por:

1. **2PC**: operações de conteúdo são atômicas (chegam em todos ou nenhum)
2. **Lamport clocks**: conflitos de seleção simultânea são resolvidos
   deterministicamente sem árbitro

O Coordenador tem fila implícita pra eventos de **membresia** (TCP garante
ordenação por conexão), o que é suficiente pra esse caso.

---

### Testado com dois computadores?

**Status:** não foi testado com máquinas fisicamente separadas, mas o código
**já suporta isso** — o `conectarAutomatico(hostManual: 'IP')` em
`view_screen.dart` e `create_screen.dart` é o único ponto a mudar.
`TcpClient.ipLocal()` pega o IP de rede real da máquina, não localhost.

O professor do colega criticou "IPs fixos em localhost". **Esse não é o
caso aqui** — a descoberta automática foi implementada e testada na mesma
máquina (bind em `0.0.0.0`, conexão pelo IP de rede real funciona).

Documentado em: [[conn-back/name-service-client]] (seção `conectarAutomatico`).
