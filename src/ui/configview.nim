## Escolhas da transcrição de mensagens de voz (onde transcrever, qualidade, chave, idioma).
## A tela fica na aba "Transcrições" das Configurações do aplicativo (ui/configuracoes.nim).
## Mantém a arquitetura de diálogos "#32770" nativos do LiteZapp (convmenu, msgacoes, msgmenu),
## garantindo ID único (HMENU), hInstance válido e estilo limpo (sem WS_GROUP/OWNERDRAW em caixas).
import winim/lean
import std/strutils
import acessibilidade, winutil, configregras, modelo_transcricao, transcricao, i18n, transcricao_online, dadoscontato, novostatus

const
  ID_CHAVE_EDIT       = 9541
  ID_CHAVE_SALVAR     = 9542
  ID_CHAVE_APAGAR     = 9543
  ID_CHAVE_CANCELAR   = 9544

  ID_IDIOMA_LISTA     = 9531
  ID_IDIOMA_OK        = 9532
  ID_IDIOMA_CANCELAR  = 9533

var
  janelaTopoCfg: HWND = 0
  hwndRaizCfg: HWND = 0
  cfgAtual: ConfigLiteZapp
  procDlgOriginal: LONG_PTR = 0

proc configDlgWndProc(hwnd: HWND, uMsg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  if uMsg == WM_CLOSE:
    discard SetWindowLongPtrW(hwnd, GWLP_USERDATA, 1)
    return 0
  CallWindowProcW(cast[WNDPROC](procDlgOriginal), hwnd, uMsg, wParam, lParam)

proc instalarFechamentoX(dlg: HWND) =
  discard SetWindowLongPtrW(dlg, GWLP_USERDATA, 0)
  let ant = SetWindowLongPtrW(dlg, GWLP_WNDPROC, cast[LONG_PTR](configDlgWndProc))
  if procDlgOriginal == 0: procDlgOriginal = ant

proc fechadoPeloX(dlg: HWND): bool {.inline.} =
  GetWindowLongPtrW(dlg, GWLP_USERDATA) != 0

proc configJanelaAberta*(): bool =
  janelaTopoCfg != 0 and IsWindow(janelaTopoCfg) != 0 and IsWindowVisible(janelaTopoCfg) != 0

proc focarConfig*() =
  let dlg = janelaTopoCfg
  if dlg == 0 or IsWindow(dlg) == 0 or IsWindowVisible(dlg) == 0: return
  if IsIconic(dlg) != 0: discard ShowWindow(dlg, SW_RESTORE)
  discard SetForegroundWindow(dlg)

proc escolherDaLista(pai: HWND, font: WPARAM, titulo: string, nomes: openArray[string],
                     idxIni: int, altura = 420): int =
  ## Lista modal com Confirmar/Cancelar (idioma, qualidade). Devolve o índice escolhido ou -1.
  result = -1
  let dlg = criarDialogoModal(pai, titulo, 400, altura)
  if dlg == 0: return
  instalarFechamentoX(dlg)
  let anterior = janelaTopoCfg
  janelaTopoCfg = dlg

  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  let lst = criarControleDlg(dlg, "LISTBOX", "",
    WS_TABSTOP or WS_VSCROLL or LBS_NOINTEGRALHEIGHT,
    12, 12, cw - 24, ch - 68, ID_IDIOMA_LISTA, font, WS_EX_CLIENTEDGE)
  for nome in nomes:
    listaAdicionar(lst, nome)

  let btnOk = criarControleDlg(dlg, "BUTTON", t("Confirmar", "Confirm", "Confirmar"),
    WS_TABSTOP or BS_DEFPUSHBUTTON, cw - 224, ch - 44, 100, 30, ID_IDIOMA_OK, font)
  let btnCancel = criarControleDlg(dlg, "BUTTON", t("Cancelar", "Cancel", "Cancelar"),
    WS_TABSTOP or BS_PUSHBUTTON, cw - 114, ch - 44, 100, 30, ID_IDIOMA_CANCELAR, font)

  discard SendMessageW(lst, LB_SETCURSEL, idxIni.WPARAM, 0)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(lst)
  if not leitorDeTelaAtivo():
    falar(titulo & ". " & nomes[idxIni])

  var confirmado = false
  var msg: MSG
  while IsWindow(dlg) != 0 and not fechadoPeloX(dlg) and GetMessage(msg.addr, 0, 0, 0) > 0:
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      if (msg.wParam == VK_ESCAPE and (msg.lParam and (1 shl 30)) == 0) or
         (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if (msg.lParam and (1 shl 30)) == 0:
        if msg.wParam == VK_RETURN:
          if foco == btnCancel: break
          confirmado = true
          break
        if msg.wParam == VK_SPACE and foco == btnOk:
          confirmado = true
          break
        if msg.wParam == VK_SPACE and foco == btnCancel:
          break
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnOk:
        confirmado = true
        break
      if msg.hwnd == btnCancel:
        break
    if msg.message == WM_LBUTTONDBLCLK and msg.hwnd == lst:
      confirmado = true
      break
    if IsDialogMessage(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and msg.wParam == VK_TAB and not leitorDeTelaAtivo():
        let nf = GetFocus()
        if nf == lst:
          let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
          if i >= 0 and i < nomes.len: falar(nomes[i])
        elif nf in [btnOk, btnCancel]:
          falar(getWinText(nf))
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)
    if fechadoPeloX(dlg): break
    if msg.message == WM_KEYDOWN and
       msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM] and
       foco == lst and not leitorDeTelaAtivo():
      let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
      if i >= 0 and i < nomes.len:
        falar(nomes[i])

  if confirmado:
    let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
    if i >= 0 and i < nomes.len: result = i

  janelaTopoCfg = anterior
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)

