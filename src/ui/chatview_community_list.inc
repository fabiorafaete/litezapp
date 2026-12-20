## Part of chatview.nim (used with `include`: same module and same variables).
## List "Community groups", shown above the messages of the community announcements.

proc atualizarComunidadeUI*() =
  ## Lista "Grupos da comunidade" (1ª linha = avisos, onde você está) e campo de escrever só para administrador.
  if hwndListCom == 0 or hwndLblCom == 0: return
  let mostrar = painelMsgAberto and comAvisos
  if mostrar:
    let linhaAntes = SendMessageW(hwndListCom, LB_GETCURSEL, 0, 0).int
    discard SendMessageW(hwndListCom, WM_SETREDRAW, 0, 0)
    try:
      discard SendMessageW(hwndListCom, LB_RESETCONTENT, 0, 0)
      comMapa.setLen(0)
      listaAdicionar(hwndListCom, t("Avisos da comunidade — você está aqui", "Community announcements — you are here", "Avisos de la comunidad — estás aquí"))
      comMapa.add(-1)
      var nPart = 0
      for i in 0 ..< comIds.len:
        if comPart[i]: inc nPart
      let nDisp = comIds.len - nPart
      if nPart > 0:
        listaAdicionar(hwndListCom, t("Grupos que você participa (", "Groups you are in (", "Grupos en los que participas (") & $nPart & ")")
        comMapa.add(-2)
        for i in 0 ..< comIds.len:
          if comPart[i]:
            listaAdicionar(hwndListCom, comNomes[i])
            comMapa.add i
      if nDisp > 0:
        listaAdicionar(hwndListCom, t("Outros grupos para participar (", "Other groups you can join (", "Otros grupos para unirte (") & $nDisp & ")")
        comMapa.add(-2)
        for i in 0 ..< comIds.len:
          if not comPart[i]:
            listaAdicionar(hwndListCom, comNomes[i] & (if i < comPedido.len and comPedido[i]: t(" — pedido enviado", " — request sent", " — solicitud enviada")
                                                       else: t(" — disponível para entrar", " — open to join", " — puedes unirte")))
            comMapa.add i
      discard SendMessageW(hwndListCom, LB_SETCURSEL, min(max(linhaAntes, 0), comMapa.len - 1).WPARAM, 0)
    finally:
      discard SendMessageW(hwndListCom, WM_SETREDRAW, 1, 0)
      discard InvalidateRect(hwndListCom, nil, TRUE)
    let rotCom = if comIds.len == 0: t("Grupos da comunidade: nenhum além dos avisos", "Community groups: none besides announcements", "Grupos de la comunidad: ninguno aparte de los avisos")
            elif comIds.len == 1: t("Grupos da comunidade: 1 grupo", "Community groups: 1 group", "Grupos de la comunidad: 1 grupo")
            else: t("Grupos da comunidade: ", "Community groups: ", "Grupos de la comunidad: ") & $comIds.len & t(" grupos", " groups", " grupos")
    if getWinText(hwndLblCom) != rotCom: setWinText(hwndLblCom, rotCom)
  alternarCtrl(hwndLblCom, mostrar)
  alternarCtrl(hwndListCom, mostrar)
  if not mostrar and GetFocus() == hwndListCom:
    discard SetFocus(hwndListMsg)
  atualizarVisibilidadeComposicao()

proc focarListaCom() =
  if SendMessageW(hwndListCom, LB_GETCURSEL, 0, 0).int < 0:
    discard SendMessageW(hwndListCom, LB_SETCURSEL, 0, 0)
  discard SetFocus(hwndListCom)
