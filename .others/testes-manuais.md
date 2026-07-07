# Testes manuais — cenários que podem dar bug

> Faça esses testes **você mesmo** antes da bancada. Cada item tem o que
> deve acontecer e o que seria um bug. Organize por sessão de teste —
> não precisa fazer tudo de uma vez.
>
> Setup padrão: backend rodando (`docker compose up` ou `python -m src.main`),
> dois terminais com `flutter run` (instâncias A e B).

---

## Grupo 1 — Fumaça (básico, faz primeiro)

- [x] **1.1** Subir backend → abrir instância A → "Criar Sala" com nome "Sala1" e usuário "Alice" → sala deve aparecer na tela de início (coroa = Alice).
  **Bug:** app trava ou não registra no serviço de nomes.

- [x] **1.2** Com sala criada → abrir instância B → "Ver Salas Ativas" → "Sala1" aparece na lista com 1 ativo → entrar → B deve ver o quadro (vazio).
  **Bug:** sala não aparece, ou B não consegue entrar.

- [x] **1.3** B entra na sala → painel de membros de A deve mostrar B (sem coroa). Painel de B deve mostrar A (com coroa) e B.
  **Bug:** um dos dois não aparece ou aparece duplicado.

- [x] **1.4** A desenha uma forma → deve aparecer em B em tempo real.
  **Bug:** não aparece, ou aparece só depois de um tempo longo.

- [x] **1.5** B desenha uma forma → deve aparecer em A em tempo real.
  **Bug:** só funciona de um lado.

---

## Grupo 2 — Ferramentas do quadro

- [x] **2.1** A seleciona uma forma com a mãozinha → forma fica destacada em A. B tenta selecionar a mesma forma → **não deve conseguir** (já travada).
  **Bug:** B consegue selecionar o mesmo objeto.

- [x] **2.2** A tem forma selecionada → A clica em "Paleta" e muda a cor → nova cor deve aparecer em B.
  **Bug:** cor muda só localmente.

- [x] **2.3** A tem forma selecionada → A clica em "Balde" e preenche → preenchimento deve aparecer em B.
  **Bug:** preenchimento não sincroniza.

- [x] **2.4** A tem forma selecionada → A clica em "Lixeira" → forma some em A e em B.
  **Bug:** some só de um lado.

- [x] **2.5** A seleciona forma → A troca pra ferramenta Lápis → forma deve ser DESSELECIONADA automaticamente (A não deve mais ser dono do lock). B agora deve conseguir selecionar aquela forma.
  **Bug:** forma continua travada pra B mesmo A tendo trocado de ferramenta.

---

## Grupo 3 — Sync ao entrar (quem entra vê o estado atual)

- [x] **3.1** A desenha 3 formas → B entra na sala → B deve ver as 3 formas já desenhadas no quadro.
  **Bug:** B entra com o quadro vazio.

- [x] **3.2** A seleciona a forma F1 → B entra na sala → B tenta selecionar F1 → **não deve conseguir** (lock deve estar no SyncMsg).
  **Bug:** B consegue selecionar F1, aparece como dono — conflito de lock.

- [x] **3.3** B entra, vê o quadro, sai (botão de sair) → entra de novo → deve ver o quadro atualizado (igual a quando saiu).
  **Bug:** ao reentrar o quadro fica diferente ou vazio.

- [x] **3.4** A e B estão na sala → C entra (terceira instância) → C deve ver tudo que A e B já desenharam e quem está com lock em quê.
  **Bug:** C entra com estado parcial ou vazio.

---

## Grupo 4 — Eleição (o mais importante pra bancada)

- [x] **4.1 — cenário básico:** A (coordenador) + B na sala → matar A com `Ctrl+C` no terminal → B deve assumir como coordenador (coroa aparece no painel de B) → sala ainda deve aparecer na lista do Serviço de Nomes com o IP/porta de B.
  **Bug:** sala some da lista, ou B não ganha a coroa.

- [x] **4.2 — continuar desenhando após eleição:** após 4.1 → B desenha algo → deve funcionar normalmente.
  **Bug:** B não consegue desenhar ou app trava.

- [x] **4.3 — novo membro entra após eleição:** após 4.1 → nova instância C entra na sala → C deve ver o quadro atualizado (tudo que A e B desenharam antes de A cair) e conseguir desenhar.
  **Bug:** C entra com quadro vazio, ou não consegue entrar (endereço antigo de A).

- [x] **4.4 — eleição com 3 nós:** A (coordenador) + B + C na sala → matar A → quem tem o maior ID (UUID gerado na criação do cliente) deve assumir → o outro reconecta pro novo coordenador.
  **Bug:** dois "coordenadores" ao mesmo tempo, ou nenhum assume.

