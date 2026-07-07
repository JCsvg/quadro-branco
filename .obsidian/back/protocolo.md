# `protocolo.py` — protocolo do Serviço de Nomes

> Arquivo: `backend/src/protocolo.py`. Ver [[visao-geral]] pro resto do
> backend, e [[../conn-back/visao-geral|conn-back]] pra como o Dart vai falar
> essa língua.

Mensagens são **um objeto JSON por linha**, terminadas em `\n` — a mesma
convenção que o protocolo do quadro (`frontend/lib/core/protocol/message.dart`,
ver [[../front/protocolo-modelos|protocolo-modelos]]) reusa.

```
Cliente -> Serviço:
    {"tipo": "registrar", "nome": "sala1", "ip": "192.168.0.2", "porta": 9001, "ativos": 1}
    {"tipo": "listar"}
    {"tipo": "remover", "nome": "sala1"}

Serviço -> Cliente:
    {"tipo": "ok"}
    {"tipo": "salas", "salas": [{"nome": ..., "ip": ..., "porta": ..., "ativos": ...}]}
    {"tipo": "erro", "mensagem": "..."}
```

`ativos` em `registrar` é **opcional** (`msg.get("ativos", 0)`) — clientes
antigos que não mandam esse campo continuam funcionando, só assumem 0.

## Decodificar / codificar

```python
def decodificar(linha: str) -> dict:
    """Converte uma linha de texto em um dict de mensagem."""
    linha = linha.strip()
    if not linha:
        raise ErroProtocolo("mensagem vazia")
    try:
        msg = json.loads(linha)
    except json.JSONDecodeError as e:
        raise ErroProtocolo(f"JSON inválido: {e}") from e
    if not isinstance(msg, dict):
        raise ErroProtocolo("mensagem deve ser um objeto JSON")
    return msg


def codificar(msg: dict) -> bytes:
    """Serializa uma resposta como linha JSON pronta para o socket."""
    return (json.dumps(msg, ensure_ascii=False) + "\n").encode("utf-8")
```

## Dispatch (`tratar`)

```python
def tratar(msg: dict, catalogo: Catalogo) -> dict:
    try:
        tipo = _exigir(msg, "tipo")
        if tipo == "registrar":
            nome = str(_exigir(msg, "nome"))
            ip = str(_exigir(msg, "ip"))
            porta = int(_exigir(msg, "porta"))
            ativos = int(msg.get("ativos", 0))
            catalogo.registrar(nome, ip, porta, ativos)
            return {"tipo": "ok"}
        if tipo == "listar":
            salas = [s.para_dict() for s in catalogo.listar()]
            return {"tipo": "salas", "salas": salas}
        if tipo == "remover":
            nome = str(_exigir(msg, "nome"))
            catalogo.remover(nome)
            return {"tipo": "ok"}
        return erro(f"tipo desconhecido: '{tipo}'")
    except ErroProtocolo as e:
        return erro(str(e))
    except (ValueError, TypeError) as e:
        return erro(f"valor inválido: {e}")
```

`ErroProtocolo` é a única exceção tratada — qualquer erro de validação (campo
faltando, tipo errado, mensagem desconhecida) vira resposta `{"tipo": "erro"}`,
**nunca derruba a conexão**. Isso é importante porque o `servidor.py`
(ver [[servidor]]) mantém a conexão viva entre mensagens — um cliente que
manda algo malformado continua podendo mandar outra coisa depois.
