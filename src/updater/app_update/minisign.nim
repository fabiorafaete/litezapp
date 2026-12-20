## Verificação de assinaturas minisign (https://jedisct1.github.io/minisign/), usando crypto_ffi.nim
## (Ed25519 via libcrypto, já embutido no app). Só o essencial para validar o SHA256SUMS da release.
import std/[base64, strutils]
import crypto_ffi

const
  ## Cole aqui o conteúdo de minisign.pub gerado com `minisign -G` (chave PÚBLICA — não é segredo).
  ## Formato esperado (uma linha, texto base64 após "untrusted comment:"): "RWQ...."
  CHAVE_PUBLICA_MINISIGN* = ""

proc decodificarChavePublica(linhaBase64: string): string =
  ## minisign.pub codifica: 2 bytes "Ed", 8 bytes key id, 32 bytes chave pública Ed25519.
  try:
    let bin = decode(linhaBase64.strip())
    if bin.len != 42: return ""
    if bin[0] != 'E' or bin[1] != 'd': return ""
    result = bin[10 .. 41]
  except Exception:
    result = ""

proc linhaAssinatura(conteudoSig: string): string =
  ## Pega a 2ª linha não-comentário de um arquivo .minisig (a 1ª é "untrusted comment: ...").
  for linha in conteudoSig.splitLines():
    let l = linha.strip()
    if l.len == 0 or l.startsWith("untrusted comment:") or l.startsWith("trusted comment:"): continue
    return l
  ""

proc verificarAssinaturaMinisign*(mensagem: string, conteudoSig: string, chavePublicaB64: string): bool =
  ## mensagem: bytes exatos do arquivo assinado (ex.: SHA256SUMS). conteudoSig: conteúdo do .minisig.
  if chavePublicaB64.len == 0: return false
  let chavePub = decodificarChavePublica(chavePublicaB64)
  if chavePub.len != 32: return false

  let l = linhaAssinatura(conteudoSig)
  if l.len == 0: return false
  var blob: string
  try: blob = decode(l)
  except Exception: return false
  ## Layout: 2 bytes algoritmo ("Ed" legacy ou "ED" com assinatura pré-hash), 8 bytes key id, 64 bytes assinatura.
  if blob.len != 74: return false
  if blob[0] != 'E' or (blob[1] != 'd' and blob[1] != 'D'): return false
  let assinatura = blob[10 .. 73]

  if blob[1] == 'd':
    ## "Ed": Ed25519 puro sobre os bytes da mensagem.
    verificarEd25519(chavePub, mensagem, assinatura)
  else:
    ## "ED": pré-hash SHA512 — não usado pelo minisign por padrão; não suportado aqui.
    false
