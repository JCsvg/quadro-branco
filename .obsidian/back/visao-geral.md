# Backend — Serviço de Nomes (Python)

> Único processo do backend hoje. Não guarda estado do quadro — só um
> catálogo `(NomeDaSala, IP, Porta)`. Roda em Docker, resiliente a queda de
> clientes (cada conexão é uma thread independente).
>
> Detalhes por arquivo: [[config]], [[registro]], [[protocolo]],
> [[servidor]], [[main]]. Esta nota é só o mapa geral.

## Estrutura

```
backend/src/
├── config.py     # Configuração via variáveis de ambiente          -> [[config]]
├── registro.py   # Catálogo de salas (lógica pura, sem socket)      -> [[registro]]
├── protocolo.py  # Codificar/decodificar mensagens JSON + tratar()  -> [[protocolo]]
├── servidor.py   # Socket TCP, accept loop, 1 thread por conexão   -> [[servidor]]
└── main.py       # Entrypoint (python src/main.py)                 -> [[main]]
```

## Testes

`backend/tests/test_catalogo.py` — testes unitários do `Catalogo` (lógica
pura, sem precisar abrir socket).

## Docker

`docker/dockerfile.backend` + `docker/docker-compose.yml` — sobe só o
Serviço de Nomes. O Coordenador do Quadro **não** roda aqui — ver
[[../conn-client/visao-geral|conn-client]], ele é Dart, dentro do app Flutter.
