## LiteZapp — diálogo "Criar link de chamada" (botão da guia Ligações).
##
## De cima para baixo, e na ordem do Tab: tipo da chamada (Chamada de voz, já marcada, ou Chamada de vídeo: as setas
## trocam), "Exigir aprovação para entrar" (marcada), "Gerar link" e Fechar. Depois de gerar, no lugar de "Gerar
## link": o campo só de leitura com o link, "Copiar link" e "Entrar na chamada". Esc ou Fechar fecha.
##
## O link é criado na thread do WhatsApp (CMD_LINK_CHAMADA_CRIAR), já vai para o registro das ligações e volta em
## EV_LINK_CHAMADA (aoLinkChamada). Este módulo só mostra a tela: entrar na chamada é de quem chama.
import winim/lean
import std/strutils
import acessibilidade, winutil, dadoscontato, wppapi, linkwhatsapp, convites, i18n

template ROTULO_CRIAR_LINK*: string =
  t("Criar link de chamada", "Create call link", "Crear enlace de llamada")

type
  EscolhaLink* = object
    entrar*: bool       ## o usuário pediu "Entrar na chamada"
    link*: string       ## o link criado (vazio = nenhum)
    video*, aprovacao*: bool

const
  TIMER_LINK = 7404
  LARG = 460
  ALT = 330
  ALT_BOTAO = 32

var
  esperandoLink = false   ## só a resposta pedida por este diálogo é aceita
  respostaLink: tuple[chegou: bool, link, erro: string]

proc aoLinkChamada*(payload: string) =
  ## EV_LINK_CHAMADA: link oficial SEP_CAMPO erro (texto falado). Fora do diálogo, só fala o erro.
  let f = payload.split(SEP_CAMPO)
  let link = if f.len > 0: f[0] else: ""
  let erro = if f.len > 1: f[1] else: ""
  if esperandoLink:
    esperandoLink = false
    respostaLink = (true, link, erro)
  elif link.len == 0 and erro.len > 0: falar(erro)

