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

proc textoBtnChave(): string =
  let motor = cfgAtual.transcricaoMotor
  t("Chave de API do ", "API key for ", "Clave de API de ") & nomeMotorCurto(motor) & ": " &
    (if temChaveIa(motor): t("salva", "saved", "guardada") else: t("não configurada", "not set", "sin configurar"))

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

proc nomesTranscreverSozinho*(): seq[string] =
  ## Caixa de combinação "Transcrever automaticamente", na ordem de AUTO_TRANSCRICAO.
  @[t("Desativado", "Off", "Desactivado"), t("Ativado", "On", "Activado")]

proc indiceTranscreverSozinho*(): int = indiceAutoTranscricao(cfgAtual.transcricaoAuto)

proc transcreverSozinhoPesado*(i: int): bool =
  i >= 0 and i <= AUTO_TRANSCRICAO.high and autoTranscricaoPesada(AUTO_TRANSCRICAO[i])

proc definirTranscreverSozinho*(i: int) =
  if i < 0 or i > AUTO_TRANSCRICAO.high or i == indiceTranscreverSozinho(): return
  cfgAtual.transcricaoAuto = AUTO_TRANSCRICAO[i]
  discard salvarConfigApp(cfgAtual)

proc transcricaoOnline*(): bool = motorOnline(cfgAtual.transcricaoMotor)

proc textoTranscricaoChave*(): string = textoBtnChave()

proc pedirChaveTranscricao*(pai: HWND) =
  discard pedirChaveDialogo(pai, cfgAtual.transcricaoMotor)

proc nomesMotorTranscricao*(): seq[string] =
  for item in MOTORES_TRANSCRICAO:
    var n = item.nome
    if motorOnline(item.codigo):
      n.add(if temChaveIa(item.codigo): t(", chave salva", ", key saved", ", clave guardada")
            else: t(", sem chave", ", no key", ", sin clave"))
    result.add n

proc indiceMotorTranscricao*(): int = indiceMotorPorCodigo(cfgAtual.transcricaoMotor)

proc definirMotorTranscricao*(i: int) =
  if i < 0 or i > MOTORES_TRANSCRICAO.high or i == indiceMotorTranscricao(): return
  cfgAtual.transcricaoMotor = MOTORES_TRANSCRICAO[i].codigo
  discard salvarConfigApp(cfgAtual)
  if motorOnline(cfgAtual.transcricaoMotor):
    cancelarDownloadEmAndamento()       # online não usa o modelo do computador
    liberarContextoTranscricao()

proc nomesQualidadeTranscricao*(): seq[string] =
  for i in 0 .. QUALIDADES_TRANSCRICAO.high: result.add nomeQualidadeComEstado(i)

proc indiceQualidadeTranscricao*(): int = indiceQualidadePorCodigo(cfgAtual.transcricaoQualidade)

proc definirQualidadeTranscricao*(i: int) =
  ## Só grava a escolha. O download fica para baixarModeloTranscricao, quando o foco sai da caixa:
  ## andar pela lista com as setas não pode começar um download a cada item.
  if i < 0 or i > QUALIDADES_TRANSCRICAO.high or i == indiceQualidadeTranscricao(): return
  cfgAtual.transcricaoQualidade = QUALIDADES_TRANSCRICAO[i].codigo
  discard salvarConfigApp(cfgAtual)
  liberarContextoTranscricao()          # a próxima transcrição já carrega o modelo escolhido
  sincronizarQualidadeComConfig()       # "Nenhuma" = sem modelo
  if i == 0: cancelarDownloadEmAndamento()

proc baixarModeloTranscricao*(): string =
  ## Começa o download do modelo escolhido, se faltar. Devolve o aviso para falar ("" = nada a dizer).
  if transcricaoOnline() or indiceQualidadeTranscricao() == 0: return ""
  traduzirAvisoModelo(garantirModeloTranscricao(hwndRaizCfg))

proc nomesIdiomaTranscricao*(): seq[string] =
  for item in IDIOMAS_TRANSCRICAO: result.add item.nome

proc indiceIdiomaTranscricao*(): int = indiceIdiomaPorCodigo(cfgAtual.transcricaoIdioma)

proc definirIdiomaTranscricao*(i: int) =
  if i < 0 or i > IDIOMAS_TRANSCRICAO.high or i == indiceIdiomaTranscricao(): return
  cfgAtual.transcricaoIdioma = IDIOMAS_TRANSCRICAO[i].codigo
  discard salvarConfigApp(cfgAtual)

proc desfazerTranscricao*() =
  ## Volta ligado/desligado, onde transcrever, qualidade e idioma ao que eram ao abrir. As chaves têm o próprio Salvar.
  let qualidadeMudou = cfgAtual.transcricaoQualidade != originalTrans.transcricaoQualidade
  let motorMudou = cfgAtual.transcricaoMotor != originalTrans.transcricaoMotor
  if not qualidadeMudou and not motorMudou and
     cfgAtual.transcricaoModo == originalTrans.transcricaoModo and
     cfgAtual.transcricaoIdioma == originalTrans.transcricaoIdioma and
     cfgAtual.transcricaoAuto == originalTrans.transcricaoAuto: return
  cfgAtual.transcricaoModo = originalTrans.transcricaoModo
  cfgAtual.transcricaoAuto = originalTrans.transcricaoAuto
  cfgAtual.transcricaoMotor = originalTrans.transcricaoMotor
  cfgAtual.transcricaoQualidade = originalTrans.transcricaoQualidade
  cfgAtual.transcricaoIdioma = originalTrans.transcricaoIdioma
  discard salvarConfigApp(cfgAtual)
  if qualidadeMudou:
    cancelarDownloadEmAndamento()       # o que já baixou fica guardado
    sincronizarQualidadeComConfig()
  if qualidadeMudou or motorMudou: liberarContextoTranscricao()
