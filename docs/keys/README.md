# Signing keys

Only public keys are here. They check signatures; they cannot make one. The private keys never enter this repository.

| File | What it checks |
|---|---|
| `litezapp_sign.pub` | The SSH key that signs the maintainer's commits and tags |
| `allowed_signers` | The same key, in the format Git reads to check signatures |
| `CHAVE_PUBLICA_MINISIGN` in `src/updater/app_update/minisign.nim` | The releases. The app checks every update with it. See [updates.md](../updates.md) |

## Check the signatures

Once, inside the repository:

```
git config gpg.ssh.allowedSignersFile docs/keys/allowed_signers
```

Then:

```
git log --show-signature -1
git verify-commit HEAD
git verify-tag v1.0.0
```

`Good "git" signature` means that the commit or the tag came from that key. GitHub also shows *Verified* next to it.

## Sign your own commits

Each person signs with their own key. Never ask for someone else's private key.

```
ssh-keygen -t ed25519 -f ~/.ssh/litezapp_sign
git config gpg.format ssh
git config user.signingkey ~/.ssh/litezapp_sign.pub
git config commit.gpgsign true
git config tag.gpgsign true
```

Add the `.pub` file to your GitHub account as a *Signing Key* (Settings → SSH and GPG keys → New SSH key). To have your
key checked here too, add a line with your e-mail and your key to `allowed_signers` in a pull request.
