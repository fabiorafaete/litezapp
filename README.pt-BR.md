# LiteZapp

[English](README.md)

Cliente nativo, leve e acessível de WhatsApp para Windows, feito para leitores de tela (NVDA, JAWS) e uso completo
pelo teclado. A conexão usa a [Neonize](https://github.com/krypton-byte/neonize). A interface está em português,
inglês e espanhol.

O LiteZapp é um projeto independente, sem ligação com o WhatsApp ou a Meta.

## Instalar

1. Baixe o [LiteZapp.zip](https://github.com/fabiorafaete/litezapp/releases/latest/download/LiteZapp.zip), a versão mais nova.
2. Extraia numa pasta do seu usuário, como Documentos. Não use Arquivos de Programas: o LiteZapp se atualiza na própria pasta.
3. Abra o `LiteZapp.exe`.

Precisa do Windows de 64 bits. Versões com `alpha` no nome são para teste. As versões novas chegam pelo próprio LiteZapp,
e o canal (estável ou alfa) fica em Configurações, Geral.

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
python tools/get_dlls.py
nim c src/main.nim
```

Essa versão é para desenvolver: compila mais rápido e mostra mais detalhes dos erros. Para instalar ou publicar o
LiteZapp, use a otimizada:

```
nim c -d:release src/main.nim
```

Você também precisa do [Python](https://www.python.org) 3.12 ou mais novo. O `get_dlls.py` coloca as DLLs na pasta `bin/`.
Rode de novo depois de atualizar o código: ele só baixa o que mudou. Para mudar a DLL da conexão, veja
[docs/dlls.md](docs/dlls.md) (em inglês).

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
