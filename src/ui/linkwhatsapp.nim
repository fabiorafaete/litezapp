## LiteZapp — tela de um link do WhatsApp aberto numa mensagem: convite de grupo, link de chamada ou canal.
##
## Como no WhatsApp, o link não vai para o navegador: a tela mostra do que se trata e o botão para entrar.
## De cima para baixo, e na ordem do Tab: botão principal (Entrar no grupo, Pedir para entrar, Abrir conversa,
## Entrar na chamada, Seguir canal ou Abrir canal; recebe o foco quando os dados chegam), Copiar link, a lista
## "Detalhes" (uma informação por linha, lida com as setas) e Fechar. Esc ou Fechar fecha.
##
## Os dados vêm da thread do WhatsApp (CMD_LINK_WHATSAPP -> EV_LINK_WHATSAPP, aoLinkWhatsApp). Só mostra: a ação
## escolhida é feita por quem chama (chatview).
import winim/lean
import std/strutils
import acessibilidade, winutil, dadoscontato, msgacoes, wppapi, linkswhatsapp, convites, i18n

type
  EscolhaLinkWhatsApp* = object
    acao*: AcaoConvite
    escolheu*: bool        ## false = fechou sem acionar o botão principal
    link*: LinkWhatsApp
    grupo*: PreviaGrupo
    chamada*: PreviaChamada
    canal*: PreviaCanal

const
  TIMER_PREVIA = 7405
  LARG = 520
  ALT_LISTA = 150
  ALT_BOTAO = 32

var
  urlEsperada = ""   ## só a resposta pedida por esta tela é aceita
  resposta: tuple[chegou: bool, erro, campos: string]

proc aoLinkWhatsApp*(payload: string) =
  ## EV_LINK_WHATSAPP: link SEP_GRUPO erro SEP_GRUPO campos.
  let f = payload.split(SEP_GRUPO)
  if f.len < 3 or urlEsperada.len == 0 or f[0] != urlEsperada: return
  resposta = (true, f[1], f[2])

proc copiarLink*(pai: HWND, link: string) =
  ## "Copiar link": esta tela, o diálogo "Criar link de chamada" e o menu da aba Ligações.
  if link.len == 0: return
  if paraAreaDeTransferencia(pai, link): falar(t("Link copiado", "Link copied", "Enlace copiado"))
  else: falar(t("Não foi possível copiar o link.", "Couldn't copy the link.", "No se pudo copiar el enlace."))

proc tituloDoLink(tipo: TipoLinkWhatsApp): string =
  case tipo
  of lwGrupo: t("Convite para grupo", "Group invite", "Invitación a grupo")
  of lwChamada: t("Link de chamada", "Call link", "Enlace de llamada")
  of lwCanal: t("Canal do WhatsApp", "WhatsApp channel", "Canal de WhatsApp")
  of lwNenhum: ""

