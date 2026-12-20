## Names of mentioned people, and how they are read.

import std/[strutils, tables, sets, unicode]
import phone_numbers, i18n, contact_ids, mention_model

# Resolução de JIDs e Formatação Acessível (sem `@` repetido, agrupamento, citações limpas)
proc adicionarMapaNomes*(mapa: var Table[string, string], jid, nome: string) =
  let n = nome.strip()
  let j = normalizarJidContato(jid)
  if n.len == 0 or j.len == 0: return
  mapa[j] = n
  let u = parteUsuarioJid(j)
  if u.len > 0:
    mapa[u] = n

proc registrarParticipanteNoMapa*(mapa: var Table[string, string], p: ParticipanteGrupo) =
  ## Registra JID principal, telefone `@c.us` e variante BR (8/9 dígitos) para o mesmo participante.
  if p.nomeExibicao.len == 0 or pareceTelefone(p.nomeExibicao): return
  adicionarMapaNomes(mapa, p.jid, p.nomeExibicao)
  let dig = extrairNumeroJid(p.numero)
  if dig.len >= 8:
    adicionarMapaNomes(mapa, dig & "@c.us", p.nomeExibicao)
    let alt = chaveBrAlternativa(dig)
    if alt.len > 0:
      adicionarMapaNomes(mapa, alt & "@c.us", p.nomeExibicao)

proc buscarNomeNoMapa(chave: string, mapa: Table[string, string]): string =
  if chave.len > 0 and mapa.hasKey(chave):
    return mapa[chave].strip()
  ""

proc resolverNomeJid*(jid: string,
                      mapaNomes: Table[string, string],
                      meusIds: HashSet[string]): string =
  if jidEhMeu(jid, meusIds): return t("Você", "You", "Tú")
  let jNorm = normalizarJidContato(jid)
  for cand in [jNorm, parteUsuarioJid(jNorm)]:
    let achado = buscarNomeNoMapa(cand, mapaNomes)
    if achado.len > 0: return achado
  if jNorm.endsWith("@lid"): return t("Contato", "Contact", "Contacto")   # dígitos de @lid não são telefone (o nome real vem em mencoesNomes)
  let dig = extrairNumeroJid(jNorm)
  if dig.len > 0:
    let alt = chaveBrAlternativa(dig)
    for cand in [alt & "@c.us", alt]:
      let achado = buscarNomeNoMapa(cand, mapaNomes)
      if achado.len > 0: return achado
    return formatarFoneLimpo(dig)
  let u = parteUsuarioJid(jNorm)
  if u.len > 0: return u
  t("Participante", "Participant", "Participante")

proc limparMencoesNoTexto*(texto: string,
                           mapaNomes: Table[string, string],
                           meusIds: HashSet[string]): string =
  ## Substitui ocorrências `@numero` (ex.: `@5511999999999`) pelo nome limpo (ou `"Você"`), sem `@`.
  if '@' notin texto: return texto
  result = newStringOfCap(texto.len)
  var i = 0
  while i < texto.len:
    if texto[i] == '@' and (i == 0 or not (texto[i - 1] in Letters + Digits + {'_', '.'})):
      var j = i + 1
      while j < texto.len and texto[j] in Digits:
        inc j
      let qtdDig = j - (i + 1)
      let fimOk = (j == texto.len) or not (texto[j] in Letters + {'_'})
      if qtdDig >= 5 and qtdDig <= 20 and fimOk:
        let tokenDig = texto[i + 1 ..< j]
        let alt = chaveBrAlternativa(tokenDig)
        var nome = ""
        if jidEhMeu(tokenDig & "@c.us", meusIds) or jidEhMeu(tokenDig & "@lid", meusIds) or
           (tokenDig in meusIds) or
           (alt.len > 0 and (jidEhMeu(alt & "@c.us", meusIds) or alt in meusIds)):
          nome = t("Você", "You", "Tú")
        else:
          for cand in [tokenDig & "@c.us", tokenDig & "@lid", tokenDig, alt & "@c.us", alt]:
            nome = buscarNomeNoMapa(cand, mapaNomes)
            if nome.len > 0: break
          if nome.len == 0:
            nome = formatarFoneLimpo(tokenDig)
        result.add nome
        i = j
        continue
    result.add texto[i]
    inc i

