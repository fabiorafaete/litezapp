## LiteZapp — janela da ligação de voz e vídeo (entrada e saída).
##
## Aqui só fica a TELA: janela, botões, atalhos, toque e fala. As regras (limites, textos, fases) são de
## chamadas.nim; a conversa com o servidor (rotas, consulta periódica) é de wppapi.nim. Tudo roda na thread da
## interface: os eventos chegam por uma fila própria (proximoEventoChamada) avisada com WM_WPP_CHAMADA, então
## nenhum outro módulo (main.nim, acessibilidade) precisa conhecer as ligações.
##
## Como se usa:
##   chatview.nim chama iniciarChamadas(pai, hInst) uma vez, define resolverNome e usa solicitarLigacao(...)
##   e alternarMicrofoneLigacao() nos atalhos da conversa. Ao ligar, a janela abre na hora em "Chamando..." (sem
##   esperar o servidor); o pedido segue em segundo plano e a recusa, se houver, fecha a janela falando o motivo.
##
## Botões (iguais aos do WhatsApp):  recebendo: Atender, Recusar  |  chamando/tocando: Microfone ativado/desativado,
##   Encerrar  |  em ligação: Microfone ativado/desativado (alterna e fala), Encerrar e
##   Compartilhar áudio da área de trabalho... / Parar compartilhamento de áudio (diálogo em compartilharaudio.nim).
##
## Teclado:
##   Na janela:            Tab / Shift Tab percorrem os botões, Enter aciona, Control D liga/desliga o microfone,
##                         Control Shift C compartilha o áudio de um aplicativo (ou para o compartilhamento),
##                         Esc recusa (tocando) ou cancela (chamando); Alt+F4 equivale a recusar/encerrar.
##   De qualquer programa: Alt A atende, Alt R recusa/encerra, Control Shift D microfone.
##                         Se Alt A/R já estiverem registrados por outro programa, tenta Control Shift A/R e depois F9/F10.
##                         F11 é a alternativa para o microfone se Control Shift D estiver ocupado.
##                         Só existem enquanto a ligação está em curso.
import winim/lean
import std/[strutils, times]
import chamadas, wppapi, sons, acessibilidade, registro, compartilharaudio
from capturaprocesso import suportaCompartilharAudio

const
  NOME_CLASSE = "LiteZappChamada"
  ID_BTN_A = 301
  ID_BTN_B = 302
  ID_BTN_C = 303   ## compartilhar áudio / parar
  ID_TIMER = 7
  TIMER_MS = 250
  ID_ATALHO_BASE = 9100
  LARG_CLIENTE = 480
  ALT_CLIENTE = 340
  ESPERA_PEDIDO_SEG = 55.0   ## se o servidor não responder ao pedido de ligar, a janela fecha

var
  resolverNome*: proc(id: string): string {.nimcall.} = nil
    ## Quem conhece os contatos (chatview.nim): id do WhatsApp -> nome. Vazio = não sei.
  ehProprio*: proc(id: string): bool {.nimcall.} = nil
    ## Quem conhece os contatos (chatview.nim): true quando o id é o do próprio usuário.

  hwndJan, hwndTexto, hwndInfo, hwndDica, hwndBtnA, hwndBtnB, hwndBtnC: HWND
  fonteJanela: HFONT
  compartilhando = false                  ## o áudio de um aplicativo está indo (ou sendo ligado) para a ligação
  hwndRetorno: HWND                       ## janela que estava na frente quando a ligação abriu
  hwndPai: HWND                           ## janela principal do LiteZapp
  procOriginalBotao: WNDPROC
  cham: Chamada                           ## ligação em curso (cham.ativa)
  pedindo = false                         ## pedido de ligar enviado, servidor ainda não respondeu
  pedidoNome, pedidoAlvo: string
  pedidoVideo = false
  pedidoDesde = 0.0
  atendendo = false                       ## o usuário pediu para atender (aguardando o servidor)
  encerrando = false                      ## o usuário pediu para recusar/cancelar/encerrar
  encerrandoDesde = 0.0
  toqueDesde = 0.0
  segundoMostrado = -1
  registrado: array[AcaoAtalho, int]      ## índice do conjunto de atalho globais registrado; -1 = nenhum
  janelaCriada = false

