## List of the groups of a community, in its announcements chat.

import winim/lean
import winutil, i18n
import chat_layout, chat_windows, group_state

proc refreshCommunityUi*() =
  ## Lista "Grupos da comunidade" (1ª linha = avisos, onde você está) e campo de escrever só para administrador.
  if hwndCommunityList == 0 or hwndLblCommunity == 0: return
  let mostrar = messagePanelOpen and communityNotices
  if mostrar:
    let linhaAntes = SendMessageW(hwndCommunityList, LB_GETCURSEL, 0, 0).int
    discard SendMessageW(hwndCommunityList, WM_SETREDRAW, 0, 0)
    try:
      discard SendMessageW(hwndCommunityList, LB_RESETCONTENT, 0, 0)
      communityRowMap.setLen(0)
      listaAdicionar(hwndCommunityList, t("Avisos da comunidade — você está aqui", "Community announcements — you are here", "Avisos de la comunidad — estás aquí"))
      communityRowMap.add(-1)
      var nPart = 0
      for i in 0 ..< communityGroupIds.len:
        if communityJoined[i]: inc nPart
      let nDisp = communityGroupIds.len - nPart
      if nPart > 0:
        listaAdicionar(hwndCommunityList, t("Grupos que você participa (", "Groups you are in (", "Grupos en los que participas (") & $nPart & ")")
        communityRowMap.add(-2)
        for i in 0 ..< communityGroupIds.len:
          if communityJoined[i]:
            listaAdicionar(hwndCommunityList, communityGroupNames[i])
            communityRowMap.add i
      if nDisp > 0:
        listaAdicionar(hwndCommunityList, t("Outros grupos para participar (", "Other groups you can join (", "Otros grupos para unirte (") & $nDisp & ")")
        communityRowMap.add(-2)
        for i in 0 ..< communityGroupIds.len:
          if not communityJoined[i]:
            listaAdicionar(hwndCommunityList, communityGroupNames[i] & (if i < communityRequested.len and communityRequested[i]: t(" — pedido enviado", " — request sent", " — solicitud enviada")
                                                       else: t(" — disponível para entrar", " — open to join", " — puedes unirte")))
            communityRowMap.add i
      discard SendMessageW(hwndCommunityList, LB_SETCURSEL, min(max(linhaAntes, 0), communityRowMap.len - 1).WPARAM, 0)
    finally:
      discard SendMessageW(hwndCommunityList, WM_SETREDRAW, 1, 0)
      discard InvalidateRect(hwndCommunityList, nil, TRUE)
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
