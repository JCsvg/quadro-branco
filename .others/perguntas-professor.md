# Perguntas do professor —  Emilly
- monitores (quem monitora cliente)
- Quantidade de salas
- Ingressar em mais de uma sala diferente 
- Eleição
- Envio dos desenhos
- Travar os objetos tbm
---

# Perguntas do professor — Pedro

## Arquitetura e inicialização
- O que precisa ser iniciado na máquina? (serviço de nomes, coordenador, cliente)
- Quando inicia o cliente, você marca de alguma forma "quero ser coordenador", ou o primeiro cliente vira coordenador automaticamente? Como ele sabe que é o primeiro?
- Trabalham com um único quadro ou vários? Como se cria um quadro novo? (papel do serviço de nomes)

## Comunicação
- Qual protocolo de comunicação vocês usaram? (TCP — entrega ordenada, precisa tratar fim de mensagem pelo `\n`)

## Recuperação e heartbeat
- Como fizeram a recuperação quando cai o gerenciador (coordenador) do quadro?
- Por que implementaram o heartbeat assim? O que querem fazer com ele?
- **Crítica/dúvida principal:** por que o coordenador precisa pingar os clientes? Onde essa informação (lista de vivos) é usada? — Aceitou a justificativa: liberar objeto travado por cliente que caiu e manter a lista de ativos para o broadcast.

## Escala
- Isso não escala mal? Essa troca de mensagens "todos pingam todos" afeta a escala? (reconhecido: escala mal; testado com ~1000 clientes ficou lento)
- Quando você faz um risco, para onde vai a informação? (todos os clientes têm uma cópia do quadro — vantagem na eleição, desvantagem na escala)

## Fluxo do desenho (broadcast)
- Quando faço um risco, vai para quem? Para o coordenador?
- O coordenador irradia o quê: só a alteração ou o quadro inteiro? (resposta: só a alteração)

## Eleição e o `self-lock` (ponto mais cobrado)
- De onde vem a cópia do quadro quando o coordenador cai e alguém assume? (todos já têm)
- **Precisa desse `self-lock` na eleição? Deu erro alguma vez?**
- **Crítica:** o lock é mais arriscado do que seguro — se der pau dentro da eleição, o lock fica levantado e nunca é liberado (deadlock). Sem lock, eleições concorrentes convergem (a porta é determinística). Sugestão: se manter o lock, colocar um timeout que o libere.

## Lock por objeto
- Como implementaram o lock? Está travando por objeto? (sim — travar a "seleção" em si seria pior)

## Demonstração pedida
- Rodar com serviço de nomes + 2 clientes, criar quadros, desenhar.
- Simular pane com `Ctrl+C` no terminal do coordenador e observar a eleição do novo coordenador (maior porta assume).
- Testar o lock: derrubar cliente que segura um objeto e ver o objeto ser liberado.
  - **Bug observado pelo professor:** após a eleição, os objetos passam para o novo coordenador, mas o *estado de quem está segurando o quê* não é transferido — o objeto aparece marcado como em uso mas permite seleção.

## Concorrência e fila no coordenador
- Se dois clientes fizerem alterações ao mesmo tempo, o que acontece? (ordenação pela chegada no coordenador via TCP)
- **Vocês não estão implementando fila no coordenador, né?** Estão só confiando no TCP. — Apontou que deveria haver uma lista/fila de requisições a processar; ligado ao problema de perder trabalho pendente se o coordenador falhar no meio.

## Teste distribuído
- Chegaram a testar com dois computadores separados, clientes em máquinas diferentes? (não — só terminais na mesma máquina, tudo em `localhost`)
- Como testar separado? O que precisa mudar? — IPs estão fixos em `localhost`; deveriam ser configuráveis (lista de IPs / IP do serviço de nomes).
- **Comentário final:** "podia ter deixado isso configurado; funcional, mas algumas coisinhas poderiam ser ajustadas".