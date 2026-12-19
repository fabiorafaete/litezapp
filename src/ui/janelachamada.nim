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
##   Encerrar  |  em ligação: Microfone ativado/desativado (alterna e fala), Câmera ligada/desligada,
##   Compartilhar som do PC / Parar som do PC (somdopc.nim: seletor da fonte e captura), Adicionar participante,
##   Levantar a mão / Abaixar a mão (só em chamada em grupo), Encerrar.
##
## Chamada em grupo: a lista "Participantes da ligação" aparece quando há mais alguém na chamada ou sendo chamado
##   (setas percorrem; "Nome — Ligando...", "— Microfone ativado", "— Silenciado") e vem primeiro no Tab. Quem atende,
##   recusa, sai ou muda o microfone é anunciado. "Adicionar participante" abre os contatos (encaminhar.nim) e
##   convida o escolhido; numa ligação 1:1 isso a transforma em chamada em grupo.
##   Mão levantada (Alt H alterna a sua): quem levanta sobe para o topo da lista, por ordem de chegada
##   ("João com a mão levantada, microfone ativado"); ao abaixar, volta ao lugar de antes.
##   Menu de contexto (Aplicações) do participante: Ver vídeo, Abrir conversa com..., Bloquear.
##
## Chamada por link (você é o host): a lista "Aguardando aprovação" só aparece com alguém esperando e vem antes
##   dos participantes no Tab. Pedido novo toca um som e é falado. Control A aprova quem está selecionado,
##   Control Shift A aprova todos que couberem; o menu de contexto tem Aprovar e Recusar. Esvaziou: a lista some e o
##   foco vai para os participantes.
##
## Vídeo (videochamada.nim): com câmera ligada de qualquer lado, a mesma janela cresce e mostra o palco (vídeo do outro
##   lado, com a sua câmera em miniatura no canto); sem vídeo dos dois lados, volta ao tamanho da ligação de voz.
##   Chamada de vídeo sem câmera no computador vira chamada de voz; recebida, é atendida só recebendo o vídeo.
##
## Teclado:
##   Na janela:            Tab alterna os botões, Enter aciona, Control D liga/desliga o microfone,
##                         Control E liga/desliga a câmera (também na conversa, durante a ligação),
##                         Esc recusa (tocando) ou cancela (chamando); Alt+F4 equivale a recusar/encerrar.
##   De qualquer programa: Alt A atende, Alt R recusa/encerra, Control Shift D microfone.
##                         Se Alt A/R já estiverem registrados por outro programa, usa Control Shift A/R.
##                         F11 é a alternativa para o microfone se Control Shift D estiver ocupado.
##                         Só existem enquanto a ligação está em curso.
import winim/lean
import std/[strutils, times, atomics]
import chamadas, registroligacoes, wppapi, sons, acessibilidade, registro, videochamada, somdopc, contatos, encaminhar, i18n
import convregras
from neonize_ffi import neonizeAdicionarParticipanteDisponivel, neonizeEntrarEmChamadaDisponivel,
  neonizeLinkChamadaDisponivel, neonizeMaoLevantadaDisponivel
from winutil import listaAdicionar, listaTexto, listaSubstituir, leitorDeTelaAtivo, setWinText, darTeclas,
  traduzirTeclaAcesso, escaparTecla
from msgmenu import mostrarPopup
from mencoes import pareceTelefone

const
  NOME_CLASSE = "LiteZappChamada"
  ID_BTN_A = 301
  ID_BTN_B = 302
  ID_BTN_C = 303
  ID_BTN_D = 304   ## som do PC
  ID_BTN_E = 305   ## adicionar participante
  ID_LISTA = 306   ## participantes da chamada
  ID_ESPERA = 307  ## aguardando aprovação (chamada por link)
  ID_BTN_F = 308   ## levantar / abaixar a mão (id próprio: as listas também mandam WM_COMMAND)
  ID_BTN_APROVAR = 309   ## "Aprovar Fulano": logo depois da lista "Aguardando aprovação"
  ID_BTN_RECUSAR_ENTRADA = 310   ## "Recusar Fulano"
  ALT_BOTAO_ESPERA = 34
  ALT_ESPERA = 90             ## lista "Aguardando aprovação"
  ALT_ESPERA_EXTRA = ALT_ESPERA + 46 + 34 + 10   ## o que ela soma à janela compacta (rótulo, lista, botões e espaço)
  ID_TIMER = 7
  TIMER_MS = 250
  ID_TIMER_REGISTRO = 8
  ID_TIMER_ANUNCIOS = 9
  ESPERA_ANUNCIOS_MS = 150   ## a fala sai depois de a janela mudar (título, lista e foco): antes, o leitor a cortava
  ESPERA_REGISTRO_MS = 400   ## o histórico do celular chega às centenas: junta tudo num comando só
  ID_ATALHO_BASE = 9100
  LARG_CLIENTE = 480
  LARG_CLIENTE_CAMERA = 640   ## compacta com três botões lado a lado (câmera ou som do PC)
  LARG_CLIENTE_QUATRO = 800   ## compacta com quatro botões lado a lado
  LARG_CLIENTE_CINCO = 900    ## compacta com cinco botões (câmera, som do PC e adicionar participante)
  LARG_CLIENTE_SEIS = 1040    ## compacta com seis botões (mais levantar a mão)
  ALT_CLIENTE = 270
  ALT_CLIENTE_LISTA = 400     ## compacta com a lista de participantes
  ALT_LISTA = 120
  LARG_LISTA_VIDEO = 220      ## no vídeo, a lista fica à direita do palco
  LARG_VIDEO = 800
  ALT_VIDEO = 600
  ALT_BOTAO = 64
  ESPERA_PEDIDO_SEG = 30.0   ## se a oferta não sair (a DLL desiste em 20 s), a janela fecha

var
  resolverNome*: proc(id: string): string {.nimcall.} = nil
    ## Quem conhece os contatos (chatview.nim): id do WhatsApp -> nome. Vazio = não sei.
  ehProprio*: proc(id: string): bool {.nimcall.} = nil
    ## Quem conhece os contatos (chatview.nim): true quando o id é o do próprio usuário.
  contatosLigacao*: proc(): seq[ItemContatoUi] {.nimcall.} = nil
    ## Quem conhece os contatos (chatview.nim): a lista já carregada, para "Adicionar participante".
  abrirConversaLigacao*: proc(id, nome: string) {.nimcall.} = nil
    ## Quem mostra as conversas (chatview.nim): "Abrir conversa com..." no menu do participante.

  hwndJan, hwndTexto, hwndInfo, hwndDica, hwndBtnA, hwndBtnB, hwndBtnC, hwndBtnD, hwndBtnE, hwndBtnF: HWND
  hwndBtnAprovar, hwndBtnRecusar: HWND   ## aprovar / recusar quem está selecionado em "Aguardando aprovação"
  hwndRotuloLista, hwndLista: HWND        ## "Participantes da ligação"
  procOriginalLista: WNDPROC
  hwndRotuloEspera, hwndEspera: HWND      ## "Aguardando aprovação" (chamada por link; só com alguém esperando)
  procOriginalEspera: WNDPROC
  espera: seq[PessoaEspera]               ## quem pediu para entrar (só o host recebe a lista)
  souAdminChamada: bool                   ## o servidor disse que você administra esta chamada (sala de espera)
  ordemLista: seq[int]                    ## linha da lista -> índice em `participantes` (mãos levantadas no topo)
  fonteJan: HFONT
  participantes: seq[ParticipanteChamada] ## os outros da chamada em grupo (vazio = ligação 1:1)
  presenca: PresencaChamada               ## quem já estava conectado, para anunciar só quem entra
  pessoasLigacao: seq[string]             ## quem participou da ligação em curso (vai para o registro)
  anunciosAposEntrar: seq[string]         ## entradas e saídas enquanto a sua entrada ainda conecta
  anunciosPendentes: seq[string]          ## entradas e saídas a falar no próximo ID_TIMER_ANUNCIOS
  pessoasMudaramEm = 0.0                  ## última entrada ou saída: os microfones não são falados logo depois
  hwndVideo, hwndPip: HWND                ## palco: vídeo do outro lado e miniatura da sua câmera
  hwndPai: HWND                           ## janela principal do LiteZapp
  hwndJanAnterior: HWND = 0               ## janela ativa antes da tela da ligação (restauração de foco Win32)
  hwndCtrlAnterior: HWND = 0              ## controle com foco antes da tela da ligação (leitura imediata no NVDA)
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
  modoVideo = false                       ## janela grande, com o palco
  largCompacta = LARG_CLIENTE
  altCompacta = ALT_CLIENTE
  queroCamera = false                     ## ligar a câmera assim que a ligação tiver id
  videoIniciado = false                   ## chamada de vídeo conectada: câmera de cada lado já decidida
  cameraAutomatica = false                ## câmera ligada sozinha ao atender (a falha fala outro texto)
  avisouSemMpv = false
  participanteVideoId = ""                ## G3: id do participante cujo vídeo está selecionado no palco em grupo

for a in AcaoAtalho: registrado[a] = -1

# ------------------------------------------------------------------------------------------------
# Utilidades
# ------------------------------------------------------------------------------------------------
proc tecla(vk: int): bool = (GetKeyState(vk.int32) and 0x8000) != 0

proc contatoDesconhecido(): string = t("Contato desconhecido", "Unknown contact", "Contacto desconocido")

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
             else: contatoDesconhecido()

proc desconhecido(n: string): bool = n.len == 0 or n == contatoDesconhecido() or pareceTelefone(n)

proc nomeParticipante*(p: ParticipanteChamada): string =
  ## Padrão do WhatsApp: o nome salvo (pelo lid ou pelo telefone); senão o nome que a pessoa definiu,
  ## "~Ana +55 ..." (quem entra pelo navegador, sem conta, só "~Ana"); senão o número.
  result = nomeDe(p.id)
  if desconhecido(result) and p.pn.len > 0:
    let n = nomeDe(p.pn)
    if not desconhecido(n) or result == contatoDesconhecido(): result = n
  if desconhecido(result):
    let perfil = if p.perfil.len > 0: p.perfil else: perfilConhecido(p.id, p.pn)
    if perfil.len > 0: result = nomePeloPerfil(perfil, p.pn)

proc souEu*(id, pn: string): bool =
  ehProprio != nil and (ehProprio(id) or (pn.len > 0 and ehProprio(pn)))

proc listaVisivel(): bool = cham.ativa and participantes.len > 0
proc esperaVisivel(): bool = cham.ativa and espera.len > 0
proc focoEmAguardando(): bool =
  ## Foco na lista "Aguardando aprovação" ou nos botões Aprovar / Recusar logo depois dela.
  GetFocus() in [hwndEspera, hwndBtnAprovar, hwndBtnRecusar]

proc indiceDaLinha(linha: int): int =
  ## Linha da lista "Participantes da ligação" -> índice em `participantes` (-1 = nenhum).
  if linha >= 0 and linha < ordemLista.len and ordemLista[linha] < participantes.len: ordemLista[linha] else: -1

proc participanteSelecionado(): int = indiceDaLinha(int(SendMessageW(hwndLista, LB_GETCURSEL, 0, 0)))

proc nomeEspera(p: PessoaEspera): string = nomeParticipante(ParticipanteChamada(id: p.id, pn: p.pn, perfil: p.perfil))

proc rotuloAtalho(a: AcaoAtalho): string =
  if registrado[a] >= 0: ATALHOS_GLOBAIS[a][registrado[a]].rotulo else: ""

proc textoJanela(w: HWND, t: string) =
  if w != 0: setWinText(w, t)   # mantém a tecla de acesso dos botões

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
proc videoNaChamada(): bool =
  ## Chamada de vídeo, ou alguém com a câmera ligada: só então há vídeo para ver.
  cham.ativa and (cham.video or temVideo(cham))

proc podeMao(): bool =
  ## Levantar a mão: só em chamada em grupo conectada (na de duas pessoas não há a quem pedir a vez).
  cham.ativa and cham.fase == faseEmLigacao and cham.id.len > 0 and (cham.grupo or participantes.len > 0) and
    neonizeMaoLevantadaDisponivel()

proc textoDica(): string =
  var p: seq[string]
  if podeAtender(cham):
    if rotuloAtalho(atAtender).len > 0: p.add t("Atender: ", "Answer: ", "Contestar: ") & rotuloAtalho(atAtender)
    if rotuloAtalho(atRecusar).len > 0: p.add t("Recusar: ", "Decline: ", "Rechazar: ") & rotuloAtalho(atRecusar)
  elif cham.ativa:
    if esperaVisivel():
      p.add t("Aprovar: ", "Approve: ", "Aprobar: ") & ROTULO_ATALHO_APROVAR
      p.add t("Recusar: ", "Decline: ", "Rechazar: ") & ROTULO_ATALHO_RECUSAR_ENTRADA
    if listaVisivel() and videoNaChamada() and selecionarVideoParticipanteDisponivel(): p.add t("Lista (Enter): Ver vídeo", "List (Enter): View video", "Lista (Enter): Ver video")
    if podeMao(): p.add t("Mão: ", "Hand: ", "Mano: ") & ROTULO_ATALHO_MAO
    if podeMudo(cham): p.add t("Microfone: ", "Microphone: ", "Micrófono: ") & ROTULO_ATALHO_MICROFONE_JANELA
    if visivel(hwndBtnC): p.add t("Câmera: ", "Camera: ", "Cámara: ") & ROTULO_ATALHO_CAMERA_JANELA
    if rotuloAtalho(atRecusar).len > 0:
      p.add t("Encerrar: ", "End: ", "Colgar: ") & rotuloAtalho(atRecusar)
  p.join(". ")

