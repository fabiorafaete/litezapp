## Short lists of names for group calls.

import std/[strutils, unicode]
import i18n

proc listarNomes*(nomes: openArray[string]): string =
  ## "Ana", "Ana e Bia", "Ana, Bia e Caio".
  for i, n in nomes:
    if i > 0: result.add(if i == nomes.high: t(" e ", " and ", " y ") else: ", ")
    result.add n

proc nomesCurtos*(pessoas: openArray[tuple[nome: string, salvo: bool]]): seq[string] =
  ## Para as linhas da aba Ligações: primeiro os contatos salvos, pelo primeiro nome, depois os não salvos. O nome
  ## fica inteiro quando o primeiro se repete ou é curto demais para identificar ("Tia Ana", "Dr. Caio").
  proc primeiro(nome: string): string = strutils.splitWhitespace(nome)[0]
  var salvos, outros: seq[string]
  for p in pessoas:
    if p.nome.strip().len == 0: continue
    if p.salvo: salvos.add p.nome.strip() else: outros.add p.nome.strip()
  for i, nome in salvos:
    let curto = primeiro(nome)
    var serve = curto.runeLen > 3
    for k, outro in salvos:
      if k != i and cmpIgnoreCase(primeiro(outro), curto) == 0: serve = false
    result.add(if serve: curto else: nome)
  result.add outros

proc resumirNomes*(nomes: openArray[string]): string =
  ## Linha da aba Ligações: "Ana", "Ana e Bia" ou, de três em diante, "Ana, Bia e +3".
  if nomes.len <= 2: listarNomes(nomes)
  else: nomes[0] & ", " & nomes[1] & t(" e +", " and +", " y +") & $(nomes.len - 2)

proc tituloChamadaGrupo*(nomes: openArray[string]): string =
  ## "Ligação em grupo com Ana", "... com Ana e Bia", "... com Ana, Bia e Caio".
  t("Ligação em grupo com ", "Group call with ", "Llamada grupal con ") & listarNomes(nomes)
