## Chave de criptografia do banco local.
## 32 bytes aleatórios (BCryptGenRandom) protegidos pelo DPAPI do Windows: o arquivo db.key
## só pode ser aberto pela mesma conta de usuário do Windows que o criou. Nenhuma senha digitada.
import std/[os, strutils]
import app_data

type
  UnreadableKey* = object of IOError   ## the file was read and will never open here

  DataBlob = object
    cbData: uint32
    pbData: ptr byte

const
  CRYPTPROTECT_UI_FORBIDDEN = 0x1'u32
  BCRYPT_USE_SYSTEM_PREFERRED_RNG = 0x2'u32
  ENTROPIA = "LiteZapp.banco.v1"

proc dpapiProteger(pIn: ptr DataBlob, desc: pointer, entropia: ptr DataBlob,
                   reservado: pointer, prompt: pointer, flags: uint32,
                   pOut: ptr DataBlob): int32
  {.stdcall, dynlib: "crypt32", importc: "CryptProtectData".}
proc dpapiDesproteger(pIn: ptr DataBlob, desc: pointer, entropia: ptr DataBlob,
                      reservado: pointer, prompt: pointer, flags: uint32,
                      pOut: ptr DataBlob): int32
  {.stdcall, dynlib: "crypt32", importc: "CryptUnprotectData".}
proc bcryptAleatorio(alg: pointer, buf: ptr byte, n: uint32, flags: uint32): int32
  {.stdcall, dynlib: "bcrypt", importc: "BCryptGenRandom".}
proc liberarLocal(p: pointer): pointer
  {.stdcall, dynlib: "kernel32", importc: "LocalFree".}
proc bcryptAbrirAlgoritmo(alg: ptr pointer, nome: WideCString, impl: WideCString, flags: uint32): int32
  {.stdcall, dynlib: "bcrypt", importc: "BCryptOpenAlgorithmProvider".}
proc bcryptFecharAlgoritmo(alg: pointer, flags: uint32): int32
  {.stdcall, dynlib: "bcrypt", importc: "BCryptCloseAlgorithmProvider".}
proc bcryptPbkdf2(alg: pointer, senha: ptr byte, nSenha: uint32, sal: ptr byte, nSal: uint32,
                  iteracoes: uint64, saida: ptr byte, nSaida: uint32, flags: uint32): int32
  {.stdcall, dynlib: "bcrypt", importc: "BCryptDeriveKeyPBKDF2".}

const BCRYPT_ALG_HANDLE_HMAC_FLAG = 0x8'u32

proc bytesAleatorios(n: int): string =
  result = newString(n)
  if bcryptAleatorio(nil, cast[ptr byte](addr result[0]), n.uint32,
                     BCRYPT_USE_SYSTEM_PREFERRED_RNG) != 0:
    raise newException(IOError, "Falha ao gerar a chave do banco (BCryptGenRandom).")

proc blobDe(s: var string): DataBlob =
  result.cbData = s.len.uint32
  result.pbData = if s.len > 0: cast[ptr byte](addr s[0]) else: nil

proc blobParaString(b: DataBlob): string =
  result = newString(b.cbData.int)
  if b.cbData > 0: copyMem(addr result[0], b.pbData, b.cbData.int)
  discard liberarLocal(b.pbData)

proc proteger(dado: string): string =
  var entrada = dado
  var ent = ENTROPIA
  var bIn = blobDe(entrada)
  var bEnt = blobDe(ent)
  var bOut: DataBlob
  if dpapiProteger(addr bIn, nil, addr bEnt, nil, nil, CRYPTPROTECT_UI_FORBIDDEN, addr bOut) == 0:
    raise newException(IOError, "DPAPI não conseguiu proteger a chave do banco.")
  blobParaString(bOut)

proc desproteger(dado: string): string =
  var entrada = dado
  var ent = ENTROPIA
  var bIn = blobDe(entrada)
  var bEnt = blobDe(ent)
  var bOut: DataBlob
  if dpapiDesproteger(addr bIn, nil, addr bEnt, nil, nil, CRYPTPROTECT_UI_FORBIDDEN, addr bOut) == 0:
    raise newException(UnreadableKey, "DPAPI não conseguiu abrir a chave do banco (outro usuário do Windows?).")
  blobParaString(bOut)

proc paraHex(s: string): string =
  for c in s: result.add toHex(ord(c), 2).toLowerAscii()

proc arquivoChave*(): string = dirDados() / "db.key"

proc pbkdf2*(hash: string, senha, sal: string, iteracoes, tamanho: int): string =
  ## PBKDF2-HMAC pelo Windows (BCryptDeriveKeyPBKDF2). hash: "SHA512" ou "SHA384". Vazio se falhar.
  if iteracoes <= 0 or tamanho <= 0: return ""
  var alg: pointer
  if bcryptAbrirAlgoritmo(addr alg, newWideCString(hash), nil, BCRYPT_ALG_HANDLE_HMAC_FLAG) != 0: return ""
  try:
    var s = senha
    var sl = sal
    result = newString(tamanho)
    let pS = if s.len > 0: cast[ptr byte](addr s[0]) else: nil
    let pSal = if sl.len > 0: cast[ptr byte](addr sl[0]) else: nil
    if bcryptPbkdf2(alg, pS, s.len.uint32, pSal, sl.len.uint32, iteracoes.uint64,
                    cast[ptr byte](addr result[0]), tamanho.uint32, 0) != 0:
      result = ""
  finally:
    discard bcryptFecharAlgoritmo(alg, 0)

proc iguaisTempoConstante*(a, b: string): bool =
  if a.len != b.len: return false
  var d = 0
  for i in 0 ..< a.len: d = d or (ord(a[i]) xor ord(b[i]))
  d == 0

proc conferirSenhaUsuario*(transformador: int, sal: string, iteracoes: int, guardado, digitado: string): bool =
  ## UserPassword do WhatsApp (código secreto das conversas trancadas): 0 = sem transformação,
  ## 1 = PBKDF2-HMAC-SHA512, 2 = PBKDF2-HMAC-SHA384. O tamanho da saída é o do valor guardado.
  if guardado.len == 0 or digitado.len == 0: return false
  case transformador
  of 0: iguaisTempoConstante(guardado, digitado)
  of 1: iguaisTempoConstante(guardado, pbkdf2("SHA512", digitado, sal, iteracoes, guardado.len))
  of 2: iguaisTempoConstante(guardado, pbkdf2("SHA384", digitado, sal, iteracoes, guardado.len))
  else: false

proc randomBytes*(n: int): string = bytesAleatorios(n)
proc protegerDados*(dado: string): string = proteger(dado)
proc desprotegerDados*(dado: string): string = desproteger(dado)

proc chaveDoBanco*(): string =
  ## Chave em hexadecimal (64 caracteres), pronta para PRAGMA key = "x'...'".
  ## Cria e guarda a chave na primeira execução. Levanta IOError se o db.key não abrir.
  let arq = arquivoChave()
  if fileExists(arq):
    let content = readFile(arq)
    let chave = desproteger(content)
    if chave.len != 32:
      raise newException(UnreadableKey, "Arquivo db.key inválido.")
    return paraHex(chave)
  let nova = bytesAleatorios(32)
  writeFile(arq, proteger(nova))
  paraHex(nova)