proc listaFalada*(nomes: openArray[string], limite: int = LIMITE_NOMES_VISIVEIS): string =
  ## Lista como se fala: "Ana", "Ana e Bia", "Ana, Bia e Caio"; acima do limite, "Ana, Bia, Caio, Davi e mais
  ## 3 pessoas" (o leitor de tela não precisa ler todos os nomes para dar a ideia).
  let n = nomes.len
  if n == 0: return ""
  if n <= max(limite, 1):
    if n == 1: return nomes[0]
    return nomes[0 ..< n - 1].join(", ") & t(" e ", " and ", " y ") & nomes[n - 1]
  let extras = n - limite
  nomes[0 ..< limite].join(", ") & t(" e mais ", " and ", " y ") & $extras &
    (if extras == 1: t(" pessoa", " more person", " persona más") else: t(" pessoas", " more people", " personas más"))

proc resumoMencionados*(jids: openArray[string],
                        mapaNomes: Table[string, string],
                        meusIds: HashSet[string],
                        completo: bool = false): tuple[resumo: string, nomes: seq[string]] =
  ## Constrói a lista resumida dos mencionados (priorizando `"Você"` em 1º lugar e cortando acima de 4).
  if jids.len == 0: return
  var vistos = initHashSet[string]()
  var incluiEu = false
  var outros: seq[string]

  for raw in jids:
    let j = normalizarJidContato(raw)
    if j.len == 0 or j in vistos: continue
    vistos.incl j
    if jidEhMeu(j, meusIds):
      incluiEu = true
    else:
      outros.add resolverNomeJid(j, mapaNomes, meusIds)

  if incluiEu:
    result.nomes.add t("Você", "You", "Tú")
  for n in outros:
    result.nomes.add n

  if result.nomes.len == 0: return
  result.resumo = listaFalada(result.nomes, if completo: result.nomes.len else: LIMITE_NOMES_VISIVEIS)

proc serializarMapaNomes*(mapa: Table[string, string], jids: openArray[string], meusIds: HashSet[string]): string =
  ## Compacta apenas os nomes conhecidos dos `jids` referenciados na mensagem (`jid=Nome\x1c...`).
  if jids.len == 0: return ""
  var partes: seq[string]
  var vistos = initHashSet[string]()
  for raw in jids:
    let j = normalizarJidContato(raw)
    if j.len == 0 or j in vistos: continue
    vistos.incl j
    if jidEhMeu(j, meusIds): continue
    var nome = ""
    if mapa.hasKey(j): nome = mapa[j]
    else:
      let u = parteUsuarioJid(j)
      if u.len > 0 and mapa.hasKey(u): nome = mapa[u]
    let limpo = nome.replace('\x1c', ' ').replace('\x1d', ' ').replace('\x1e', ' ').replace('\x1f', ' ').replace('=', ' ').strip()
    if limpo.len > 0:
      partes.add(j & "=" & limpo)
  partes.join("\x1c")

proc preencherMapaNomesSerializado*(mapa: var Table[string, string], serializado: string,
                                          apenasAusentes: bool = false, atual: bool = false) =
  ## `atual`: os nomes vieram escolhidos agora pelo núcleo (salvo > telefone real formatado) e valem sobre o
  ## que o mapa já tinha (nome público antigo), inclusive o telefone; número mascarado nunca entra.
  if serializado.len == 0: return
  for item in serializado.split('\x1c'):
    let eq = item.find('=')
    if eq > 0 and eq + 1 < item.len:
      let jid = normalizarJidContato(item[0 ..< eq])
      let nome = item[eq + 1 .. ^1]
      if jid.len == 0 or ehNumeroOculto(nome): continue
      if atual:
        if not nome.strip().allCharsInSet(Digits): adicionarMapaNomes(mapa, jid, nome)
        continue
      # Para @lid o telefone formatado é justamente o que se quer mostrar (os dígitos do @lid não são número).
      if jid.len == 0 or (pareceTelefone(nome) and not jid.endsWith("@lid")): continue
      if apenasAusentes and mapa.hasKey(jid) and not pareceTelefone(mapa[jid]): continue
      adicionarMapaNomes(mapa, jid, nome)
