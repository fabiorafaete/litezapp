## Janelas acessíveis de enquete: votar (opções, votos e quem votou) e criar uma nova.
## Segue o padrão dos diálogos "#32770" do LiteZapp (convmenu, configview): laço próprio + IsDialogMessage.
## Os dados chegam prontos do núcleo em EV_ENQUETE (JSON); um voto novo chega em EV_ENQUETE_VOTO (só o msgId).
import winim/lean
import std/[strutils, json, sets, tables]
import acessibilidade, winutil, wppapi, i18n, msgmenu

const
  ID_ENQ_LBL_PERGUNTA = 9601
  ID_ENQ_LISTA        = 9602
  ID_ENQ_BTN_QUEM     = 9603
  ID_ENQ_BTN_FECHAR   = 9604

  ID_NOVA_LBL_PERGUNTA = 9611
  ID_NOVA_EDIT_PERGUNTA = 9612
  ID_NOVA_CHK_VARIAS  = 9613
  ID_NOVA_BTN_ADD     = 9614
  ID_NOVA_BTN_ENVIAR  = 9615
  ID_NOVA_BTN_CANCEL  = 9616
  ID_NOVA_LBL_OPCAO   = 9620   ## + índice (até 12)
  ID_NOVA_EDIT_OPCAO  = 9640   ## + índice (até 12)

  MAX_OPCOES = 12

type
  OpcaoEnq = object
    id: int
    nome: string

  VotoEnq = object
    de, nome: string
    opcoes: seq[int]
    eu: bool

  DadosEnq = object
    msgId, pergunta: string
    maximo: int                 ## 1 = uma resposta; 0 = várias sem limite; 2 ou mais = até N
    opcoes: seq[OpcaoEnq]
    votos: seq[VotoEnq]

var
  dlgEnq: HWND = 0
  lstEnq, lblEnq: HWND = 0
  dadosEnq: DadosEnq
  pendenteMsgId = ""            ## pedido de abrir feito, esperando o EV_ENQUETE
  aguardandoMeuVoto = false     ## o próximo EV_ENQUETE confirma (em voz) o voto que acabei de mandar

proc lerDados(s: string): DadosEnq =
  try:
    let j = parseJson(s)
    result.msgId = j{"msgId"}.getStr
    result.pergunta = j{"pergunta"}.getStr
    result.maximo = j{"maximo"}.getInt(0)
    for o in j{"opcoes"}.getElems:
      result.opcoes.add OpcaoEnq(id: o{"id"}.getInt(-1), nome: o{"nome"}.getStr)
    for v in j{"votos"}.getElems:
      var vt = VotoEnq(de: v{"de"}.getStr, nome: v{"nome"}.getStr, eu: v{"eu"}.getBool)
      for x in v{"opcoes"}.getElems: vt.opcoes.add x.getInt(-1)
      result.votos.add vt
  except CatchableError:
    result = DadosEnq()

proc nomeOpcao(d: DadosEnq, id: int): string =
  for o in d.opcoes:
    if o.id == id: return o.nome
  t("opção ", "option ", "opción ") & $(id + 1)

proc nomesOpcoes(d: DadosEnq, ids: seq[int]): string =
  var partes: seq[string]
  for i in ids: partes.add nomeOpcao(d, i)
  partes.join(t(" e ", " and ", " y "))

proc meuVoto(d: DadosEnq): seq[int] =
  for v in d.votos:
    if v.eu: return v.opcoes

proc textoOpcao(d: DadosEnq, o: OpcaoEnq): string =
  ## "Sábado, 3 votos, 60 por cento, seu voto" — a porcentagem é sobre quem votou, como no WhatsApp.
  var n = 0
  for v in d.votos:
    if o.id in v.opcoes: inc n
  let pct = if d.votos.len > 0: (n * 100 + d.votos.len div 2) div d.votos.len else: 0
  result = o.nome & ", " & $n & (if n == 1: t(" voto", " vote", " voto") else: t(" votos", " votes", " votos")) &
           ", " & $pct & t(" por cento", " percent", " por ciento")
  if o.id in meuVoto(d): result.add t(", seu voto", ", your vote", ", tu voto")

