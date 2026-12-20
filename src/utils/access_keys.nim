## Teclas de acesso (a letra sublinhada: Alt+letra). Só o texto: quem mexe nas janelas é winutil.nim.
## O Windows marca a letra com "&" no rótulo ("En&viar" = Alt+V) e "&&" é o "&" de verdade.
import std/strutils

proc ehMarca(s: string, i: int): bool =
  ## "&" seguido de letra ou número ASCII é marca de tecla; "& " e "&" no fim são texto ("Tom & Jerry").
  s[i] == '&' and i + 1 < s.len and s[i + 1] in {'a'..'z', 'A'..'Z', '0'..'9'}

proc teclaDoRotulo*(s: string): char =
  ## Letra de acesso do rótulo, em maiúscula. '\0' = nenhuma.
  var i = 0
  while i < s.len:
    if s[i] == '&':
      if i + 1 < s.len and s[i + 1] == '&': inc i, 2; continue
      if ehMarca(s, i): return s[i + 1].toUpperAscii
    inc i
  '\0'

proc semTecla*(s: string): string =
  ## O rótulo como se fala: sem a marca, e "&&" volta a ser "&".
  var i = 0
  while i < s.len:
    if s[i] == '&':
      if i + 1 < s.len and s[i + 1] == '&':
        result.add '&'
        inc i, 2
        continue
      if ehMarca(s, i):
        inc i
        continue
    result.add s[i]
    inc i

proc escaparTecla*(s: string): string = s.replace("&", "&&")
  ## Nome de pessoa, grupo ou arquivo dentro de um rótulo: o "&" dele é texto, não tecla.

proc escaparSoltos*(s: string): string =
  ## Dobra só os "&" que não marcam letra ("Tom & Jerry"), para o Windows não os engolir.
  var i = 0
  while i < s.len:
    if s[i] == '&':
      if i + 1 < s.len and s[i + 1] == '&':
        result.add "&&"
        inc i, 2
        continue
      if not ehMarca(s, i): result.add '&'
    result.add s[i]
    inc i

proc fimDoRotulo(s: string): int =
  ## Nos menus o que vem depois do TAB é o atalho ("Encaminhar\tCtrl+E"): nunca leva a marca.
  let p = s.find('\t')
  if p < 0: s.len else: p

proc posicaoDaLetra(s: string, letra: char): int =
  ## Onde marcar `letra` em `s`: de preferência no começo de uma palavra. -1 = o texto não tem a letra.
  result = -1
  let l = letra.toUpperAscii
  for i in 0 ..< fimDoRotulo(s):
    if s[i].toUpperAscii != l: continue
    if i == 0 or s[i - 1] in {' ', '(', '-', '/'}: return i
    if result < 0: result = i

proc comTecla*(s: string, letras: string): string =
  ## `s` (texto puro) com a primeira de `letras` que existir nele marcada; sem nenhuma, só o texto.
  if teclaDoRotulo(s) != '\0': return escaparSoltos(s)
  for l in letras:
    let p = posicaoDaLetra(s, l)
    if p >= 0: return escaparSoltos(s[0 ..< p]) & "&" & escaparSoltos(s[p .. ^1])
  escaparSoltos(s)

proc escolherLetra*(s: string, usadas: set[char]): char =
  ## Letra livre para o rótulo: início das palavras (as maiores que "de", "o"...), depois qualquer outra.
  let fim = fimDoRotulo(s)
  var i = 0
  while i < fim:
    let comeco = i
    while i < fim and s[i] notin {' ', '(', '-', '/'}: inc i
    let c = if comeco < fim: s[comeco].toUpperAscii else: '\0'
    if c in {'A'..'Z'} and c notin usadas and (i - comeco > 2 or comeco == 0): return c
    inc i
  for i in 0 ..< fim:
    let c = s[i].toUpperAscii
    if c in {'A'..'Z'} and c notin usadas: return c
  '\0'

proc distribuirTeclas*(rotulos: openArray[string], reservadas: set[char] = {}): seq[string] =
  ## Dá uma letra diferente a cada rótulo. Quem já veio com "&" fica como está e tem preferência.
  var usadas = reservadas
  for r in rotulos:
    let c = teclaDoRotulo(r)
    if c != '\0': usadas.incl c
  for r in rotulos:
    if teclaDoRotulo(r) != '\0':
      result.add r
      continue
    let c = escolherLetra(r, usadas)
    if c == '\0': result.add escaparSoltos(r)
    else:
      usadas.incl c
      result.add comTecla(r, $c)
