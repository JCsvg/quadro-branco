# `config.py` — configuração do Serviço de Nomes

> Arquivo: `backend/src/config.py`. Ver [[visao-geral]].

```python
@dataclass(frozen=True)
class Configuracao:
    endereco: str = os.getenv("NS_HOST", "0.0.0.0")
    porta: int = int(os.getenv("NS_PORT", "9000"))
    fila_conexoes: int = int(os.getenv("NS_BACKLOG", "50"))
    tamanho_maximo_msg: int = int(os.getenv("NS_MAX_MSG", "65536"))


config = Configuracao()
```

Quatro variáveis de ambiente, todas opcionais (com default sensato):

| Env var | Default | Pra que serve |
|---|---|---|
| `NS_HOST` | `0.0.0.0` | Interface que o `bind()` escuta. `0.0.0.0` = todas as interfaces de rede da máquina (necessário pra aceitar conexões vindas de outros computadores na LAN, não só `localhost`). |
| `NS_PORT` | `9000` | Porta TCP. O lado Dart usa essa mesma constante hardcoded em `kPortaServicoDeNomes` (`name_service_client.dart`) — **se mudar aqui, precisa mudar lá também**, não há descoberta automática de porta. |
| `NS_BACKLOG` | `50` | Passado direto pro `socket.listen(backlog)` — quantas conexões podem ficar na fila de espera do SO antes de serem aceitas pelo `accept()`. Pra esse projeto (poucos clientes), 50 nunca chega a ser um limite real. |
| `NS_MAX_MSG` | `65536` (64 KiB) | Limite de bytes acumulados no buffer de uma conexão antes do servidor responder `erro` e fechar — proteção simples contra um cliente mandando uma mensagem gigante (ou continuar mandando bytes sem nunca enviar `\n`) e consumir memória. Ver uso em `servidor.py`. |

`@dataclass(frozen=True)` torna a configuração imutável depois de criada —
não tem como (nem motivo pra) alterar `config` em runtime; é só lida uma
vez ao importar o módulo.

A instância `config` no final do arquivo é um **singleton de módulo**: como
Python só executa o corpo de um módulo uma vez por processo (cache de
imports), todo lugar que faz `from config import config` recebe a mesma
instância. É assim que `main.py` e `servidor.py` compartilham a mesma
configuração sem precisar passar parâmetros explicitamente em todo lugar.
