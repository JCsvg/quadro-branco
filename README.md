# Quadro Branco SDWB

[**Abrir a versão web**](https://jcsvg.github.io/quadro-branco/) · [Código do quadro e dos jogos](web/)

[![Quadro com um desenho, lista de participantes e atividade da sala](imagens/readme/quadro-web.png)](https://jcsvg.github.io/quadro-branco/)

[![Laboratório de sincronização](imagens/readme/laboratorio.png)](https://jcsvg.github.io/quadro-branco/)

No Pages, abra o link de convite em duas abas do mesmo navegador. O laboratório simula a eleição, o atraso e a disputa pela seleção de um objeto. Os cinco jogos funcionam passando o aparelho entre os participantes. Para exportar PDF, use Salvar como PDF na janela de impressão.

Para conectar navegadores diferentes, rode `cd web && npm ci && npm start` com Node 22 e abra http://127.0.0.1:4177. Para testar em uma rede local de confiança, use `HOST=0.0.0.0 npm start` e abra o IP da máquina na porta 4177 antes de gerar o convite. O servidor WebSocket é de demonstração, aceita quem tem o link e guarda até 3.000 eventos por sala na memória por 30 minutos após a última saída. O navegador mantém uma cópia local. Execute `npm test` em `web` para testar a ordenação e a eleição.

## Aplicativo Flutter com TCP

Projeto de Sistemas Distribuídos da UEL. Os participantes desenham juntos e trocam os traços diretamente entre seus computadores. Quando o coordenador sai, outro participante assume a sala.

![Dois participantes desenhando na mesma sala](imagens/readme/sdwb-dupla.webp)

## Ferramentas usadas

| Ferramenta | Uso no projeto |
| --- | --- |
| Flutter, Dart e Signals | Desenho no quadro e atualização das telas dos participantes. |
| Python | Serviço de nomes para publicar e localizar salas. |
| TCP e JSON | Transmissão das alterações entre os participantes. |
| Relógio de Lamport | Ordenação dos pedidos de seleção de um mesmo objeto. |
| Docker Compose | Execução do serviço de nomes. |

## Arquitetura resumida

```
┌─────────────────────────────────────────────────────────────┐
│  Serviço de Nomes (Python)  ·  porta 9000                   │
│  Cataloga as salas ativas: nome, IP, porta, nº de membros   │
└────────────────────┬────────────────────────────────────────┘
                     │ registrar / listar / remover
          ┌──────────┴──────────┐
          │                     │
    ┌─────▼──────┐        ┌─────▼──────┐
    │  Cliente A │◄──────►│  Cliente B │   ← malha direta (mesh)
    │ Coordenador│        │  Membro    │   conteúdo do quadro trafega
    └────────────┘        └────────────┘   direto entre os pares
```

- **Serviço de Nomes**, backend Python simples. Funciona como catálogo: guarda `(nome, ip, porta, ativos)` de cada sala. Não participa do conteúdo do quadro.
- **Coordenador**, o cliente que criou a sala. Aceita novas entradas, mantém a lista de membros e manda o estado inicial (`SyncMsg`) pra quem chega.
- **Membros**, clientes que entraram numa sala existente. Formam uma malha direta entre si e com o Coordenador para transmitir alterações do quadro.
- **Eleição**, se o Coordenador sair, o membro com maior ID assume automaticamente (regra determinística, sem troca de mensagens extra). A sala continua existindo na lista.

---

## Pré-requisitos

| Componente              | Versão mínima           |
| ----------------------- | ----------------------- |
| Python                  | 3.10+                   |
| Docker + Docker Compose | qualquer versão recente |
| Flutter SDK             | 3.x (Dart SDK ^3.11)    |

---

## Rodando o Serviço de Nomes

### Opção 1, Docker (recomendado)

```bash
cd docker
docker compose up --build
```

O container sobe na porta **9000** e reinicia automaticamente se cair.

### Opção 2, direto com Python

```bash
cd backend
pip install -r requirements.txt   # só dependências de dev (pytest)
python -m src.main
```

Por padrão escuta em `0.0.0.0:9000`. Variáveis de ambiente aceitas:

| Variável     | Padrão    | Descrição                          |
| ------------ | --------- | ---------------------------------- |
| `NS_HOST`    | `0.0.0.0` | Interface de bind                  |
| `NS_PORT`    | `9000`    | Porta TCP                          |
| `NS_BACKLOG` | `5`       | Fila de conexões pendentes         |
| `NS_MAX_MSG` | `4096`    | Tamanho máximo de mensagem (bytes) |

---

## Rodando o app Flutter

```bash
cd frontend
flutter pub get
flutter run
```

No VS Code / Android Studio, use o botão **Run** na barra de status:

![Botão Run Flutter](images/botao-run-flutter.png)

O app descobre o Serviço de Nomes automaticamente pelo próprio IP de rede da máquina (tenta `<ip_local>:9000`, cai pra `localhost:9000` se falhar). Não precisa configurar nada.

> Para testar com múltiplos clientes na **mesma máquina**, abra várias instâncias com `flutter run` em terminais separados (cada um em um dispositivo/emulador diferente, ou use `flutter run -d <device_id>`).

---

## Usando o app

### Tela inicial

![Tela inicial](images/tela-inicial.png)

Escolha entre **Criar Sala** ou **Ver Salas Ativas**.

---

### Criando uma sala

![Tela criar sala](images/tela-criar-sala.png)

Preencha o nome da sala e o seu nome de usuário, depois confirme. O app sobe um servidor local, registra a sala no Serviço de Nomes e abre o quadro branco diretamente.

---

### Entrando numa sala existente

![Tela salas ativas](images/tela-salas-ativas.png)

Lista as salas cadastradas no Serviço de Nomes. Toque numa sala para entrar. O número ao lado do nome indica quantos membros estão conectados no momento.

---

### Quadro branco

![Notificações da sala no quadro compartilhado](imagens/readme/sdwb-notificacoes.webp)

| Ferramenta | O que faz                                   |
| ---------- | ------------------------------------------- |
| Lápis      | Desenha uma forma livre no quadro           |
| Mãozinha   | Seleciona uma forma já desenhada            |
| Paleta     | Muda a cor de contorno da forma selecionada |
| Balde      | Preenche o interior da forma selecionada    |
| Lixeira    | Remove a forma selecionada                  |

Todas as ações são sincronizadas em tempo real com todos os membros da sala. Se dois usuários tentarem selecionar o mesmo objeto ao mesmo tempo, o relógio de Lamport decide quem fica com o lock. O outro recebe a seleção negada de forma silenciosa e pode tentar outro objeto.

O painel lateral mostra os membros conectados; o Coordenador atual aparece com ícone de coroa.

---

## Rodando os testes

```bash
# Backend
cd backend
pytest

# Frontend
cd ../frontend
flutter test
```

---

## Estrutura de pastas

```
quadro-branco/
├── backend/          # Serviço de Nomes (Python)
│   ├── src/
│   │   ├── main.py
│   │   ├── config.py
│   │   ├── registro.py   # catálogo de salas (Catalogo + Sala)
│   │   ├── protocolo.py  # dispatcher JSON-per-line
│   │   └── servidor.py   # TCP server
│   └── tests/
├── docker/           # Dockerfile + docker-compose.yml
└── frontend/         # App Flutter
    └── lib/
        ├── core/         # modelos, protocol/message.dart, Lamport
        ├── screens/      # home, create, view, board
        ├── services/     # CoordinatorServer, CoordnatorClient, NameServiceClient, TcpClient
        └── state/        # BoardState (ChangeNotifier)

```