proc traduzirAvisoModelo(aviso: string): string =
  ## Os avisos do download vêm em português de modelo_transcricao.nim; aqui viram o idioma da tela.
  if aviso == AVISO_BAIXANDO:
    t("Os componentes da transcrição serão baixados em segundo plano. Logo estará pronto.",
      "Transcription components will be downloaded in the background. It will be ready soon.",
      "Los componentes de transcripción se descargarán en segundo plano. Pronto estará listo.")
  elif aviso == AVISO_JA_BAIXANDO:
    t("Os componentes da transcrição já estão sendo baixados em segundo plano. Logo estará pronto.",
      "Transcription components are already downloading in the background. It will be ready soon.",
      "Los componentes de transcripción ya se están descargando en segundo plano. Pronto estará listo.")
  elif aviso == AVISO_PRONTO or aviso.len == 0:
    t("Os componentes da transcrição já estão prontos.", "Transcription components are ready.",
      "Los componentes de transcripción están listos.")
  else:
    t("Não foi possível iniciar o download dos componentes da transcrição.",
      "Could not start downloading the transcription components.",
      "No se pudo iniciar la descarga de los componentes de transcripción.")

proc nomeQualidadeComEstado(i: int): string =
  ## "Média — leve, já baixado" para quem não vê a pasta de modelos.
  result = QUALIDADES_TRANSCRICAO[i].nome
  if i > 0:
    if modeloValido(i - 1): result.add t(", já baixado", ", already downloaded", ", ya descargado")
    else: result.add t(", precisa baixar", ", needs download", ", hay que descargar")

proc abrirIdiomaDialogo(pai: HWND, font: WPARAM) =
  var nomes: seq[string]
  for item in IDIOMAS_TRANSCRICAO: nomes.add item.nome
  let i = escolherDaLista(pai, font, t("Idioma da transcrição", "Transcription language", "Idioma de la transcripción"), nomes,
                          indiceIdiomaPorCodigo(cfgAtual.transcricaoIdioma))
  if i >= 0:
    cfgAtual.transcricaoIdioma = IDIOMAS_TRANSCRICAO[i].codigo
    discard salvarConfigApp(cfgAtual)