proc textoCabecalho(d: DadosEnq): string =
  let pessoas = d.votos.len
  d.pergunta & ". " & (if d.maximo == 1: t("Escolha uma opção.", "Choose one option.", "Elige una opción.")
                       else: t("Pode escolher várias opções.", "You can choose several options.", "Puedes elegir varias opciones.")) & " " &
    (if pessoas == 0: t("Ninguém votou ainda.", "No one has voted yet.", "Nadie ha votado todavía.")
     elif pessoas == 1: t("1 pessoa votou.", "1 person voted.", "1 persona votó.")
     else: $pessoas & t(" pessoas votaram.", " people voted.", " personas votaron."))

proc textoQuemVotou(d: DadosEnq): string =
  if d.votos.len == 0: return t("Ninguém votou ainda.", "No one has voted yet.", "Nadie ha votado todavía.")
  var linhas: seq[string]
  for o in d.opcoes:
    var nomes: seq[string]
    for v in d.votos:
      if o.id in v.opcoes: nomes.add(if v.eu: t("Você", "You", "Tú") else: v.nome)
    linhas.add o.nome & ": " & (if nomes.len == 0: t("ninguém", "no one", "nadie") else: nomes.join(", ")) & "."
  linhas.join("\r\n")

proc preencherLista() =
  if lstEnq == 0: return
  let sel = max(0, SendMessageW(lstEnq, LB_GETCURSEL, 0, 0).int)
  discard SendMessageW(lstEnq, WM_SETREDRAW, 0, 0)
  discard SendMessageW(lstEnq, LB_RESETCONTENT, 0, 0)
  for o in dadosEnq.opcoes: listaAdicionar(lstEnq, textoOpcao(dadosEnq, o))
  discard SendMessageW(lstEnq, LB_SETCURSEL, min(sel, max(0, dadosEnq.opcoes.len - 1)).WPARAM, 0)
  discard SendMessageW(lstEnq, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(lstEnq, nil, TRUE)
  let cabecalho = textoCabecalho(dadosEnq)
  if getWinText(lblEnq) != comQuebras(cabecalho): setWinText(lblEnq, comQuebras(cabecalho))   # quem está lendo não perde o lugar

proc anunciarMudancas(antes, depois: DadosEnq) =
  ## Fala o que mudou: o meu voto (quando acabei de votar) e os votos que outras pessoas deram agora.
  var mapaAntes = initTable[string, seq[int]]()
  for v in antes.votos: mapaAntes[v.de] = v.opcoes
  var vistos = initHashSet[string]()
  for v in depois.votos:
    vistos.incl v.de
    let velho = mapaAntes.getOrDefault(v.de)
    if velho == v.opcoes: continue
    if v.eu:
      if aguardandoMeuVoto: falar(t("Voto em ", "Vote for ", "Voto por ") & nomesOpcoes(depois, v.opcoes) &
                                  t(" enviado.", " sent.", " enviado."), false)
    else:
      falar(v.nome & t(" votou em ", " voted for ", " votó por ") & nomesOpcoes(depois, v.opcoes) & ".", false)
  for v in antes.votos:
    if v.de notin vistos:
      if v.eu:
        if aguardandoMeuVoto: falar(t("Voto removido.", "Vote removed.", "Voto quitado."), false)
      else: falar(v.nome & t(" retirou o voto.", " removed their vote.", " quitó su voto."), false)
  aguardandoMeuVoto = false

proc votarNaSelecionada() =
  let i = SendMessageW(lstEnq, LB_GETCURSEL, 0, 0).int
  if i < 0 or i >= dadosEnq.opcoes.len: return
  let alvo = dadosEnq.opcoes[i].id
  var sel = meuVoto(dadosEnq)
  if alvo in sel:
    sel.delete(sel.find(alvo))
  elif dadosEnq.maximo == 1:
    sel = @[alvo]
  elif dadosEnq.maximo > 1 and sel.len >= dadosEnq.maximo:
    falar(t("Esta enquete permite até ", "This poll allows up to ", "Esta encuesta permite hasta ") & $dadosEnq.maximo &
          t(" respostas. Desmarque uma antes.", " answers. Unselect one first.", " respuestas. Desmarca una antes."))
    return
  else:
    sel.add alvo
  var ids: seq[string]
  for x in sel: ids.add $x
  aguardandoMeuVoto = true
  enviarComando(CMD_ENQUETE_VOTAR, dadosEnq.msgId & SEP_CAMPO & ids.join(","))
  falar(t("Enviando voto.", "Sending vote.", "Enviando voto."), false)

proc janelaEnqueteAberta*(): bool = dlgEnq != 0 and IsWindow(dlgEnq) != 0

proc abrirEnquete*(msgId: string, chatId = "") =
  ## Pede os dados ao WPP; a janela abre quando chegar o EV_ENQUETE (receberEnquete).
  if msgId.len == 0: return
  if janelaEnqueteAberta() and dadosEnq.msgId == msgId:
    discard SetForegroundWindow(dlgEnq)
    return
  pendenteMsgId = msgId
  enviarComando(CMD_ENQUETE_INFO, msgId & (if chatId.len > 0: SEP_CAMPO & chatId else: ""))
  falar(t("Abrindo enquete.", "Opening poll.", "Abriendo encuesta."))

proc votoNaEnquete*(msgId: string) =
  ## Chegou um voto. Só a enquete aberta na janela é atualizada (sem barulho nas outras conversas).
  if janelaEnqueteAberta() and dadosEnq.msgId == msgId:
    enviarComando(CMD_ENQUETE_INFO, msgId)

proc mostrarJanela(pai: HWND) =
  let font = fontePadraoDialogo()
  let dlg = criarDialogoModal(pai, t("Enquete", "Poll", "Encuesta"), 560, 420)
  if dlg == 0: return
  dlgEnq = dlg
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  lblEnq = criarCampoLeitura(dlg, t("Pergunta", "Question", "Pregunta"), textoCabecalho(dadosEnq), 12, 6, cw - 24, 58,
                             font, variasLinhas = true).campo
  discard criarControleDlg(dlg, "STATIC", t("Opções da enquete", "Poll options", "Opciones de la encuesta"), SS_LEFT,
    12, 92, cw - 24, 18, ID_ENQ_LBL_PERGUNTA, font)
  lstEnq = criarControleDlg(dlg, "LISTBOX", "",
    WS_TABSTOP or WS_VSCROLL or LBS_NOINTEGRALHEIGHT or LBS_NOTIFY,
    12, 112, cw - 24, ch - 172, ID_ENQ_LISTA, font, WS_EX_CLIENTEDGE)
  let btnQuem = criarControleDlg(dlg, "BUTTON", t("Ver quem votou", "See who voted", "Ver quién votó"),
    WS_TABSTOP or BS_PUSHBUTTON, 12, ch - 48, 160, 34, ID_ENQ_BTN_QUEM, font)
  let btnFechar = criarControleDlg(dlg, "BUTTON", t("Fechar", "Close", "Cerrar"),
    WS_TABSTOP or BS_PUSHBUTTON, cw - 132, ch - 48, 120, 34, ID_ENQ_BTN_FECHAR, font)
  let ordem = [lblEnq, lstEnq, btnQuem, btnFechar]
  preencherLista()

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(lstEnq)
  falar(t("Enquete. ", "Poll. ", "Encuesta. ") & textoCabecalho(dadosEnq) &
        t(" Setas passam pelas opções, Espaço ou Enter vota ou retira o voto.",
          " Arrows move through the options, Space or Enter votes or removes the vote.",
          " Las flechas recorren las opciones, Espacio o Intro vota o quita el voto."), false)

  proc mostrarQuem() =
    mostrarTextoMensagem(dlg, t("Quem votou", "Who voted", "Quién votó"), textoQuemVotou(dadosEnq), enterFecha = true)
    discard SetFocus(btnQuem)

  var msg: MSG
  darTeclas(dlg)
  while IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    traduzirTeclaAcesso(dlg, msg)
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      let repeticao = (msg.lParam and (1 shl 30)) != 0
      if (msg.wParam == VK_ESCAPE and not repeticao) or
         (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if msg.wParam == VK_TAB and foco in ordem:
        # Tab feito aqui: o campo de várias linhas fica com o Tab para si.
        let nf = ordem[(ordem.find(foco) + (if GetKeyState(VK_SHIFT) < 0: ordem.high else: 1)) mod ordem.len]
        discard SetFocus(nf)
        if nf == lstEnq:
          if not leitorDeTelaAtivo(): falar(listaTexto(lstEnq, max(0, SendMessageW(lstEnq, LB_GETCURSEL, 0, 0).int)))
        elif not leitorDeTelaAtivo(): falar(getWinText(nf))
        continue
      if foco == lstEnq and msg.wParam in [VK_SPACE.WPARAM, VK_RETURN.WPARAM]:
        if not repeticao: votarNaSelecionada()
        continue
      if msg.wParam in [VK_SPACE.WPARAM, VK_RETURN.WPARAM]:
        if foco == btnFechar:
          if not repeticao: break
          continue
        if foco == btnQuem:
          if not repeticao: mostrarQuem()
          continue
    if msg.message == WM_CHAR and foco == lstEnq and msg.wParam == VK_SPACE.WPARAM:
      continue
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnFechar: break
      if msg.hwnd == btnQuem:
        mostrarQuem()
        continue
    if msg.message == WM_LBUTTONDBLCLK and msg.hwnd == lstEnq:
      votarNaSelecionada()
      continue
    if msg.message == WM_SYSCOMMAND and msg.wParam == SC_CLOSE: break
    if IsDialogMessage(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and foco == lstEnq and not leitorDeTelaAtivo() and
           msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM]:
        let i = SendMessageW(lstEnq, LB_GETCURSEL, 0, 0).int
        if i >= 0: falar(listaTexto(lstEnq, i))
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)

  dlgEnq = 0
  lstEnq = 0
  lblEnq = 0
  aguardandoMeuVoto = false
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)

