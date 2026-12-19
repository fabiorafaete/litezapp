# Publishing releases and self-update

LiteZapp checks GitHub Releases for new versions, verifies the signature and replaces its own executable.

## 1. Create the minisign key pair (once)

Download [minisign](https://jedisct1.github.io/minisign/) and run this on a trusted computer:

```
minisign -G -p minisign.pub -s minisign.key
```

It asks for a password to protect the private key (recommended) and creates two files:

- `minisign.pub`: the **public** key. It is embedded in the code and is not a secret.
- `minisign.key`: the **private** key. Never commit it. Keep it only as a GitHub secret.

## 2. Add the repository secrets

In *Settings → Secrets and variables → Actions → New repository secret*:

- `MINISIGN_SECRET_KEY`: the whole content of `minisign.key`.
- `MINISIGN_PASSWORD`: the password from step 1. Leave it out if the key has no password.

## 3. Embed the public key in the app

Paste the base64 line of `minisign.pub` (the one after `untrusted comment:`) into `CHAVE_PUBLICA_MINISIGN`, in
`src/updater/atualizadorapp/minisign.nim`. Build and publish that version: it is the first one able to verify
later updates. While the key is empty, LiteZapp refuses to install any update.

## 4. Publish a new version

1. Set `VERSAO_APP` in `src/updater/atualizadorapp/versao.nim` (for example `"1.2.0"`).
2. Create and push the matching tag: `git tag v1.2.0 && git push origin v1.2.0`.
3. `.github/workflows/release.yml` builds the app, creates `SHA256SUMS`, signs it and publishes the files.

The workflow fails before publishing if the tag does not match `VERSAO_APP`.

## 5. Repository used by the app

The owner and name come from `DONO_REPO` and `NOME_REPO`, in `src/updater/atualizadorapp/atualizadorapp.nim`.
Change them if the repository moves.