for a in AcaoAtalho: registrado[a] = -1

# ------------------------------------------------------------------------------------------------
# Utilidades
# ------------------------------------------------------------------------------------------------
proc tecla(vk: int): bool = (GetKeyState(vk.int32) and 0x8000) != 0

proc nomeDe(id: string): string =
  if id.len == 0: return ""
  if resolverNome != nil:
    try: result = resolverNome(id)
    except Exception: result = ""
  if result.len == 0:
    let u = id.split('@')[0]
    var soDigitos = u.len > 0
    for c in u:
      if c notin Digits: soDigitos = false
    result = if soDigitos and not id.endsWith("@lid") and not id.endsWith("@g.us"): "+" & u
             else: "Contato desconhecido"

proc rotuloAtalho(a: AcaoAtalho): string =
  if registrado[a] >= 0: ATALHOS_GLOBAIS[a][registrado[a]].rotulo else: ""

proc textoJanela(w: HWND, t: string) =
  if w != 0: discard SetWindowTextW(w, t)

proc visivel(w: HWND): bool = w != 0 and IsWindowVisible(w) != 0

proc podeCompartilhar(): bool = cham.ativa and cham.fase == faseEmLigacao

# ------------------------------------------------------------------------------------------------
# Atalhos globais (só existem enquanto a ligação precisa deles)
# ------------------------------------------------------------------------------------------------
proc registrarAtalho(a: AcaoAtalho) =
  if registrado[a] >= 0 or hwndJan == 0: return
  for i in 0 ..< QUANTIDADE_ATALHOS_GLOBAIS[a]:
    let t = ATALHOS_GLOBAIS[a][i]
    if RegisterHotKey(hwndJan, (ID_ATALHO_BASE + ord(a)).int32, (t.mods or MOD_SEMREPETIR).UINT, t.tecla.UINT) != 0:
      registrado[a] = i
      return

proc soltarAtalho(a: AcaoAtalho) =
  if registrado[a] >= 0 and hwndJan != 0:
    discard UnregisterHotKey(hwndJan, (ID_ATALHO_BASE + ord(a)).int32)
  registrado[a] = -1

proc sincronizarAtalhos() =
  ## Atender só enquanto toca; recusar/encerrar durante toda a ligação; microfone só em ligação.
  if podeAtender(cham) and not atendendo: registrarAtalho(atAtender) else: soltarAtalho(atAtender)
  if cham.ativa: registrarAtalho(atRecusar) else: soltarAtalho(atRecusar)
  if podeMudo(cham): registrarAtalho(atMicrofone) else: soltarAtalho(atMicrofone)

# ------------------------------------------------------------------------------------------------
# Tela
# ------------------------------------------------------------------------------------------------
proc textoDica(): string =
  var p: seq[string]
  if podeAtender(cham):
    if rotuloAtalho(atAtender).len > 0: p.add "Atender: " & rotuloAtalho(atAtender)
    if rotuloAtalho(atRecusar).len > 0: p.add "Recusar: " & rotuloAtalho(atRecusar)
  elif cham.ativa:
    if podeMudo(cham): p.add "Microfone: " & ROTULO_ATALHO_MICROFONE_JANELA
    if podeCompartilhar(): p.add "Compartilhar áudio: " & ROTULO_ATALHO_COMPARTILHAR_JANELA
    if rotuloAtalho(atRecusar).len > 0:
      p.add "Encerrar: " & rotuloAtalho(atRecusar)
  p.join(". ")

