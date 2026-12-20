## Bindings diretos para libcrypto-1_1-x64.dll (OpenSSL), que já vem junto do .exe (usada pelo sqlcipher).
## Só o necessário para a verificação de atualização: SHA256 e assinatura Ed25519 (via EVP).
## Mesmo padrão de core/accessibility.nim para a NVDA DLL: carrega com std/dynlib, nunca lança se faltar.
import std/[dynlib, os, random, strutils]

const dllCrypto = "libcrypto-1_1-x64.dll"

type
  EvpMdCtx = pointer
  EvpPkey = pointer
  EvpMd = pointer

  FnMdCtxNew = proc(): EvpMdCtx {.cdecl.}
  FnMdCtxFree = proc(ctx: EvpMdCtx) {.cdecl.}
  FnSha256 = proc(): EvpMd {.cdecl.}
  FnDigestInit = proc(ctx: EvpMdCtx, md: EvpMd, eng: pointer): cint {.cdecl.}
  FnDigestUpdate = proc(ctx: EvpMdCtx, data: pointer, cnt: csize_t): cint {.cdecl.}
  FnDigestFinal = proc(ctx: EvpMdCtx, md: pointer, s: ptr cuint): cint {.cdecl.}
  FnPkeyNewRaw = proc(kType: cint, eng: pointer, key: pointer, keyLen: csize_t): EvpPkey {.cdecl.}
  FnPkeyFree = proc(k: EvpPkey) {.cdecl.}
  FnDigestVerifyInit = proc(ctx: EvpMdCtx, pctx: pointer, md: EvpMd, eng: pointer, pkey: EvpPkey): cint {.cdecl.}
  FnDigestVerify = proc(ctx: EvpMdCtx, sig: pointer, sigLen: csize_t, tbs: pointer, tbsLen: csize_t): cint {.cdecl.}
  FnPkeyNewRawPriv = proc(kType: cint, eng: pointer, key: pointer, keyLen: csize_t): EvpPkey {.cdecl.}
  FnDigestSignInit = proc(ctx: EvpMdCtx, pctx: pointer, md: EvpMd, eng: pointer, pkey: EvpPkey): cint {.cdecl.}
  FnDigestSign = proc(ctx: EvpMdCtx, sig: pointer, sigLen: ptr csize_t, tbs: pointer, tbsLen: csize_t): cint {.cdecl.}
  FnPkeyGetRawPub = proc(pkey: EvpPkey, key: pointer, keyLen: ptr csize_t): cint {.cdecl.}

const EVP_PKEY_ED25519 = 1087   ## NID_ED25519 (openssl/obj_mac.h)

var
  lib: LibHandle
  tentouCarregar = false
  pMdCtxNew: FnMdCtxNew
  pMdCtxFree: FnMdCtxFree
  pSha256: FnSha256
  pDigestInit: FnDigestInit
  pDigestUpdate: FnDigestUpdate
  pDigestFinal: FnDigestFinal
  pPkeyNewRaw: FnPkeyNewRaw
  pPkeyFree: FnPkeyFree
  pDigestVerifyInit: FnDigestVerifyInit
  pDigestVerify: FnDigestVerify
  pPkeyNewRawPriv: FnPkeyNewRawPriv
  pDigestSignInit: FnDigestSignInit
  pDigestSign: FnDigestSign
  pPkeyGetRawPub: FnPkeyGetRawPub
  disponivel = false

proc carregar() =
  if tentouCarregar: return
  tentouCarregar = true
  let appDir = getAppDir()
  for caminho in [appDir / "bin" / dllCrypto, parentDir(appDir) / "bin" / dllCrypto,
                  appDir / dllCrypto, dllCrypto]:
    lib = loadLib(caminho)
    if lib != nil: break
  if lib == nil: return
  pMdCtxNew = cast[FnMdCtxNew](symAddr(lib, "EVP_MD_CTX_new"))
  pMdCtxFree = cast[FnMdCtxFree](symAddr(lib, "EVP_MD_CTX_free"))
  pSha256 = cast[FnSha256](symAddr(lib, "EVP_sha256"))
  pDigestInit = cast[FnDigestInit](symAddr(lib, "EVP_DigestInit_ex"))
  pDigestUpdate = cast[FnDigestUpdate](symAddr(lib, "EVP_DigestUpdate"))
  pDigestFinal = cast[FnDigestFinal](symAddr(lib, "EVP_DigestFinal_ex"))
  pPkeyNewRaw = cast[FnPkeyNewRaw](symAddr(lib, "EVP_PKEY_new_raw_public_key"))
  pPkeyFree = cast[FnPkeyFree](symAddr(lib, "EVP_PKEY_free"))
  pDigestVerifyInit = cast[FnDigestVerifyInit](symAddr(lib, "EVP_DigestVerifyInit"))
  pDigestVerify = cast[FnDigestVerify](symAddr(lib, "EVP_DigestVerify"))
  pPkeyNewRawPriv = cast[FnPkeyNewRawPriv](symAddr(lib, "EVP_PKEY_new_raw_private_key"))
  pDigestSignInit = cast[FnDigestSignInit](symAddr(lib, "EVP_DigestSignInit"))
  pDigestSign = cast[FnDigestSign](symAddr(lib, "EVP_DigestSign"))
  pPkeyGetRawPub = cast[FnPkeyGetRawPub](symAddr(lib, "EVP_PKEY_get_raw_public_key"))
  disponivel = pMdCtxNew != nil and pMdCtxFree != nil and pSha256 != nil and pDigestInit != nil and
               pDigestUpdate != nil and pDigestFinal != nil and pPkeyNewRaw != nil and pPkeyFree != nil and
               pDigestVerifyInit != nil and pDigestVerify != nil

