## Contacts: names, numbers, blocked people, profile pictures and about texts.

import std/strutils
import protobuf_mini, i18n, neonize_dll, meta_ai_rules

proc neonizeGetAllContacts*(): PbContactsRet =
  if dllHandle == nil or fnGetAllContacts == nil:
    return PbContactsRet(erro: t("Neonize não carregada.", "Neonize isn't loaded.", "Neonize no está cargada."))
  let raw = lerBytesRet(fnGetAllContacts(cstring(GO_UUID)))
  if raw.len == 0: return PbContactsRet()
  decodificarAllContactsRet(raw)

proc neonizeGetPnFromLid*(lidStr: string): string =
  if dllHandle == nil or fnGetPnFromLid == nil: return ""
  var jid = parsearJidString(lidStr)
  if jid.server.len == 0: jid.server = "lid"
  let req = codificarJid(jid)
  let raw = lerBytesRet(fnGetPnFromLid(cstring(GO_UUID), unsafeAddr req[0], cint(req.len)))
  if raw.len == 0: return ""
  let ret = decodificarGetJidRet(raw)
  if ret.erro.len > 0: return ""
  jidParaString(ret.jid)

proc neonizeNomesVerificados*(jids: seq[string]): seq[(string, string)] =
  ## GetUserInfo: devolve (jid, nome verificado) das contas comerciais da lista.
  if dllHandle == nil or fnGetUserInfo == nil or jids.len == 0: return
  var lista: seq[PbJid]
  for s in jids:
    var j = parsearJidString(s)
    if j.server.len == 0 or j.server == "c.us": j.server = "s.whatsapp.net"
    if j.user.len > 0: lista.add j
  if lista.len == 0: return
  let req = codificarJidArray(lista)
  let raw = lerBytesRet(fnGetUserInfo(cstring(GO_UUID), unsafeAddr req[0], cint(req.len)))
  if raw.len == 0: return
  for (j, nome) in decodificarNomesVerificados(raw):
    result.add (jidParaString(j), nome)

proc neonizeGetLidFromPn*(pnStr: string): string =
  if dllHandle == nil or fnGetLidFromPn == nil: return ""
  var jid = parsearJidString(pnStr)
  if jid.server.len == 0: jid.server = "s.whatsapp.net"
  let req = codificarJid(jid)
  let raw = lerBytesRet(fnGetLidFromPn(cstring(GO_UUID), unsafeAddr req[0], cint(req.len)))
  if raw.len == 0: return ""
  let ret = decodificarGetJidRet(raw)
  if ret.erro.len > 0: return ""
  jidParaString(ret.jid)

proc neonizeRemoverContato*(jids: openArray[string]): string =
  ## Exclui o contato da agenda do WhatsApp (servidor e celular). jids: formas da mesma pessoa. "" = excluído.
  if dllHandle == nil or fnRemoverContato == nil: return t("RemoverContato indisponível na DLL.", "RemoverContato unavailable in the DLL.", "RemoverContato no disponible en la DLL.")
  var lista: seq[string]
  for j in jids:
    let w = jidParaWhatsAppString(j)
    if w.len > 0 and w notin lista: lista.add w
  lerCStrEFree(fnRemoverContato(cstring(GO_UUID), cstring(lista.join(","))))

proc neonizePutContactName*(jid, nomeCompleto, primeiroNome: string): string =
  ## Grava o nome na base local do whatsmeow (de onde GetAllContacts lê). Nomes vazios = deixa de ser salvo.
  if dllHandle == nil or fnPutContactName == nil: return t("PutContactName indisponível na DLL.", "PutContactName unavailable in the DLL.", "PutContactName no disponible en la DLL.")
  let b = codificarJid(parsearJidString(jid))
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnPutContactName(cstring(GO_UUID), unsafeAddr b[0], cint(b.len),
                                cstring(nomeCompleto), cstring(primeiroNome)))

proc neonizeUpdateBlocklist*(jid: string, bloquear: bool): tuple[jids: seq[string], erro: string] =
  if dllHandle == nil or fnUpdateBlocklist == nil: return (@[], t("UpdateBlocklist indisponível na DLL.", "UpdateBlocklist unavailable in the DLL.", "UpdateBlocklist no disponible en la DLL."))
  let b = codificarJid(parsearJidString(jid))
  if b.len == 0: return (@[], t("JID inválido.", "Invalid JID.", "JID no válido."))
  let raw = lerBytesRet(fnUpdateBlocklist(cstring(GO_UUID), unsafeAddr b[0], cint(b.len),
                                          cstring(if bloquear: "block" else: "unblock"), cstring("")))
  if raw.len == 0: return (@[], "")
  decodificarBlocklistRet(raw)