proc textoInfo(): string =
  case cham.fase
  of faseRecebendo: (if atendendo: "Atendendo..." else: "Tocando...")
  of faseChamando: "Chamando..."
  of faseTocando: "Tocando no aparelho do contato..."
  of faseConectando: "Conectando..."
  of faseEmLigacao:
    let s = max(0, int(epochTime() - cham.conectouEm))
    let m = s div 60
    let seg = s mod 60
    (if m >= 60: $(m div 60) & ":" & align($(m mod 60), 2, '0') else: $m) & ":" & align($seg, 2, '0') &
      (if cham.mudo: " — microfone desativado" else: " — microfone ativado")
  of faseNenhuma: ""

proc posicionarBotoes() =
  let a = rotuloBotaoA(cham.fase, cham.mudo)
  let b = rotuloBotaoB(cham.fase, cham.direcao)
  let largTotal = LARG_CLIENTE - 40
  if a.len > 0:
    discard MoveWindow(hwndBtnA, 20, 120, (largTotal div 2 - 6).int32, 64, TRUE)
    discard MoveWindow(hwndBtnB, (20 + largTotal div 2 + 6).int32, 120, (largTotal div 2 - 6).int32, 64, TRUE)
  else:
    discard MoveWindow(hwndBtnB, 20, 120, largTotal.int32, 64, TRUE)
  discard ShowWindow(hwndBtnA, if a.len > 0: SW_SHOW else: SW_HIDE)
  discard ShowWindow(hwndBtnB, if b.len > 0: SW_SHOW else: SW_HIDE)
  if a.len > 0: textoJanela(hwndBtnA, a)
  if b.len > 0: textoJanela(hwndBtnB, b)
  discard MoveWindow(hwndBtnC, 20, 194, largTotal.int32, 52, TRUE)
  discard ShowWindow(hwndBtnC, if podeCompartilhar(): SW_SHOW else: SW_HIDE)
  textoJanela(hwndBtnC, rotuloBotaoCompartilhar(compartilhando))

proc atualizarTela() =
  if not janelaCriada: return
  let titulo = tituloLigacao(nomeExibido(cham), cham.direcao, cham.video, cham.grupo)
  textoJanela(hwndJan, titulo)
  textoJanela(hwndTexto, titulo)
  textoJanela(hwndInfo, textoInfo())
  textoJanela(hwndDica, textoDica())
  posicionarBotoes()
  segundoMostrado = -1
  let f = GetFocus()
  if (f == hwndBtnA and not visivel(hwndBtnA)) or (f == hwndBtnB and not visivel(hwndBtnB)) or
     (f == hwndBtnC and not visivel(hwndBtnC)) or f == 0:
    discard SetFocus(if visivel(hwndBtnA): hwndBtnA else: hwndBtnB)

proc trazerParaFrente() =
  ## O Windows limita quem pode roubar o primeiro plano; ligar-se à thread da janela atual contorna o limite.
  let fg = GetForegroundWindow()
  if fg != 0 and fg != hwndJan: hwndRetorno = fg
  discard ShowWindow(hwndJan, SW_SHOWNORMAL)
  let tFg = if fg != 0: GetWindowThreadProcessId(fg, nil) else: 0
  let tEu = GetCurrentThreadId()
  let ligou = tFg != 0 and tFg != tEu and AttachThreadInput(tFg, tEu, TRUE) != 0
  discard SetWindowPos(hwndJan, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE)
  discard BringWindowToTop(hwndJan)
  discard SetForegroundWindow(hwndJan)
  discard SetFocus(if visivel(hwndBtnA): hwndBtnA else: hwndBtnB)
  if ligou: discard AttachThreadInput(tFg, tEu, FALSE)

proc fecharJanela() =
  if not janelaCriada: return
  discard KillTimer(hwndJan, ID_TIMER)
  discard SetWindowPos(hwndJan, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE)
  discard ShowWindow(hwndJan, SW_HIDE)
  if hwndRetorno != 0 and IsWindow(hwndRetorno) != 0:
    discard SetForegroundWindow(hwndRetorno)
  hwndRetorno = 0