proc criptoDisponivel*(): bool =
  carregar()
  disponivel

proc finishHex(ctx: EvpMdCtx): string =
  var digest = newString(32)
  var size: cuint = 0
  if pDigestFinal(ctx, digest[0].addr, size.addr) != 1 or size != 32: return ""
  digest.toHex().toLowerAscii()

proc sha256Hex*(dados: string): string =
  ## Hash SHA256 em hexadecimal minúsculo. String vazia se a DLL não estiver disponível.
  carregar()
  if not disponivel: return ""
  let ctx = pMdCtxNew()
  if ctx == nil: return ""
  defer: pMdCtxFree(ctx)
  if pDigestInit(ctx, pSha256(), nil) != 1: return ""
  if dados.len > 0:
    if pDigestUpdate(ctx, dados[0].unsafeAddr, csize_t(dados.len)) != 1: return ""
  finishHex(ctx)

proc sha256ArquivoHex*(caminho: string): string =
  ## In pieces, because libmpv has more than 100 MB. "" = the file or the DLL is not available.
  carregar()
  if not disponivel: return ""
  let ctx = pMdCtxNew()
  if ctx == nil: return ""
  defer: pMdCtxFree(ctx)
  if pDigestInit(ctx, pSha256(), nil) != 1: return ""
  try:
    let file = open(caminho, fmRead)
    defer: file.close()
    var piece = newString(1024 * 1024)
    while true:
      let count = file.readBuffer(addr piece[0], piece.len)
      if count <= 0: break
      if pDigestUpdate(ctx, addr piece[0], csize_t(count)) != 1: return ""
  except CatchableError: return ""
  finishHex(ctx)

proc verificarEd25519*(chavePublica32: string, mensagem: string, assinatura64: string): bool =
  ## chavePublica32: 32 bytes brutos. assinatura64: 64 bytes brutos (formato Ed25519, não DER).
  carregar()
  if not disponivel: return false
  if chavePublica32.len != 32 or assinatura64.len != 64: return false
  let pkey = pPkeyNewRaw(EVP_PKEY_ED25519, nil, chavePublica32[0].unsafeAddr, csize_t(32))
  if pkey == nil: return false
  defer: pPkeyFree(pkey)
  let ctx = pMdCtxNew()
  if ctx == nil: return false
  defer: pMdCtxFree(ctx)
  ## Ed25519 no OpenSSL exige md=nil e usa EVP_DigestVerify (one-shot), não Update/Final.
  if pDigestVerifyInit(ctx, nil, nil, nil, pkey) != 1: return false
  let msgPtr = if mensagem.len > 0: mensagem[0].unsafeAddr else: nil
  pDigestVerify(ctx, assinatura64[0].unsafeAddr, csize_t(64), msgPtr, csize_t(mensagem.len)) == 1

# ------------------------------------------------------------------------------------------------
# Suporte só para os testes (tests/test_minisign.nim): gerar um par Ed25519 e assinar uma mensagem,
# para não depender de ter o executável `minisign` instalado na máquina que roda os testes.
# ------------------------------------------------------------------------------------------------
proc gerarParEd25519ParaTeste*(): tuple[priv, pub: string] =
  carregar()
  if not disponivel: return ("", "")
  var semente = newString(32)
  for i in 0 ..< 32: semente[i] = char(rand(255))
  let pkey = pPkeyNewRawPriv(EVP_PKEY_ED25519, nil, semente[0].unsafeAddr, csize_t(32))
  if pkey == nil: return ("", "")
  defer: pPkeyFree(pkey)
  var pub = newString(32)
  var tam = csize_t(32)
  if pPkeyGetRawPub(pkey, pub[0].addr, tam.addr) != 1: return ("", "")
  (semente, pub)

proc assinarEd25519ParaTeste*(chavePrivada32, mensagem: string): string =
  carregar()
  if not disponivel or chavePrivada32.len != 32: return ""
  let pkey = pPkeyNewRawPriv(EVP_PKEY_ED25519, nil, chavePrivada32[0].unsafeAddr, csize_t(32))
  if pkey == nil: return ""
  defer: pPkeyFree(pkey)
  let ctx = pMdCtxNew()
  if ctx == nil: return ""
  defer: pMdCtxFree(ctx)
  if pDigestSignInit(ctx, nil, nil, nil, pkey) != 1: return ""
  var tam: csize_t = 0
  let msgPtr = if mensagem.len > 0: mensagem[0].unsafeAddr else: nil
  if pDigestSign(ctx, nil, tam.addr, msgPtr, csize_t(mensagem.len)) != 1: return ""
  var sig = newString(int(tam))
  if pDigestSign(ctx, sig[0].addr, tam.addr, msgPtr, csize_t(mensagem.len)) != 1: return ""
  sig.setLen(int(tam))
  sig
