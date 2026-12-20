## Actions on a Status (react, like, see who viewed, delete) and the results WhatsApp sends back, including those of
## posting and replying.
import std/[json, strutils, tables]
import winim/lean
import accessibility, i18n, message_tools, new_status, status_modal, status_playback, status_viewers, wppapi
import status_controls, status_data, status_host, status_player, status_reply, status_sync
from std/times import epochTime

var
  statusCurtidaPrev = initTable[string, string]()

proc reagirStatusAtualCom*(emoji: string) =
  var it: ItemStatusUi
  if statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.messageId.len == 0:
    falar(t("Abra um status para reagir.", "Open a status to react.", "Abre un estado para reaccionar."))
    return
  if it.fromMe:
    falar(t("Você só pode reagir aos status de outros contatos.", "You can only react to other people's status.", "Solo puedes reaccionar a los estados de otros contactos."))
    return
  let previa = if it.texto.strip().len > 0: it.texto.strip() else: "[" & it.tipo & "]"
  reagirStatus(it.chatId, it.messageId, emoji, it.contato, previa, kind = "quick")
  falar(emoji)

proc alternarCurtirStatusAtual*() =
  var it: ItemStatusUi
  if statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.messageId.len == 0:
    falar(t("Abra um status para curtir.", "Open a status to like.", "Abre un estado para dar me gusta."))
    return
  if it.fromMe:
    falar(t("Você só pode curtir os status de outros contatos.", "You can only like other people's status.", "Solo puedes dar me gusta a los estados de otros contactos."))
    return
  let prevLike = it.reacaoMinha
  let remover = prevLike in ["❤️", "❤", "💚", "🩷"]
  let emojiFinal = if remover: "" else: "❤️"
  statusCurtidaPrev[it.messageId] = prevLike
  for item in itensStatus.mitems:
    if item.messageId == it.messageId:
      item.reacaoMinha = emojiFinal
      break
  atualizarReacaoItemAtualPlayer(it.messageId, emojiFinal)
  atualizarBotoesPlayerStatus()
  let previa = if it.texto.strip().len > 0: it.texto.strip() else: "[" & it.tipo & "]"
  reagirStatus(it.chatId, it.messageId, emojiFinal, it.contato, previa, kind = "like")
  falar(if remover: t("Curtida removida.", "Like removed.", "Me gusta quitado.") else: t("Curtido ❤️", "Liked ❤️", "Te gusta ❤️"))

proc consultarQuemViuStatusAtual*() =
  var it: ItemStatusUi
  if not statusItemEmFoco(it) or not it.fromMe or it.messageId.len == 0:
    falar(t("Selecione um status publicado por você para ver quem visualizou.", "Select a status you posted to see who viewed it.", "Selecciona un estado que hayas publicado para ver quién lo vio."))
    return
  falar(t("Consultando visualizações...", "Checking views...", "Consultando visualizaciones..."))
  enviarComando(CMD_VISTOS_STATUS, it.messageId)

proc excluirMeuStatusAtual*() =
  var it: ItemStatusUi
  if not statusItemEmFoco(it) or not it.fromMe or it.messageId.len == 0:
    falar(t("Selecione um status seu para excluir.", "Select one of your status updates to delete.", "Selecciona un estado tuyo para eliminar."))
    return
  let paiDlg = if hwndJanelaStatus != 0: hwndJanelaStatus else: chatScreen.mainWindow()
  if not confirmarSimNaoAcessivel(paiDlg, chatScreen.font(), t("Excluir status", "Delete status", "Eliminar estado"),
      t("Excluir este status? Ele sai para todos que podem vê-lo.", "Delete this status? It will disappear for everyone who can see it.", "¿Eliminar este estado? Desaparece para todos los que pueden verlo."),
      t("Não, manter", "No, keep it", "No, mantener"), t("Sim, excluir", "Yes, delete", "Sí, eliminar")):
    return
  falar(t("Excluindo status...", "Deleting status...", "Eliminando estado..."))
  enviarComando(CMD_REMOVER_STATUS, it.messageId)