proc garantirTimer() =
  if janelaCriada: discard SetTimer(hwndJan, ID_TIMER, TIMER_MS.UINT, nil)

proc iniciarToqueProprio() =
  ## Só com TOQUE_PROPRIO_NA_ENTRADA: por padrão o toque é o do próprio WhatsApp Web, no Chrome do servidor.
  if not TOQUE_PROPRIO_NA_ENTRADA: return
  iniciarToque()
  toqueDesde = epochTime()

proc pararToqueProprio() =
  if TOQUE_PROPRIO_NA_ENTRADA: pararToque()

proc fecharLigacaoLocal(texto: string) =
  ## Encerra a ligação na tela: solta os atalhos, esconde a janela e fala o texto.
  pararToqueProprio()
  for a in AcaoAtalho: soltarAtalho(a)
  if compartilhando: enviarComando(CMD_CHAMADA_COMPARTILHAR, "")   # a thread também para sozinha sem ligação
  compartilhando = false
  fecharCompartilhamentoAberto()
  cham = Chamada()
  pedindo = false
  atendendo = false
  encerrando = false
  fecharJanela()
  if texto.len > 0: falar(texto)

proc textoFimLocal(): string =
  if cham.direcao == dirEntrada and cham.fase == faseRecebendo: "Ligação recusada."
  elif cham.fase in {faseChamando, faseTocando}: "Ligação cancelada."
  else: "Ligação encerrada."

# ------------------------------------------------------------------------------------------------
# Ações do usuário
# ------------------------------------------------------------------------------------------------
proc acaoAtender() =
  if not podeAtender(cham) or atendendo: return
  atendendo = true
  pararToqueProprio()
  enviarComando(CMD_CHAMADA_ATENDER)
  sincronizarAtalhos()
  atualizarTela()
  falar("Atendendo.")

proc acaoEncerrar() =
  ## Recusar (tocando), cancelar (chamando) ou encerrar (em ligação). Nunca trava: pedir de novo (ou esperar
  ## ESPERA_FIM_FORCADO_SEG) fecha a janela mesmo que o servidor demore; o pedido já está na fila e desliga a ligação.
  if not cham.ativa: return
  if encerrando:
    if epochTime() - encerrandoDesde > 1.0: fecharLigacaoLocal(textoFimLocal())
    return
  encerrando = true
  encerrandoDesde = epochTime()
  pararToqueProprio()
  garantirTimer()
  enviarComando(CMD_CHAMADA_ENCERRAR, if cham.direcao == dirEntrada and cham.fase == faseRecebendo: "1" else: "0")

proc acaoMicrofone() =
  if not podeMudo(cham):
    if cham.ativa: falar("Atenda a ligação para alterar o microfone.")
    return
  enviarComando(CMD_CHAMADA_MUDO, if cham.mudo: "0" else: "1")   # a fala confirma quando o servidor responde

proc acaoCompartilhar() =
  ## Abre o diálogo de compartilhamento ou, se já compartilha, para. A confirmação é falada quando o áudio
  ## chega mesmo à ligação (aeCompartilhamento), não ao clicar.
  if not podeCompartilhar():
    if cham.ativa: falar("O compartilhamento de áudio fica disponível quando a ligação conecta.")
    return
  if compartilhando:
    enviarComando(CMD_CHAMADA_COMPARTILHAR, "")
    return
  if not suportaCompartilharAudio():
    falar(TEXTO_COMPARTILHAR_SEM_SUPORTE)
    return
  let esc = escolherCompartilhamento(hwndJan, fonteJanela)
  if not podeCompartilhar(): return            # a ligação acabou com o diálogo aberto
  if not esc.ok:
    falar("Compartilhamento cancelado.", false)
    return
  let nome = esc.nome.replace(SEP_CH, ' ')
  compartilhando = true
  atualizarTela()
  discard SetFocus(hwndBtnC)
  falar("Ligando o compartilhamento de " & nome & ".", false)
  enviarComando(CMD_CHAMADA_COMPARTILHAR,
                $esc.pid & SEP_CH & $esc.pidLeitor & SEP_CH & $esc.volume & SEP_CH & nome)