proc neonizeGetBlocklist*(): tuple[jids: seq[string], erro: string] =
  if dllHandle == nil or fnGetBlocklist == nil: return (@[], t("GetBlocklist indisponível na DLL.", "GetBlocklist unavailable in the DLL.", "GetBlocklist no disponible en la DLL."))
  let raw = lerBytesRet(fnGetBlocklist(cstring(GO_UUID), cstring("")))
  if raw.len == 0: return (@[], t("Resposta vazia em GetBlocklist.", "Empty response from GetBlocklist.", "Respuesta vacía de GetBlocklist."))
  decodificarBlocklistRet(raw)

proc neonizeFotoDoPerfil*(jid: string): tuple[url, erro: string] =
  ## Endereço da foto em tamanho real. Sem foto (ou escondida pela privacidade): url vazia.
  if dllHandle == nil or fnGetProfilePicture == nil: return ("", "GetProfilePicture" & SEM_FUNCAO)
  let b = jidBytes(jid)
  if b.len == 0: return ("", t("JID inválido.", "Invalid JID.", "JID no válido."))
  let params = codificarProfilePictureParams(false)
  let raw = lerBytesRet(fnGetProfilePicture(cstring(GO_UUID), unsafeAddr b[0], cint(b.len),
                                            unsafeAddr params[0], cint(params.len)))
  if raw.len == 0: return ("", "")
  decodificarProfilePictureRet(raw)

proc neonizeRecados*(jids: seq[string]): seq[tuple[jid, recado: string]] =
  ## GetUserInfo: o recado ("sobre") de cada contato. Quem esconde o recado vem com texto vazio.
  if dllHandle == nil or fnGetUserInfo == nil or jids.len == 0: return
  var lista: seq[PbJid]
  for s in jids:
    var j = parsearJidString(s)
    if j.user.len > 0: lista.add j
  if lista.len == 0: return
  let req = codificarJidArray(lista)
  let raw = lerBytesRet(fnGetUserInfo(cstring(GO_UUID), unsafeAddr req[0], cint(req.len)))
  if raw.len == 0: return
  for r in decodificarRecados(raw): result.add (jid: jidParaString(r.jid), recado: r.recado)

proc neonizeEnabledBots*(): tuple[bots: seq[tuple[jid, name: string]], erro: string] =
  ## Queries GetBotListV2 and resolves bot names via GetBotProfiles (with "Muse" fallback for MuseJID).
  var hasMuse = fnLzHasMuseSecret != nil and fnLzHasMuseSecret(cstring(GO_UUID)) == 1
  if dllHandle != nil and fnGetBotListV2 != nil:
    let rawList = lerBytesRet(fnGetBotListV2(cstring(GO_UUID)))
    if rawList.len > 0:
      let listRet = decodificarBotListV2Ret(rawList)
      if listRet.erro.len > 0:
        result.erro = listRet.erro
      elif listRet.bots.len > 0:
        var namesByJid: seq[(string, string)]
        if fnGetBotProfiles != nil:
          let req = codificarBotListInfoArray(listRet.bots)
          if req.len > 0:
            let rawProf = lerBytesRet(fnGetBotProfiles(cstring(GO_UUID), unsafeAddr req[0], cint(req.len)))
            if rawProf.len > 0:
              let profRet = decodificarBotProfilesRet(rawProf)
              for p in profRet.profiles:
                let j = jidParaString(p.jid).toLowerAscii()
                if j.len > 0 and p.name.len > 0:
                  namesByJid.add (j, p.name)
        for b in listRet.bots:
          let j = jidParaString(b.jid).toLowerAscii()
          if j.len == 0: continue
          var name = ""
          for (pj, pn) in namesByJid:
            if pj == j:
              name = pn
              break
          if name.len == 0 and j == MUSE_BOT_JID:
            name = "Muse"
          if j == MUSE_BOT_JID: hasMuse = false   # already added with its profile name
          if name.len > 0:
            result.bots.add (jid: j, name: name)
  if hasMuse:
    result.bots.add (jid: MUSE_BOT_JID, name: "Muse")

proc neonizePrepareMuse*(): string =
  ## Syncs app state / requests welcome message if Muse WASA root secret is not yet stored.
  if dllHandle == nil or fnLzPrepareMuse == nil: return ""
  lerCStrEFree(fnLzPrepareMuse(cstring(GO_UUID)))
