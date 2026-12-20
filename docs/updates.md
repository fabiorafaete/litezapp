# Publishing versions and self-update

LiteZapp looks for new versions in GitHub Releases, checks the signature, replaces its own files and opens again. If the
new version does not start, the earlier one comes back.

## Channels

| Channel | Versions | Example |
|---|---|---|
| Stable | Final versions only. The default for who installs one. | `1.0.0` |
| Alpha | Test versions and final ones. The default for who installs a test version. | `1.1.0-alpha.1` |

The channel is in *Settings → General → Update channel*. Changing from alpha to stable never installs an older version:
the next final one arrives normally.

## First time

The repository must be public: the app reads the releases without signing in.

1. On a trusted computer, run `go run tools/release_sign.go keygen release.key`. It prints the public key.
2. Paste the public key into `CHAVE_PUBLICA_MINISIGN`, in `src/updater/app_update/minisign.nim`, and commit it.
   It is not a secret. While it is empty, LiteZapp refuses every update.
3. In *Settings → Secrets and variables → Actions*, create the secret `RELEASE_SIGNING_KEY` with the content of
   `release.key`.
4. Keep `release.key` in a safe place outside the repository. Never commit or send it. Without it, installed copies can
   never update again.

The DLLs come from the list in `tools/dlls.json`, and Neonize is built from the tag. See [dlls.md](dlls.md).
`tools/make_release.py` stops if one is missing or different.

## Each version

1. Set the version in `src/updater/app_update/app_version.nim`, `litezapp.nimble` (numbers only) and
   `src/utils/app_manifest.rc`. `python tools/make_release.py check` tells what is different.
2. Write the notes (see below).
3. Merge it into `main`.
4. Push the tag: `git tag v1.0.0-alpha.1 && git push origin v1.0.0-alpha.1`.

`.github/workflows/release.yml` builds, tests, signs and publishes. A release has three files:
`LiteZapp-<version>.zip`, for people and for the updater, and `SHA256SUMS` with its signature. The updater downloads the
package, checks it and only replaces the files that changed.

## Notes of each version

`docs/changelog` has one file for each version and language: `1.2.0.md` in Portuguese, `1.2.0.en.md` and `1.2.0.es.md`.
What is not published yet is in `unreleased.md`, `unreleased.en.md` and `unreleased.es.md`.

- Test version: uses the `unreleased` files as they are.
- Final version: rename the three to the version, change their first line to `## [1.2.0] - 2026-12-20`, and create new
  `unreleased` files with only their first line.

`###` is a topic and `####` is inside it. The three languages must have the same topics and items: `test_changelog`
checks it, and `make_release.py check` stops a version without notes.

The text of the release has the three languages: Portuguese open, English and Spanish closed below it. The notice of a new version shows the one of the interface language. The program has a copy of all of them, for
*Help → Change history*.

## Repository used by the app

`DONO_REPO` and `NOME_REPO`, in `src/updater/app_update/app_updater.nim`. Change them if the repository moves.
