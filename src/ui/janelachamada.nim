## LiteZapp — janela da ligação de voz e vídeo (entrada e saída).
##
## Aqui só fica a TELA: janela, botões, atalhos, sons e fala. As regras (limites, textos, fases, tradução dos
## eventos da DLL) são de chamadas.nim; os pedidos à DLL do Neonize, de wppapi.nim; os sons, de sons.nim
## (somChamada*). Tudo roda na thread da interface: os eventos chegam por duas filas avisadas com WM_WPP_CHAMADA
## (a da DLL vem direto, sem esperar a thread do WhatsApp), então nenhum outro módulo precisa conhecer as ligações.
##
## Como se usa:
##   chatview.nim chama iniciarChamadas(pai, hInst) uma vez, define resolverNome e usa solicitarLigacao(...)
##   e alternarMicrofoneLigacao() nos atalhos da conversa. Ao ligar, a janela abre na hora em "Chamando..." (sem
##   esperar o servidor); o pedido segue em segundo plano e a recusa, se houver, fecha a janela falando o motivo.
##
## Botões (iguais aos do WhatsApp):  recebendo: Atender, Recusar  |  chamando/tocando: Microfone ativado/desativado,
##   Encerrar  |  em ligação: Microfone ativado/desativado (alterna e fala), Encerrar.
##
## Teclado:
##   Na janela:            Tab alterna os botões, Enter aciona, Control D liga/desliga o microfone,
##                         Esc recusa (tocando) ou cancela (chamando); Alt+F4 equivale a recusar/encerrar.
##   De qualquer programa: Alt A atende, Alt R recusa/encerra, Control Shift D microfone.
##                         Se Alt A/R já estiverem registrados por outro programa, tenta Control Shift A/R e depois F9/F10.
##                         F11 é a alternativa para o microfone se Control Shift D estiver ocupado.
##                         Só existem enquanto a ligação está em curso.
import winim/lean
import std/[strutils, times]
import chamadas, wppapi, sons, acessibilidade, registro
from mencoes import pareceTelefone

const
  NOME_CLASSE = "LiteZappChamada"
  ID_BTN_A = 301
  ID_BTN_B = 302
  ID_TIMER = 7
  TIMER_MS = 250
  ID_ATALHO_BASE = 9100
  LARG_CLIENTE = 480
  ALT_CLIENTE = 270
  ESPERA_PEDIDO_SEG = 30.0   ## se a oferta não sair (a DLL desiste em 20 s), a janela fecha

var
  resolverNome*: proc(id: string): string {.nimcall.} = nil
    ## Quem conhece os contatos (chatview.nim): id do WhatsApp -> nome. Vazio = não sei.
  ehProprio*: proc(id: string): bool {.nimcall.} = nil
    ## Quem conhece os contatos (chatview.nim): true quando o id é o do próprio usuário.

  hwndJan, hwndTexto, hwndInfo, hwndDica, hwndBtnA, hwndBtnB: HWND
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
  toqueDesde = 0.0                        ## início do toque (recebida) ou do pedido (feita): vigia do tempo máximo
  segundoMostrado = -1
  geracao = 0                             ## geração da reserva desta ligação (vai com LIGAR/ENCERRAR)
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
    if rotuloAtalho(atRecusar).len > 0:
      p.add "Encerrar: " & rotuloAtalho(atRecusar)
  p.join(". ")

proc textoInfo(): string =
  case cham.fase
  of faseRecebendo: (if atendendo: "Atendendo..." else: "Tocando...")
  of faseChamando: "Chamando..."
  of faseTocando: "Tocando..."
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

