# `registro.py` — o catálogo de salas

> Arquivo: `backend/src/registro.py`. Ver [[visao-geral]] e
> [[protocolo]] (quem chama isso).

Lógica **pura** — nenhum import de `socket`, nenhuma I/O. Isso é
deliberado: dá pra testar (`backend/tests/test_catalogo.py`) sem precisar
abrir porta nenhuma, e o `Catalogo` podia em tese ser reusado por qualquer
transporte (não só o TCP atual).

## `Sala` — o registro de uma sala

```python
@dataclass(frozen=True)
class Sala:
    nome: str
    ip: str
    porta: int
    ativos: int = 0

    def para_dict(self) -> dict:
        return {
            "nome": self.nome,
            "ip": self.ip,
            "porta": self.porta,
            "ativos": self.ativos,
        }
```

`frozen=True` = imutável. Pra "atualizar" uma sala (ex: contagem de
membros mudou), não se edita a instância — cria-se uma `Sala` **nova** e
substitui a entrada no dict do `Catalogo` (ver `registrar` abaixo). Isso
evita um bug comum de dataclass mutável compartilhada entre threads sem
querer.

`ativos` foi adicionado depois (2026-06-26, ver `.context/PROGRESS.md`
fase 4) com `default=0` — importante pra **compatibilidade**: qualquer
código antigo que construísse `Sala(nome=..., ip=..., porta=...)` sem saber
desse campo continua funcionando, só assume 0 membros ativos.

## `Catalogo` — dict protegido por lock

```python
class Catalogo:
    def __init__(self) -> None:
        self._salas: dict[str, Sala] = {}
        self._trava = threading.Lock()

    def registrar(self, nome: str, ip: str, porta: int, ativos: int = 0) -> Sala:
        sala = Sala(nome=nome, ip=ip, porta=porta, ativos=ativos)
        with self._trava:
            self._salas[nome] = sala
        return sala

    def remover(self, nome: str) -> bool:
        with self._trava:
            return self._salas.pop(nome, None) is not None

    def listar(self) -> list[Sala]:
        with self._trava:
            return list(self._salas.values())
```

### Por que precisa de `threading.Lock`

O `servidor.py` (ver [[servidor]]) sobe **uma thread por conexão TCP**.
Isso significa que, com 3 clientes conectados ao mesmo tempo, até 3 threads
diferentes podem chamar `registrar`/`remover`/`listar` **simultaneamente**,
todas mexendo no mesmo `self._salas`. Sem a trava, duas threads escrevendo
no dict ao mesmo tempo (ex: uma fazendo `_salas[nome] = sala` enquanto outra
faz `_salas.pop(outro_nome)`) pode corromper a estrutura interna do dict em
CPython — não é só "raro dar erro", é comportamento indefinido de verdade
em casos raros de timing. O `with self._trava:` serializa essas operações:
só uma thread por vez entra na seção crítica, as outras esperam.

Note que **cada método** pega a trava por conta própria e a solta antes de
devolver — não tem uma trava "global" do catálogo inteiro durante todo o
ciclo de vida, só durante a operação específica (milissegundos). Isso
minimiza contenção: a thread A registrando uma sala não bloqueia a thread B
listando salas por mais tempo que o necessário.

### `registrar` é um upsert (e por quê isso é importante)

`self._salas[nome] = sala` sobrescreve sem perguntar se `nome` já existia.
Duas consequências, ambas propositais:

1. **Eleição de Coordenador** (ver `.obsidian/conn-client/coordnator-client.md`):
   quando o Coordenador original cai e alguém é eleito no lugar, o
   vencedor chama `registrar(mesmoNome, meuIpNovo, minhaPortaNova, ...)` —
   não existe uma operação separada de "transferir posse", é só registrar
   de novo com o mesmo nome. O `Catalogo` nem sabe que houve uma eleição,
   só vê uma sala sendo atualizada.
2. **Contagem de `ativos` em tempo real**: o Coordenador re-registra a
   mesma sala a cada entrada/saída de membro, só pra atualizar `ativos`
   (ver `_atualizarContagemNoServicoDeNomes` em `coordinator_server.dart`).
   Isso significa que o backend recebe bem mais chamadas de `registrar` do
   que só "uma vez quando a sala é criada" — é tráfego esperado, não bug.

### `remover` devolve `bool`, mas (quase) ninguém usa esse retorno

`dict.pop(nome, None) is not None` — `True` se a sala existia e foi
removida, `False` se já não existia (não dá erro, só devolve `False`). Hoje
o protocolo (`protocolo.py`) ignora esse booleano e sempre responde
`{"tipo": "ok"}` pro cliente, mesmo se a sala não existia. Isso é
intencional: remover algo que já não existe não é um erro do ponto de
vista do cliente (ele só queria garantir que a sala não está mais lá).

## Onde isso poderia dar problema (não é bug hoje, é limitação)

`listar()` devolve `list(self._salas.values())` — uma **cópia** da lista de
referências (não dá pra outra thread corromper o dict original enquanto o
chamador itera), mas as instâncias `Sala` em si são imutáveis (`frozen`),
então nem isso seria um problema. Não tem paginação nem limite de tamanho —
com milhares de salas simultâneas isso ficaria lento (serializar uma lista
grande pra JSON a cada `listar`), mas pro escopo desse projeto (poucas
salas de demonstração) não é um problema real.
