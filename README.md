# litezapp

Cliente desktop nativo, leve e acessível para WhatsApp, utilizando **Neonize** para a conexão.

## Estrutura

- `src/` — código do app (`main.nim`, `core/`, `ui/`, `updater/`, `utils/`); `src/updater/atualizadorapp/` — versão do app (`versao.nim`) e autoatualização (download, verificação minisign, instalação).
- `tests/` — testes.
- `docs/atualizacoes.md` — como configurar e publicar uma nova versão.
- `.github/workflows/release.yml` — publica a release quando uma tag `vX.Y.Z` é enviada.

Arquivos binários (`*.exe`, `*.dll`, `*.a`) **não são versionados**, exceto `src/utils/libopus.a`, necessária para compilar.

## Bibliotecas (DLLs)

As DLLs necessárias para rodar o app ficam num pacote separado, na release `bin-dlls`:

- Download: [litezapp-bin.zip](https://github.com/fabiorafaete/litezapp/releases/download/bin-dlls/litezapp-bin.zip)
- Página da release: <https://github.com/fabiorafaete/litezapp/releases/tag/bin-dlls>

Extraia todas as DLLs do zip na pasta `bin/` ao lado do executável do liteZapp (o app também procura na própria pasta do executável).

Conteúdo: Neonize (`neonize-windows-amd64.dll`), SQLCipher (`sqlcipher.dll`), OpenSSL (`libcrypto-1_1-x64.dll`, `libssl-1_1-x64.dll`), NVDA Controller Client (32 e 64 bits), libmpv (`libmpv-2.dll`), WebView2 (`WebView2Loader.dll`, vídeos de link na conversa) e Whisper/ggml (`whisper.dll`, `ggml*.dll`).

## Publicar uma nova versão

1. Atualize `VERSAO_APP` em `src/updater/atualizadorapp/versao.nim` (ex.: `"1.2.0"`).
2. Crie e envie a tag correspondente: `git tag v1.2.0 && git push origin v1.2.0`.

Detalhes em `docs/atualizacoes.md`.