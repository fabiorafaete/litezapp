## Janela "Áudio com modificador de voz" (botão Anexar): escolhe o efeito, grava, ouve e envia.
## A gravação fica guardada crua: dá para trocar de efeito e ouvir de novo sem gravar outra vez.
## Efeitos em utils/efeitosvoz.nim; gravação/Opus/reprodução em utils/audio.nim. Quem envia é o chatview.
import winim/lean
import std/[os, times]
import acessibilidade, winutil, audio, efeitosvoz

const
  ID_VOZ_LBL_EFEITO = 9801
  ID_VOZ_LISTA      = 9802
  ID_VOZ_BTN_GRAVAR = 9803
  ID_VOZ_BTN_OUVIR  = 9804
  ID_VOZ_BTN_ENVIAR = 9805
  ID_VOZ_BTN_CANCEL = 9806
  ID_VOZ_LBL_ESTADO = 9807
  ID_TOCANDO        = "vozmodificada"   ## msgId da prévia no player (não é mensagem de verdade)

proc segundosTexto(amostras: int): string =
  let s = (amostras + TAXA_VOZ div 2) div TAXA_VOZ
  if s == 1: "1 segundo" else: $s & " segundos"

proc gravarComModificador*(pai: HWND, nomeConversa: string): string =
  ## Devolve o caminho do .ogg pronto para CMD_ENVIAR_AUDIO, ou "" se cancelou.
  let font = fontePadraoDialogo()
  let dlg = criarDialogoModal(pai, "Áudio com modificador de voz para " & nomeConversa, 520, 440)
  if dlg == 0: return ""
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  discard criarControleDlg(dlg, "STATIC", "Efeito", SS_LEFT, 12, 10, cw - 24, 20, ID_VOZ_LBL_EFEITO, font)
  let lst = criarControleDlg(dlg, "LISTBOX", "", WS_TABSTOP or WS_VSCROLL or LBS_NOINTEGRALHEIGHT or LBS_NOTIFY,
    12, 32, cw - 24, 200, ID_VOZ_LISTA, font, WS_EX_CLIENTEDGE)
  for ef in EfeitoVoz: listaAdicionar(lst, rotuloEfeito(ef))
  discard SendMessageW(lst, LB_SETCURSEL, ord(evGrave).WPARAM, 0)
  let lblEstado = criarControleDlg(dlg, "STATIC", "Nada gravado ainda.", SS_LEFT,
    12, 240, cw - 24, 40, ID_VOZ_LBL_ESTADO, font)
  let btnGravar = criarControleDlg(dlg, "BUTTON", "Gravar", WS_TABSTOP or BS_PUSHBUTTON,
    12, ch - 96, 150, 34, ID_VOZ_BTN_GRAVAR, font)
  let btnOuvir = criarControleDlg(dlg, "BUTTON", "Ouvir com o efeito", WS_TABSTOP or BS_PUSHBUTTON,
    174, ch - 96, 190, 34, ID_VOZ_BTN_OUVIR, font)
  let btnEnviar = criarControleDlg(dlg, "BUTTON", "Enviar", WS_TABSTOP or BS_PUSHBUTTON,
    cw - 244, ch - 46, 110, 34, ID_VOZ_BTN_ENVIAR, font)
  let btnCancel = criarControleDlg(dlg, "BUTTON", "Cancelar", WS_TABSTOP or BS_PUSHBUTTON,
    cw - 122, ch - 46, 110, 34, ID_VOZ_BTN_CANCEL, font)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(lst)
  falar("Áudio com modificador de voz. Escolha o efeito com as setas, depois Tab até Gravar. " &
        "Depois de gravar, dá para ouvir, trocar de efeito e ouvir de novo antes de enviar.", false)

  var pcm: seq[int16]
  let previa = getTempDir() / "zapacessivel_voz_previa.ogg"

  proc efeitoAtual(): EfeitoVoz =
    let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
    if i >= 0 and i <= ord(high(EfeitoVoz)): EfeitoVoz(i) else: evNenhum

  proc pararPrevia() =
    if tocando and msgIdTocandoAtual == ID_TOCANDO: pararReproducao()

  proc alternarGravar() =
    if gravando:
      pcm = pararGravacaoPcm()
      setWinText(btnGravar, "Gravar de novo")
      if pcm.len == 0:
        setWinText(lblEstado, "Nada gravado ainda.")
        setWinText(btnGravar, "Gravar")
        falar("Nada foi gravado. Tente de novo.")
      else:
        setWinText(lblEstado, "Gravação de " & segundosTexto(pcm.len) & ". Pronta para ouvir ou enviar.")
        falar("Gravação de " & segundosTexto(pcm.len) & ". Tab até Ouvir com o efeito, ou Enviar.", false)
      return
    pararPrevia()
    if iniciarGravacao():      # toca o som de início e fala "Gravando."
      setWinText(btnGravar, "Parar gravação")
      setWinText(lblEstado, "Gravando. Espaço para parar.")

  proc pcmComEfeito(): seq[int16] =
    let ef = efeitoAtual()
    if ef != evNenhum and pcm.len > TAXA_VOZ * 20: falar("Aplicando o efeito.", false)
    aplicarEfeitoVoz(pcm, ef)

  proc ouvir() =
    if gravando:
      falar("Pare a gravação antes de ouvir.")
      return
    if pcm.len == 0:
      falar("Grave primeiro. Tab até o botão Gravar.")
      return
    if tocando and msgIdTocandoAtual == ID_TOCANDO:
      pararReproducao()
      falar("Parado.")
      return
    if not gravarVozOgg(pcmComEfeito(), previa):
      falar("Não foi possível preparar o áudio.")
      return
    var erro = ""
    if not tocarArquivoLocal(previa, ID_TOCANDO, erro):
      falar("Erro ao reproduzir: " & erro)

  proc tentarEnviar(): string =
    if gravando: pcm = pararGravacaoPcm()
    if pcm.len == 0:
      falar("Grave primeiro. Tab até o botão Gravar.")
      discard SetFocus(btnGravar)
      return ""
    pararPrevia()
    let arq = getTempDir() / ("zapacessivel_voz_" & $int(epochTime() * 1000) & ".ogg")
    if not gravarVozOgg(pcmComEfeito(), arq):
      falar("Não foi possível preparar o áudio.")
      return ""
    falar("Enviando áudio com efeito " & nomeCurtoEfeito(efeitoAtual()) & ".", false)
    arq

  var resultado = ""
  var msg: MSG
  while IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      let repeticao = (msg.lParam and (1 shl 30)) != 0
      if (msg.wParam == VK_ESCAPE and not repeticao) or
         (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if msg.wParam in [VK_SPACE.WPARAM, VK_RETURN.WPARAM] and foco in [btnGravar, btnOuvir, btnEnviar, btnCancel]:
        if repeticao: continue
        if foco == btnCancel: break
        if foco == btnGravar: alternarGravar()
        elif foco == btnOuvir: ouvir()
        else:
          resultado = tentarEnviar()
          if resultado.len > 0: break
        continue
      if msg.wParam == VK_RETURN and foco == lst and not repeticao:
        ouvir()                  # Enter na lista: ouve a gravação com o efeito escolhido
        continue
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnCancel: break
      if msg.hwnd == btnGravar:
        alternarGravar()
        continue
      if msg.hwnd == btnOuvir:
        ouvir()
        continue
      if msg.hwnd == btnEnviar:
        resultado = tentarEnviar()
        if resultado.len > 0: break
        continue
    if msg.message == WM_SYSCOMMAND and msg.wParam == SC_CLOSE: break
    if IsDialogMessage(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and msg.wParam == VK_TAB and not leitorDeTelaAtivo():
        let nf = GetFocus()
        if nf == lst: falar("Efeito, " & rotuloEfeito(efeitoAtual()))
        elif nf in [btnGravar, btnOuvir, btnEnviar, btnCancel]: falar(getWinText(nf))
      elif msg.message == WM_KEYDOWN and foco == lst and not leitorDeTelaAtivo() and
           msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM]:
        falar(rotuloEfeito(efeitoAtual()))
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)

  if gravando: discard pararGravacaoPcm()
  pararPrevia()
  try: removeFile(previa)
  except CatchableError: discard
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)
  resultado