proc textoInfo(): string =
  case cham.fase
  of faseRecebendo: (if atendendo: t("Atendendo...", "Answering...", "Contestando...")
                     else: t("Tocando...", "Ringing...", "Sonando..."))
  of faseChamando: t("Chamando...", "Calling...", "Llamando...")
  of faseTocando: t("Tocando...", "Ringing...", "Sonando...")
  of faseConectando: t("Conectando...", "Connecting...", "Conectando...")
  of faseEmLigacao:
    if cham.reconectando: return TEXTO_RECONECTANDO   # padrão do WhatsApp: no lugar do tempo, até voltar
    let s = max(0, int(epochTime() - cham.conectouEm))
    let m = s div 60
    let seg = s mod 60
    (if m >= 60: $(m div 60) & ":" & align($(m mod 60), 2, '0') else: $m) & ":" & align($seg, 2, '0') &
      (if cham.mudo: t(" — microfone desativado", " — microphone off", " — micrófono desactivado")
       else: t(" — microfone ativado", " — microphone on", " — micrófono activado")) &
      (if cham.camera: t(" — câmera ligada", " — camera on", " — cámara activada")
       elif cham.video: t(" — câmera desligada", " — camera off", " — cámara desactivada") else: "") &
      (if somPcAtivo(): t(" — som do PC compartilhado", " — PC sound shared", " — sonido del PC compartido") else: "")
  of faseNenhuma: ""

proc calcularPosicaoCanto(w, h: int32): tuple[x, y: int32] =
  var areaTrab = RECT(left: 0, top: 0, right: GetSystemMetrics(SM_CXSCREEN), bottom: GetSystemMetrics(SM_CYSCREEN))
  discard SystemParametersInfoW(SPI_GETWORKAREA, 0, addr areaTrab, 0)
  result.x = max(areaTrab.left, areaTrab.right - w - 16)
  result.y = max(areaTrab.top, areaTrab.bottom - h - 16)

proc botoesDaJanela(): array[6, HWND] =
  ## Todos os botões, na ordem do Tab (padrão do WhatsApp): microfone (ou Atender), câmera, som do PC,
  ## adicionar participante, levantar a mão e, por último, encerrar (ou Recusar).
  [hwndBtnA, hwndBtnC, hwndBtnD, hwndBtnE, hwndBtnF, hwndBtnB]

proc botoesVisiveis(): seq[HWND] =
  ## Ordem do Tab: aguardando aprovação (a lista, Aprovar e Recusar), participantes e os botões.
  for h in [hwndEspera, hwndBtnAprovar, hwndBtnRecusar, hwndLista]:
    if visivel(h): result.add h
  for h in botoesDaJanela():
    if visivel(h): result.add h

proc dispor() =
  ## Posição de tudo a partir do tamanho atual da janela (WM_SIZE): compacto (voz) ou com o palco (vídeo).
  if not janelaCriada: return
  var rc: RECT
  discard GetClientRect(hwndJan, addr rc)
  let w = int(rc.right)
  let h = int(rc.bottom)
  var yBotoes: int
  if modoVideo:
    yBotoes = max(140, h - ALT_BOTAO - 12)
    let topoPalco = 70
    let altPalco = max(40, yBotoes - 36 - topoPalco)
    let largLista = if listaVisivel() or esperaVisivel(): LARG_LISTA_VIDEO + 12 else: 0
    let largPalco = w - 32 - largLista
    var topoLista = topoPalco
    if esperaVisivel():
      discard MoveWindow(hwndRotuloEspera, int32(w - 16 - LARG_LISTA_VIDEO), int32(topoLista), LARG_LISTA_VIDEO, 24, TRUE)
      discard MoveWindow(hwndEspera, int32(w - 16 - LARG_LISTA_VIDEO), int32(topoLista + 26), LARG_LISTA_VIDEO, ALT_ESPERA, TRUE)
      let meio = (LARG_LISTA_VIDEO - 8) div 2
      discard MoveWindow(hwndBtnAprovar, int32(w - 16 - LARG_LISTA_VIDEO), int32(topoLista + 30 + ALT_ESPERA), int32(meio), ALT_BOTAO_ESPERA, TRUE)
      discard MoveWindow(hwndBtnRecusar, int32(w - 16 - LARG_LISTA_VIDEO + meio + 8), int32(topoLista + 30 + ALT_ESPERA), int32(meio), ALT_BOTAO_ESPERA, TRUE)
      topoLista += 26 + ALT_ESPERA + 4 + ALT_BOTAO_ESPERA + 10
    if listaVisivel():
      discard MoveWindow(hwndRotuloLista, int32(w - 16 - LARG_LISTA_VIDEO), int32(topoLista), LARG_LISTA_VIDEO, 24, TRUE)
      discard MoveWindow(hwndLista, int32(w - 16 - LARG_LISTA_VIDEO), int32(topoLista + 26), LARG_LISTA_VIDEO,
                         int32(max(40, altPalco - 26 - (topoLista - topoPalco))), TRUE)
    discard MoveWindow(hwndTexto, 16, 6, int32(w - 32), 30, TRUE)
    discard MoveWindow(hwndInfo, 16, 38, int32(w - 32), 28, TRUE)
    discard MoveWindow(hwndVideo, 16, int32(topoPalco), int32(largPalco), int32(altPalco), TRUE)
    let lp = largPalco * 22 div 100
    let ap = lp * 9 div 16
    discard SetWindowPos(hwndPip, HWND_TOP, int32(16 + largPalco - lp - 10), int32(topoPalco + altPalco - ap - 10),
                         int32(lp), int32(ap), SWP_NOACTIVATE)
    discard MoveWindow(hwndDica, 16, int32(yBotoes - 32), int32(w - 32), 28, TRUE)
  else:
    yBotoes = 120
    var y = 112
    discard MoveWindow(hwndTexto, 20, 16, int32(w - 40), 56, TRUE)
    discard MoveWindow(hwndInfo, 20, 76, int32(w - 40), 30, TRUE)
    if esperaVisivel():
      discard MoveWindow(hwndRotuloEspera, 20, int32(y), int32(w - 40), 24, TRUE)
      discard MoveWindow(hwndEspera, 20, int32(y + 26), int32(w - 40), ALT_ESPERA, TRUE)
      let meio = (w - 40 - 12) div 2
      discard MoveWindow(hwndBtnAprovar, 20, int32(y + 30 + ALT_ESPERA), int32(meio), ALT_BOTAO_ESPERA, TRUE)
      discard MoveWindow(hwndBtnRecusar, int32(32 + meio), int32(y + 30 + ALT_ESPERA), int32(meio), ALT_BOTAO_ESPERA, TRUE)
      y += 26 + ALT_ESPERA + 4 + ALT_BOTAO_ESPERA + 10
      yBotoes = y
    if listaVisivel():
      discard MoveWindow(hwndRotuloLista, 20, int32(y), int32(w - 40), 24, TRUE)
      discard MoveWindow(hwndLista, 20, int32(y + 26), int32(w - 40), ALT_LISTA, TRUE)
      yBotoes = y + 26 + ALT_LISTA + 12
    discard MoveWindow(hwndDica, 20, int32(yBotoes + ALT_BOTAO + 16), int32(w - 40), 56, TRUE)
  var botoes: seq[HWND]
  for hb in botoesVisiveis():
    if hb notin [hwndLista, hwndEspera, hwndBtnAprovar, hwndBtnRecusar]: botoes.add hb
  if botoes.len > 0:
    let larg = (w - 40 - 12 * (botoes.len - 1)) div botoes.len
    for i, hb in botoes:
      discard MoveWindow(hb, int32(20 + i * (larg + 12)), int32(yBotoes), int32(larg), ALT_BOTAO, TRUE)

proc botaoCameraVisivel(): bool = podeCamera(cham) and videoDisponivel()
proc botaoSomPcVisivel(): bool = podeSomPc(cham) and somPcDisponivel()
proc botaoAdicionarVisivel(): bool = podeAdicionarParticipante(cham) and neonizeAdicionarParticipanteDisponivel()

proc larguraCompacta(): int =
  ## Dois botões fixos (microfone e encerrar) mais câmera, som do PC, adicionar participante e mão, quando aparecem.
  case ord(botaoCameraVisivel()) + ord(botaoSomPcVisivel()) + ord(botaoAdicionarVisivel()) + ord(podeMao())
  of 0: LARG_CLIENTE
  of 1: LARG_CLIENTE_CAMERA
  of 2: LARG_CLIENTE_QUATRO
  of 3: LARG_CLIENTE_CINCO
  else: LARG_CLIENTE_SEIS

proc vendoVideoDe(p: ParticipanteChamada): bool =
  participanteVideoId.len > 0 and mesmoParticipante(p, participanteVideoId, "")

proc nomePalcoVideo(): string =
  if participanteVideoId.len > 0:
    let i = acharParticipante(participantes, participanteVideoId)
    if i >= 0: return nomeParticipante(participantes[i])
  cham.nome

proc preencherLista() =
  ## Atualiza o texto ao lado de cada nome sem tirar a seleção (o leitor de tela relê só o item que mudou).
  ## Mãos levantadas no topo (ordemExibicao): quando a ordem muda, a seleção continua na mesma pessoa.
  let nova = ordemExibicao(participantes)
  let n = int(SendMessageW(hwndLista, LB_GETCOUNT, 0, 0))
  let sel = int(SendMessageW(hwndLista, LB_GETCURSEL, 0, 0))
  if n != participantes.len or nova != ordemLista:
    let mesmo = if n == participantes.len: indiceDaLinha(sel) else: -1
    ordemLista = nova
    discard SendMessageW(hwndLista, WM_SETREDRAW, 0, 0)
    discard SendMessageW(hwndLista, LB_RESETCONTENT, 0, 0)
    for i in ordemLista:
      let p = participantes[i]
      listaAdicionar(hwndLista, rotuloParticipante(nomeParticipante(p), p, vendoVideoDe(p)))
    if participantes.len > 0:
      let linha = if mesmo >= 0: ordemLista.find(mesmo) else: clamp(sel, 0, participantes.high)
      discard SendMessageW(hwndLista, LB_SETCURSEL, WPARAM(linha), 0)
    discard SendMessageW(hwndLista, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndLista, nil, TRUE)
    return
  for linha, i in ordemLista:
    let p = participantes[i]
    let t = rotuloParticipante(nomeParticipante(p), p, vendoVideoDe(p))
    if t != listaTexto(hwndLista, linha): listaSubstituir(hwndLista, linha, t)
  if sel >= 0: discard SendMessageW(hwndLista, LB_SETCURSEL, WPARAM(sel), 0)

proc rotularBotoesEspera() =
  ## "Aprovar Fulano" / "Recusar Fulano": o nome de quem está selecionado na lista (padrão do WhatsApp, um par
  ## de botões por pedido).
  let i = int(SendMessageW(hwndEspera, LB_GETCURSEL, 0, 0))
  let nome = if i >= 0 and i < espera.len: " " & escaparTecla(nomeEspera(espera[i])) else: ""
  textoJanela(hwndBtnAprovar, t("Aprovar", "Approve", "Aprobar") & nome)
  textoJanela(hwndBtnRecusar, t("Recusar", "Decline", "Rechazar") & nome)