proc abrirQualidadeDialogo(pai, avisoDlg: HWND, font: WPARAM) =
  var nomes: seq[string]
  for i in 0 .. QUALIDADES_TRANSCRICAO.high: nomes.add nomeQualidadeComEstado(i)
  let atual = indiceQualidadePorCodigo(cfgAtual.transcricaoQualidade)
  let i = escolherDaLista(pai, font, t("Qualidade da transcrição no computador", "On-computer transcription quality",
                          "Calidad de la transcripción en el equipo"), nomes, atual, 200)
  if i < 0: return
  if i != atual:
    cfgAtual.transcricaoQualidade = QUALIDADES_TRANSCRICAO[i].codigo
    discard salvarConfigApp(cfgAtual)
    liberarContextoTranscricao()        # a próxima transcrição já carrega o modelo escolhido
  sincronizarQualidadeComConfig()       # "Nenhuma" = sem modelo
  if i == 0:
    cancelarDownloadEmAndamento()
    return
  # O download começa aqui, ao confirmar a qualidade (também ao confirmar de novo a mesma, se faltar o arquivo).
  let bruto = garantirModeloTranscricao(hwndRaizCfg)
  let aviso = traduzirAvisoModelo(bruto)
  if not leitorDeTelaAtivo(): falar(aviso, false)
  let icone = if bruto.len > 0 and bruto notin [AVISO_BAIXANDO, AVISO_JA_BAIXANDO, AVISO_PRONTO]: MB_ICONWARNING
              else: MB_ICONINFORMATION
  discard MessageBoxW(avisoDlg, aviso, t("Transcrições de mensagens de voz", "Voice message transcripts", "Transcripciones de mensajes de voz"), (MB_OK or icone).UINT)

proc pedirChaveDialogo(pai: HWND, motor: string): bool =
  ## Campo de senha (o leitor de telas não lê a chave), Salvar, Apagar chave e Cancelar.
  ## Devolve true se a chave mudou.
  let nome = nomeMotorCurto(motor)
  let titulo = t("Chave de API do ", "API key for ", "Clave de API de ") & nome
  let rotulo = t("Cole a chave de API do ", "Paste the API key for ", "Pega la clave de API de ") & nome &
    t(". Crie a sua em ", ". Create yours at ", ". Crea la tuya en ") & siteDaChave(motor) & "."
  let dlg = criarDialogoModal(pai, titulo, 520, 200)
  if dlg == 0: return false
  instalarFechamentoX(dlg)
  let anterior = janelaTopoCfg
  janelaTopoCfg = dlg
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let font = fontePadraoDialogo()
  discard criarControleDlg(dlg, "STATIC", rotulo, 0, 12, 10, cw - 24, 40, 0, font)
  let ed = criarControleDlg(dlg, "EDIT", "", WS_TABSTOP or (ES_AUTOHSCROLL or ES_PASSWORD).DWORD,
                            12, 56, cw - 24, 28, ID_CHAVE_EDIT, font, WS_EX_CLIENTEDGE)
  discard SendMessageW(ed, EM_LIMITTEXT, 400, 0)
  let larg = (cw - 48) div 3
  let btnSalvar = criarControleDlg(dlg, "BUTTON", t("Salvar", "Save", "Guardar"), WS_TABSTOP or BS_PUSHBUTTON,
                                   12, 100, larg, 34, ID_CHAVE_SALVAR, font)
  let btnApagar = criarControleDlg(dlg, "BUTTON", t("Apagar chave", "Delete key", "Borrar clave"), WS_TABSTOP or BS_PUSHBUTTON,
                                   24 + larg, 100, larg, 34, ID_CHAVE_APAGAR, font)
  let btnCancel = criarControleDlg(dlg, "BUTTON", t("Cancelar", "Cancel", "Cancelar"), WS_TABSTOP or BS_PUSHBUTTON,
                                   36 + 2 * larg, 100, larg, 34, ID_CHAVE_CANCELAR, font)
  discard SetFocus(ed)
  let temAntes = temChaveIa(motor)
  if not leitorDeTelaAtivo():
    falar(titulo & ". " & rotulo & (if temAntes: t(" Já existe uma chave salva.", " A key is already saved.", " Ya hay una clave guardada.") else: ""))

  var acao = 0                         # 0 cancelar, 1 salvar, 2 apagar
  var lido = ""
  proc fechar(a: int): ResultadoTecla =
    acao = a
    if a == 1: lido = getWinText(ed).strip()
    rtFechar
  rodarModal(pai, dlg, @[ed, btnSalvar, btnApagar, btnCancel], proc (m: MSG, foco: HWND): ResultadoTecla =
    if fechadoPeloX(dlg): return rtFechar
    if m.message == WM_CHAR and m.wParam == VK_RETURN.WPARAM: return rtConsumida
    if m.message == WM_KEYDOWN and (m.wParam == VK_RETURN or (m.wParam == VK_SPACE and foco != ed)):
      if not teclaNova(m): return rtConsumida
      if foco == btnCancel: return fechar(0)
      if foco == btnApagar: return fechar(2)
      return fechar(1)                 # Enter no campo ou em Salvar
    if m.message == WM_LBUTTONUP:
      if m.hwnd == btnSalvar: return fechar(1)
      if m.hwnd == btnApagar: return fechar(2)
      if m.hwnd == btnCancel: return fechar(0)
    rtSeguir)
  janelaTopoCfg = anterior

  case acao
  of 1:
    if lido.len == 0:
      falar(t("Nenhuma chave digitada. Nada mudou.", "No key typed. Nothing changed.", "No se escribió ninguna clave. Nada cambió."))
      return false
    if salvarChaveIa(motor, lido):
      falar(t("Chave salva.", "Key saved.", "Clave guardada."))
      return true
    falar(t("Não foi possível salvar a chave.", "Could not save the key.", "No se pudo guardar la clave."))
    false
  of 2:
    if not temAntes:
      falar(t("Não havia chave salva.", "There was no saved key.", "No había clave guardada."))
      return false
    discard salvarChaveIa(motor, "")
    falar(t("Chave apagada.", "Key deleted.", "Clave borrada."))
    true
  else:
    falar(t("Cancelado.", "Cancelled.", "Cancelado."))
    false