proc chamadaAtiva*(): bool = cham.ativa or pedindo

proc alternarMicrofoneLigacao*() =
  ## Control D na conversa e na janela da ligação.
  acaoMicrofone()

proc solicitarLigacao*(chatId, nome: string, video: bool) =
  ## Botão/atalho de ligar na conversa aberta. A janela abre NA HORA em "Chamando..." e o pedido segue ao servidor
  ## em segundo plano; a confirmação (ou o motivo de uma recusa) volta como evento.
  if not janelaCriada:
    falar("Não foi possível abrir a janela da ligação.")
    return
  let perm = validarInicio(ContextoInicio(alvo: chatId,
                                          proprio: ehProprio != nil and ehProprio(chatId),
                                          conectado: true, reconectando: false, emChamada: false))
  if not perm.permitido:
    falar(perm.motivo)
    return
  if chamadaAtiva() or not reservarLigacaoSaida():
    falar("Você já está em uma ligação.")
    return
  let grupo = classificarAlvo(chatId) == alvoGrupo
  pedindo = true
  pedidoAlvo = chatId
  pedidoNome = nome
  pedidoVideo = video
  pedidoDesde = epochTime()
  cham = Chamada(ativa: true, direcao: dirSaida, video: video, grupo: grupo, peer: (if grupo: "" else: chatId),
                 grupoId: (if grupo: chatId else: ""), nome: (if nome.len > 0: nome else: nomeDe(chatId)),
                 fase: faseChamando)
  atendendo = false
  encerrando = false
  garantirTimer()
  sincronizarAtalhos()
  atualizarTela()
  trazerParaFrente()
  falar(tituloLigacao(nomeExibido(cham), dirSaida, video, grupo) & ".")
  enviarComando(CMD_LIGAR, chatId & SEP_CH & (if video: "1" else: "0"))

# ------------------------------------------------------------------------------------------------
# Eventos vindos do servidor
# ------------------------------------------------------------------------------------------------
proc calcularNomes(ev: EventoChamada) =
  if ev.grupo:
    cham.nome = if cham.direcao == dirSaida and pedidoNome.len > 0: pedidoNome
                else: nomeDe(if ev.grupoId.len > 0: ev.grupoId else: cham.grupoId)
    cham.quem = if ev.peer.len > 0: nomeDe(ev.peer) else: ""
  else:
    cham.nome = if cham.direcao == dirSaida and pedidoNome.len > 0: pedidoNome else: nomeDe(ev.peer)
    cham.quem = ""

proc novaChamada(ev: EventoChamada) =
  cham = Chamada(ativa: true, id: ev.id, direcao: ev.direcao, video: ev.video, grupo: ev.grupo, peer: ev.peer,
                 grupoId: ev.grupoId, fase: ev.fase, mudo: false)
  calcularNomes(ev)
  atendendo = false
  encerrando = false
  pedindo = false
  garantirTimer()
  sincronizarAtalhos()
  atualizarTela()
  trazerParaFrente()
  if ev.direcao == dirEntrada:
    iniciarToqueProprio()
    let rotA = rotuloAtalho(atAtender)
    let rotR = rotuloAtalho(atRecusar)
    falar(textoAvisoEntrada(nomeExibido(cham), ev.video, ev.grupo,
                            (if rotA.len > 0: rotA else: "use o botão Atender"),
                            (if rotR.len > 0: rotR else: "use o botão Recusar")))
  else:
    falar(tituloLigacao(nomeExibido(cham), dirSaida, ev.video, ev.grupo) & ".")