proc preencherEspera() =
  ## Lista "Aguardando aprovação": um nome por linha, na ordem em que pediram para entrar.
  defer: rotularBotoesEspera()
  var linhas: seq[string]
  for p in espera: linhas.add nomeEspera(p)
  let n = int(SendMessageW(hwndEspera, LB_GETCOUNT, 0, 0))
  var igual = n == linhas.len
  if igual:
    for i, l in linhas:
      if listaTexto(hwndEspera, i) != l: igual = false
  if igual: return
  let sel = int(SendMessageW(hwndEspera, LB_GETCURSEL, 0, 0))
  discard SendMessageW(hwndEspera, WM_SETREDRAW, 0, 0)
  discard SendMessageW(hwndEspera, LB_RESETCONTENT, 0, 0)
  for l in linhas: listaAdicionar(hwndEspera, l)
  if linhas.len > 0: discard SendMessageW(hwndEspera, LB_SETCURSEL, WPARAM(clamp(sel, 0, linhas.high)), 0)
  discard SendMessageW(hwndEspera, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(hwndEspera, nil, TRUE)

proc posicionarBotoes() =
  let a = rotuloBotaoA(cham.fase, cham.mudo)
  let b = rotuloBotaoB(cham.fase, cham.direcao)
  let c = botaoCameraVisivel()
  let d = botaoSomPcVisivel()
  let e = botaoAdicionarVisivel()
  let m = podeMao()
  let l = listaVisivel()
  let ev = esperaVisivel()
  if ev: preencherEspera()
  discard ShowWindow(hwndRotuloEspera, if ev: SW_SHOW else: SW_HIDE)
  discard ShowWindow(hwndEspera, if ev: SW_SHOW else: SW_HIDE)
  discard ShowWindow(hwndBtnAprovar, if ev: SW_SHOW else: SW_HIDE)
  discard ShowWindow(hwndBtnRecusar, if ev: SW_SHOW else: SW_HIDE)
  discard ShowWindow(hwndRotuloLista, if l: SW_SHOW else: SW_HIDE)
  discard ShowWindow(hwndLista, if l: SW_SHOW else: SW_HIDE)
  if l: preencherLista()
  discard ShowWindow(hwndBtnE, if e: SW_SHOW else: SW_HIDE)
  discard ShowWindow(hwndBtnF, if m: SW_SHOW else: SW_HIDE)
  if m: textoJanela(hwndBtnF, rotuloBotaoMao(cham.minhaMao))
  discard ShowWindow(hwndBtnA, if a.len > 0: SW_SHOW else: SW_HIDE)
  discard ShowWindow(hwndBtnB, if b.len > 0: SW_SHOW else: SW_HIDE)
  discard ShowWindow(hwndBtnC, if c: SW_SHOW else: SW_HIDE)
  discard ShowWindow(hwndBtnD, if d: SW_SHOW else: SW_HIDE)
  if a.len > 0: textoJanela(hwndBtnA, a)
  if b.len > 0: textoJanela(hwndBtnB, b)
  if c: textoJanela(hwndBtnC, rotuloCamera(cham.camera or queroCamera))
  if d: textoJanela(hwndBtnD, rotuloSomPc(somPcAtivo()))
  dispor()

proc ajustarModo() =
  ## Cresce para o palco quando algum lado liga a câmera; volta ao tamanho da voz quando os dois desligam.
  let querVideo = temVideo(cham)
  let larg = larguraCompacta()
  let alt = (if listaVisivel(): ALT_CLIENTE_LISTA else: ALT_CLIENTE) + (if esperaVisivel(): ALT_ESPERA_EXTRA else: 0)
  if querVideo == modoVideo and (querVideo or (larg == largCompacta and alt == altCompacta)): return   # no vídeo, vale o tamanho do usuário
  modoVideo = querVideo
  if not modoVideo:
    largCompacta = larg
    altCompacta = alt
  var estilo = GetWindowLongPtrW(hwndJan, GWL_STYLE)
  if modoVideo: estilo = estilo or LONG_PTR(WS_THICKFRAME or WS_MAXIMIZEBOX)
  else:
    estilo = estilo and not LONG_PTR(WS_THICKFRAME or WS_MAXIMIZEBOX)
    if IsZoomed(hwndJan) != 0: discard ShowWindow(hwndJan, SW_RESTORE)
  discard SetWindowLongPtrW(hwndJan, GWL_STYLE, estilo)
  var area = if modoVideo: RECT(left: 0, top: 0, right: LARG_VIDEO, bottom: ALT_VIDEO)
             else: RECT(left: 0, top: 0, right: int32(largCompacta), bottom: int32(altCompacta))
  # DWORD do winim é int32: estilos com WS_POPUP (bit 31) estouram numa conversão comum.
  discard AdjustWindowRectEx(addr area, cast[DWORD](uint32(estilo and 0xFFFFFFFF)), FALSE,
                             cast[DWORD](uint32(GetWindowLongPtrW(hwndJan, GWL_EXSTYLE) and 0xFFFFFFFF)))
  let w = area.right - area.left
  let h = area.bottom - area.top
  var x, y: int32
  if modoVideo:
    var trab: RECT
    discard SystemParametersInfoW(SPI_GETWORKAREA, 0, addr trab, 0)
    x = max(trab.left, trab.left + (trab.right - trab.left - w) div 2)
    y = max(trab.top, trab.top + (trab.bottom - trab.top - h) div 2)
  else:
    (x, y) = calcularPosicaoCanto(w, h)
  discard SetWindowPos(hwndJan, 0, x, y, w, h, SWP_NOZORDER or SWP_NOACTIVATE or SWP_FRAMECHANGED)

proc atualizarPalco() =
  ajustarModo()
  discard ShowWindow(hwndVideo, if modoVideo: SW_SHOW else: SW_HIDE)
  discard ShowWindow(hwndPip, if modoVideo and cham.camera: SW_SHOW else: SW_HIDE)
  if modoVideo:
    textoJanela(hwndVideo, t("Vídeo de ", "Video of ", "Video de ") & nomePalcoVideo())
    if not mostrarPalcos(cham.cameraOutro, cham.camera) and not avisouSemMpv:
      avisouSemMpv = true
      falar(t("O vídeo não pode ser mostrado: componente libmpv indisponível. A ligação continua.",
              "The video cannot be shown: the libmpv component is unavailable. The call continues.",
              "No se puede mostrar el video: el componente libmpv no está disponible. La llamada sigue."), false)
  else:
    discard mostrarPalcos(false, false)

const TECLAS_DA_CHAMADA = {'H', 'A', 'R'}   ## Alt+H levanta a mão; Alt+A e Alt+R atendem e recusam

proc atualizarTela() =
  if not janelaCriada: return
  var nomesGrupo: seq[string]
  for p in participantes: nomesGrupo.add nomeParticipante(p)
  let titulo = if nomesGrupo.len >= 2: tituloChamadaGrupo(nomesGrupo)
               elif cham.porLink and nomesGrupo.len == 0 and cham.fase == faseEmLigacao:
                 t("Chamada do link: aguardando outras pessoas entrarem", "Call link: waiting for others to join", "Llamada del enlace: esperando a que otros entren")
               elif cham.grupo and cham.fase == faseEmLigacao: tituloChamadaGrupo([nomeExibido(cham)])
               elif cham.fase == faseEmLigacao: t("Ligação com ", "Call with ", "Llamada con ") & nomeExibido(cham)
               elif cham.porLink and cham.naEspera: t("Aguardando aprovação para entrar na chamada", "Waiting for approval to join the call", "Esperando aprobación para entrar en la llamada")
               elif cham.porLink: t("Entrando na chamada do link", "Joining the call link", "Entrando en la llamada del enlace")
               elif cham.reentrada: t("Entrando na ligação com ", "Joining the call with ", "Entrando en la llamada con ") & nomeExibido(cham)
               else: tituloLigacao(nomeExibido(cham), cham.direcao, cham.video, cham.grupo)
  textoJanela(hwndJan, titulo)
  textoJanela(hwndTexto, titulo)
  textoJanela(hwndInfo, textoInfo())
  atualizarPalco()
  posicionarBotoes()
  darTeclas(hwndJan, TECLAS_DA_CHAMADA)
  textoJanela(hwndDica, textoDica())
  segundoMostrado = -1
  if GetActiveWindow() == hwndJan:
    let f = GetFocus()
    if ((f in [hwndEspera, hwndBtnAprovar, hwndBtnRecusar, hwndLista] or f in botoesDaJanela()) and not visivel(f)) or
       f == 0 or f == hwndJan:
      discard SetFocus(if visivel(hwndBtnA): hwndBtnA else: hwndBtnB)

proc salvarFocoAnterior() =
  ## Guarda a janela e o controle com foco antes de ativar a janela da chamada.
  let fg = GetForegroundWindow()
  if fg != 0 and fg != hwndJan and IsChild(hwndJan, fg) == 0:
    hwndJanAnterior = fg
    hwndCtrlAnterior = GetFocus()

proc usuarioNoLiteZapp(): bool =
  ## A janela em primeiro plano é deste programa (a principal, um diálogo ou a da chamada).
  let fg = GetForegroundWindow()
  if fg == 0: return false
  var pid: DWORD
  discard GetWindowThreadProcessId(fg, addr pid)
  pid == GetCurrentProcessId()

proc mostrarJanela(comFoco: bool) =
  ## Com foco: ligação feita aqui, ou recebida/atendida com o usuário no LiteZapp. Sem foco: recebida com outro
  ## programa em primeiro plano (não atrapalha jogo nem o que ele está fazendo; atende pelo atalho global).
  if not janelaCriada: return
  if comFoco: salvarFocoAnterior()
  var rc: RECT
  discard GetWindowRect(hwndJan, addr rc)
  let (x, y) = calcularPosicaoCanto(rc.right - rc.left, rc.bottom - rc.top)
  discard SetWindowPos(hwndJan, HWND_TOPMOST, x, y, 0, 0, SWP_NOSIZE or SWP_NOACTIVATE)
  if comFoco:
    discard ShowWindow(hwndJan, SW_SHOW)
    discard SetForegroundWindow(hwndJan)
    discard SetFocus(if visivel(hwndBtnA): hwndBtnA else: hwndBtnB)
  else:
    discard ShowWindow(hwndJan, SW_SHOWNOACTIVATE)

proc fecharJanela() =
  ## Se o usuário estava na janela da ligação, restaura explicitamente a janela e o controle com foco para o NVDA.
  if not janelaCriada: return
  let fg = GetForegroundWindow()
  let estavaNela = fg == hwndJan or (fg != 0 and IsChild(hwndJan, fg) != 0)
  discard KillTimer(hwndJan, ID_TIMER)
  discard SetWindowPos(hwndJan, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE or SWP_NOACTIVATE)
  discard ShowWindow(hwndJan, SW_HIDE)
  if estavaNela:
    let alvoJan = if hwndJanAnterior != 0 and IsWindow(hwndJanAnterior) != 0 and IsWindowVisible(hwndJanAnterior) != 0:
                    hwndJanAnterior
                  else:
                    hwndPai
    if alvoJan != 0:
      discard SetForegroundWindow(alvoJan)
      if hwndCtrlAnterior != 0 and IsWindow(hwndCtrlAnterior) != 0 and IsWindowVisible(hwndCtrlAnterior) != 0 and
         (hwndCtrlAnterior == alvoJan or IsChild(alvoJan, hwndCtrlAnterior) != 0):
        discard SetFocus(hwndCtrlAnterior)
  hwndJanAnterior = 0
  hwndCtrlAnterior = 0

proc garantirTimer() =
  if janelaCriada: discard SetTimer(hwndJan, ID_TIMER, TIMER_MS.UINT, nil)

proc iniciarToqueProprio() =
  somChamadaIniciar(if cham.grupo: scRecebendoGrupo else: scRecebendo)
  toqueDesde = epochTime()

proc pararToqueProprio() =
  ## Para o loop da ligação (toque recebido ou tom de chamada) na hora.
  somChamadaParar()

proc lembrarPessoa(id: string) =
  let c = canonicoLigacao(id)
  if c.len > 0 and c notin pessoasLigacao and not souEu(c, ""): pessoasLigacao.add c

proc registrarLigacao(motivo: string) =
  ## Guarda a ligação que está terminando. Sem id, ela nem chegou a sair; entrar de novo sem conseguir não conta.
  if not cham.ativa or cham.id.len == 0 or (cham.reentrada and cham.conectouEm <= 0): return
  if not cham.grupo: lembrarPessoa(cham.peer)
  let agora = epochTime()
  let conectou = cham.conectouEm > 0
  enviarComando(CMD_LIGACOES_GRAVAR, codificar(RegistroLigacao(
    id: cham.id, peer: (if cham.grupo: "" else: cham.peer), grupoId: cham.grupoId,
    criador: (if cham.direcao == dirEntrada: cham.peer else: ""), pessoas: pessoasLigacao,
    t: int64(if cham.inicio > 0: cham.inicio else: agora),
    duracaoSeg: (if conectou: int(agora - cham.conectouEm) else: 0),
    feita: cham.direcao == dirSaida and not cham.reentrada, video: cham.video, grupo: cham.grupo or pessoasLigacao.len > 1,
    resultado: resultadoLocal(cham.direcao, conectou, encerrando, motivo), daqui: true)))

proc esquecerAnuncios() =
  anunciosPendentes.setLen(0)
  discard KillTimer(hwndJan, ID_TIMER_ANUNCIOS)

proc falarAnuncios() =
  let texto = anunciosPendentes.join(" ")
  esquecerAnuncios()
  if cham.ativa and texto.len > 0: falar(texto, false)

proc anunciarDepois(frases: openArray[string]) =
  ## Entradas e saídas da ligação. Falar na hora não serve: a janela ainda vai trocar o título, refazer a lista
  ## e talvez o foco, e o leitor de tela lê isso no lugar do anúncio. Mudanças juntas saem numa fala só.
  if frases.len == 0: return
  anunciosPendentes.add frases
  if SetTimer(hwndJan, ID_TIMER_ANUNCIOS, ESPERA_ANUNCIOS_MS, nil) == 0: falarAnuncios()

proc fecharLigacaoLocal(texto: string, motivo = "") =
  ## Encerra a ligação na tela: para os loops e toca o som de fim (uma vez), solta os atalhos e a vaga da
  ## ligação, guarda o registro, esconde a janela e fala o texto.
  registrarLigacao(motivo)
  pessoasLigacao.setLen(0)
  midiaReconectando.store(false)
  cancelarSeletorSomPc()
  pararSomPc()
  participantes.setLen(0)
  espera.setLen(0)
  souAdminChamada = false
  ordemLista.setLen(0)
  presenca = PresencaChamada()
  anunciosAposEntrar.setLen(0)
  pessoasMudaramEm = 0.0
  esquecerAnuncios()
  # Ligação feita que ninguém atendeu: som de "não atendeu" do WhatsApp no lugar do de fim.
  somChamadaFim(semResposta = cham.direcao == dirSaida and cham.conectouEm <= 0 and motivo in ["missed", "unavailable"])
  liberarChamada()
  for a in AcaoAtalho: soltarAtalho(a)
  pararVideo()
  cham = Chamada()
  participanteVideoId = ""
  queroCamera = false
  videoIniciado = false
  cameraAutomatica = false
  atualizarPalco()
  pedindo = false
  pedidoNome = ""
  atendendo = false
  encerrando = false
  fecharJanela()
  if texto.len > 0: falar(texto)

proc textoFimLocal(): string =
  if cham.direcao == dirEntrada and cham.fase == faseRecebendo: t("Ligação recusada.", "Call declined.", "Llamada rechazada.")
  elif cham.fase in {faseChamando, faseTocando}: t("Ligação cancelada.", "Call cancelled.", "Llamada cancelada.")
  else: t("Ligação encerrada.", "Call ended.", "Llamada finalizada.")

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
  # Atendeu pelo atalho global estando no LiteZapp: a janela da chamada vem para o foco. De outro programa, não.
  if GetForegroundWindow() != hwndJan and usuarioNoLiteZapp(): mostrarJanela(comFoco = true)
  falar(t("Atendendo.", "Answering.", "Contestando."))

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
    if cham.ativa: falar(t("Atenda a ligação para alterar o microfone.", "Answer the call to change the microphone.", "Contesta la llamada para cambiar el micrófono."))
    return
  if cham.id.len == 0:
    falar(t("Aguarde a ligação começar para alterar o microfone.", "Wait for the call to start before changing the microphone.", "Espera a que empiece la llamada para cambiar el micrófono."))
    return
  enviarComando(CMD_CHAMADA_MUDO, cham.id & SEP_CH & (if cham.mudo: "0" else: "1"))   # a fala confirma quando a DLL responde

proc idParaSomPc(): string =
  ## Lido depois do seletor: vazio se a ligação acabou (ou deixou de estar conectada) com ele aberto.
  if podeSomPc(cham): cham.id else: ""

proc acaoSomPc() =
  ## Botão "Compartilhar som do PC" / "Parar som do PC". Parar não abre nada: para na hora.
  if somPcAtivo():
    pararSomPc()
    atualizarTela()
    # Com o foco no botão, o leitor de tela lê o rótulo novo; de fora, fala.
    if GetFocus() != hwndBtnD: falar(TEXTO_SOM_PC_PARADO)
    return
  if not podeSomPc(cham):
    if cham.ativa: falar(t("O som do PC pode ser compartilhado depois que a ligação for atendida.", "PC sound can be shared after the call is answered.", "El sonido del PC se puede compartir después de que contesten la llamada."))
    return
  if not somPcDisponivel():
    falar(t("Esta versão do Neonize não compartilha o som do PC. Atualize a DLL da pasta bin.", "This version of Neonize doesn't share PC sound. Update the DLL in the bin folder.", "Esta versión de Neonize no comparte el sonido del PC. Actualiza la DLL de la carpeta bin."))
    return
  let texto = compartilharSomPc(hwndJan, idParaSomPc)
  if not cham.ativa: return
  atualizarTela()
  if visivel(hwndBtnD) and GetForegroundWindow() == hwndJan: discard SetFocus(hwndBtnD)
  if texto.len > 0: falar(texto, false)   # depois do rótulo do botão, que o leitor de tela lê ao voltar o foco

proc limparListaSeSoSobrouOOutro() =
  ## Ligação 1:1 em que ninguém mais entrou (convite que não saiu, recusado ou não atendido): sobra só a pessoa
  ## da ligação e a lista some; a janela volta a ser a da ligação com ela (padrão do WhatsApp).
  if cham.grupo: return
  for p in participantes:
    if p.estado != epConectado: return
  if participantes.len <= 1: participantes.setLen(0)

proc focarParticipante(i: int) =
  let linha = ordemLista.find(i)
  if linha < 0 or not visivel(hwndLista): return
  discard SendMessageW(hwndLista, LB_SETCURSEL, WPARAM(linha), 0)
  discard SetFocus(hwndLista)

proc acaoAdicionar() =
  ## Botão "Adicionar participante": escolhe um contato e o convida. Na 1:1, a ligação vira chamada em grupo.
  if not podeAdicionarParticipante(cham):
    if cham.ativa: falar(t("Atenda a ligação para adicionar participantes.", "Answer the call to add participants.", "Contesta la llamada para añadir participantes."))
    return
  if not neonizeAdicionarParticipanteDisponivel():
    falar(t("Esta versão do Neonize não adiciona participantes. Atualize a DLL da pasta bin.", "This version of Neonize doesn't add participants. Update the DLL in the bin folder.", "Esta versión de Neonize no añade participantes. Actualiza la DLL de la carpeta bin."))
    return
  let lista = if contatosLigacao != nil: contatosLigacao() else: @[]
  if lista.len == 0:
    enviarComando(CMD_LISTAR_CONTATOS)
    falar(t("Carregando os contatos. Tente de novo em instantes.", "Loading contacts. Try again in a moment.", "Cargando los contactos. Inténtalo de nuevo en unos instantes."))
    return
  var ids, nomes: seq[string]
  for c in lista:
    if c.jid.len == 0 or c.jid == cham.peer or acharParticipante(participantes, c.jid) >= 0 or souEu(c.jid, ""):
      continue
    ids.add c.jid
    nomes.add(if c.nomeCompleto.len > 0: c.nomeCompleto else: nomeDe(c.jid))
  if ids.len == 0:
    falar(t("Não há outros contatos para adicionar.", "There are no other contacts to add.", "No hay otros contactos para añadir."))
    return
  let vagas = vagasNaChamada(participantes.len,
                             (if participantes.len == 0 and not cham.grupo and cham.peer.len > 0: 1 else: 0),
                             limiteDaChamada(cham))
  if vagas == 0:
    falar(t("A ligação já está no limite de ", "The call is already at the limit of ", "La llamada ya está en el límite de ") & $limiteDaChamada(cham) & t(" pessoas.", " people.", " personas."))
    return
  # Padrão do WhatsApp: Espaço marca vários ("Selecionado, Nome"); Enter adiciona os marcados (ou o da lista).
  let escolha = escolherDestinos(hwndJan, fonteJan, ids, nomes, "", titulo = ROTULO_ADICIONAR_PARTICIPANTE,
                                 rotuloOk = ROTULO_ADICIONAR_A_LIGACAO, participantes = true, limite = vagas)
  if escolha.len == 0 or not podeAdicionarParticipante(cham):   # cancelou, ou a ligação acabou com o diálogo aberto
    if cham.ativa: discard SetFocus(hwndBtnE)
    return
  if participantes.len == 0 and not cham.grupo and cham.peer.len > 0:   # 1:1: a pessoa da ligação entra na lista
    participantes.add ParticipanteChamada(id: cham.peer, estado: epConectado, mudo: cham.outroMudo, local: true)
  let primeiro = participantes.len
  for alvo in escolha:
    if acharParticipante(participantes, alvo) >= 0: continue
    participantes.add ParticipanteChamada(id: alvo, estado: epLigando, local: true, desde: epochTime())
    enviarComando(CMD_CHAMADA_ADICIONAR, cham.id & SEP_CH & alvo)
  atualizarTela()
  if participantes.len > primeiro:
    focarParticipante(primeiro)   # o leitor de tela lê "Nome — Ligando..."

proc falarAnunciosAposEntrar() =
  ## Entradas e saídas do instante em que você entrava: ditas antes, "Você entrou na ligação." as cortaria.
  if anunciosAposEntrar.len == 0: return
  anunciarDepois(anunciosAposEntrar)
  anunciosAposEntrar.setLen(0)

proc aoParticipantes(texto: string) =
  ## Lista nova da DLL: atualiza os estados e fala quem entrou, recusou, não atendeu ou saiu.
  var frases: seq[string]
  let entrando = cham.fase == faseConectando and (cham.reentrada or cham.direcao == dirEntrada)
  if not cham.grupo and cham.peer.len > 0: comecarPresenca(presenca, cham.peer)
  for m in aplicarListaParticipantes(participantes, texto, souEu, epochTime()):
    if m.tipo in {mpEntrou, mpAtendeu, mpVoltou, mpSaiu}: pessoasMudaramEm = epochTime()
    if not deveAnunciar(presenca, m, cham.fase): continue
    let t = textoMudancaParticipante(nomeParticipante(m.p), m.tipo)
    if cham.grupo and not entrando:
      if m.tipo in {mpEntrou, mpAtendeu}: tocarSom(sEntrouChamada)
      elif m.tipo == mpSaiu: tocarSom(sSaiuChamada)
    if t.len > 0:
      if anuncioEspera(cham, m.tipo): anunciosAposEntrar.add t
      else: frases.add t
  atualizarPresenca(presenca, participantes)
  for p in participantes:              # inclusive quem foi chamado e não atendeu; convite local pode nem ter saído
    if not p.local: lembrarPessoa(if p.pn.len > 0: p.pn else: p.id)
  # Quem recusar ou não atender sai só da lista: a ligação continua com quem já está nela.
  limparListaSeSoSobrouOOutro()
  atualizarTela()
  anunciarDepois(frases)
  if participanteVideoId.len > 0 and acharParticipante(participantes, participanteVideoId) < 0:
    participanteVideoId = ""
    atualizarTela()

proc acaoVerVideoParticipante(idx: int) =
  ## G3: seleciona o participante `idx` da lista para exibir o vídeo dele no palco, anunciando com falar().
  if not cham.ativa or cham.id.len == 0 or idx < 0 or idx >= participantes.len: return
  let p = participantes[idx]
  let nome = nomeParticipante(p)
  if p.estado != epConectado:
    falar(nome & t(" ainda não está conectado na ligação.", " isn't connected to the call yet.", " todavía no está en la llamada."))
    return
  if not selecionarVideoParticipanteDisponivel():
    falar(t("Esta versão da DLL não seleciona vídeo por participante.", "This version of the DLL can't select video by participant.", "Esta versión de la DLL no selecciona el video por participante."))
    return
  let alvo = if p.id.len > 0 and p.pn.len > 0: p.id & "," & p.pn
             elif p.id.len > 0: p.id
             else: p.pn
  let erro = mostrarVideoDe(cham.id, alvo)
  if erro.len > 0:
    escreverLog("LIGACAO video participante: " & erro)
    falar(t("Não foi possível trocar o vídeo para ", "Couldn't switch the video to ", "No se pudo cambiar el video a ") & nome & ".")
    return
  participanteVideoId = if p.id.len > 0: p.id else: p.pn
  if cham.video:
    cham.cameraOutro = true
  preencherLista()
  atualizarTela()
  falar(textoVerVideoDe(nome))

proc contatoDoParticipante(p: ParticipanteChamada): string =
  ## O número (conversa e bloqueio usam o telefone); sem ele, o lid.
  if p.pn.len > 0: p.pn else: p.id

proc acaoAbrirConversa(i: int) =
  if i < 0 or i >= participantes.len: return
  if abrirConversaLigacao == nil: return
  let p = participantes[i]
  abrirConversaLigacao(canonicoLigacao(contatoDoParticipante(p)), nomeParticipante(p))

proc acaoBloquear(i: int) =
  ## Pede confirmação (convregras): bloqueado, o contato não liga nem manda mensagens para você.
  if i < 0 or i >= participantes.len: return
  let p = participantes[i]
  alternarBloqueioContato(hwndJan, canonicoLigacao(contatoDoParticipante(p)), nomeParticipante(p))

proc podeModerar(): bool =
  ## Silenciar e Remover: só para quem administra a chamada em grupo (quem a começou ou criou o link). O servidor
  ## tem a palavra final: se recusar, a resposta é falada (aoModeracao).
  cham.ativa and (cham.grupo or cham.porLink) and not cham.naEspera and
    (souAdminChamada or cham.direcao == dirSaida)

proc acaoModerar(i: int, acao: string) =
  ## "mute": pede ao aparelho da pessoa que desligue o microfone (ela ouve o aviso e pode religar, como no
  ## WhatsApp). "remove": pergunta antes e tira a pessoa da chamada.
  if i < 0 or i >= participantes.len or cham.id.len == 0: return
  let p = participantes[i]
  let nome = nomeParticipante(p)
  if acao == "remove" and MessageBoxW(hwndJan, perguntaRemover(nome), t("Remover", "Remove", "Quitar"),
                                      MB_YESNO or MB_ICONQUESTION or MB_DEFBUTTON2) != IDYES:
    return
  enviarComando(CMD_CHAMADA_MODERAR, cham.id & SEP_CH & p.id & SEP_CH & acao)
  falar(textoModeracaoEnviada(acao, nome))

proc aoModeracao(id, acao: string, aceito: bool) =
  ## Resposta do servidor a Silenciar/Remover. Silenciar aceito não fala aqui: o aviso "Fulano silenciado"
  ## vem quando o aparelho da pessoa desliga o microfone.
  let i = acharParticipante(participantes, id)
  let nome = if i >= 0: nomeParticipante(participantes[i]) else: ""
  if not aceito: falar(textoModeracaoFalhou(acao, nome))
  elif acao == "remove" and nome.len > 0: falar(textoRemovidoDaChamada(nome))

proc menuParticipante() =
  ## Aplicações na lista de participantes, como no WhatsApp: Ver vídeo (só com vídeo na chamada), Silenciar e
  ## Remover (administrador da chamada, também para o convidado do navegador), Abrir conversa com... e Bloquear
  ## (só de quem tem conta: o convidado do navegador não tem conversa nem dá para bloquear).
  let i = participanteSelecionado()
  if i < 0: return
  let p = participantes[i]
  let nome = nomeParticipante(p)
  let moderar = podeModerar() and p.estado == epConectado
  if p.convidado and not videoNaChamada() and not moderar:
    falar(nome & t(" entrou pelo navegador, sem conta do WhatsApp.", " joined from a browser, without a WhatsApp account.", " entró desde el navegador, sin cuenta de WhatsApp."))
    return
  let menu = CreatePopupMenu()
  if menu == 0: return
  if videoNaChamada():
    let flags = if p.estado == epConectado and selecionarVideoParticipanteDisponivel(): UINT(MF_STRING)
                else: UINT(MF_STRING or MF_GRAYED)
    discard AppendMenuW(menu, flags, 1, rotuloVerVideoDe(escaparTecla(nome)))
  if moderar:
    discard AppendMenuW(menu, if p.mudo: UINT(MF_STRING or MF_GRAYED) else: UINT(MF_STRING), 4, rotuloSilenciar(escaparTecla(nome)))
    discard AppendMenuW(menu, MF_STRING, 5, rotuloRemover(escaparTecla(nome)))
  if not p.convidado:
    if abrirConversaLigacao != nil:
      discard AppendMenuW(menu, MF_STRING, 2, t("Abrir conversa com ", "Open chat with ", "Abrir chat con ") & escaparTecla(nome))
    let contato = canonicoLigacao(contatoDoParticipante(p))
    discard AppendMenuW(menu, MF_STRING, 3, (if contatoBloqueado(contato): t("Desbloquear ", "Unblock ", "Desbloquear ")
                                             else: t("Bloquear ", "Block ", "Bloquear ")) & escaparTecla(nome))
  case mostrarPopup(hwndJan, menu)
  of 1: acaoVerVideoParticipante(i)
  of 2: acaoAbrirConversa(i)
  of 3: acaoBloquear(i)
  of 4: acaoModerar(i, "mute")
  of 5: acaoModerar(i, "remove")
  else: discard

proc acionarParticipante() =
  ## Enter (ou clique duplo) num participante: com vídeo na chamada, mostra o dele; na de voz, abre o menu.
  if videoNaChamada(): acaoVerVideoParticipante(participanteSelecionado())
  else: menuParticipante()

# ------------------------------------------------------------------------------------------------
# Chamada por link: "Aguardando aprovação" e mão levantada
# ------------------------------------------------------------------------------------------------
proc focarDepoisDaEspera() =
  ## A fila esvaziou: o foco vai para os participantes (ou para o primeiro botão, sem lista).
  if GetActiveWindow() != hwndJan: return
  if visivel(hwndLista):
    if SendMessageW(hwndLista, LB_GETCURSEL, 0, 0) < 0: discard SendMessageW(hwndLista, LB_SETCURSEL, 0, 0)
    discard SetFocus(hwndLista)
  else: discard SetFocus(if visivel(hwndBtnA): hwndBtnA else: hwndBtnB)

proc vagasParaAprovar(): int =
  ## Quantos ainda cabem na chamada (o limite do servidor menos você e quem já está nela).
  vagasNaChamada(participantes.len, 0, limiteDaChamada(cham))

proc tirarDaEspera(i: int, aprovar: bool) =
  ## Aprova ou recusa espera[i] e já a tira da fila; a próxima lista do servidor confirma.
  let p = espera[i]
  enviarComando(CMD_CHAMADA_APROVAR, cham.id & SEP_CH & p.id & SEP_CH & (if aprovar: "1" else: "0"))
  espera.delete(i)

proc depoisDeAprovar(focoNaEspera: bool) =
  ## O foco volta à lista (a próxima pessoa fica selecionada); sem ninguém, vai para os participantes.
  atualizarTela()
  if espera.len == 0:
    if focoNaEspera: focarDepoisDaEspera()
  elif focoNaEspera: discard SetFocus(hwndEspera)

proc acaoAprovar(aprovar: bool) =
  ## Control A (aprovar), Control R ou Delete (recusar) ou o menu sobre a pessoa selecionada na lista de espera.
  let i = int(SendMessageW(hwndEspera, LB_GETCURSEL, 0, 0))
  if not cham.ativa or cham.id.len == 0 or i < 0 or i >= espera.len: return
  if aprovar and vagasParaAprovar() == 0:
    falar(TEXTO_CHAMADA_CHEIA)
    return
  let nome = nomeEspera(espera[i])
  let focoNaEspera = focoEmAguardando()
  tirarDaEspera(i, aprovar)
  depoisDeAprovar(focoNaEspera)
  falar(textoAprovacao(nome, aprovar))

proc acaoAprovarTodos() =
  ## Control Shift A: aprova, na ordem de chegada, quantos couberem na chamada.
  if not cham.ativa or cham.id.len == 0 or espera.len == 0: return
  let vagas = vagasParaAprovar()
  if vagas == 0:
    falar(TEXTO_CHAMADA_CHEIA)
    return
  let focoNaEspera = focoEmAguardando()
  let aprovados = min(vagas, espera.len)
  for _ in 0 ..< aprovados: tirarDaEspera(0, true)
  depoisDeAprovar(focoNaEspera)
  falar(textoAprovouTodos(aprovados, espera.len))

proc menuEspera(hwnd: HWND) =
  let i = int(SendMessageW(hwnd, LB_GETCURSEL, 0, 0))
  if i < 0 or i >= espera.len: return
  let menu = CreatePopupMenu()
  if menu == 0: return
  discard AppendMenuW(menu, MF_STRING, 1, t("Aprovar", "Approve", "Aprobar") & "\t" & ROTULO_ATALHO_APROVAR)
  discard AppendMenuW(menu, MF_STRING, 2, t("Recusar", "Decline", "Rechazar") & "\t" & ROTULO_ATALHO_RECUSAR_ENTRADA)
  if espera.len > 1:
    discard AppendMenuW(menu, MF_STRING, 3, t("Aprovar todos", "Approve all", "Aprobar a todos") & "\t" & ROTULO_ATALHO_APROVAR_TODOS)
  case mostrarPopup(hwndJan, menu)
  of 1: acaoAprovar(true)
  of 2: acaoAprovar(false)
  of 3: acaoAprovarTodos()
  else: discard

proc aoSalaEspera(texto: string) =
  ## Lista nova da sala de espera (evento "waiting"): mostra ou esconde a lista, toca e fala quem pediu.
  var admin, euNaEspera = false
  let nova = lerSalaEspera(texto, admin, euNaEspera)
  if admin: souAdminChamada = true
  let focoNaEspera = focoEmAguardando()
  if cham.porLink and euNaEspera != cham.naEspera:
    # Você entrou pelo link de outra pessoa: aguarda o criador aprovar; ao sair da espera, a entrada foi aprovada.
    cham.naEspera = euNaEspera
    toqueDesde = epochTime()          # o prazo para conectar conta de novo depois da aprovação
    atualizarTela()
    falar(if euNaEspera: TEXTO_AGUARDANDO_HOST else: TEXTO_ENTRADA_APROVADA)
  let novos = if admin: novasNaEspera(espera, nova) else: @[]
  espera = if admin: nova else: @[]
  atualizarTela()
  if novos.len > 0:
    tocarSom(sNovaNaConversa)
    var nomes: seq[string]
    for p in novos: nomes.add nomeEspera(p)
    anunciarDepois([textoPedidosEntrada(nomes, espera.len)])
  if espera.len == 0 and focoNaEspera: focarDepoisDaEspera()

proc aoMao(peer, detalhe: string) =
  ## Evento "hand": "levantou,eu". A sua confirma o Alt H; a dos outros reordena a lista e é falada.
  let f = detalhe.split(',')
  let levantou = f.len > 0 and f[0] == "1"
  if (f.len > 1 and f[1] == "1") or souEu(peer, ""):
    if cham.minhaMao != levantou:
      cham.minhaMao = levantou
      textoJanela(hwndBtnF, rotuloBotaoMao(levantou))
      falar(textoMinhaMao(levantou))
    return
  let i = acharParticipante(participantes, peer)
  if i < 0 or not marcarMao(participantes, i, levantou): return
  preencherLista()
  falar(textoMao(nomeParticipante(participantes[i]), levantou), false)

proc acaoMao() =
  ## Alt H: levanta ou abaixa a sua mão. A fala sai quando a DLL confirma (aoMao).
  if not cham.ativa: return
  if not neonizeMaoLevantadaDisponivel():
    falar(t("Esta versão da DLL não levanta a mão. Atualize a DLL da pasta bin.", "This version of the DLL can't raise your hand. Update the DLL in the bin folder.", "Esta versión de la DLL no levanta la mano. Actualiza la DLL de la carpeta bin."))
    return
  if not podeMao():
    falar(t("Levantar a mão só funciona em chamada em grupo já conectada.", "Raising your hand only works in a connected group call.", "Levantar la mano solo funciona en una llamada grupal ya conectada."))
    return
  enviarComando(CMD_CHAMADA_MAO, cham.id & SEP_CH & (if cham.minhaMao: "0" else: "1"))

proc aoMudoParticipante(id: string, mudo: bool) =
  let i = acharParticipante(participantes, id)
  if i < 0 or participantes[i].mudo == mudo: return
  participantes[i].mudo = mudo
  preencherLista()
  if deveFalarMudo(participantes[i], cham.conectouEm, pessoasMudaramEm, epochTime()):
    falar(textoMudoParticipante(nomeParticipante(participantes[i]), mudo), false)

proc aoAdicaoFalhou(id, texto: string) =
  let i = acharParticipante(participantes, id)
  let nome = if i >= 0: nomeParticipante(participantes[i]) else: nomeDe(id)
  if i >= 0 and "already connected" in texto:
    # Já está na chamada: fica na lista como conectado, não preso em "Ligando...".
    participantes[i].estado = epConectado
    participantes[i].local = false
  elif i >= 0 and participantes[i].local: participantes.delete(i)
  limparListaSeSoSobrouOOutro()
  atualizarTela()
  falar(textoFalhaAdicionar(nome, texto))   # o erro em si já foi para o log (logarFalhaLigacao)

proc vigiarConvites() =
  ## Convite que nunca apareceu na lista do servidor: depois de TEMPO_MAX_CONVITE_SEG, "não atendeu".
  var i = participantes.high
  var mudou = false
  while i >= 0:
    let p = participantes[i]
    if p.local and p.estado == epLigando and epochTime() - p.desde > TEMPO_MAX_CONVITE_SEG:
      participantes.delete(i)
      mudou = true
      anunciarDepois([textoMudancaParticipante(nomeParticipante(p), mpNaoAtendeu)])
    dec i
  if mudou:
    limparListaSeSoSobrouOOutro()
    atualizarTela()

proc aoFimSomPc() =
  ## Timer da ligação: o aplicativo escolhido fechou ou a captura parou sozinha.
  case verificarSomPc()
  of fspNada, fspSemLigacao: discard    # sem ligação: o aviso de fim da ligação já vem
  of fspFonteFechou:
    atualizarTela()
    falar(textoSomPcFonteFechou(fonteSomPc()))
  of fspParou:
    atualizarTela()
    falar(TEXTO_SOM_PC_PAROU)

proc recursoVideo(m: MomentoVideo): RecursoVideo =
  ## DLL com vídeo e câmera presente? O motivo de não poder vai para o log.
  result = avaliarVideo(videoDisponivel(), existeCamera)
  if result != rvdOk: escreverLog("LIGACAO video: " & $result & " (" & $m & ")")

proc semVideo(m: MomentoVideo): string = textoSemVideo(recursoVideo(m), m)

proc pedirCameraNaRede(ligar: bool) =
  if cham.id.len > 0:
    enviarComando(CMD_CHAMADA_CAMERA, cham.id & SEP_CH & (if ligar: "1" else: "0") & SEP_CH & (if cham.video: "1" else: "0"))

proc ligarCameraLocal(avisarRede: bool): bool =
  ## Abre a câmera e começa a enviar. avisarRede = false só na chamada de vídeo feita (a oferta já é de vídeo).
  if not ligarCamera(cham.id): return false
  cham.camera = true
  if avisarRede: pedirCameraNaRede(true)
  atualizarTela()
  true

proc desligarCameraLocal(falarResultado: bool) =
  desligarCamera()
  queroCamera = false
  cameraAutomatica = false
  if cham.camera:
    cham.camera = false
    pedirCameraNaRede(false)
  atualizarTela()
  if falarResultado and GetFocus() != hwndBtnC: falar(textoCamera(false))

proc acaoCamera() =
  ## Control E e o botão da câmera.
  if not podeCamera(cham):
    if cham.ativa and grupoSoDeVoz(cham): falar(TEXTO_CAMERA_GRUPO_VOZ)
    elif cham.ativa: falar(t("Atenda a ligação para usar a câmera.", "Answer the call to use the camera.", "Contesta la llamada para usar la cámara."))
    return
  if cham.camera or queroCamera:
    desligarCameraLocal(true)
    return
  let aviso = semVideo(mvAlternar)
  if aviso.len > 0:
    falar(aviso)
    return
  cameraAutomatica = false
  if cham.id.len == 0:
    queroCamera = true
    atualizarTela()
    if GetFocus() != hwndBtnC: falar(textoCamera(true))
  elif not ligarCameraLocal(true):
    falar(TEXTO_CAMERA_FALHOU)

proc aoFimCamera(codigo, geracaoMsg: int) =
  ## A thread da câmera terminou sem ser pedida: câmera ocupada, desconectada ou sem codificador.
  if geracaoMsg != geracaoCamera() or not cameraLigada(): return
  let automatica = cameraAutomatica
  escreverLog("LIGACAO video: câmera parou, código " & $codigo)
  desligarCameraLocal(false)
  falar(textoFalhaCamera(automatica, cham.direcao, codigo == CAM_SEM_CAMERA))

proc iniciarVideoConectado(): string =
  ## Chamada de vídeo conectada: o outro lado começa com a câmera ligada; a sua segue cameraAoConectar.
  ## Devolve o aviso a falar depois do "em ligação" (vazio = nada).
  if videoIniciado or not cham.video: return ""
  videoIniciado = true
  cham.cameraOutro = true
  case cameraAoConectar(cham.video, cham.camera, cham.direcao, proc(): RecursoVideo = recursoVideo(mvAtender))
  of ccNada: ""
  of ccLigar:
    if ligarCameraLocal(true):
      cameraAutomatica = true
      ""
    else:
      pedirCameraNaRede(false)
      TEXTO_SEM_CAMERA_ATENDER
  of ccSoReceber:
    pedirCameraNaRede(false)
    TEXTO_SEM_CAMERA_ATENDER

proc chamadaAtiva*(): bool = cham.ativa or pedindo

proc alternarMicrofoneLigacao*() =
  ## Control D na conversa e na janela da ligação.
  acaoMicrofone()

proc alternarCameraLigacao*() =
  ## Control E na conversa e na janela da ligação.
  acaoCamera()

proc solicitarLigacao*(chatId, nome: string, videoPedido: bool) =
  ## Botão/atalho de ligar na conversa aberta. A janela abre NA HORA em "Chamando..." e o pedido segue ao servidor
  ## em segundo plano; a confirmação (ou o motivo de uma recusa) volta como evento.
  ## Chamada de vídeo sem câmera (ou sem suporte a vídeo na DLL) vira chamada de voz, avisando antes.
  ## `chatId` "a,b,c": ligação em grupo feita só com contatos (aba Ligações); `nome` traz os nomes deles.
  if not janelaCriada:
    falar(t("Não foi possível abrir a janela da ligação.", "Could not open the call window.", "No se pudo abrir la ventana de la llamada."))
    return
  let perm = validarInicio(ContextoInicio(alvo: chatId,
                                          proprio: ehProprio != nil and ehProprio(chatId),
                                          conectado: true, reconectando: false, emChamada: false))
  if not perm.permitido:
    falar(perm.motivo)
    return
  if chamadaAtiva() or not reservarLigacaoSaida():
    falar(t("Você já está em uma ligação.", "You are already in a call.", "Ya estás en una llamada."))
    return
  var aviso = if videoPedido: semVideo(mvLigar) else: ""
  let video = videoPedido and aviso.len == 0
  if aviso.len > 0: aviso.add " "
  geracao = geracaoChamada()
  let grupo = classificarAlvo(chatId) == alvoGrupo
  let soContatos = ',' in chatId
  if soContatos:
    for p in chatId.split(','): lembrarPessoa(p)
  let nomeRes = if soContatos: nome else: nomeDe(chatId)
  let nomeInicial = if nomeRes.len > 0 and not pareceTelefone(nomeRes) and nomeRes != contatoDesconhecido(): nomeRes
                    elif nome.len > 0: nome
                    else: nomeRes
  pedindo = true
  pedidoAlvo = chatId
  pedidoNome = nomeInicial
  pedidoVideo = video
  pedidoDesde = epochTime()
  cham = Chamada(ativa: true, direcao: dirSaida, video: video, grupo: grupo, peer: (if grupo: "" else: canonicoLigacao(chatId)),
                 grupoId: (if grupo and not soContatos: chatId else: ""), nome: nomeInicial,
                 fase: faseChamando, inicio: epochTime())
  atendendo = false
  encerrando = false
  queroCamera = video
  somChamadaIniciar(scChamando)            # tom de chamada no instante do pedido, antes da rede responder
  toqueDesde = epochTime()
  garantirTimer()
  sincronizarAtalhos()
  atualizarTela()
  mostrarJanela(comFoco = true)
  # Com o foco na janela, o leitor de tela já lê o título ("Ligando para..."): só o aviso de câmera é falado.
  if GetForegroundWindow() == hwndJan:
    if aviso.len > 0: falar(aviso.strip(), false)
  else:
    falar(aviso & tituloLigacao(nomeExibido(cham), dirSaida, video, grupo) & ".")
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
  if n.len > 0 and n != contatoDesconhecido() and not pareceTelefone(n) and
     (cham.nome.len == 0 or pareceTelefone(cham.nome) or cham.nome == contatoDesconhecido()):
    cham.nome = n
    if cham.direcao == dirSaida and not cham.grupo: pedidoNome = n
    atualizarTela()

proc novaChamada(ev: EventoChamada) =
  cham = Chamada(ativa: true, id: ev.id, direcao: ev.direcao, video: ev.video, grupo: ev.grupo, peer: ev.peer,
                 grupoId: ev.grupoId, fase: ev.fase, mudo: false, inicio: epochTime())
  calcularNomes(ev)
  atendendo = false
  encerrando = false
  pedindo = false
  garantirTimer()
  sincronizarAtalhos()
  atualizarTela()
  let comFoco = usuarioNoLiteZapp()
  mostrarJanela(comFoco)
  if ev.direcao == dirEntrada:
    iniciarToqueProprio()
    let rotA = rotuloAtalho(atAtender)
    let rotR = rotuloAtalho(atRecusar)
    let dicaA = if rotA.len > 0: rotA else: t("use o botão Atender", "use the Answer button", "usa el botón Contestar")
    let dicaR = if rotR.len > 0: rotR else: t("use o botão Recusar", "use the Decline button", "usa el botón Rechazar")
    # Com foco, o leitor de tela lê a janela primeiro; o aviso (com os atalhos) vem depois, sem cortá-la.
    falar(textoAvisoEntrada(nomeExibido(cham), ev.video, ev.grupo, dicaA, dicaR), not comFoco)
  elif not comFoco:   # com foco, o leitor de tela já lê o título da janela
    falar(tituloLigacao(nomeExibido(cham), dirSaida, ev.video, ev.grupo) & ".")

proc aoFase(ev: EventoChamada) =
  let antes = cham.fase
  if cham.direcao == dirSaida: pedindo = false        # o servidor confirmou que a chamada existe
  if ev.id.len > 0 and ev.id != cham.id:
    cham.id = ev.id
    revelarIdChamada(ev.id)
    if queroCamera:                       # a câmera pedida antes de a ligação ter id
      queroCamera = false
      if not ligarCameraLocal(not cham.video): falar(TEXTO_CAMERA_FALHOU, false)
  if ev.peer.len > 0 and (ev.peer != cham.peer or cham.nome.len == 0 or pareceTelefone(cham.nome) or
                          cham.nome == contatoDesconhecido()):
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
    let avisoVideo = iniciarVideoConectado()
    tocarSom(sConectou)
    falar(if cham.reentrada or cham.porLink: t("Você entrou na ligação.", "You joined the call.", "Entraste en la llamada.")
          else: textoAtendida(cham.direcao, cham.nome))
    if avisoVideo.len > 0: falar(avisoVideo, false)
    falarAnunciosAposEntrar()
    if INICIAR_MICROFONE_MUDO and cham.id.len > 0: enviarComando(CMD_CHAMADA_MUDO, cham.id & SEP_CH & "1")
  of faseRecebendo, faseNenhuma: discard
  of faseChamando, faseTocando:
    # Ligação feita: "Chamando..." / "Tocando..." ficam na linha de estado da janela (o leitor de tela lê ao
    # passar por ela). Falar a cada passo repetia o que o título da janela já tinha dito ao abrir.
    if cham.direcao != dirSaida:
      let t = textoFase(ev.fase, cham.nome)
      if t.len > 0: falar(t)
  else:
    let t = textoFase(ev.fase, cham.nome)
    if t.len > 0: falar(t)
  sincronizarAtalhos()
  atualizarTela()

proc aoFim(ev: EventoChamada) =
  midiaReconectando.store(false)
  if not cham.ativa:
    pedindo = false
    if ev.texto.len > 0: falar(ev.texto)
    return
  var perdida = false
  let texto = if ev.texto.len > 0: ev.texto
              elif cham.naEspera: TEXTO_ENTRADA_NAO_APROVADA
              else: textoFim(cham.direcao, ev.resultado, cham.nome, ev.porMim or encerrando, ev.conectou,
                             ev.duracaoSeg, perdida)
  fecharLigacaoLocal(texto, ev.resultado)

proc aoNaoIniciou(ev: EventoChamada) =
  ## Pedido de ligar recusado (regra do app ou do servidor): a janela já aberta fecha e fala o motivo.
  if cham.ativa and cham.direcao == dirSaida: fecharLigacaoLocal(ev.texto)
  elif ev.texto.len > 0 and pedindo:
    pedindo = false
    falar(ev.texto)

proc aoNegada(ev: EventoChamada) =
  if not cham.ativa:
    if ev.texto.len > 0: falar(ev.texto)
    pedindo = false
    liberarChamada()
    return
  let txtLower = ev.texto.toLowerAscii()
  if encerrando or "nenhuma chamada" in txtLower or ev.texto == textoFalhaAtender("nenhuma chamada"):   # i18n-ok: error text sent by the DLL
    fecharLigacaoLocal(if ev.texto.len > 0: ev.texto else: textoFimLocal())
    return
  if ev.texto.len > 0: falar(ev.texto)
  # Pedido da ligação em curso que o servidor não cumpriu (atender, recusar, microfone): volta ao estado anterior.
  let refazerToque = (atendendo or encerrando) and cham.direcao == dirEntrada and cham.fase == faseRecebendo
  atendendo = false
  encerrando = false
  if refazerToque: iniciarToqueProprio()
  sincronizarAtalhos()
  atualizarTela()

proc tratarEvento(ev: EventoChamada) =
  # Aviso de OUTRA ligação (pedido atrasado de uma que já acabou) não mexe na atual.
  if ev.acao in {aeFase, aeMudo, aeFim, aeCamera, aeParticipantes, aeMudoParticipante, aeAdicaoFalhou,
                 aeReconexao, aeVideoParticipante, aeAvisoCodec, aeSalaEspera, aeMao, aeLimite} and
     ev.id.len > 0 and cham.id.len > 0 and ev.id != cham.id: return
  case ev.acao
  of aeNova:
    if not cham.ativa: novaChamada(ev)
  of aeFase:
    if cham.ativa: aoFase(ev)
  of aeMudo:
    if cham.ativa and ev.mudo != cham.mudo:
      cham.mudo = ev.mudo
      tocarSom(if ev.mudo: sMudo else: sDesmudo)
      atualizarTela()
      # Com o foco no botão, o leitor de tela já lê o rótulo novo ("Microfone desativado"): falar repetiria.
      # Pelo atalho de fora da janela, o rótulo não é lido, então fala.
      if GetFocus() != hwndBtnA: falar(textoMicrofone(ev.mudo))
      if ev.mudo and somPcAtivo(): falar(t("O som do PC continua sendo compartilhado.", "PC sound is still being shared.", "El sonido del PC se sigue compartiendo."), false)
  of aeFim: aoFim(ev)
  of aeNegada: aoNegada(ev)
  of aeNaoIniciou: aoNaoIniciou(ev)
  of aeCamera:
    if not cham.ativa: discard
    elif ev.camera:
      if cham.camera and not cameraAutomatica and GetFocus() != hwndBtnC: falar(textoCamera(true))
    elif cham.camera:
      desligarCameraLocal(false)          # a rede recusou: o motivo já foi falado (aeNegada)
  of aeVideoOutro:
    if cham.ativa:
      if ev.pedidoVideo and not cham.cameraOutro and cham.id.len > 0:
        enviarComando(CMD_CHAMADA_CAMERA, cham.id & SEP_CH & "a" & SEP_CH & (if cham.video: "1" else: "0"))
      cham.cameraOutro = ev.camera
      if ev.camera: cham.video = true
      atualizarTela()
      if ev.camera: girarRemoto(ev.orientacao)
      if cham.fase == faseEmLigacao:
        falar(textoCameraOutro(cham.nome, ev.camera, ev.pedidoVideo and not cham.camera), false)
  of aeOrientacao:
    if cham.ativa: girarRemoto(ev.orientacao)
  of aeQuadroChave:
    if cham.ativa: pedirQuadroChave()
  of aeMudoOutro:
    if cham.ativa:
      cham.outroMudo = ev.mudo
      # Só com a janela da ligação em primeiro plano: em outro programa, o aviso só atrapalharia.
      # Com a lista de participantes, quem fala é aeMudoParticipante (com o nome de quem mudou).
      if cham.fase == faseEmLigacao and GetForegroundWindow() == hwndJan and not listaVisivel() and
         epochTime() - pessoasMudaramEm >= ESPERA_MUDO_SEG:   # quem acabou de sair pode ter deixado só a 1:1
        falar(textoMicrofoneOutro(cham.nome, ev.mudo), false)   # sem cortar um anúncio de entrada ou saída
  of aeParticipantes:
    if cham.ativa: aoParticipantes(ev.texto)
  of aeMudoParticipante:
    if cham.ativa and not souEu(ev.peer, ""): aoMudoParticipante(ev.peer, ev.mudo)
  of aeAdicaoFalhou:
    if cham.ativa: aoAdicaoFalhou(ev.peer, ev.texto)
  of aeReconexao:
    # A conexão desta ponta caiu: a ligação continua e a DLL refaz a conexão (até 30 s, depois encerra).
    if cham.ativa:
      midiaReconectando.store(not ev.conectou)
      if cham.reconectando != not ev.conectou:
        cham.reconectando = not ev.conectou
        if cham.reconectando: tocarSom(sRedeFraca)
        atualizarTela()
        falar(if cham.reconectando: TEXTO_RECONECTANDO else: TEXTO_RECONECTADO, false)
  of aeVideoParticipante:
    if cham.ativa:
      participanteVideoId = ev.peer
      cham.video = true
      cham.cameraOutro = true
      preencherLista()
      atualizarTela()
  of aeAvisoCodec:
    if ev.texto.len > 0:
      escreverLog("LIGACAO codec: " & ev.texto)
      if cham.ativa: falar(ev.texto, false)
  of aeSalaEspera:
    if cham.ativa: aoSalaEspera(ev.texto)
  of aeMao:
    if cham.ativa: aoMao(ev.peer, ev.texto)
  of aeModeracao:
    if cham.ativa: aoModeracao(ev.peer, ev.texto, ev.conectou)
  of aeLimite:
    if cham.ativa:
      try: cham.limite = max(0, parseInt(ev.texto))
      except ValueError: discard

# ------------------------------------------------------------------------------------------------
# Chamadas em grupo em andamento (aba Ligações: "Ligação ativa com ...", Enter -> "Entrar na chamada")
# ------------------------------------------------------------------------------------------------
var
  chamadasAtivas: seq[ChamadaAtiva]
  aoMudarChamadasAtivas*: proc() {.nimcall.} = nil
    ## Quem mostra a aba Ligações (chatview.nim): redesenha a lista quando uma chamada fica ativa ou acaba.

proc listaChamadasAtivas*(): seq[ChamadaAtiva] = chamadasAtivas

proc acharChamadaAtiva*(id: string, a: var ChamadaAtiva): bool =
  for x in chamadasAtivas:
    if x.id == id:
      a = x
      return true

proc entrarEmChamadaAtiva*(id, nomes: string) =
  ## "Entrar na chamada": abre a janela em "Entrando na ligação com ..." e pede à DLL para entrar de novo,
  ## com o mesmo id; quem está nela aparece na lista da janela quando o servidor mandar o roster.
  var a: ChamadaAtiva
  if not acharChamadaAtiva(id, a):
    falar(TEXTO_LIGACAO_TERMINOU)
    return
  if not janelaCriada:
    falar(t("Não foi possível abrir a janela da ligação.", "Couldn't open the call window.", "No se pudo abrir la ventana de la llamada."))
    return
  if not neonizeEntrarEmChamadaDisponivel():
    falar(t("Esta versão da DLL não permite entrar de novo na ligação.", "This version of the DLL doesn't allow rejoining the call.", "Esta versión de la DLL no permite volver a entrar en la llamada."))
    return
  if chamadaAtiva() or not reservarLigacaoSaida():
    falar(t("Você já está em uma ligação.", "You're already in a call.", "Ya estás en una llamada."))
    return
  geracao = geracaoChamada()
  pedindo = true
  pedidoAlvo = ""
  pedidoNome = ""
  pedidoVideo = false
  pedidoDesde = epochTime()
  cham = Chamada(ativa: true, id: id, direcao: dirSaida, video: false, grupo: true, reentrada: true,
                 nome: (if nomes.len > 0: nomes else: t("ligação em grupo", "group call", "llamada grupal")), fase: faseConectando,
                 inicio: epochTime())
  revelarIdChamada(id)
  atendendo = false
  encerrando = false
  queroCamera = false
  toqueDesde = epochTime()
  garantirTimer()
  sincronizarAtalhos()
  atualizarTela()
  mostrarJanela(comFoco = true)
  if GetForegroundWindow() != hwndJan: falar(t("Entrando na ligação com ", "Joining the call with ", "Entrando en la llamada con ") & nomeExibido(cham) & ".")
  enviarComando(CMD_CHAMADA_ENTRAR, id & SEP_CH & $geracao)

proc entrarNoLinkChamada*(link: string, video: bool, aprovacao = -1) =
  ## "Entrar na chamada" de um link: o criado aqui (você entra como host) ou o recebido numa mensagem (convidado).
  ## A janela abre na hora em "Entrando na chamada do link"; o id da chamada vem da DLL. `aprovacao`, só para o
  ## host: 1 = quem entrar espera em "Aguardando aprovação", 0 = entra direto, -1 = não mexe.
  if link.len == 0: return
  if not janelaCriada:
    falar(t("Não foi possível abrir a janela da ligação.", "Couldn't open the call window.", "No se pudo abrir la ventana de la llamada."))
    return
  if not neonizeLinkChamadaDisponivel():
    falar(t("Esta versão da DLL não faz chamada por link. Atualize a DLL da pasta bin.", "This version of the DLL doesn't support call links. Update the DLL in the bin folder.", "Esta versión de la DLL no admite enlaces de llamada. Actualiza la DLL de la carpeta bin."))
    return
  if chamadaAtiva() or not reservarLigacaoSaida():
    falar(t("Você já está em uma ligação.", "You're already in a call.", "Ya estás en una llamada."))
    return
  var aviso = if video: semVideo(mvLigar) else: ""
  let comVideo = video and aviso.len == 0
  geracao = geracaoChamada()
  pedindo = true
  pedidoAlvo = ""
  pedidoNome = ""
  pedidoVideo = comVideo
  pedidoDesde = epochTime()
  cham = Chamada(ativa: true, direcao: dirSaida, video: comVideo, grupo: true, porLink: true,
                 nome: t("chamada do link", "call link", "llamada del enlace"), fase: faseConectando, inicio: epochTime())
  atendendo = false
  encerrando = false
  queroCamera = comVideo
  toqueDesde = epochTime()
  garantirTimer()
  sincronizarAtalhos()
  atualizarTela()
  mostrarJanela(comFoco = true)
  if aviso.len > 0: falar(aviso, false)
  elif GetForegroundWindow() != hwndJan: falar(t("Entrando na chamada do link.", "Joining the call link.", "Entrando en la llamada del enlace."))
  enviarComando(CMD_LINK_CHAMADA_ENTRAR, link & SEP_CH & (if comVideo: "1" else: "0") & SEP_CH &
                                         $aprovacao & SEP_CH & $geracao)

proc registrarSemAtender(nz: EventoNeonizeCh, pessoas: seq[string] = @[]) =
  ## Ligação que não passou pela janela: se nada melhor for registrado para o mesmo id, fica como perdida.
  let minha = souEu(nz.peer, "")
  enviarComando(CMD_LIGACOES_GRAVAR, codificar(RegistroLigacao(
    id: nz.id, peer: (if minha or pessoas.len > 0: "" else: nz.peer), criador: (if minha: "" else: nz.peer),
    pessoas: pessoas, t: int64(epochTime()), feita: minha, video: nz.video, grupo: pessoas.len > 0,
    resultado: rlPerdida)))

proc registrarChamadaAtiva(nz: EventoNeonizeCh) =
  ## A ligação em grupo em andamento fica no registro com quem está nela, para ligar de novo quando acabar.
  var pessoas: seq[string]
  for p in pessoasDaChamadaAtiva(nz.detalhe):
    let c = canonicoLigacao(if p.pn.len > 0: p.pn else: p.id)
    if c.len > 0 and c notin pessoas and not souEu(p.id, p.pn): pessoas.add c
  if pessoas.len > 0: registrarSemAtender(nz, pessoas)

proc tratarChamadaAtivaDll(nz: EventoNeonizeCh): bool =
  ## "joinable"/"joinable_end": lista da aba Ligações; nunca é evento da janela.
  if nz.nome notin ["joinable", "joinable_end"]: return false
  result = true
  if nz.nome == "joinable": registrarChamadaAtiva(nz)
  if aplicarEventoChamadaAtiva(chamadasAtivas, nz) and aoMudarChamadasAtivas != nil:
    try: aoMudarChamadasAtivas()
    except Exception: registrarExcecao("Erro ao atualizar as chamadas ativas")

var registrosCelular: seq[string]   ## chegam às dezenas no histórico: vão num comando só (gravarRegistrosCelular)

proc tratarRegistroCelular(nz: EventoNeonizeCh): bool =
  ## "calllog": ligação do registro do celular; não mexe na janela. "calllog_fora": o que do servidor não deu para usar.
  if nz.nome == "calllog_fora":
    escreverLog("LIGACAO: registro do servidor incompleto: " & nz.detalhe)
    return true
  if nz.nome != "calllog": return false
  var r: RegistroLigacao
  if registroDoCelular(nz, r):
    if r.criador.len > 0: r.criador = canonicoLigacao(r.criador)
    for p in r.pessoas.mitems: p = canonicoLigacao(p)
    if registrosCelular.len == 0: discard SetTimer(hwndJan, ID_TIMER_REGISTRO, ESPERA_REGISTRO_MS, nil)
    registrosCelular.add codificar(r)
  true

proc gravarRegistrosCelular() =
  discard KillTimer(hwndJan, ID_TIMER_REGISTRO)
  if registrosCelular.len == 0: return
  enviarComando(CMD_LIGACOES_GRAVAR, registrosCelular.join($SEP_REG))
  registrosCelular.setLen(0)

proc tratarEventoDll(nz: EventoNeonizeCh) =
  ## Evento da DLL: ligação recebida reserva a vaga (uma por vez; com outra em curso, recusa sozinha).
  if tratarChamadaAtivaDll(nz) or tratarRegistroCelular(nz): return
  if nz.nome == "incoming":
    case reservarChamada(nz.id)
    of rvMesmaChamada: return
    of rvOcupado:
      enviarComando(CMD_CHAMADA_RECUSAR_OUTRA, nz.id)   # não há ligação em espera: a 2ª é recusada
      registrarSemAtender(nz)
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
      fecharLigacaoLocal(t("Ligação perdida de ", "Missed call from ", "Llamada perdida de ") & nomeExibido(cham) & ".")
      return
    if cham.direcao == dirSaida and cham.fase in {faseChamando, faseTocando} and not pedindo and
       agora - toqueDesde > TEMPO_MAX_CHAMANDO_SEG:
      pedirEncerrar()
      fecharLigacaoLocal(nomeExibido(cham) & t(" não atendeu.", " did not answer.", " no contestó."))
      return
    if (cham.reentrada or cham.porLink) and cham.fase == faseConectando and not pedindo and not cham.naEspera and
       agora - toqueDesde > TEMPO_MAX_CHAMANDO_SEG:
      pedirEncerrar()
      fecharLigacaoLocal(t("Não foi possível entrar na ligação.", "Couldn't join the call.", "No se pudo entrar en la llamada."))
      return
  if cham.ativa and encerrando and epochTime() - encerrandoDesde > ESPERA_FIM_FORCADO_SEG:
    fecharLigacaoLocal(textoFimLocal())
  if pedindo and epochTime() - pedidoDesde > ESPERA_PEDIDO_SEG:
    if cham.ativa: pedirEncerrar()   # se a ligação surgir depois, o worker a desliga (geração vencida)
    fecharLigacaoLocal(t("O WhatsApp não respondeu ao pedido de ligação. Verifique a internet.",
      "WhatsApp did not answer the call request. Check your internet.",
      "WhatsApp no respondió al pedido de llamada. Revisa tu internet."))
  aoFimSomPc()
  if participantes.len > 0: vigiarConvites()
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
  let b = botoesVisiveis()
  if b.len == 0: return
  let i = b.find(atual)
  let n = if i < 0: 0 elif voltar: (i + b.len - 1) mod b.len else: (i + 1) mod b.len
  discard SetFocus(b[n])

proc tratarTeclaAlt(msg: UINT, wp: WPARAM, repetida: bool): bool =
  ## Alt H (levantar / abaixar a mão), de qualquer controle da janela. WM_SYSCHAR do H é engolido: sem menu,
  ## o Windows apitaria.
  if msg == WM_SYSCHAR: return wp in [WPARAM(ord('h')), WPARAM(ord('H'))]
  if msg == WM_SYSKEYDOWN and wp == ord('H').WPARAM and not tecla(VK_CONTROL) and not tecla(VK_SHIFT):
    if not repetida: acaoMao()
    return true

proc tratarTeclaComum(wp: WPARAM, repetida: bool): bool =
  ## Iguais com o foco nos botões, nas listas ou na janela: Control D (microfone), Control E (câmera), Esc e, com
  ## alguém em "Aguardando aprovação", Control A (aprova), Control R (recusa) e Control Shift A (aprova todos).
  ## Control A e R agem sobre quem está selecionado na lista (sem seleção, a primeira pessoa).
  if tecla(VK_CONTROL) and tecla(VK_SHIFT) and not tecla(VK_MENU) and wp == ord('A').WPARAM and esperaVisivel():
    if not repetida: acaoAprovarTodos()
    return true
  let soCtrl = tecla(VK_CONTROL) and not tecla(VK_SHIFT) and not tecla(VK_MENU)
  if soCtrl and wp in [ord('A').WPARAM, ord('R').WPARAM] and esperaVisivel():
    if not repetida:
      if SendMessageW(hwndEspera, LB_GETCURSEL, 0, 0) < 0: discard SendMessageW(hwndEspera, LB_SETCURSEL, 0, 0)
      acaoAprovar(wp == ord('A').WPARAM)
    return true
  if soCtrl and wp == ord('D').WPARAM:
    if not repetida: acaoMicrofone()
    return true
  if soCtrl and wp == ord('E').WPARAM:
    if not repetida: acaoCamera()
    return true
  if wp == VK_ESCAPE.WPARAM:
    if not repetida and cham.ativa and cham.fase in {faseRecebendo, faseChamando, faseTocando}: acaoEncerrar()
    return true

proc procBotao(hwnd: HWND, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.stdcall.} =
  ## Teclado dos botões: Control D, Control E, Alt H, Enter, Esc e Tab (a janela não tem gerenciador de diálogo).
  if msg in [WM_SYSKEYDOWN, WM_SYSCHAR] and tratarTeclaAlt(msg, wp, (lp and (1 shl 30)) != 0): return 0
  if msg == WM_KEYDOWN:
    let repetida = (lp and (1 shl 30)) != 0
    if tratarTeclaComum(wp, repetida): return 0
    if wp == VK_RETURN.WPARAM:
      if not repetida: discard SendMessageW(hwnd, BM_CLICK, 0, 0)
      return 0
    if wp == VK_TAB.WPARAM:
      focarOutroBotao(hwnd, tecla(VK_SHIFT))
      return 0
  elif msg == WM_CHAR:
    if wp in [VK_RETURN.WPARAM, VK_ESCAPE.WPARAM, VK_TAB.WPARAM, 1, 4, 5, 18]:   # Control A/D/E/R: sem beep do Windows
      return 0
  CallWindowProcW(procOriginalBotao, hwnd, msg, wp, lp)

proc procEspera(hwnd: HWND, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.stdcall.} =
  ## Lista "Aguardando aprovação": Delete recusa a pessoa selecionada; Aplicações (ou Shift F10) abre Aprovar /
  ## Recusar. Control A/R/Shift A, Control D/E, Alt H, Tab e Esc vêm do tratamento comum da janela.
  if msg in [WM_SYSKEYDOWN, WM_SYSCHAR] and tratarTeclaAlt(msg, wp, (lp and (1 shl 30)) != 0): return 0
  if msg == WM_KEYDOWN:
    let repetida = (lp and (1 shl 30)) != 0
    if tratarTeclaComum(wp, repetida): return 0
    if wp == VK_DELETE.WPARAM and not tecla(VK_CONTROL) and not tecla(VK_SHIFT) and not tecla(VK_MENU):
      if not repetida: acaoAprovar(false)   # Delete só aqui, na lista (Control A/R valem na janela toda)
      return 0
    if wp == VK_APPS.WPARAM or (wp == VK_F10.WPARAM and tecla(VK_SHIFT)):
      if not repetida: menuEspera(hwnd)
      return 0
    if wp == VK_TAB.WPARAM:
      focarOutroBotao(hwnd, tecla(VK_SHIFT))
      return 0
  elif msg == WM_CONTEXTMENU:
    menuEspera(hwnd)
    return 0
  elif msg == WM_CHAR:
    if wp in [VK_RETURN.WPARAM, VK_ESCAPE.WPARAM, VK_TAB.WPARAM, 1, 4, 5, 18]: return 0   # 1/18 = Control A/R
  elif msg == WM_GETDLGCODE:
    return DLGC_WANTARROWS or DLGC_WANTCHARS
  elif msg == WM_SETFOCUS:
    if SendMessageW(hwnd, LB_GETCURSEL, 0, 0) < 0 and espera.len > 0:
      discard SendMessageW(hwnd, LB_SETCURSEL, 0, 0)
    if not leitorDeTelaAtivo():
      let i = int(SendMessageW(hwnd, LB_GETCURSEL, 0, 0))
      if i >= 0 and i < espera.len: falar(ROTULO_AGUARDANDO & ". " & nomeEspera(espera[i]))
  CallWindowProcW(procOriginalEspera, hwnd, msg, wp, lp)

proc procLista(hwnd: HWND, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.stdcall.} =
  ## Lista de participantes: setas percorrem (padrão da lista); Enter aciona "Ver vídeo de <nome>"; o menu de
  ## contexto tem também Abrir conversa e Bloquear. Tab/Shift+Tab, Control D/E, Alt H e Esc como nos botões.
  if msg in [WM_SYSKEYDOWN, WM_SYSCHAR] and tratarTeclaAlt(msg, wp, (lp and (1 shl 30)) != 0): return 0
  if msg == WM_KEYDOWN:
    let repetida = (lp and (1 shl 30)) != 0
    if tratarTeclaComum(wp, repetida): return 0
    if wp == VK_RETURN.WPARAM:
      if not repetida: acionarParticipante()
      return 0
    if wp == VK_APPS.WPARAM or (wp == VK_F10.WPARAM and tecla(VK_SHIFT)):
      if not repetida: menuParticipante()
      return 0
    if wp == VK_TAB.WPARAM:
      focarOutroBotao(hwnd, tecla(VK_SHIFT))
      return 0
  elif msg == WM_CONTEXTMENU:
    menuParticipante()
    return 0
  elif msg == WM_CHAR:
    if wp in [VK_RETURN.WPARAM, VK_ESCAPE.WPARAM, VK_TAB.WPARAM, 1, 4, 5, 18]: return 0
  elif msg == WM_GETDLGCODE:
    return DLGC_WANTARROWS or DLGC_WANTCHARS
  elif msg == WM_SETFOCUS:
    # Chegando pelo Tab: já com o 1º participante selecionado. Sem leitor de tela, o app fala.
    if SendMessageW(hwnd, LB_GETCURSEL, 0, 0) < 0 and participantes.len > 0:
      discard SendMessageW(hwnd, LB_SETCURSEL, 0, 0)
    if not leitorDeTelaAtivo():
      let i = participanteSelecionado()
      if i >= 0:
        let p = participantes[i]
        falar(ROTULO_PARTICIPANTES & ". " & rotuloParticipante(nomeParticipante(p), p, vendoVideoDe(p)))
  CallWindowProcW(procOriginalLista, hwnd, msg, wp, lp)

proc procJanela(hwnd: HWND, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.stdcall.} =
  case msg
  of WM_WPP_CHAMADA:
    drenarEventos()
    return 0
  of WM_TIMER:
    if wp == ID_TIMER.WPARAM: aoTimer()
    elif wp == ID_TIMER_REGISTRO.WPARAM: gravarRegistrosCelular()
    elif wp == ID_TIMER_ANUNCIOS.WPARAM: falarAnuncios()
    return 0
  of WM_HOTKEY:
    let a = int(wp) - ID_ATALHO_BASE
    if a == ord(atAtender): acaoAtender()
    elif a == ord(atRecusar): acaoEncerrar()
    elif a == ord(atMicrofone): acaoMicrofone()
    return 0
  of WM_COMMAND:
    let id = int(wp and 0xFFFF)
    let notif = int((wp shr 16) and 0xFFFF)
    if notif == BN_CLICKED and id in [ID_BTN_A, ID_BTN_B, ID_BTN_C, ID_BTN_D, ID_BTN_E, ID_BTN_F]:
      if id == ID_BTN_A:
        if cham.fase == faseRecebendo: acaoAtender() else: acaoMicrofone()
      elif id == ID_BTN_B: acaoEncerrar()
      elif id == ID_BTN_C: acaoCamera()
      elif id == ID_BTN_D: acaoSomPc()
      elif id == ID_BTN_E: acaoAdicionar()
      else: acaoMao()
    elif notif == BN_CLICKED and id in [ID_BTN_APROVAR, ID_BTN_RECUSAR_ENTRADA]:
      acaoAprovar(id == ID_BTN_APROVAR)
    elif id == ID_ESPERA and notif == LBN_SELCHANGE:
      rotularBotoesEspera()
    elif id == ID_LISTA and notif == LBN_DBLCLK:
      acionarParticipante()
    return 0
  of WM_VIDEO_CAMERA:
    aoFimCamera(int(wp), int(lp))
    return 0
  of WM_SIZE:
    dispor()
    return 0
  of WM_GETMINMAXINFO:
    if modoVideo:
      let mm = cast[ptr MINMAXINFO](lp)
      mm.ptMinTrackSize = POINT(x: 520, y: 420)
      return 0
  of WM_CLOSE:
    # Alt+F4 / fechar: enquanto toca equivale a recusar; em ligação, a encerrar (FECHAR_JANELA_RECUSA).
    if cham.ativa:
      if FECHAR_JANELA_RECUSA: acaoEncerrar()
    else: discard ShowWindow(hwnd, SW_HIDE)
    return 0
  of WM_SYSKEYDOWN, WM_SYSCHAR:
    if tratarTeclaAlt(msg, wp, (lp and (1 shl 30)) != 0): return 0
  of WM_KEYDOWN:
    let repetida = (lp and (1 shl 30)) != 0
    if wp == VK_TAB.WPARAM and cham.ativa:
      discard SetFocus(if visivel(hwndBtnA): hwndBtnA else: hwndBtnB)
      return 0
    if tratarTeclaComum(wp, repetida): return 0
  of WM_SETFOCUS:
    if cham.ativa:
      discard SetFocus(if visivel(hwndBtnA): hwndBtnA else: hwndBtnB)
    return 0
  of WM_ACTIVATE:
    if (wp and 0xFFFF) != WA_INACTIVE.WPARAM:
      let ant = cast[HWND](lp)
      if ant != 0 and ant != hwndJan and IsChild(hwndJan, ant) == 0 and hwndJanAnterior == 0:
        hwndJanAnterior = ant
        if ant == hwndPai:
          let f = GetFocus()
          if f != 0 and f != hwndJan and IsChild(hwndJan, f) == 0:
            hwndCtrlAnterior = f
      if cham.ativa:
        discard SetFocus(if visivel(hwndBtnA): hwndBtnA else: hwndBtnB)
    return 0
  of WM_DESTROY:
    for a in AcaoAtalho: soltarAtalho(a)
    return 0
  else: discard
  DefWindowProcW(hwnd, msg, wp, lp)

proc ehJanelaDaChamada*(h: HWND): bool =
  ## A janela da chamada ou um controle dela: o laço principal entrega as teclas direto a ela, sem passar pelos
  ## atalhos da conversa (Control R lá grava áudio; aqui recusa quem pediu para entrar).
  hwndJan != 0 and h != 0 and (h == hwndJan or IsChild(hwndJan, h) != 0)

proc traduzirTeclaChamada*(msg: var MSG) = traduzirTeclaAcesso(hwndJan, msg)
  ## Alt+letra dos botões da janela da chamada (Alt+H tem tratamento próprio).

proc guardarPerfilNoBanco(chave, nome: string) {.nimcall.} =
  enviarComando(CMD_PERFIL_LIGACAO, chave & SEP_CH & nome)

proc iniciarChamadas*(pai: HWND, hInst: HINSTANCE) =
  ## Cria a janela (oculta) e liga a fila de eventos de ligação. Chamar uma vez, na thread da interface.
  if janelaCriada: return
  aoNovoPerfil = guardarPerfilNoBanco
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
  hwndJan = CreateWindowExW(estiloEx, NOME_CLASSE, t("Ligação", "Call", "Llamada"), estilo, x, y, w, h, 0, 0, hInst, nil)
  if hwndJan == 0: return

  template filho(classe, texto: string, estiloExtra: DWORD, id: int): HWND =
    CreateWindowExW(0, classe, texto, WS_CHILD or estiloExtra, 0, 0, 0, 0, hwndJan, cast[HMENU](id), hInst, nil)
  hwndTexto = filho("STATIC", "", WS_VISIBLE or SS_LEFT, 0)
  hwndInfo = filho("STATIC", "", WS_VISIBLE or SS_LEFT, 0)
  # O rótulo vem logo antes da lista: é dele que o leitor de tela tira o nome "Participantes da ligação".
  hwndRotuloLista = filho("STATIC", ROTULO_PARTICIPANTES, SS_LEFT, 0)
  hwndLista = CreateWindowExW(WS_EX_CLIENTEDGE, "LISTBOX", ROTULO_PARTICIPANTES,
                              WS_CHILD or WS_TABSTOP or WS_VSCROLL or LBS_NOTIFY or LBS_NOINTEGRALHEIGHT,
                              0, 0, 0, 0, hwndJan, cast[HMENU](ID_LISTA), hInst, nil)
  # "Aguardando aprovação": criada antes dos participantes (ordem do leitor de tela), escondida até alguém pedir.
  hwndRotuloEspera = filho("STATIC", ROTULO_AGUARDANDO, SS_LEFT, 0)
  hwndEspera = CreateWindowExW(WS_EX_CLIENTEDGE, "LISTBOX", ROTULO_AGUARDANDO,
                               WS_CHILD or WS_TABSTOP or WS_VSCROLL or LBS_NOTIFY or LBS_NOINTEGRALHEIGHT,
                               0, 0, 0, 0, hwndJan, cast[HMENU](ID_ESPERA), hInst, nil)
  hwndBtnAprovar = filho("BUTTON", t("Aprovar", "Approve", "Aprobar"), WS_TABSTOP or BS_PUSHBUTTON, ID_BTN_APROVAR)
  hwndBtnRecusar = filho("BUTTON", t("Recusar", "Decline", "Rechazar"), WS_TABSTOP or BS_PUSHBUTTON, ID_BTN_RECUSAR_ENTRADA)
  hwndBtnA = filho("BUTTON", t("Atender", "Answer", "Contestar"), WS_TABSTOP or BS_PUSHBUTTON, ID_BTN_A)
  hwndBtnC = filho("BUTTON", rotuloCamera(false), WS_TABSTOP or BS_PUSHBUTTON, ID_BTN_C)
  hwndBtnD = filho("BUTTON", rotuloSomPc(false), WS_TABSTOP or BS_PUSHBUTTON or BS_MULTILINE, ID_BTN_D)
  hwndBtnE = filho("BUTTON", ROTULO_ADICIONAR_PARTICIPANTE, WS_TABSTOP or BS_PUSHBUTTON or BS_MULTILINE, ID_BTN_E)
  hwndBtnF = filho("BUTTON", rotuloBotaoMao(false), WS_TABSTOP or BS_PUSHBUTTON, ID_BTN_F)
  hwndBtnB = filho("BUTTON", t("Recusar", "Decline", "Rechazar"), WS_TABSTOP or BS_PUSHBUTTON, ID_BTN_B)
  hwndDica = filho("STATIC", "", WS_VISIBLE or SS_LEFT, 0)
  # Palco: sem foco nem clique (WS_DISABLED), para o teclado ficar sempre nos botões. O nome é lido pelo leitor de tela.
  hwndVideo = filho("STATIC", t("Vídeo", "Video", "Video"), SS_BLACKRECT or WS_DISABLED or WS_CLIPSIBLINGS or WS_CLIPCHILDREN, 0)
  hwndPip = filho("STATIC", t("Sua câmera", "Your camera", "Tu cámara"), SS_BLACKRECT or WS_DISABLED or WS_CLIPSIBLINGS or WS_CLIPCHILDREN, 0)

  let fonte = CreateFontW(-20, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                          CLEARTYPE_QUALITY, DEFAULT_PITCH or FF_DONTCARE, "Segoe UI")
  fonteJan = fonte
  for hc in [hwndTexto, hwndInfo, hwndRotuloEspera, hwndEspera, hwndRotuloLista, hwndLista, hwndDica]:
    discard SendMessageW(hc, WM_SETFONT, cast[WPARAM](fonte), 1)
  for hb in @(botoesDaJanela()) & @[hwndBtnAprovar, hwndBtnRecusar]:
    discard SendMessageW(hb, WM_SETFONT, cast[WPARAM](fonte), 1)
    let anterior = cast[WNDPROC](SetWindowLongPtrW(hb, GWLP_WNDPROC, cast[LONG_PTR](procBotao)))
    if procOriginalBotao == nil: procOriginalBotao = anterior   # todos são BUTTON: o mesmo procedimento
  procOriginalLista = cast[WNDPROC](SetWindowLongPtrW(hwndLista, GWLP_WNDPROC, cast[LONG_PTR](procLista)))
  procOriginalEspera = cast[WNDPROC](SetWindowLongPtrW(hwndEspera, GWLP_WNDPROC, cast[LONG_PTR](procEspera)))
  iniciarVideo(hwndJan, hwndVideo, hwndPip)
  janelaCriada = true
  dispor()
  hwndPai = pai
  definirJanelaChamada(hwndJan)
  drenarEventos()        # algum evento pode ter chegado antes da janela existir

proc aplicarTextosChamada() =
  ## Troca de idioma com o programa aberto: os rótulos fixos da janela; os demais saem de atualizarTela.
  if not janelaCriada: return
  textoJanela(hwndRotuloLista, ROTULO_PARTICIPANTES)
  textoJanela(hwndLista, ROTULO_PARTICIPANTES)
  textoJanela(hwndRotuloEspera, ROTULO_AGUARDANDO)
  textoJanela(hwndEspera, ROTULO_AGUARDANDO)
  textoJanela(hwndBtnE, ROTULO_ADICIONAR_PARTICIPANTE)
  textoJanela(hwndVideo, t("Vídeo", "Video", "Video"))
  textoJanela(hwndPip, t("Sua câmera", "Your camera", "Tu cámara"))
  if cham.ativa: atualizarTela()

aoMudarIdioma(aplicarTextosChamada)
