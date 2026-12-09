# Autoatualização do LitZap — configuração

## 1. Gerar o par de chaves minisign (uma vez só)

Baixe o `minisign` (https://jedisct1.github.io/minisign/) e rode, numa máquina de confiança (não
precisa ser o runner do GitHub Actions):

```
minisign -G -p minisign.pub -s minisign.key
```

Isso pede uma senha para proteger `minisign.key` (recomendado) e gera dois arquivos:

- `minisign.pub` — chave **pública**. Vai embutida no código, não é segredo.
- `minisign.key` — chave **privada**. Nunca commitar; guardar só como secret do GitHub.

## 2. Cadastrar os secrets no repositório

Em *Settings → Secrets and variables → Actions → New repository secret*:

- `MINISIGN_SECRET_KEY`: cole o conteúdo inteiro do arquivo `minisign.key`.
- `MINISIGN_PASSWORD`: a senha escolhida no passo 1 (pode deixar sem cadastrar se a chave não tiver senha).

## 3. Embutir a chave pública no app

Abra `src/updater/atualizadorapp/minisign.nim` e cole o conteúdo de `minisign.pub` (a linha de texto base64,
depois do comentário `untrusted comment:`) em `CHAVE_PUBLICA_MINISIGN`. Recompile e publique essa
versão — ela é a primeira capaz de verificar as próximas atualizações.

## 4. Publicar uma nova versão

1. Atualize `VERSAO_APP` em `src/updater/atualizadorapp/versao.nim` (ex.: `"1.2.0"`).
2. Crie e envie uma tag correspondente: `git tag v1.2.0 && git push origin v1.2.0`.
3. O workflow `.github/workflows/release.yml` compila, gera o `SHA256SUMS`, assina com a chave do
   secret e publica os assets na Release. O LitZap de todo mundo passa a ver essa versão na próxima
   verificação (abertura do app, ou "Verificar atualizações" no menu).

Se a tag não corresponder a `VERSAO_APP`, o workflow falha antes de publicar nada.

## 5. Preencher o dono/repositório no app

Em `src/updater/atualizadorapp/atualizadorapp.nim`, ajuste `DONO_REPO` e `NOME_REPO` para o repositório real do
LitZap no GitHub antes da primeira publicação.