proc atualizarTela() =
  if not janelaCriada: return
  let titulo = if cham.fase == faseEmLigacao: "Chamada com " & nomeExibido(cham)
               else: tituloLigacao(nomeExibido(cham), cham.direcao, cham.video, cham.grupo)
  textoJanela(hwndJan, titulo)
  textoJanela(hwndTexto, titulo)
  textoJanela(hwndInfo, textoInfo())
  textoJanela(hwndDica, textoDica())
  posicionarBotoes()
  segundoMostrado = -1
  if GetActiveWindow() == hwndJan:
    let f = GetFocus()
    if (f == hwndBtnA and not visivel(hwndBtnA)) or (f == hwndBtnB and not visivel(hwndBtnB)) or f == 0 or f == hwndJan:
      discard SetFocus(if visivel(hwndBtnA): hwndBtnA else: hwndBtnB)

proc calcularPosicaoCanto(w, h: int32): tuple[x, y: int32] =
  var areaTrab = RECT(left: 0, top: 0, right: GetSystemMetrics(SM_CXSCREEN), bottom: GetSystemMetrics(SM_CYSCREEN))
  discard SystemParametersInfoW(SPI_GETWORKAREA, 0, addr areaTrab, 0)
  result.x = max(areaTrab.left, areaTrab.right - w - 16)
  result.y = max(areaTrab.top, areaTrab.bottom - h - 16)

proc mostrarJanelaSemFoco() =
  if not janelaCriada: return
  var rc: RECT
  discard GetWindowRect(hwndJan, addr rc)
  let (x, y) = calcularPosicaoCanto(rc.right - rc.left, rc.bottom - rc.top)
  discard SetWindowPos(hwndJan, HWND_TOPMOST, x, y, 0, 0, SWP_NOSIZE or SWP_NOACTIVATE)
  discard ShowWindow(hwndJan, SW_SHOWNOACTIVATE)

proc fecharJanela() =
  if not janelaCriada: return
  discard KillTimer(hwndJan, ID_TIMER)
  discard SetWindowPos(hwndJan, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE or SWP_NOACTIVATE)
  discard ShowWindow(hwndJan, SW_HIDE)

proc garantirTimer() =
  if janelaCriada: discard SetTimer(hwndJan, ID_TIMER, TIMER_MS.UINT, nil)

proc iniciarToqueProprio() =
  somChamadaIniciar(scRecebendo)
  toqueDesde = epochTime()

proc pararToqueProprio() =
  ## Para o loop da ligação (toque recebido ou tom de chamada) na hora.
  somChamadaParar()

proc fecharLigacaoLocal(texto: string) =
  ## Encerra a ligação na tela: para os loops e toca o som de fim (uma vez), solta os atalhos e a vaga da
  ## ligação, esconde a janela e fala o texto.
  somChamadaFim()
  liberarChamada()
  for a in AcaoAtalho: soltarAtalho(a)
  cham = Chamada()
  pedindo = false
  pedidoNome = ""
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
proc pedirEncerrar() =
  enviarComando(CMD_CHAMADA_ENCERRAR, cham.id & SEP_CH & $geracao)

proc acaoAtender() =
  if not podeAtender(cham) or atendendo: return
  atendendo = true
  pararToqueProprio()
  enviarComando(CMD_CHAMADA_ATENDER, cham.id)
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
  pedirEncerrar()   # sem id: a oferta ainda está saindo, vale a reservada (se ainda for esta ligação)

proc acaoMicrofone() =
  if not podeMudo(cham):
    if cham.ativa: falar("Atenda a ligação para alterar o microfone.")
    return
  if cham.id.len == 0:
    falar("Aguarde a ligação começar para alterar o microfone.")
    return
  enviarComando(CMD_CHAMADA_MUDO, cham.id & SEP_CH & (if cham.mudo: "0" else: "1"))   # a fala confirma quando a DLL responde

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
  geracao = geracaoChamada()
  let grupo = classificarAlvo(chatId) == alvoGrupo
  let nomeRes = nomeDe(chatId)
  let nomeInicial = if nomeRes.len > 0 and not pareceTelefone(nomeRes) and nomeRes != "Contato desconhecido": nomeRes
                    elif nome.len > 0: nome
                    else: nomeRes
  pedindo = true
  pedidoAlvo = chatId
  pedidoNome = nomeInicial
  pedidoVideo = video
  pedidoDesde = epochTime()
  cham = Chamada(ativa: true, direcao: dirSaida, video: video, grupo: grupo, peer: (if grupo: "" else: canonicoLigacao(chatId)),
                 grupoId: (if grupo: chatId else: ""), nome: nomeInicial,
                 fase: faseChamando)
  atendendo = false
  encerrando = false
  somChamadaIniciar(scChamando)            # tom de chamada no instante do pedido, antes da rede responder
  toqueDesde = epochTime()
  garantirTimer()
  sincronizarAtalhos()
  atualizarTela()
  mostrarJanelaSemFoco()
  falar(tituloLigacao(nomeExibido(cham), dirSaida, video, grupo) & ".")
  enviarComando(CMD_LIGAR, chatId & SEP_CH & (if video: "1" else: "0") & SEP_CH & $geracao)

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