proc textoBtnIdioma(): string =
  t("Idioma da transcrição: ", "Transcription language: ", "Idioma de la transcripción: ") &
    nomeIdiomaPorCodigo(cfgAtual.transcricaoIdioma) &
    t(" — Idioma da maioria das mensagens que você recebe",
      " — Language of most messages you receive",
      " — Idioma de la mayoría de los mensajes que recibes")

proc textoBtnMotor(): string =
  t("Onde transcrever: ", "Where to transcribe: ", "Dónde transcribir: ") &
    MOTORES_TRANSCRICAO[indiceMotorPorCodigo(cfgAtual.transcricaoMotor)].nome

proc textoBtnQualidade(): string =
  t("Qualidade no computador: ", "On-computer quality: ", "Calidad en el equipo: ") &
    nomeQualidadeComEstado(indiceQualidadePorCodigo(cfgAtual.transcricaoQualidade))

proc textoBtnChave(): string =
  let motor = cfgAtual.transcricaoMotor
  t("Chave de API do ", "API key for ", "Clave de API de ") & nomeMotorCurto(motor) & ": " &
    (if temChaveIa(motor): t("salva", "saved", "guardada") else: t("não configurada", "not set", "sin configurar"))

proc abrirMotorDialogo(pai: HWND, font: WPARAM): bool =
  ## Devolve true se o motor mudou.
  var nomes: seq[string]
  for item in MOTORES_TRANSCRICAO:
    var n = item.nome
    if motorOnline(item.codigo):
      n.add(if temChaveIa(item.codigo): t(", chave salva", ", key saved", ", clave guardada")
            else: t(", sem chave", ", no key", ", sin clave"))
    nomes.add n
  let atual = indiceMotorPorCodigo(cfgAtual.transcricaoMotor)
  let i = escolherDaLista(pai, font, t("Onde transcrever", "Where to transcribe", "Dónde transcribir"), nomes, atual, 260)
  if i < 0 or i == atual: return false
  cfgAtual.transcricaoMotor = MOTORES_TRANSCRICAO[i].codigo
  discard salvarConfigApp(cfgAtual)
  if motorOnline(cfgAtual.transcricaoMotor):
    cancelarDownloadEmAndamento()       # online não usa o modelo do computador
    liberarContextoTranscricao()
  true