proc receberEnquete*(pai: HWND, json: string) =
  ## EV_ENQUETE: atualiza a janela aberta (falando o que mudou) ou abre a janela que foi pedida.
  let d = lerDados(json)
  if d.msgId.len == 0: return
  if janelaEnqueteAberta() and d.msgId == dadosEnq.msgId:
    let antes = dadosEnq
    dadosEnq = d
    preencherLista()
    anunciarMudancas(antes, d)
    return
  if d.msgId != pendenteMsgId: return
  pendenteMsgId = ""
  if janelaEnqueteAberta(): return
  dadosEnq = d
  mostrarJanela(pai)

proc criarEnquete*(pai: HWND, chatId: string, grupo: bool, nomeConversa: string) =
  ## Pergunta, opções (começa com 2; "Adicionar opção" até 12) e "Permitir mais de uma resposta".
  if chatId.len == 0: return
  let font = fontePadraoDialogo()
  let dlg = criarDialogoModal(pai, t("Criar enquete em ", "Create poll in ", "Crear encuesta en ") & nomeConversa, 560, 640)
  if dlg == 0: return
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  discard criarControleDlg(dlg, "STATIC", t("Pergunta", "Question", "Pregunta"), SS_LEFT, 12, 10, cw - 24, 20, ID_NOVA_LBL_PERGUNTA, font)
  let edtPergunta = criarControleDlg(dlg, "EDIT", "", WS_TABSTOP or ES_AUTOHSCROLL,
    12, 32, cw - 24, 28, ID_NOVA_EDIT_PERGUNTA, font, WS_EX_CLIENTEDGE)
  var lblOp, edtOp: array[MAX_OPCOES, HWND]
  for i in 0 ..< MAX_OPCOES:
    let y = 72 + i * 34
    lblOp[i] = criarControleDlg(dlg, "STATIC", t("Opção ", "Option ", "Opción ") & $(i + 1), SS_LEFT, 12, y + 4, 80, 22,
                                ID_NOVA_LBL_OPCAO + i, font)
    edtOp[i] = criarControleDlg(dlg, "EDIT", "", WS_TABSTOP or ES_AUTOHSCROLL, 96, y, cw - 108, 28,
                                ID_NOVA_EDIT_OPCAO + i, font, WS_EX_CLIENTEDGE)
  var visiveis = 2
  for i in visiveis ..< MAX_OPCOES:
    discard ShowWindow(lblOp[i], SW_HIDE)
    discard ShowWindow(edtOp[i], SW_HIDE)
  let btnAdd = criarControleDlg(dlg, "BUTTON", t("Adicionar opção", "Add option", "Añadir opción"), WS_TABSTOP or BS_PUSHBUTTON,
    12, ch - 92, 170, 32, ID_NOVA_BTN_ADD, font)
  let chkVarias = mkCheck(dlg, t("Permitir mais de uma resposta", "Allow more than one answer", "Permitir más de una respuesta"), 196, ch - 90, cw - 208, 28,
    ID_NOVA_CHK_VARIAS, false, font)
  let btnEnviar = criarControleDlg(dlg, "BUTTON", t("Enviar", "Send", "Enviar"), WS_TABSTOP or BS_PUSHBUTTON,
    cw - 244, ch - 46, 110, 34, ID_NOVA_BTN_ENVIAR, font)
  let btnCancel = criarControleDlg(dlg, "BUTTON", t("Cancelar", "Cancel", "Cancelar"), WS_TABSTOP or BS_PUSHBUTTON,
    cw - 122, ch - 46, 110, 34, ID_NOVA_BTN_CANCEL, font)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(edtPergunta)
  falar(t("Criar enquete. Digite a pergunta, depois Tab para as opções. Enter envia, Esc cancela.",
          "Create poll. Type the question, then Tab to the options. Enter sends, Esc cancels.",
          "Crear encuesta. Escribe la pregunta, luego Tab para las opciones. Intro envía, Esc cancela."), false)

  proc adicionarOpcao() =
    if visiveis >= MAX_OPCOES:
      falar(t("O WhatsApp aceita no máximo ", "WhatsApp accepts at most ", "WhatsApp acepta como máximo ") & $MAX_OPCOES &
            t(" opções.", " options.", " opciones."))
      return
    discard ShowWindow(lblOp[visiveis], SW_SHOW)
    discard ShowWindow(edtOp[visiveis], SW_SHOW)
    darTeclas(dlg)
    discard SetFocus(edtOp[visiveis])
    inc visiveis
    falar(t("Opção ", "Option ", "Opción ") & $visiveis, false)

  proc tentarEnviar(): bool =
    ## true = enviado (fecha). Falta algo: fala o que é e põe o foco no campo.
    let pergunta = getWinText(edtPergunta).strip()
    if pergunta.len == 0:
      falar(t("Digite a pergunta da enquete.", "Type the poll question.", "Escribe la pregunta de la encuesta."))
      discard SetFocus(edtPergunta)
      return false
    var opcoes: seq[string]
    var vazia: HWND = 0
    for i in 0 ..< visiveis:
      let txt = getWinText(edtOp[i]).strip().replace($SEP_CAMPO, " ").replace($SEP_REG, " ")
      if txt.len > 0: opcoes.add txt
      elif vazia == 0: vazia = edtOp[i]
    if opcoes.len < 2:
      falar(t("A enquete precisa de pelo menos duas opções.", "The poll needs at least two options.", "La encuesta necesita al menos dos opciones."))
      discard SetFocus(if vazia != 0: vazia else: edtOp[0])
      return false
    let p = chatId & SEP_CAMPO & (if grupo: "1" else: "0") & SEP_CAMPO &
            (if isChecked(chkVarias): "1" else: "0") & SEP_CAMPO &
            pergunta.replace($SEP_CAMPO, " ") & SEP_CAMPO & opcoes.join($SEP_REG)
    enviarComando(CMD_ENQUETE_CRIAR, p)
    falar(t("Enviando enquete.", "Sending poll.", "Enviando encuesta."), false)
    true

  var msg: MSG
  darTeclas(dlg)
  while IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    traduzirTeclaAcesso(dlg, msg)
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      let repeticao = (msg.lParam and (1 shl 30)) != 0
      if (msg.wParam == VK_ESCAPE and not repeticao) or
         (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if msg.wParam == VK_RETURN or (msg.wParam == VK_SPACE and foco in [btnAdd, btnEnviar, btnCancel]):
        if repeticao: continue
        if foco == btnCancel: break
        if foco == btnAdd:
          adicionarOpcao()
          continue
        if msg.wParam == VK_RETURN or foco == btnEnviar:
          if tentarEnviar(): break
          continue
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnCancel: break
      if msg.hwnd == btnAdd:
        adicionarOpcao()
        continue
      if msg.hwnd == btnEnviar:
        if tentarEnviar(): break
        continue
    if msg.message == WM_SYSCOMMAND and msg.wParam == SC_CLOSE: break
    if IsDialogMessage(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and msg.wParam == VK_TAB and not leitorDeTelaAtivo():
        let nf = GetFocus()
        if nf == edtPergunta: falar(t("Pergunta", "Question", "Pregunta"))
        elif nf == chkVarias: falar(getWinText(nf) & (if isChecked(nf): t(", marcado", ", checked", ", marcado")
                                                       else: t(", desmarcado", ", not checked", ", desmarcado")))
        elif nf in [btnAdd, btnEnviar, btnCancel]: falar(getWinText(nf))
        else:
          for i in 0 ..< visiveis:
            if nf == edtOp[i]: falar(t("Opção ", "Option ", "Opción ") & $(i + 1))
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)

  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)