proc atualizarNomeChamada*() =
  ## Reavalia o nome da chamada ativa se novos contatos/conversas chegarem após a abertura.
  if not cham.ativa: return
  let alvo = if cham.grupo and cham.grupoId.len > 0: cham.grupoId else: cham.peer
  if alvo.len == 0: return
  let n = nomeDe(alvo)
  if n.len > 0 and n != "Contato desconhecido" and not pareceTelefone(n) and
     (cham.nome.len == 0 or pareceTelefone(cham.nome) or cham.nome == "Contato desconhecido"):
    cham.nome = n
    if cham.direcao == dirSaida and not cham.grupo: pedidoNome = n
    atualizarTela()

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
  mostrarJanelaSemFoco()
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
  if ev.id.len > 0 and ev.id != cham.id:
    cham.id = ev.id
    revelarIdChamada(ev.id)
  if ev.peer.len > 0 and (ev.peer != cham.peer or cham.nome.len == 0 or pareceTelefone(cham.nome) or
                          cham.nome == "Contato desconhecido"):
    cham.peer = ev.peer
    calcularNomes(ev)
  if ord(ev.fase) < ord(antes):           # aviso atrasado (ex.: "Chamando" depois de "Tocando"): só o id vale
    atualizarTela()
    return
  cham.fase = ev.fase
  if ev.fase == antes:
    atualizarTela()
    return
  if ev.fase in {faseConectando, faseEmLigacao}: pararToqueProprio()   # atendida: o áudio da ligação assume
  case ev.fase
  of faseEmLigacao:
    cham.conectouEm = epochTime()
    atendendo = false
    falar(textoAtendida(cham.direcao, cham.nome))
    if INICIAR_MICROFONE_MUDO and cham.id.len > 0: enviarComando(CMD_CHAMADA_MUDO, cham.id & SEP_CH & "1")
  of faseRecebendo, faseNenhuma: discard
  else:
    let t = textoFase(ev.fase, cham.nome)
    if t.len > 0: falar(t)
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
  # Aviso de OUTRA ligação (pedido atrasado de uma que já acabou) não mexe na atual.
  if ev.acao in {aeFase, aeMudo, aeFim} and ev.id.len > 0 and cham.id.len > 0 and ev.id != cham.id: return
  case ev.acao
  of aeNova:
    if not cham.ativa: novaChamada(ev)
  of aeFase:
    if cham.ativa: aoFase(ev)
  of aeMudo:
    if cham.ativa and ev.mudo != cham.mudo:
      cham.mudo = ev.mudo
      atualizarTela()
      # Com o foco no botão, o leitor de tela já lê o rótulo novo ("Microfone desativado"): falar repetiria.
      # Pelo atalho de fora da janela, o rótulo não é lido, então fala.
      if GetFocus() != hwndBtnA: falar(textoMicrofone(ev.mudo))
  of aeFim: aoFim(ev)
  of aeNegada: aoNegada(ev)
  of aeNaoIniciou: aoNaoIniciou(ev)
  of aeMudoOutro:
    if cham.ativa:
      cham.outroMudo = ev.mudo
      # Só com a janela da ligação em primeiro plano: em outro programa, o aviso só atrapalharia.
      if cham.fase == faseEmLigacao and GetForegroundWindow() == hwndJan:
        falar(textoMicrofoneOutro(cham.nome, ev.mudo))

