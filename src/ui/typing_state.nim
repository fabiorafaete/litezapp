## Typing in the message field: drafts, own presence and leaving reply or edit mode.

import winim/lean
import std/[strutils, tables]
import accessibility, winutil, message_tools, mentions, own_presence, i18n
import chat_layout, chat_windows, group_state, mention_picker, mention_state, message_rows, open_chat_state

proc atualizarMinhaPresenca*() =
  updateOwnPresence(hwndPai, TIMER_MINHA_PRESENCA_ID, chatAbertoId, recording = estadoVoz == 1,
                    hasText = getWinText(hwndEditMsg).strip().len > 0)

proc aoDigitarMsg*() =
  if ignorarMudancaEdit: return
  if modoEnvio != meEditar:
    noteTyping()
    atualizarMinhaPresenca()
  sincronizarBotaoEnviar()
  if modoEnvio == meEditar or chatAbertoId.len == 0 or not ehGrupoId(chatAbertoId):
    if modoEnvio != meEditar:
      sincronizarMencoesNoTexto(mencoesAtivas, getWinText(hwndEditMsg))
    if mencoesAberto: fecharSeletorMencoes(false)
    return
  let texto = getWinText(hwndEditMsg)
  sincronizarMencoesNoTexto(mencoesAtivas, texto)
  var selIni, selFim: DWORD
  discard SendMessageW(hwndEditMsg, EM_GETSEL, cast[WPARAM](selIni.addr), cast[LPARAM](selFim.addr))
  let curByte = utf16ParaByteUtf8(texto, selFim.int)
  var iniArroba = -1
  var termo = ""
  if capturarTermoMencao(texto, curByte, iniArroba, termo):
    let jaAberto = mencoesAberto
    mencaoEncadeada = false
    mencaoInicioByte = iniArroba
    mencaoCursorByte = curByte
    let cands = filtrarCandidatos(
      grupoParticipantesAberto, termo, mencoesAtivas, meusContatos, grupoSouAdminAberto
    )
    if cands.len > 0:
      candidatosMencao = cands
      if not jaAberto or indiceMencao >= candidatosMencao.len: indiceMencao = 0
      atualizarListaMencoesUI(true)
      let topoNome = candidatosMencao[0].nomeExibicao
      if not jaAberto or topoNome != ultimoAnunciadoMencao:
        ultimoAnunciadoMencao = topoNome
        falar(topoNome)
    elif jaAberto:
      fecharSeletorMencoes(false)
  elif mencoesAberto:
    if not (mencaoEncadeada and curByte == mencaoInicioByte):
      fecharSeletorMencoes(false)

proc sairModoEnvio*(avisar: bool = true) =
  ## Cancela "responder" ou "editar": devolve o rótulo e o texto que estava no campo.
  if modoEnvio == meNormal: return
  let eraEdicao = modoEnvio == meEditar
  cancelarModoEnvio()
  if not eraEdicao:
    alvoCitMeta = ("", "", "", false)
    alvoOrigemChat = ""
  setWinText(hwndLblEdit, rotuloCampoMsg())
  if eraEdicao:
    mencoesAtivas = rascunhoMencoesPreEdicao
    rascunhoMencoesPreEdicao.setLen(0)
    definirTextoEditSilencioso(rascunhoPreEdicao)
    sincronizarMencoesNoTexto(mencoesAtivas, rascunhoPreEdicao)
  if avisar: falar(if eraEdicao: t("Edição cancelada.", "Edit canceled.", "Edición cancelada.") else: t("Resposta cancelada.", "Reply canceled.", "Respuesta cancelada."))

proc guardarRascunho*() =
  ## Text and mentions not sent yet stay for the next time this chat opens. Channels have no message field.
  if chatAbertoId.len == 0 or chatAbertoId.endsWith("@newsletter"): return
  rascunhos[chatAbertoId] = getWinText(hwndEditMsg)
  if mencoesAtivas.len > 0: rascunhosMencoes[chatAbertoId] = mencoesAtivas
  else: rascunhosMencoes.del(chatAbertoId)