proc aoFase(ev: EventoChamada) =
  let antes = cham.fase
  if cham.direcao == dirSaida: pedindo = false        # o servidor confirmou que a chamada existe
  if ev.id.len > 0: cham.id = ev.id
  if ev.peer.len > 0 and ev.peer != cham.peer:
    cham.peer = ev.peer
    calcularNomes(ev)
  cham.fase = ev.fase
  if ev.fase == antes:
    atualizarTela()
    return
  if ev.fase != faseRecebendo: pararToqueProprio()
  case ev.fase
  of faseEmLigacao:
    cham.conectouEm = epochTime()
    atendendo = false
    falar(textoFase(ev.fase, cham.nome))
    if INICIAR_MICROFONE_MUDO: enviarComando(CMD_CHAMADA_MUDO, "1")
  of faseRecebendo, faseNenhuma: discard
  else: falar(textoFase(ev.fase, cham.nome))
  sincronizarAtalhos()
  atualizarTela()

proc aoFim(ev: EventoChamada) =
  if not cham.ativa:
    pedindo = false
    if ev.texto.len > 0: falar(ev.texto)
    return
  var perdida = false
  let texto = if ev.texto.len > 0: ev.texto
              else: textoFim(cham.direcao, ev.resultado, cham.nome, ev.porMim or encerrando, ev.conectou,
                             ev.duracaoSeg, perdida)
  fecharLigacaoLocal(texto)

proc aoNaoIniciou(ev: EventoChamada) =
  ## Pedido de ligar recusado (regra do app ou do servidor): a janela já aberta fecha e fala o motivo.
  if cham.ativa and cham.direcao == dirSaida: fecharLigacaoLocal(ev.texto)
  elif ev.texto.len > 0 and pedindo:
    pedindo = false
    falar(ev.texto)

proc aoNegada(ev: EventoChamada) =
  if ev.texto.len > 0: falar(ev.texto)
  if not cham.ativa:
    pedindo = false
    return
  # Pedido da ligação em curso que o servidor não cumpriu (atender, recusar, microfone): volta ao estado anterior.
  let refazerToque = (atendendo or encerrando) and cham.direcao == dirEntrada and cham.fase == faseRecebendo
  atendendo = false
  encerrando = false
  if refazerToque: iniciarToqueProprio()
  sincronizarAtalhos()
  atualizarTela()

proc tratarEvento(ev: EventoChamada) =
  case ev.acao
  of aeNova:
    if not cham.ativa: novaChamada(ev)
  of aeFase:
    if cham.ativa: aoFase(ev)
  of aeMudo:
    if cham.ativa:
      cham.mudo = ev.mudo
      falar(textoMicrofone(ev.mudo))
      atualizarTela()
  of aeFim: aoFim(ev)
  of aeNegada: aoNegada(ev)
  of aeNaoIniciou: aoNaoIniciou(ev)
  of aeCompartilhamento:
    if cham.ativa:
      compartilhando = ev.compartilhando
      if ev.texto.len > 0: falar(ev.texto)
      atualizarTela()

proc drenarEventos() =
  var s = ""
  while proximoEventoChamada(s):
    var ev: EventoChamada
    try:
      if decodificar(s, ev): tratarEvento(ev)
    except Exception:
      registrarExcecao("Erro ao tratar evento de ligação")

proc aoTimer() =
  if TOQUE_PROPRIO_NA_ENTRADA:
    tickToque()
    if toqueTocando() and epochTime() - toqueDesde > 75.0: pararToque()   # nunca toca para sempre
  if cham.ativa and encerrando and epochTime() - encerrandoDesde > ESPERA_FIM_FORCADO_SEG:
    fecharLigacaoLocal(textoFimLocal())
  if pedindo and epochTime() - pedidoDesde > ESPERA_PEDIDO_SEG:
    if cham.ativa: enviarComando(CMD_CHAMADA_ENCERRAR, "0")   # se a ligação surgir depois, é desligada
    fecharLigacaoLocal("O servidor não respondeu ao pedido de ligação.")
  if cham.ativa and cham.fase == faseEmLigacao:
    let s = int(epochTime() - cham.conectouEm)
    if s != segundoMostrado:
      segundoMostrado = s
      textoJanela(hwndInfo, textoInfo())
  if not cham.ativa and not pedindo and janelaCriada:
    discard KillTimer(hwndJan, ID_TIMER)

