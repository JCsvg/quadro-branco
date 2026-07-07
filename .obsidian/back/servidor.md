# `servidor.py` + `main.py` — servidor TCP do Serviço de Nomes

> Arquivo: `backend/src/servidor.py`. Ver [[visao-geral]] e [[protocolo]].

Um `socket.socket` TCP (`AF_INET`, `SOCK_STREAM`), `bind` + `listen`. Loop
principal só faz `accept()` e sobe uma `threading.Thread` daemon por conexão
— escala mal pra milhares de conexões simultâneas, mas é simples e
suficiente pra esse projeto (poucas salas/clientes).

```python
def executar(self) -> None:
    self._socket = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    self._socket.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    self._socket.bind((self.cfg.endereco, self.cfg.porta))
    self._socket.listen(self.cfg.fila_conexoes)
    log.info("Serviço de Nomes ouvindo em %s:%d", self.cfg.endereco, self.cfg.porta)
    try:
        while not self._parar.is_set():
            try:
                conexao, origem = self._socket.accept()
            except OSError:
                break  # socket fechado em encerrar()
            threading.Thread(
                target=self._atender, args=(conexao, origem), daemon=True
            ).start()
    finally:
        self._socket.close()
```

## Por linha, não por pacote

Cada thread mantém um `buffer` de bytes e processa **todas as linhas
completas** já recebidas a cada `recv()` — suporta tanto mensagens
fragmentadas (chegaram em pedaços) quanto múltiplas mensagens coladas no
mesmo pacote TCP (TCP não preserva fronteiras de mensagem, só de bytes):

```python
def _atender(self, conexao: socket.socket, origem) -> None:
    buffer = b""
    with conexao:
        while not self._parar.is_set():
            try:
                pedaco = conexao.recv(4096)
            except OSError:
                break
            if not pedaco:
                break
            buffer += pedaco
            if len(buffer) > self.cfg.tamanho_maximo_msg:
                conexao.sendall(codificar(erro("mensagem muito grande")))
                break
            # Processa todas as linhas completas já recebidas.
            while b"\n" in buffer:
                linha, buffer = buffer.split(b"\n", 1)
                resposta = self._processar(linha.decode("utf-8", "replace"))
                conexao.sendall(codificar(resposta))
```

Esse padrão "bufferiza bytes, quebra por `\n`" é exatamente o que o
`tcp_client.dart` (ainda não escrito, ver
[[../conn-back/name-service-client|name-service-client]]) precisa replicar do
lado Dart pra falar com esse servidor.

## Encerramento

```python
def encerrar(self) -> None:
    self._parar.set()
    if self._socket is not None:
        self._socket.close()
```

Chamado em `main.py` no `KeyboardInterrupt` — fecha o socket de escuta, o que
faz o `accept()` do loop principal levantar `OSError` e sair do `while`.