proc mostrarCriarLinkChamada*(pai: HWND): EscolhaLink =
  let dlg = criarDialogoModal(pai, ROTULO_CRIAR_LINK, LARG, ALT)
  if dlg == 0: return
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let font = fontePadraoDialogo()
  let larg = rc.right.int - 24
  let meia = (larg - 12) div 2
  # Tipo: dois botões de opção (um só marcado). O quadro dá o nome do grupo ao leitor de tela.
  discard criarControleDlg(dlg, "BUTTON", t("Tipo de chamada", "Call type", "Tipo de llamada"), BS_GROUPBOX,
                           12, 8, larg, 56, 0, font)
  let voz = criarControleDlg(dlg, "BUTTON", t("Chamada de voz", "Voice call", "Llamada de voz"),
                             WS_TABSTOP or WS_GROUP or BS_RADIOBUTTON, 24, 30, meia - 12, 24, 0, font)
  let video = criarControleDlg(dlg, "BUTTON", t("Chamada de vídeo", "Video call", "Videollamada"),
                               BS_RADIOBUTTON, 24 + meia, 30, meia - 12, 24, 0, font)
  setChecked(voz, true)
  let aprov = mkCheck(dlg, t("Exigir aprovação para entrar", "Require approval to join", "Requerir aprobación para entrar"),
                      12, 74, larg, 24, 0, true, font)
  let gerar = criarControleDlg(dlg, "BUTTON", t("Gerar link", "Generate link", "Generar enlace"),
                               WS_TABSTOP or BS_DEFPUSHBUTTON, 12, 108, larg, ALT_BOTAO, 0, font)
  # Depois de gerar: o link (campo só de leitura, para ler, navegar e copiar) e as ações sobre ele.
  let rotuloLink = criarControleDlg(dlg, "STATIC", t("Link da chamada", "Call link", "Enlace de la llamada"), 0,
                                    12, 150, larg, 20, 0, font)
  let campo = criarControleDlg(dlg, "EDIT", "", WS_TABSTOP or (ES_READONLY or ES_AUTOHSCROLL).DWORD,
                               12, 172, larg, 24, 0, font, WS_EX_CLIENTEDGE)
  let copiar = criarControleDlg(dlg, "BUTTON", t("Copiar link", "Copy link", "Copiar enlace"), WS_TABSTOP or BS_PUSHBUTTON,
                                12, 206, meia, ALT_BOTAO, 0, font)
  let entrar = criarControleDlg(dlg, "BUTTON", t("Entrar na chamada", "Join call", "Entrar en la llamada"),
                                WS_TABSTOP or BS_PUSHBUTTON, 24 + meia, 206, meia, ALT_BOTAO, 0, font)
  let fechar = criarControleDlg(dlg, "BUTTON", t("Fechar", "Close", "Cerrar"), WS_TABSTOP or BS_PUSHBUTTON,
                                12, 250, larg, ALT_BOTAO, 0, font)
  for h in [rotuloLink, campo, copiar, entrar]: discard ShowWindow(h, SW_HIDE)
  var link = ""
  var linkVideo, linkAprovacao = false   ## como o link foi pedido (a janela já não existe ao devolver)
  var gerando = false
  esperandoLink = false
  respostaLink = (false, "", "")

  proc ehVideo(): bool = isChecked(video)

  proc ordem(): seq[HWND] =
    ## Tab: o botão de opção marcado (o grupo é uma parada só), a aprovação, depois o que estiver visível.
    result = @[(if ehVideo(): video else: voz), aprov]
    for h in [gerar, campo, copiar, entrar, fechar]:
      if IsWindowVisible(h) != 0 and IsWindowEnabled(h) != 0: result.add h

  proc falarFoco(h: HWND) =
    ## Sem leitor de tela, o controle que recebeu o foco é falado aqui (com leitor, ele mesmo lê).
    if leitorDeTelaAtivo(): return
    if h in [voz, video]:
      falar(getWinText(h) & t(", opção, marcada.", ", option, selected.", ", opción, marcada."))
    elif h == aprov:
      falar(getWinText(h) & (if isChecked(aprov): t(", marcada.", ", checked.", ", marcada.") else: t(", desmarcada.", ", unchecked.", ", desmarcada.")))
    elif h == campo: falar(t("Link da chamada: ", "Call link: ", "Enlace de la llamada: ") & link)
    else: falar(getWinText(h) & t(", botão.", ", button.", ", botón."))

  proc escolherTipo(comVideo: bool) =
    setChecked(voz, not comVideo)
    setChecked(video, comVideo)
    let h = if comVideo: video else: voz
    discard SetFocus(h)
    falarFoco(h)

  proc pedirLink() =
    if gerando or link.len > 0: return
    gerando = true
    linkVideo = ehVideo()
    linkAprovacao = isChecked(aprov)
    esperandoLink = true
    respostaLink = (false, "", "")
    for h in [voz, video, aprov, gerar]: discard EnableWindow(h, FALSE)
    discard SetFocus(fechar)
    falar(t("Gerando o link...", "Generating the link...", "Generando el enlace..."))
    enviarComando(CMD_LINK_CHAMADA_CRIAR, (if linkVideo: "1" else: "0") & SEP_CAMPO & (if linkAprovacao: "1" else: "0"))

  proc aoResposta() =
    if not respostaLink.chegou: return
    respostaLink.chegou = false
    gerando = false
    if respostaLink.link.len == 0:
      for h in [voz, video, aprov, gerar]: discard EnableWindow(h, TRUE)
      discard SetFocus(gerar)
      falar(if respostaLink.erro.len > 0: respostaLink.erro else: textoFalhaCriarLink(""))
      return
    link = respostaLink.link
    setWinText(campo, link)
    discard ShowWindow(gerar, SW_HIDE)
    for h in [rotuloLink, campo, copiar, entrar]: discard ShowWindow(h, SW_SHOW)
    darTeclas(dlg)
    discard SetFocus(campo)
    falar(t("Link criado e guardado na guia Ligações. ", "Link created and saved in the Calls tab. ", "Enlace creado y guardado en la pestaña Llamadas. ") &
          (if leitorDeTelaAtivo(): "" else: link), false)

  proc acionar(h: HWND): ResultadoTecla =
    if h == fechar: return rtFechar
    if h == gerar: pedirLink()
    elif h == copiar: copiarLink(dlg, link)
    elif h == entrar and link.len > 0:
      result = rtFechar
      return
    elif h == aprov:
      setChecked(aprov, not isChecked(aprov))
      falarFoco(aprov)
    elif h in [voz, video]: escolherTipo(h == video)
    rtConsumida

  var escolha = EscolhaLink()
  discard SetFocus(voz)
  falar(ROTULO_CRIAR_LINK & ". " & t("Tipo de chamada: ", "Call type: ", "Tipo de llamada: ") & getWinText(voz) &
        t(", opção, marcada.", ", option, selected.", ", opción, marcada."))
  discard SetTimer(dlg, TIMER_LINK, 300, nil)
  rodarModal(pai, dlg, ordem(), proc (m: MSG, foco: HWND): ResultadoTecla =
    if m.message == WM_TIMER and m.hwnd == dlg and m.wParam == TIMER_LINK:
      aoResposta()
      return rtConsumida
    if m.message == WM_CHAR and m.wParam in [VK_RETURN.WPARAM, VK_SPACE.WPARAM]: return rtConsumida
    if m.message == WM_LBUTTONUP and m.hwnd in [gerar, copiar, entrar, fechar, aprov, voz, video]:
      let r = acionar(m.hwnd)
      if r == rtFechar and m.hwnd == entrar: escolha.entrar = true
      return r
    if m.message != WM_KEYDOWN: return rtSeguir
    case m.wParam.int
    of VK_RETURN, VK_SPACE:
      if foco == campo: return rtSeguir
      if not teclaNova(m): return rtConsumida
      let r = acionar(foco)
      if r == rtFechar and foco == entrar: escolha.entrar = true
      return r
    of VK_TAB:                       # a ordem muda depois de gerar: calculada na hora
      let o = ordem()
      let i = o.find(foco) + (if GetKeyState(VK_SHIFT) < 0: -1 else: 1)
      if o.find(foco) >= 0 and i in 0 .. o.high:
        discard SetFocus(o[i])
        falarFoco(o[i])
      return rtConsumida
    of VK_UP, VK_DOWN, VK_LEFT, VK_RIGHT:
      if foco in [voz, video]:
        escolherTipo(foco == voz)    # só duas opções: qualquer seta troca
        return rtConsumida
      return rtSeguir
    else: return rtSeguir)
  esperandoLink = false
  escolha.link = link
  escolha.video = linkVideo
  escolha.aprovacao = linkAprovacao
  escolha
