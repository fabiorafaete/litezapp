# LiteZapp

[English](README.md)

Cliente nativo, leve e acessível de WhatsApp para Windows, feito para leitores de tela (NVDA, JAWS) e uso completo
pelo teclado. A conexão usa a [Neonize](https://github.com/krypton-byte/neonize). A interface está em português,
inglês e espanhol.

O LiteZapp é um projeto independente, sem ligação com o WhatsApp ou a Meta.

## Estrutura

- `src/`: código do app (`main.nim`, `core/`, `ui/`, `updater/`, `utils/`).
- `tests/`: testes automáticos.
- `tools/`: scripts de desenvolvimento.
- `neonize-src/`: cópias modificadas da Neonize, do meowcaller e do whatsmeow, usadas para gerar a DLL da conexão.
- `docs/updates.md`: como publicar uma versão (em inglês).

## Compilar

Você precisa do [Nim](https://nim-lang.org) 2.4.2 ou mais novo, com o GCC MinGW-w64 (64 bits).

```
nimble install -d
nim c src/main.nim
```

Os binários não ficam no repositório, exceto `src/utils/libopus.a`. Baixe as DLLs em
[litezapp-bin.zip](https://github.com/fabiorafaete/litezapp/releases/download/bin-dlls/litezapp-bin.zip) e extraia
todas na pasta `bin/`, ao lado do executável.

## Testar

```
python tools/run_tests.py
```

## Contribuir

Leia o [CONTRIBUTING.md](CONTRIBUTING.md) (em inglês). Issues em português são bem-vindas.

## Licença

O LiteZapp é software livre, distribuído sob a [GNU General Public License](LICENSE), versão 3 ou, a seu critério,
qualquer versão posterior (`GPL-3.0-or-later`). É oferecido sem nenhuma garantia.

Os componentes de terceiros mantêm as próprias licenças, entre eles:

- Neonize: [Apache 2.0](neonize-src/LICENSE)
- meowcaller: [MIT](neonize-src/meowcaller/LICENSE)
- whatsmeow: [MPL 2.0](neonize-src/whatsmeow-lz/LICENSE)
- libsignal (`go.mau.fi/libsignal`, incluída na DLL da Neonize): GPLv3