# ------------------------------------------------------------------------------------------------
# Janela e teclado
# ------------------------------------------------------------------------------------------------
proc focarOutroBotao(atual: HWND, voltar: bool) =
  ## Tab vai para o próximo botão visível (Shift Tab, para o anterior), dando a volta.
  let ordem = [hwndBtnA, hwndBtnB, hwndBtnC]
  var i = 0
  for k, h in ordem:
    if h == atual: i = k
  for _ in 1 .. ordem.len:
    i = (if voltar: i + ordem.len - 1 else: i + 1) mod ordem.len
    if visivel(ordem[i]):
      discard SetFocus(ordem[i])
      return

proc procBotao(hwnd: HWND, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.stdcall.} =
  ## Teclado dos botões: Control D, Enter, Esc e Tab (a janela não tem gerenciador de diálogo).
  if msg == WM_KEYDOWN:
    let repetida = (lp and (1 shl 30)) != 0
    if wp == ord('D').WPARAM and tecla(VK_CONTROL) and not tecla(VK_SHIFT) and not tecla(VK_MENU):
      if not repetida: acaoMicrofone()
      return 0
    if wp == ord('C').WPARAM and tecla(VK_CONTROL) and tecla(VK_SHIFT) and not tecla(VK_MENU):
      if not repetida: acaoCompartilhar()
      return 0
    if wp == VK_RETURN.WPARAM:
      if not repetida: discard SendMessageW(hwnd, BM_CLICK, 0, 0)
      return 0
    if wp == VK_ESCAPE.WPARAM:
      if not repetida and cham.ativa and cham.fase in {faseRecebendo, faseChamando, faseTocando}: acaoEncerrar()
      return 0
    if wp == VK_TAB.WPARAM:
      focarOutroBotao(hwnd, tecla(VK_SHIFT))
      return 0
  elif msg == WM_CHAR:
    if wp == VK_RETURN.WPARAM or wp == VK_ESCAPE.WPARAM or wp == VK_TAB.WPARAM or wp == 4 or wp == 3:   # 4 = Control D, 3 = Control C
      return 0                                                                              # sem beep do Windows
  CallWindowProcW(procOriginalBotao, hwnd, msg, wp, lp)

proc procJanela(hwnd: HWND, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.stdcall.} =
  case msg
  of WM_WPP_CHAMADA:
    drenarEventos()
    return 0
  of WM_TIMER:
    if wp == ID_TIMER.WPARAM: aoTimer()
    return 0
  of WM_HOTKEY:
    let a = int(wp) - ID_ATALHO_BASE
    if a == ord(atAtender): acaoAtender()
    elif a == ord(atRecusar): acaoEncerrar()
    elif a == ord(atMicrofone): acaoMicrofone()
    return 0
  of WM_COMMAND:
    let id = int(wp and 0xFFFF)
    if id == ID_BTN_A:
      if cham.fase == faseRecebendo: acaoAtender() else: acaoMicrofone()
    elif id == ID_BTN_B: acaoEncerrar()
    elif id == ID_BTN_C: acaoCompartilhar()
    return 0
  of WM_CLOSE:
    # Alt+F4 / fechar: enquanto toca equivale a recusar; em ligação, a encerrar (FECHAR_JANELA_RECUSA).
    if cham.ativa:
      if FECHAR_JANELA_RECUSA: acaoEncerrar()
    else: discard ShowWindow(hwnd, SW_HIDE)
    return 0
  of WM_ACTIVATE:
    if (wp and 0xFFFF) != WA_INACTIVE.WPARAM and cham.ativa:
      discard SetFocus(if visivel(hwndBtnA): hwndBtnA else: hwndBtnB)
    return 0
  else: discard
  DefWindowProcW(hwnd, msg, wp, lp)

