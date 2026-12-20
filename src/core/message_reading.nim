## The accessible line of a message and of its quoted message.

import std/[strutils, tables, sets, unicode]
import i18n, message_kinds, contact_ids, mention_model, mention_names

proc rotuloPreviaMidia*(tipo: string): string =
  ## Nome do tipo de mídia, sem símbolos (o leitor de tela lê exatamente isto).
  case tipo.strip().toLowerAscii()
  of "ptt", "audio": t("Áudio", "Audio", "Audio")
  of "audio_sticker": t("Figurinha de áudio", "Audio sticker", "Sticker de audio")
  of "image": t("Imagem", "Image", "Imagen")
  of "video", "ptv": t("Vídeo", "Video", "Video")
  of "document": t("Documento", "Document", "Documento")
  of "sticker": t("Figurinha", "Sticker", "Sticker")
  of "location": t("Localização", "Location", "Ubicación")
  of "contact", "vcard", "multi_vcard": t("Contato", "Contact", "Contacto")
  of "call_log": t("Ligação", "Call", "Llamada")
  of "status", "status_reacao": t("Status", "Status", "Estado")
  else: t("Mensagem", "Message", "Mensaje")

proc truncarPreviaUtf8*(s: string, limiteBytes: int = 64): string =
  result = s.replace("\r", " ").replace("\n", " ").strip()
  if result.len <= limiteBytes: return
  var n = limiteBytes
  while n > 0 and (ord(result[n]) and 0xC0) == 0x80:
    dec n
  result = result[0 ..< n] & "..."

proc formatarPreviaCitacao*(cit: InfoCitacao): string =
  ## Trecho da mensagem citada: texto ("chat") vem inteiro, sem cortar; mídia sem legenda vira o nome do
  ## tipo (rotuloPreviaMidia); com legenda, ela é cortada no fim de uma palavra, sem reticências.
  let limpa = displayText(cit.tipo, cit.previa.replace("\r", " ").replace("\n", " ").strip())
  if limpa.len == 0: return rotuloPreviaMidia(cit.tipo)
  if cit.tipo.strip().toLowerAscii() in ["chat", ""]: return limpa
  if limpa.len <= 64: return limpa
  var n = 64
  while n > 0 and (ord(limpa[n]) and 0xC0) == 0x80: dec n
  let corte = limpa.rfind(' ', last = n - 1)
  if corte >= 24: n = corte
  limpa[0 ..< n].strip()

proc juntarFrase(corpo, resto: string): string =
  ## "corpo. resto", sem ponto duplo quando o corpo já termina em pontuação.
  if corpo.len == 0: return resto
  if corpo[^1] in {'.', '!', '?', ':'}: corpo & " " & resto else: corpo & ". " & resto

proc formatarLinhaMsgAcessivel*(selPrefixo, quemBase: string,
                                euMesmo: bool,
                                corpoLimpo: string,
                                cit: InfoCitacao,
                                nomesMencResumo: string,
                                ehVozBotao: bool): string =
  ## Linha no padrão do WhatsApp para leitores de tela, só com vírgula, dois-pontos e ponto (nada de aspas,
  ## travessão ou colchetes, que o leitor fala como símbolo):
  ## - João mencionou Você, Maria: texto
  ## - João respondeu a Maria: resposta. Mensagem respondida: trecho
  ## - João mencionou Você e Ana, e respondeu a Maria: resposta. Mensagem respondida: trecho
  ## - João mencionou Ana, Bia, Caio, Davi e mais 3 pessoas: texto
  ## - João respondeu ao seu status: resposta. Status: trecho
  let temCit = cit.autorNome.len > 0 or cit.autorEu or cit.previa.len > 0 or cit.tipo.len > 0
  let temMent = nomesMencResumo.len > 0

  result = newStringOfCap(selPrefixo.len + quemBase.len + nomesMencResumo.len + corpoLimpo.len + cit.previa.len + 64)
  result.add selPrefixo
  result.add(if euMesmo: t("Você", "You", "Tú") else: quemBase)

  if temMent:
    result.add t(" mencionou ", " mentioned ", (if euMesmo: " mencionaste " else: " mencionó "))
    result.add nomesMencResumo

  if not temCit:
    if ehVozBotao and not temMent: result.add ", " & corpoLimpo
    else: result.add ": " & corpoLimpo
    result = semNumeroOculto(result)
    return

  let ehStatus = cit.tipo in ["status", "status_reacao"]
  let alvo =
    if ehStatus:
      if cit.autorEu: t("seu status", "your status", "tu estado")
      elif cit.autorNome.len > 0: t("status de " & cit.autorNome, cit.autorNome & "'s status", "el estado de " & cit.autorNome)
      else: t("status", "a status", "un estado")
    elif cit.autorEu: t("você", "you", "ti")
    elif cit.autorNome.len > 0: cit.autorNome
    else: t("contato", "contact", "contacto")
  let acao =
    if cit.tipo == "status_reacao": t("reagiu ao ", "reacted to ", (if euMesmo: "reaccionaste a " else: "reaccionó a "))
    elif ehStatus: t("respondeu ao ", "replied to ", (if euMesmo: "respondiste a " else: "respondió a "))
    else: t("respondeu a ", "replied to ", (if euMesmo: "respondiste a " else: "respondió a "))
  # Depois da lista de mencionados ("Ana e Bia"), a vírgula separa as duas ações: "mencionou Ana e Bia, e
  # respondeu a Caio" (sem ela, o "e" da lista e o da resposta se confundem).
  result.add(if temMent: t(", e ", ", and ", ", y ") & acao else: " " & acao)
  result.add alvo
  let citado = (if ehStatus: t("Status: ", "Status: ", "Estado: ") else: t("Mensagem respondida: ", "Replied message: ", "Mensaje respondido: ")) & formatarPreviaCitacao(cit)
  if corpoLimpo.len > 0:
    result.add ": "
    result.add juntarFrase(corpoLimpo, citado)
  else:
    result.add ". "
    result.add citado
  result = semNumeroOculto(result)

proc formatarTextoMsgComContexto*(selPrefixo, quemBase, textoBruto: string,
                                  euMesmo: bool,
                                  mencionados: openArray[string],
                                  citAutor, citTexto, citTipo: string,
                                  citEu: bool,
                                  ehVozBotao: bool,
                                  sufixoCorpo: string,
                                  mapaNomes: Table[string, string],
                                  meusIds: HashSet[string]): string =
  ## Helper unificado usado na lista de mensagens, prévias de conversa e notificações.
  let resMent = resumoMencionados(mencionados, mapaNomes, meusIds)
  let cit = InfoCitacao(
    autorNome: citAutor,
    previa: limparMencoesNoTexto(citTexto, mapaNomes, meusIds),
    tipo: citTipo,
    autorEu: citEu or jidEhMeu(citAutor, meusIds)
  )
  let corpoBase = if ehVozBotao: textoBruto
                  else: limparMencoesNoTexto(textoBruto, mapaNomes, meusIds) & sufixoCorpo
  formatarLinhaMsgAcessivel(selPrefixo, quemBase, euMesmo, corpoBase, cit, resMent.resumo, ehVozBotao)
