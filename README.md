# litezapp

Cliente desktop nativo, leve e acessível para WhatsApp.

A conexão com o WhatsApp agora é feita pela **Neonize** (não usa mais o WPPConnect).

## Estrutura

- `atualizadorapp/` — versão do app (`versao.nim`) e autoatualização (download, verificação minisign, instalação).
- `tests/` — testes.
- `docs/atualizacoes.md` — como configurar e publicar uma nova versão.
- `.github/workflows/release.yml` — publica a release quando uma tag `vX.Y.Z` é enviada.

Arquivos binários (`*.exe`, `*.dll`, `*.a`) **não são versionados**.

## Publicar uma nova versão

1. Atualize `VERSAO_APP` em `atualizadorapp/versao.nim` (ex.: `"1.2.0"`).
2. Crie e envie a tag correspondente: `git tag v1.2.0 && git push origin v1.2.0`.

Detalhes em `docs/atualizacoes.md`.
