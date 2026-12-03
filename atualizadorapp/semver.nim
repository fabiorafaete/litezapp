## Comparação de versionamento semântico (ex: 1.10.0 > 1.9.3). Puro, sem I/O.
import std/strutils

type
  VersaoSemver* = object
    partes*: seq[int]
    preLancamento*: string   ## "" = versão final; senão ex. "beta.1" (conta como menor que a final)
    valida*: bool

proc parseVersao*(s: string): VersaoSemver =
  ## Aceita "v1.2.3", "1.2.3-beta.1" etc. `valida=false` se não conseguir extrair nenhum número.
  var t = s.strip()
  if t.len > 0 and (t[0] == 'v' or t[0] == 'V'): t = t[1 .. ^1]
  var base = t
  var pre = ""
  let i = t.find('-')
  if i >= 0:
    base = t[0 ..< i]
    pre = t[i + 1 .. ^1]
  for campo in base.split('.'):
    let n = campo.strip()
    if n.len == 0 or not n.allCharsInSet(Digits):
      return VersaoSemver(partes: @[], preLancamento: "", valida: false)
    try:
      result.partes.add parseInt(n)
    except ValueError:
      return VersaoSemver(partes: @[], preLancamento: "", valida: false)
  if result.partes.len == 0:
    return VersaoSemver(partes: @[], preLancamento: "", valida: false)
  result.preLancamento = pre
  result.valida = true

proc compararVersoes*(a, b: string): int =
  ## -1 se a < b, 0 se iguais, 1 se a > b. Versão inválida é tratada como menor que qualquer válida.
  let va = parseVersao(a)
  let vb = parseVersao(b)
  if not va.valida and not vb.valida: return 0
  if not va.valida: return -1
  if not vb.valida: return 1

  let n = max(va.partes.len, vb.partes.len)
  for idx in 0 ..< n:
    let xa = if idx < va.partes.len: va.partes[idx] else: 0
    let xb = if idx < vb.partes.len: vb.partes[idx] else: 0
    if xa != xb: return (if xa < xb: -1 else: 1)

  # Mesmos números: pré-lançamento é menor que a versão final; entre dois pré-lançamentos, compara o texto.
  if va.preLancamento == vb.preLancamento: return 0
  if va.preLancamento == "": return 1
  if vb.preLancamento == "": return -1
  if va.preLancamento < vb.preLancamento: -1 else: 1

proc versaoMaisNova*(atual, remota: string): bool =
  compararVersoes(remota, atual) > 0