proc aoResultadoPublicarStatus*(payload: string) =
  var ok = false
  var kind = ""
  var msg = ""
  try:
    let j = parseJson(payload)
    ok = j{"status"}.getStr() == "success"
    kind = j{"kind"}.getStr()
    msg = j{"message"}.getStr()
  except CatchableError:
    ok = false
    msg = t("Não foi possível publicar. Seu conteúdo continua aqui.", "Could not post. Your content is still here.", "No se pudo publicar. Tu contenido sigue aquí.")
  if ok:
    focarMeuStatusAoAtualizar = true
    notificarPublicacaoStatus(true, kind, "")
    if not chatScreen.tabActive():
      chatScreen.selectTab()
    chatScreen.refreshTab("")
  else:
    notificarPublicacaoStatus(false, kind, msg)

proc aoResultadoRemoverStatus*(payload: string) =
  var ok = false
  var sid = ""
  var msg = ""
  try:
    let j = parseJson(payload)
    ok = j{"status"}.getStr() == "success"
    sid = j{"statusId"}.getStr()
    msg = j{"message"}.getStr()
  except CatchableError: discard
  if not ok:
    falar(if msg.len > 0: msg else: t("Não foi possível excluir este status.", "Could not delete this status.", "No se pudo eliminar este estado."))
    return
  let rep = capturarReproducaoAtiva()   # before the lists change
  if sid.len > 0:
    ignoreRemovedStatus(sid)
    for i in countdown(itensStatus.high, 0):
      if itensStatus[i].messageId == sid:
        itensStatus.delete(i)
    gruposStatus = agruparStatus(itensStatus)
  if chatScreen.tabActive():
    chatScreen.refreshTab("")
  let msgFinal = if msg.len > 0: msg else: t("Status excluído.", "Status deleted.", "Estado eliminado.")
  let deletedOnScreen = rep.ativa and rep.msgId == sid
  if hwndJanelaStatus != 0 and gruposStatus.len > 0 and rep.ativa and not deletedOnScreen:
    # The user already moved to another Status: it keeps playing.
    localizarStatusPosReagrupamento(rep.msgId, rep.groupKey)
    renderizarListaStatus(false, chatIdGrupoAtivo())
    falar(msgFinal, false)
  elif hwndJanelaStatus != 0 and gruposStatus.len > 0 and not rep.ativa:
    renderizarListaStatus(true)
    falar(msgFinal, false)
  elif hwndJanelaStatus != 0:
    var temMeu = false
    for g in gruposStatus:
      if g.fromMe and g.indices.len > 0:
        temMeu = true
        break
    if gruposStatus.len == 0 or not temMeu:
      fecharJanelaStatus()
      falar(msgFinal, false)
    else:
      statusGrupoAtual = 0
      statusIdxAtual = 0
      statusGrupoVeioDeRecentes = false
      filaRecentesSessao.setLen(0)
      posFilaRecentesSessao = -1
      renderizarListaStatus(false, chatIdGrupoAtivo())
      tocarStatusAtual(msgFinal & " ")
  else:
    falar(msgFinal)

