# DLLs

DLLs are not in the repository. `tools/dlls.json` has the version, the address and the SHA-256 of each one.

```
python tools/get_dlls.py            download what is missing or outdated
python tools/get_dlls.py --check    only tell what is missing or outdated
```

Close LiteZapp first: Windows doesn't replace a DLL in use.

Never delete the `bin-dlls` release: SQLCipher and OpenSSL are only there, and the build of every version downloads them.

| DLL | Where it comes from |
|---|---|
| `neonize-windows-amd64.dll` | Built from `neonize-src` |
| `sqlcipher.dll`, `libcrypto-3-x64.dll` | Built from the official source by `tools/build_sqlcipher.sh` |
| `whisper.dll`, `ggml*.dll` | Release of whisper.cpp |
| `libmpv-2.dll` | Builds of shinchiro, linked by the mpv site. They are deleted after some weeks, so the `bin-dlls` release has a copy |
| `WebView2Loader.dll` | Microsoft package in NuGet |
| `nvdaControllerClient64.dll` | NV Access. LiteZapp speaks through it. NVDA itself is not downloaded or installed |

## Neonize

Only who changes `neonize-src` has to build it:

```
python tools/build_neonize.py              test, build and copy to bin/
python tools/build_neonize.py --no-tests   only build and copy
```

It needs the gcc that Nim already uses, and Go. Without Go, the script offers to download the official one to `.tools/go`,
inside the project. Nothing is installed in Windows. Delete the folder to remove it.

When the change gets to `main`, `.github/workflows/dll.yml` publishes the DLL. Its name has a code made from the source, so
`get_dlls.py` always finds the DLL that matches your code, or says that you have to build it.

## Changing a version

- **whisper.cpp, mpv, WebView2, NVDA client:** change the address, the version and the SHA-256 in `tools/dlls.json`. For
  mpv, also upload the same file to the `bin-dlls` release.
- **SQLCipher and OpenSSL:** change the versions in `tools/build_sqlcipher.sh`, run the *SQLCipher DLL* workflow by hand and
  put the new values in `tools/dlls.json`. Before that, check that the new DLL opens a database made by the old one, and
  the opposite: without that, an update that goes back to the earlier version would lose the conversations.
- Never replace a published file. Older versions of the code expect it.