proc mostrarLinkWhatsApp*(pai: HWND, link: LinkWhatsApp, nomeDe: proc (id, pn: string): string,
                          participaDoGrupo: proc (jid: string): bool): EscolhaLinkWhatsApp =
  ## `nomeDe` dá o nome de quem criou (contato salvo ou número); `participaDoGrupo` diz se o grupo já está na lista.
  result.link = link
  if link.tipo == lwNenhum: return
  let titulo = tituloDoLink(link.tipo)
  let dlg = criarDialogoModal(pai, titulo, LARG, ALT_LISTA + 150)
  if dlg == 0: return
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let font = fontePadraoDialogo()
  let larg = rc.right.int - 24
  let meia = (larg - 12) div 2
  let principal = criarControleDlg(dlg, "BUTTON", t("Carregando...", "Loading...", "Cargando..."),
                                   WS_TABSTOP or BS_DEFPUSHBUTTON, 12, 12, meia, ALT_BOTAO, 0, font)
  let copiar = criarControleDlg(dlg, "BUTTON", t("Copiar link", "Copy link", "Copiar enlace"), WS_TABSTOP or BS_PUSHBUTTON,
                                24 + meia, 12, meia, ALT_BOTAO, 0, font)
  # O rótulo vem logo antes da lista: é o nome que o leitor de tela dá a ela.
  let nomeLista = t("Detalhes", "Details", "Detalles")
  discard criarControleDlg(dlg, "STATIC", nomeLista, 0, 12, 56, larg, 20, 0, font)
  let lista = criarControleDlg(dlg, "LISTBOX", nomeLista, WS_TABSTOP or WS_VSCROLL or LBS_NOINTEGRALHEIGHT or LBS_NOTIFY,
                               12, 78, larg, ALT_LISTA, 0, font, WS_EX_CLIENTEDGE)
  let fechar = criarControleDlg(dlg, "BUTTON", t("Fechar", "Close", "Cerrar"), WS_TABSTOP or BS_PUSHBUTTON,
                                12, 90 + ALT_LISTA, larg, ALT_BOTAO, 0, font)
  discard EnableWindow(principal, FALSE)
  listaAdicionar(lista, t("Buscando os dados do link...", "Fetching the link details...", "Buscando los datos del enlace..."))
  discard SendMessageW(lista, LB_SETCURSEL, 0, 0)
  var linhas: seq[string]
  var temAcao = false
  var escolha = result

  proc ordem(): seq[HWND] =
    if temAcao: result.add principal
    result.add [copiar, lista, fechar]

  proc falarFoco(h: HWND) =
    ## Sem leitor de tela, o controle que recebeu o foco é falado aqui (com leitor, ele mesmo lê).
    if leitorDeTelaAtivo(): return
    if h == lista: falar(nomeLista & ". " & listaTexto(lista, max(0, SendMessageW(lista, LB_GETCURSEL, 0, 0).int)))
    else: falar(getWinText(h) & t(", botão.", ", button.", ", botón."))

  proc mostrarLinhas(novas: seq[string]) =
    linhas = novas
    discard SendMessageW(lista, LB_RESETCONTENT, 0, 0)
    for l in linhas: listaAdicionar(lista, l)
    discard SendMessageW(lista, LB_SETCURSEL, 0, 0)

  proc aoResposta() =
    if not resposta.chegou: return
    resposta.chegou = false
    urlEsperada = ""
    if resposta.erro.len > 0:
      let texto = textoFalhaLinkWhatsApp(link.tipo, resposta.erro)   # a mesma frase do WhatsApp oficial
      mostrarLinhas(@[texto])
      discard ShowWindow(principal, SW_HIDE)
      discard SetFocus(lista)
      falar(texto)
      return
    var comunidade = false
    case link.tipo
    of lwGrupo:
      let g = lerPreviaGrupo(resposta.campos)
      let participa = g.jid.len > 0 and participaDoGrupo(g.jid)
      escolha.grupo = g
      escolha.acao = acaoDoGrupo(g, participa)
      comunidade = g.comunidade
      if g.nome.len > 0: setWinText(dlg, g.nome)   # como no WhatsApp, a tela tem o nome do grupo
      mostrarLinhas(linhasPreviaGrupo(g, nomeDe(g.dono, g.donoPn), participa))
    of lwChamada:
      let c = lerPreviaChamada(resposta.campos)
      escolha.chamada = c
      escolha.acao = acvEntrarChamada
      mostrarLinhas(linhasPreviaChamada(c, nomeDe(c.criador, c.criadorPn)))
    of lwCanal:
      let c = lerPreviaCanal(resposta.campos)
      escolha.canal = c
      escolha.acao = if c.seguindo: acvAbrirCanal else: acvSeguirCanal
      mostrarLinhas(linhasPreviaCanal(c))
    of lwNenhum: return
    temAcao = true
    setWinText(principal, rotuloAcao(escolha.acao, comunidade))
    discard EnableWindow(principal, TRUE)
    discard SetFocus(principal)
    # Os detalhes primeiro, depois o botão: quem usa leitor de tela ouve tudo sem precisar andar pela lista.
    falar(linhas.join(" ") & " " & getWinText(principal) & t(", botão.", ", button.", ", botón."))

  proc acionar(h: HWND): ResultadoTecla =
    if h == fechar: return rtFechar
    if h == copiar:
      copiarLink(dlg, link.url)
      return rtConsumida
    if h == principal and temAcao:
      escolha.escolheu = true
      return rtFechar
    rtConsumida

  urlEsperada = link.url
  resposta = (false, "", "")
  enviarComando(CMD_LINK_WHATSAPP, link.url)
  discard SetFocus(copiar)
  falar(titulo & ". " & t("Buscando os dados do link.", "Fetching the link details.", "Buscando los datos del enlace."))
  discard SetTimer(dlg, TIMER_PREVIA, 200, nil)
  rodarModal(pai, dlg, ordem(), proc (m: MSG, foco: HWND): ResultadoTecla =
    if m.message == WM_TIMER and m.hwnd == dlg and m.wParam == TIMER_PREVIA:
      aoResposta()
      return rtConsumida
    if m.message == WM_CHAR and m.wParam in [VK_RETURN.WPARAM, VK_SPACE.WPARAM]: return rtConsumida
    if m.message == WM_LBUTTONUP and m.hwnd in [principal, copiar, fechar]: return acionar(m.hwnd)
    if m.message != WM_KEYDOWN: return rtSeguir
    case m.wParam.int
    of VK_RETURN, VK_SPACE:
      if foco == lista: return rtConsumida
      if not teclaNova(m): return rtConsumida
      return acionar(foco)
    of VK_TAB:                       # o botão principal entra na ordem quando os dados chegam
      let o = ordem()
      let atual = o.find(foco)
      let i = atual + (if GetKeyState(VK_SHIFT) < 0: -1 else: 1)
      if atual >= 0 and i in 0 .. o.high:
        discard SetFocus(o[i])
        falarFoco(o[i])
      return rtConsumida
    else: return rtSeguir)
  urlEsperada = ""
  escolha