proc aoResultadoVistosStatus*(payload: string) =
  var supported = false
  var total = 0
  var msgIndisp = t("Lista de quem viu indisponível nesta versão.", "The viewer list is not available in this version.", "La lista de quién lo vio no está disponible en esta versión.")
  var viewers: seq[VisualizadorStatus]
  var sid = ""
  try:
    let j = parseJson(payload)
    sid = j{"statusId"}.getStr()
    let resp = j{"response"}
    if not resp.isNil and resp.kind == JObject:
      supported = resp{"supported"}.getBool(false)
      total = resp{"total"}.getInt(0)
      let m = resp{"message"}.getStr()
      if m.len > 0: msgIndisp = m
      let arr = resp{"viewers"}
      if not arr.isNil and arr.kind == JArray:
        for v in arr.getElems():
          let jidV = v{"jid"}.getStr()
          let nomeCon = chatScreen.chatTitle(jidV)
          let nomeSalvo = chatScreen.savedName(jidV)
          let nomeRaw = v{"name"}.getStr()
          let nomeFinal =
            if nomeSalvo.len > 0: nomeSalvo
            elif nomeCon.len > 0: nomeCon
            elif nomeRaw.len > 0: nomeRaw
            else: jidV
          viewers.add VisualizadorStatus(
            jid: jidV, nome: nomeFinal, horario: v{"time"}.getStr(),
            reacao: v{"reaction"}.getStr(""), t: v{"t"}.getBiggestInt(0))
  except CatchableError:
    supported = false
  if sid.len > 0 and supported:
    var curtV = 0
    for v in viewers:
      if v.reacao.len > 0: inc curtV
    for it in itensStatus.mitems:
      if it.messageId == sid:
        it.viewCount = total
        it.curtidasCount = curtV
    atualizarCurtidasItemAtualPlayer(sid, curtV)
    if chatScreen.tabActive():
      chatScreen.refreshTab("")
    if hwndJanelaStatus != 0 and hwndListaStatus != 0:
      renderizarListaStatus(false, chatIdGrupoAtivo())
      if statusGrupoAtual < 0: atualizarDetalheStatus()
  let paiDlg = if hwndJanelaStatus != 0 and IsWindowVisible(hwndJanelaStatus) != 0: hwndJanelaStatus else: chatScreen.mainWindow()
  abrirVisualizadoresStatusDialogo(paiDlg, chatScreen.font(), viewers, total, supported, msgIndisp, sid)

proc aoResultadoResponderStatus*(payload: string) =
  var ok = false
  var msg = ""
  try:
    let j = parseJson(payload)
    ok = j{"status"}.getStr() == "success"
    msg = j{"message"}.getStr()
  except CatchableError: discard
  if ok:
    falar(if msg.len > 0: msg else: t("Resposta enviada.", "Reply sent.", "Respuesta enviada."))
  else:
    falar(if msg.len > 0: msg else: t("Não foi possível responder a este status.", "Could not reply to this status.", "No se pudo responder a este estado."))

proc aoResultadoReacaoStatus*(payload: string) =
  try:
    let j = parseJson(payload)
    if j{"status"}.getStr() != "success":
      let sidErr = j{"statusId"}.getStr()
      if j{"kind"}.getStr() == "like" and sidErr.len > 0 and statusCurtidaPrev.hasKey(sidErr):
        let prev = statusCurtidaPrev[sidErr]
        statusCurtidaPrev.del(sidErr)
        for it in itensStatus.mitems:
          if it.messageId == sidErr:
            it.reacaoMinha = prev
            break
        atualizarReacaoItemAtualPlayer(sidErr, prev)
        if hwndJanelaStatus != 0: atualizarBotoesPlayerStatus()
      let msg = j{"message"}.getStr()
      if msg.len > 0: falar(msg)
      return
    let sid = j{"statusId"}.getStr()
    statusCurtidaPrev.del(sid)
    let emoji = j{"emoji"}.getStr()
    let kind = j{"kind"}.getStr("like")
    let fromMe = j{"fromMe"}.getBool(true)
    if fromMe:
      if kind == "like":
        let valLike = if emoji in ["❤️", "❤", "💚", "🩷"]: "❤️" else: ""
        for it in itensStatus.mitems:
          if it.messageId == sid:
            it.reacaoMinha = valLike
            break
        atualizarReacaoItemAtualPlayer(sid, valLike)
        if hwndJanelaStatus != 0: atualizarBotoesPlayerStatus()
    else:
      let jid = j{"senderJid"}.getStr()
      let nomeRaw = j{"senderName"}.getStr()
      let nomeCon = chatScreen.chatTitle(jid)
      let nomeSalvo = chatScreen.savedName(jid)
      let nome = if nomeSalvo.len > 0: nomeSalvo
                 elif nomeCon.len > 0: nomeCon
                 elif nomeRaw.len > 0: nomeRaw
                 else: jid
      let ts = j{"t"}.getBiggestInt(int64(epochTime()))
      let curtCnt = j{"curtidasCount"}.getInt(-1)
      if curtCnt >= 0:
        for it in itensStatus.mitems:
          if it.messageId == sid:
            it.curtidasCount = curtCnt
            break
        atualizarCurtidasItemAtualPlayer(sid, curtCnt)
      atualizarReacaoViewerAberto(sid, jid, nome, emoji, "", ts)
  except CatchableError:
    discard
