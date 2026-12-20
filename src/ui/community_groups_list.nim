## List of the groups of a community, in its announcements chat.

import winim/lean
import winutil, i18n
import chat_layout, chat_list_view, chat_windows, group_state

var shownRows: seq[string]   ## what the list shows now

proc refreshCommunityRows*() =
  ## Rows of the list: the announcements (where the person is), the groups the person is in, with the last message, and
  ## then the others, which say so in their own text. Every row opens something. Nothing is touched when nothing
  ## changed, and the selection stays on the same group.
  if hwndCommunityList == 0 or not messagePanelOpen or not communityNotices: return
  var rows = @[t("Avisos da comunidade — você está aqui", "Community announcements — you are here", "Avisos de la comunidad — estás aquí")]
  var map = @[-1]
  for i in 0 ..< communityGroupIds.len:
    if communityJoined[i]:
      rows.add communityGroupRow(communityGroupIds[i], communityGroupNames[i])
      map.add i
  for i in 0 ..< communityGroupIds.len:
    if not communityJoined[i]:
      rows.add communityGroupNames[i] & (if i < communityRequested.len and communityRequested[i]: t(" — pedido enviado", " — request sent", " — solicitud enviada")
                                         else: t(" — disponível para entrar", " — open to join", " — puedes unirte"))
      map.add i
  if rows == shownRows and map == communityRowMap: return
  let before = SendMessageW(hwndCommunityList, LB_GETCURSEL, 0, 0).int
  let selected = if before >= 0 and before < communityRowMap.len: max(0, map.find(communityRowMap[before])) else: 0
  communityRowMap = map
  shownRows = rows
  replaceListRows(hwndCommunityList, rows, selected)

proc refreshCommunityUi*() =
  ## Lista "Grupos da comunidade" (1ª linha = avisos, onde você está) e campo de escrever só para administrador.
  if hwndCommunityList == 0 or hwndLblCommunity == 0: return
  let mostrar = messagePanelOpen and communityNotices
  if mostrar:
    refreshCommunityRows()
    let rotCom = if communityGroupIds.len == 0: t("Grupos da comunidade: nenhum além dos avisos", "Community groups: none besides announcements", "Grupos de la comunidad: ninguno aparte de los avisos")
            elif communityGroupIds.len == 1: t("Grupos da comunidade: 1 grupo", "Community groups: 1 group", "Grupos de la comunidad: 1 grupo")
            else: t("Grupos da comunidade: ", "Community groups: ", "Grupos de la comunidad: ") & $communityGroupIds.len & t(" grupos", " groups", " grupos")
    if getWinText(hwndLblCommunity) != rotCom: setWinText(hwndLblCommunity, rotCom)
  showControl(hwndLblCommunity, mostrar)
  showControl(hwndCommunityList, mostrar)
  if not mostrar and GetFocus() == hwndCommunityList:
    discard SetFocus(hwndMessageList)
  refreshComposerVisibility()

proc focusCommunityList*() =
  if SendMessageW(hwndCommunityList, LB_GETCURSEL, 0, 0).int < 0:
    discard SendMessageW(hwndCommunityList, LB_SETCURSEL, 0, 0)
  discard SetFocus(hwndCommunityList)
