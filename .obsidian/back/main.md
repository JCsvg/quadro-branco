# `main.py` — entrypoint do Serviço de Nomes

> Arquivo: `backend/src/main.py`. Roda com `python src/main.py` (ver
> [[visao-geral]], [[servidor]]).

```python
def main() -> None:
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )
    servidor = Servidor(cfg=config)
    try:
        servidor.executar()
    except KeyboardInterrupt:
        logging.getLogger("servico_nomes").info("encerrando...")
        servidor.encerrar()


if __name__ == "__main__":
    main()
```

Bem pequeno de propósito — é só a "cola" entre as peças que fazem o
trabalho de verdade:

1. **`logging.basicConfig(...)`**: configura o formato de log pra todo o
   processo (data/hora + nível + nome do logger + mensagem). É por isso que
   as mensagens no terminal saem como
   `2026-06-26 21:55:01,231 INFO servico_nomes: Serviço de Nomes ouvindo em 0.0.0.0:9000`
   — o `servico_nomes` vem de `logging.getLogger("servico_nomes")`, usado
   tanto aqui quanto em `servidor.py`.
2. **`Servidor(cfg=config)`**: instancia o servidor com a configuração
   global (ver [[config]]). `Servidor.__init__` também aceita um
   `catalogo` opcional — não passado aqui, então usa um `Catalogo()` novo
   (ver [[visao-geral]]).
3. **`servidor.executar()`**: bloqueia a thread principal pra sempre (loop
   de `accept()`), até alguém interromper o processo.
4. **`except KeyboardInterrupt`**: captura o `Ctrl+C` do terminal. Sem
   isso, o `Ctrl+C` ainda funcionaria (Python mata o processo do mesmo
   jeito), mas não daria chance de logar "encerrando..." nem de chamar
   `servidor.encerrar()` (que fecha o socket de escuta de forma limpa).

`if __name__ == "__main__":` é o idioma padrão do Python pra "só rode
`main()` se este arquivo foi executado diretamente, não se foi importado
por outro módulo" — útil principalmente pros testes (`test_catalogo.py`
importa `protocolo`/`registro` sem nunca rodar `main.py`, então não sobe
servidor nenhum durante os testes).

## O que NÃO está aqui (e por quê)

Não tem tratamento de sinal `SIGTERM` (só `KeyboardInterrupt`, que captura
`SIGINT`/Ctrl+C). Se o processo for matado com `kill -15` (SIGTERM padrão,
o que o Docker manda ao parar um container) em vez de Ctrl+C, o
`servidor.encerrar()` **não é chamado** — o processo simplesmente morre, o
SO libera o socket. Na prática isso não causa bug nenhum (o SO sempre libera
recursos do processo morto), só significa que o log de "encerrando..." não
aparece nesse caso. Não foi um problema real até agora porque o teste do
projeto é local/manual, não em produção 24/7.