# ---- Usado pela aba "Transcrições" das Configurações do aplicativo (ui/configuracoes.nim) ----

var originalTrans: ConfigLiteZapp      ## como estava ao abrir, para o Cancelar e o Esc desfazerem

proc iniciarTranscricao*(raiz: HWND) =
  ## Lê o que está salvo e guarda uma cópia para o Cancelar. `raiz` é a janela principal (aviso do download).
  discard adotarModeloJaBaixado()
  cfgAtual = carregarConfigApp(forcarDisco = true)
  originalTrans = cfgAtual
  hwndRaizCfg = raiz

proc transcricaoLigada*(): bool = cfgAtual.transcricaoModo != mtNunca

proc definirTranscricaoLigada*(sim: bool) =
  ## Caixa marcada = transcrever quando pedir (manualmente); desmarcada = nunca.
  let novo = if sim: mtManualmente else: mtNunca
  if novo == cfgAtual.transcricaoModo: return
  cfgAtual.transcricaoModo = novo
  discard salvarConfigApp(cfgAtual)
  if novo == mtNunca:
    cancelarDownloadEmAndamento()
    liberarContextoTranscricao()

proc transcricaoOnline*(): bool = motorOnline(cfgAtual.transcricaoMotor)

proc textoTranscricaoMotor*(): string = textoBtnMotor()
proc textoTranscricaoQualidade*(): string = textoBtnQualidade()
proc textoTranscricaoChave*(): string = textoBtnChave()
proc textoTranscricaoIdioma*(): string = textoBtnIdioma()

proc escolherMotorTranscricao*(pai: HWND) =
  if abrirMotorDialogo(pai, fontePadraoDialogo()):
    # Online sem chave: já pergunta a chave, para não ficar uma escolha que não funciona.
    if motorOnline(cfgAtual.transcricaoMotor) and not temChaveIa(cfgAtual.transcricaoMotor):
      discard pedirChaveDialogo(pai, cfgAtual.transcricaoMotor)

proc escolherQualidadeTranscricao*(pai: HWND) =
  abrirQualidadeDialogo(pai, pai, fontePadraoDialogo())

proc pedirChaveTranscricao*(pai: HWND) =
  discard pedirChaveDialogo(pai, cfgAtual.transcricaoMotor)

proc escolherIdiomaTranscricao*(pai: HWND) =
  abrirIdiomaDialogo(pai, fontePadraoDialogo())

proc desfazerTranscricao*() =
  ## Volta ligado/desligado, onde transcrever, qualidade e idioma ao que eram ao abrir. As chaves têm o próprio Salvar.
  let qualidadeMudou = cfgAtual.transcricaoQualidade != originalTrans.transcricaoQualidade
  let motorMudou = cfgAtual.transcricaoMotor != originalTrans.transcricaoMotor
  if not qualidadeMudou and not motorMudou and
     cfgAtual.transcricaoModo == originalTrans.transcricaoModo and
     cfgAtual.transcricaoIdioma == originalTrans.transcricaoIdioma: return
  cfgAtual.transcricaoModo = originalTrans.transcricaoModo
  cfgAtual.transcricaoMotor = originalTrans.transcricaoMotor
  cfgAtual.transcricaoQualidade = originalTrans.transcricaoQualidade
  cfgAtual.transcricaoIdioma = originalTrans.transcricaoIdioma
  discard salvarConfigApp(cfgAtual)
  if qualidadeMudou:
    cancelarDownloadEmAndamento()       # o que já baixou fica guardado
    sincronizarQualidadeComConfig()
  if qualidadeMudou or motorMudou: liberarContextoTranscricao()
