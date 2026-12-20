# LiteZapp

[Português](README.pt-BR.md)

A native, lightweight and accessible WhatsApp client for Windows, designed for screen readers (NVDA, JAWS) and full
keyboard use. The connection uses [Neonize](https://github.com/krypton-byte/neonize). The interface is available in
Portuguese, English and Spanish.

LiteZapp is an independent project, not affiliated with WhatsApp or Meta.

## Install

1. Download [LiteZapp.zip](https://github.com/fabiorafaete/litezapp/releases/latest/download/LiteZapp.zip), the newest version.
2. Extract it into a folder of your user, such as Documents. Don't use Program Files: LiteZapp updates itself in its own folder.
3. Open `LiteZapp.exe`.

It needs 64-bit Windows. Versions with `alpha` in the name are for testing. New versions arrive through LiteZapp itself,
and the channel (stable or alpha) is in Settings, General.

## Layout

- `src/`: app code (`main.nim`, `core/`, `ui/`, `updater/`, `utils/`).
- `tests/`: automated tests.
- `tools/`: development scripts.
- `neonize-src/`: modified copies of Neonize, meowcaller and whatsmeow, used to build the connection DLL.
- `docs/updates.md`: how to publish a release.

## Build

You need [Nim](https://nim-lang.org) 2.4.2 or newer, with the 64-bit MinGW-w64 GCC.

```
nimble install -d
python tools/get_dlls.py
nim c src/main.nim
```

That build is for development: it compiles faster and gives more details about errors. To install or publish LiteZapp, use
the optimized one:

```
nim c -d:release src/main.nim
```

You also need [Python](https://www.python.org) 3.12 or newer. `get_dlls.py` puts the DLLs in `bin/`. Run it again after you
update the code: it only downloads what changed. To change the connection DLL, see [docs/dlls.md](docs/dlls.md).

## Test

```
python tools/run_tests.py
```

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

LiteZapp is free software, distributed under the [GNU General Public License](LICENSE), version 3 or, at your option,
any later version (`GPL-3.0-or-later`). It comes with no warranty.

Third-party components keep their own licenses, including:

- Neonize: [Apache 2.0](neonize-src/LICENSE)
- meowcaller: [MIT](neonize-src/meowcaller/LICENSE)
- whatsmeow: [MPL 2.0](neonize-src/whatsmeow-lz/LICENSE)
- libsignal (`go.mau.fi/libsignal`, included in the Neonize DLL): GPLv3