proc tratarEventoDll(nz: EventoNeonizeCh) =
  ## Evento da DLL: ligação recebida reserva a vaga (uma por vez; com outra em curso, recusa sozinha).
  if nz.nome == "incoming":
    case reservarChamada(nz.id)
    of rvMesmaChamada: return
    of rvOcupado:
      enviarComando(CMD_CHAMADA_RECUSAR_OUTRA, nz.id)   # não há ligação em espera: a 2ª é recusada
      return
    of rvOk: geracao = geracaoChamada()
  for ev in traduzirEventoNeonize(nz, cham, epochTime()): tratarEvento(ev)

proc drenarEventos() =
  var nz: EventoNeonizeCh
  while proximoEventoNeonizeCh(nz):
    try: tratarEventoDll(nz)
    except Exception: registrarExcecao("Erro ao tratar evento de ligação da DLL")
  var s = ""
  while proximoEventoChamada(s):
    var ev: EventoChamada
    try:
      if decodificar(s, ev): tratarEvento(ev)
    except Exception:
      registrarExcecao("Erro ao tratar evento de ligação")

proc aoTimer() =
  somChamadaTick()
  let agora = epochTime()
  # Vigias locais: mesmo que o aviso de fim da rede se perca, nada fica tocando nem chamando para sempre.
  if cham.ativa and not encerrando and not atendendo:
    if cham.direcao == dirEntrada and cham.fase == faseRecebendo and agora - toqueDesde > TEMPO_MAX_TOQUE_SEG:
      pedirEncerrar()
      fecharLigacaoLocal("Ligação perdida de " & nomeExibido(cham) & ".")
      return
    if cham.direcao == dirSaida and cham.fase in {faseChamando, faseTocando} and not pedindo and
       agora - toqueDesde > TEMPO_MAX_CHAMANDO_SEG:
      pedirEncerrar()
      fecharLigacaoLocal(nomeExibido(cham) & " não atendeu.")
      return
  if cham.ativa and encerrando and epochTime() - encerrandoDesde > ESPERA_FIM_FORCADO_SEG:
    fecharLigacaoLocal(textoFimLocal())
  if pedindo and epochTime() - pedidoDesde > ESPERA_PEDIDO_SEG:
    if cham.ativa: pedirEncerrar()   # se a ligação surgir depois, o worker a desliga (geração vencida)
    fecharLigacaoLocal("O WhatsApp não respondeu ao pedido de ligação. Verifique a internet.")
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
proc focarOutroBotao(atual: HWND) =
  let outro = if atual == hwndBtnA: hwndBtnB else: hwndBtnA
  if visivel(outro): discard SetFocus(outro)

