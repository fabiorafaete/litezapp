## Chave de criptografia do banco local.
## 32 bytes aleatórios (BCryptGenRandom) protegidos pelo DPAPI do Windows: o arquivo db.key
## só pode ser aberto pela mesma conta de usuário do Windows que o criou. Nenhuma senha digitada.
import std/[os, strutils]
import dados

type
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
    raise newException(IOError, "DPAPI não conseguiu abrir a chave do banco (outro usuário do Windows?).")
  blobParaString(bOut)

proc protegerTexto*(dado: string): string =
  ## DPAPI da conta do Windows (outros segredos locais, ex.: chaves de API da transcrição online).
  proteger(dado)

proc abrirTextoProtegido*(dado: string): string =
  desproteger(dado)

proc paraHex(s: string): string =
  for c in s: result.add toHex(ord(c), 2).toLowerAscii()

proc arquivoChave*(): string = dirDados() / "db.key"

proc chaveDoBanco*(): string =
  ## Chave em hexadecimal (64 caracteres), pronta para PRAGMA key = "x'...'".
  ## Cria e guarda a chave na primeira execução. Levanta IOError se o db.key não abrir.
  let arq = arquivoChave()
  if fileExists(arq):
    let chave = desproteger(readFile(arq))
    if chave.len != 32:
      raise newException(IOError, "Arquivo db.key inválido.")
    return paraHex(chave)
  let nova = bytesAleatorios(32)
  writeFile(arq, proteger(nova))
  paraHex(nova)