proc iniciarChamadas*(pai: HWND, hInst: HINSTANCE) =
  ## Cria a janela (oculta) e liga a fila de eventos de ligação. Chamar uma vez, na thread da interface.
  if janelaCriada: return
  var wc: WNDCLASSEXW
  wc.cbSize = sizeof(WNDCLASSEXW).UINT
  wc.lpfnWndProc = procJanela
  wc.hInstance = hInst
  wc.hCursor = LoadCursorW(0, IDC_ARROW)
  wc.hbrBackground = cast[HBRUSH](COLOR_BTNFACE + 1)
  wc.lpszClassName = NOME_CLASSE
  if RegisterClassExW(addr wc) == 0 and GetLastError() != ERROR_CLASS_ALREADY_EXISTS: return

  var area = RECT(left: 0, top: 0, right: LARG_CLIENTE, bottom: ALT_CLIENTE)
  let estilo = (WS_POPUP or WS_CAPTION or WS_SYSMENU).DWORD
  discard AdjustWindowRectEx(addr area, estilo, FALSE, WS_EX_APPWINDOW.DWORD)
  let w = area.right - area.left
  let h = area.bottom - area.top
  let x = (GetSystemMetrics(SM_CXSCREEN) - w) div 2
  let y = (GetSystemMetrics(SM_CYSCREEN) - h) div 3
  hwndJan = CreateWindowExW(WS_EX_APPWINDOW, NOME_CLASSE, "Ligação", estilo, x, y, w, h, 0, 0, hInst, nil)
  if hwndJan == 0: return

  template filho(classe, texto: string, estiloExtra: DWORD, id: int): HWND =
    CreateWindowExW(0, classe, texto, WS_CHILD or estiloExtra, 0, 0, 0, 0, hwndJan, cast[HMENU](id), hInst, nil)
  hwndTexto = filho("STATIC", "", WS_VISIBLE or SS_LEFT, 0)
  hwndInfo = filho("STATIC", "", WS_VISIBLE or SS_LEFT, 0)
  hwndBtnA = filho("BUTTON", "Atender", WS_TABSTOP or BS_PUSHBUTTON, ID_BTN_A)
  hwndBtnB = filho("BUTTON", "Recusar", WS_TABSTOP or BS_PUSHBUTTON, ID_BTN_B)
  hwndBtnC = filho("BUTTON", rotuloBotaoCompartilhar(false), WS_TABSTOP or BS_PUSHBUTTON, ID_BTN_C)
  hwndDica = filho("STATIC", "", WS_VISIBLE or SS_LEFT, 0)
  discard MoveWindow(hwndTexto, 20, 16, (LARG_CLIENTE - 40).int32, 56, TRUE)
  discard MoveWindow(hwndInfo, 20, 76, (LARG_CLIENTE - 40).int32, 30, TRUE)
  discard MoveWindow(hwndDica, 20, 258, (LARG_CLIENTE - 40).int32, 76, TRUE)

  let fonte = CreateFontW(-20, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                          CLEARTYPE_QUALITY, DEFAULT_PITCH or FF_DONTCARE, "Segoe UI")
  for hc in [hwndTexto, hwndInfo, hwndBtnA, hwndBtnB, hwndBtnC, hwndDica]:
    discard SendMessageW(hc, WM_SETFONT, cast[WPARAM](fonte), 1)
  fonteJanela = fonte
  procOriginalBotao = cast[WNDPROC](SetWindowLongPtrW(hwndBtnA, GWLP_WNDPROC, cast[LONG_PTR](procBotao)))
  discard SetWindowLongPtrW(hwndBtnB, GWLP_WNDPROC, cast[LONG_PTR](procBotao))
  discard SetWindowLongPtrW(hwndBtnC, GWLP_WNDPROC, cast[LONG_PTR](procBotao))
  janelaCriada = true
  hwndPai = pai
  definirJanelaChamada(hwndJan)
  drenarEventos()        # algum evento pode ter chegado antes da janela existir