proc procBotao(hwnd: HWND, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.stdcall.} =
  ## Teclado dos botões: Control D, Enter, Esc e Tab (a janela não tem gerenciador de diálogo).
  if msg == WM_KEYDOWN:
    let repetida = (lp and (1 shl 30)) != 0
    if wp == ord('D').WPARAM and tecla(VK_CONTROL) and not tecla(VK_SHIFT) and not tecla(VK_MENU):
      if not repetida: acaoMicrofone()
      return 0
    if wp == VK_RETURN.WPARAM:
      if not repetida: discard SendMessageW(hwnd, BM_CLICK, 0, 0)
      return 0
    if wp == VK_ESCAPE.WPARAM:
      if not repetida and cham.ativa and cham.fase in {faseRecebendo, faseChamando, faseTocando}: acaoEncerrar()
      return 0
    if wp == VK_TAB.WPARAM:
      focarOutroBotao(hwnd)
      return 0
  elif msg == WM_CHAR:
    if wp == VK_RETURN.WPARAM or wp == VK_ESCAPE.WPARAM or wp == VK_TAB.WPARAM or wp == 4:   # 4 = Control D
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
    return 0
  of WM_CLOSE:
    # Alt+F4 / fechar: enquanto toca equivale a recusar; em ligação, a encerrar (FECHAR_JANELA_RECUSA).
    if cham.ativa:
      if FECHAR_JANELA_RECUSA: acaoEncerrar()
    else: discard ShowWindow(hwnd, SW_HIDE)
    return 0
  of WM_KEYDOWN:
    let repetida = (lp and (1 shl 30)) != 0
    if wp == VK_TAB.WPARAM and cham.ativa:
      discard SetFocus(if visivel(hwndBtnA): hwndBtnA else: hwndBtnB)
      return 0
    if wp == VK_ESCAPE.WPARAM and not repetida and cham.ativa and cham.fase in {faseRecebendo, faseChamando, faseTocando}:
      acaoEncerrar()
      return 0
    if wp == ord('D').WPARAM and not repetida and tecla(VK_CONTROL) and not tecla(VK_SHIFT) and not tecla(VK_MENU):
      acaoMicrofone()
      return 0
  of WM_SETFOCUS:
    if cham.ativa:
      discard SetFocus(if visivel(hwndBtnA): hwndBtnA else: hwndBtnB)
    return 0
  of WM_ACTIVATE:
    if (wp and 0xFFFF) != WA_INACTIVE.WPARAM and cham.ativa:
      discard SetFocus(if visivel(hwndBtnA): hwndBtnA else: hwndBtnB)
    return 0
  of WM_DESTROY:
    for a in AcaoAtalho: soltarAtalho(a)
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
  let estiloEx = (WS_EX_APPWINDOW or WS_EX_NOACTIVATE).DWORD
  discard AdjustWindowRectEx(addr area, estilo, FALSE, estiloEx)
  let w = area.right - area.left
  let h = area.bottom - area.top
  let (x, y) = calcularPosicaoCanto(w, h)
  hwndJan = CreateWindowExW(estiloEx, NOME_CLASSE, "Ligação", estilo, x, y, w, h, 0, 0, hInst, nil)
  if hwndJan == 0: return

  template filho(classe, texto: string, estiloExtra: DWORD, id: int): HWND =
    CreateWindowExW(0, classe, texto, WS_CHILD or estiloExtra, 0, 0, 0, 0, hwndJan, cast[HMENU](id), hInst, nil)
  hwndTexto = filho("STATIC", "", WS_VISIBLE or SS_LEFT, 0)
  hwndInfo = filho("STATIC", "", WS_VISIBLE or SS_LEFT, 0)
  hwndBtnA = filho("BUTTON", "Atender", WS_TABSTOP or BS_PUSHBUTTON, ID_BTN_A)
  hwndBtnB = filho("BUTTON", "Recusar", WS_TABSTOP or BS_PUSHBUTTON, ID_BTN_B)
  hwndDica = filho("STATIC", "", WS_VISIBLE or SS_LEFT, 0)
  discard MoveWindow(hwndTexto, 20, 16, (LARG_CLIENTE - 40).int32, 56, TRUE)
  discard MoveWindow(hwndInfo, 20, 76, (LARG_CLIENTE - 40).int32, 30, TRUE)
  discard MoveWindow(hwndDica, 20, 200, (LARG_CLIENTE - 40).int32, 56, TRUE)

  let fonte = CreateFontW(-20, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                          CLEARTYPE_QUALITY, DEFAULT_PITCH or FF_DONTCARE, "Segoe UI")
  for hc in [hwndTexto, hwndInfo, hwndBtnA, hwndBtnB, hwndDica]:
    discard SendMessageW(hc, WM_SETFONT, cast[WPARAM](fonte), 1)
  procOriginalBotao = cast[WNDPROC](SetWindowLongPtrW(hwndBtnA, GWLP_WNDPROC, cast[LONG_PTR](procBotao)))
  discard SetWindowLongPtrW(hwndBtnB, GWLP_WNDPROC, cast[LONG_PTR](procBotao))
  janelaCriada = true
  hwndPai = pai
  definirJanelaChamada(hwndJan)
  drenarEventos()        # algum evento pode ter chegado antes da janela existir