- [ ] **4.5 — coordenador sozinho sai:** A cria sala, não entra ninguém → A fecha o app → sala deve **sumir** da lista do Serviço de Nomes.
  **Bug:** sala fantasma continua na lista sem coordenador. 

- [x] **4.6 — lock transferido na eleição:** A seleciona forma F1 → B e A estão na sala → matar A com `Ctrl+C` → B assume a coordenação → B **não deve conseguir** selecionar F1 (o lock de A deve ter sido liberado por `liberarLocksDe` quando A caiu).
  **Bug:** F1 fica travada pra sempre após a queda de A.

- [x] **4.7 — novo membro após eleição não vê locks fantasmas:** após 4.1 → B tem forma F2 selecionada → C entra → C **não deve** conseguir selecionar F2.
  **Bug:** C entra, vê F2 como livre, seleciona — dois donos ao mesmo tempo.

---

## Grupo 5 — Locks e exclusão mútua (Lamport)

- [ ] **5.1 — dois cliques simultâneos:** A e B tentam selecionar a mesma forma no mesmo instante (testa várias vezes) → exatamente **um** dos dois deve conseguir. O outro não vê nenhuma mudança.
  **Bug:** os dois conseguem selecionar, ou nenhum consegue mesmo sem conflito.

- [x] **5.2 — lock liberado ao sair normalmente:** A seleciona forma F1 → A clica em sair → B deve conseguir selecionar F1 imediatamente.
  **Bug:** F1 fica travada mesmo depois de A sair.

- [x] **5.3 — lock liberado ao matar o processo:** A seleciona forma F1 → matar A com `Ctrl+C` → B deve conseguir selecionar F1 em poucos segundos.
  **Bug:** F1 fica travada pra sempre (lock órfão).

- [x] **5.4 — desselecionar libera pra outros:** A seleciona F1, desseleciona (troca de ferramenta ou clica em outra área) → B seleciona F1 → deve funcionar.
  **Bug:** B não consegue mesmo depois de A desselecionar.

---

## Grupo 6 — 2PC (atomicidade)

> Esses testes verificam que operações chegam em todos ou em ninguém.
> Difícil de testar o "abort" manualmente (exigiria matar um peer durante
> a fase Prepare em 2 segundos), mas dá pra verificar o caso normal.

- [x] **6.1 — commit normal:** A (coordenador) + B + C na sala → A desenha uma forma → todos os três devem ver.
  **Bug:** C não vê ou A não vê o que B desenhou.

- [x] **6.2 — membro desenha, todos recebem:** B (membro) desenha → A (coordenador) e C devem receber via 2PC commit.
  **Bug:** A não recebe o que B desenhou (falha na fase Prepare→Coordinator).

- [x] **6.3 — remoção é atômica:** A remove uma forma → deve sumir em B e C ao mesmo tempo (não: sumir em B e persistir em C).
  **Bug:** inconsistência — forma some em alguns e fica em outros.

---

## Grupo 7 — Simulação da bancada

> Estes são os cenários que o professor pediu pra demonstrar nos trabalhos
> dos colegas. Pratique a sequência até ficar fluida.

- [x] **7.A — demo completa:** subir backend → A cria sala → B entra → A e B desenham juntos → `Ctrl+C` em A → B vira coordenador → C entra e vê o quadro → C desenha → B e C veem. Tudo sem reiniciar nada.

- [x] **7.B — demo do lock órfão:** A seleciona forma → `Ctrl+C` em A → B demonstra que o objeto foi liberado (B consegue selecionar). Explica que `liberarLocksDe(donoId)` é chamado em todo evento de membresia.

- [x] **7.C — demo do SyncMsg com locks:** A seleciona F1, B seleciona F2 → C entra na sala → C não consegue selecionar F1 nem F2 → A desseleciona F1 → C consegue selecionar F1. Demonstra que o `SyncMsg` carrega o estado de locks atual (bug do colega que foi corrigido aqui).

- [x] **7.D — pergunta "vai pro coordenador?":** desenha algo em B (membro) →
  mostra no código que `boardState.onEnviar = _enviarComDoisFases` →
  isso manda `PrepararMsg` **direto** pra A (coordenador) e pros outros peers,
  sem um passo extra de relay.

---

## Anotações de resultado

Preencha enquanto testa:

| Teste | Resultado                                                  | Observação                                                      |
| ----- | ---------------------------------------------------------- | --------------------------------------------------------------- |
| 4.5   | A sala ainda continuou viva na tela ao mata o coordenador  | (único usuário da sala)                                         |
| 5.1   | Não foi possível realizar o teste por falta de equipamento | Acho que uma explicação de como o sistema resolve isso ja basta |
|       |                                                            |                                                                 |
| outro | Bug ao desenhar itens 1 em cima do outro                   | as vezes não é possível selecionar nenhum dos dois              |

