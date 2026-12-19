# LiteZapp

[Português](README.pt-BR.md)

A native, lightweight and accessible WhatsApp client for Windows, designed for screen readers (NVDA, JAWS) and full
keyboard use. The connection uses [Neonize](https://github.com/krypton-byte/neonize). The interface is available in
Portuguese, English and Spanish.

LiteZapp is an independent project, not affiliated with WhatsApp or Meta.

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
nim c src/main.nim
```

Binaries are not kept in the repository, except `src/utils/libopus.a`. Download the DLLs from
[litezapp-bin.zip](https://github.com/fabiorafaete/litezapp/releases/download/bin-dlls/litezapp-bin.zip) and extract
all of them into `bin/`, next to the executable.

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
