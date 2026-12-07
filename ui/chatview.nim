## Tela de Chat e Regras de Navegação Acessível Limpa.
import winim/lean
import std/[strutils, os, tables, sets, json, times]
import acessibilidade, winutil, wppapi, audio, msgstatus, msgacoes, msgmenu, anexos, sons, janelachamada
import convmenu, convregras, emojiview, mencoes, transcricao, statusplayer, configview, modelo_transcricao, enquete
import enviarlocal, vozmodificada, buscaconversa, agendadas, figurinhas, agendamento, canais, dadosconversa, config
from linkregras import contarLinks, rotuloLinks, definirConfirmarAbertura, abrirArquivoMidia
from std/times import epochTime
from std/algorithm import sort
from chamadas import ROTULO_ITEM_VOZ, ROTULO_ITEM_VIDEO, textoNegativa
from registro import registrarExcecao
from dados import dirDados, StatusMetaInfo
from banco import lerTranscricaoBanco, listarStatusLocal, DURACAO_STATUS_SEG
export msgacoes

const
  ID_LIST_CONV       = 201
  ID_LIST_MSG        = 202
  ID_EDIT_MSG        = 203
  ID_BTN_REPROD      = 204
  ID_BTN_ANEXAR      = 205
  ID_BTN_ENVIAR      = 206
  ID_BTN_GRAVAR      = 207
  ID_BTN_EMOJIS      = 208
  ID_BTN_MAIS_OPCOES = 209
  ID_BTN_DESCARTAR   = 210
  ID_LIST_FIX        = 211   # área "Mensagens fixadas"
  ID_LIST_COM        = 212   # área "Grupos da comunidade"
  ID_LIST_MENCOES    = 213   # seletor incremental de menções (`@`)
  ID_EDIT_BUSCA      = 231   # pesquisa de conversas
  ID_TAB_CONV        = 232   # guias: Conversas / Ligações / Status / Canais
  ID_TAB_FILTROS     = 2320  # filtros da guia Conversas: Todas / Não lidas / Grupos / Arquivadas
  ID_BTN_OPCOES_LISTA = 233  # botão "Mais opções das conversas"
  TIMER_BUSCA_ID     = 2     # espera 0,6 s sem digitar para pesquisar dentro das mensagens
  EN_MUDOU           = 0x0300
  # mensagens do controle de abas (SysTabControl32), definidas aqui para não depender de outro módulo
  TABM_INSERIR       = 0x133E   # TCM_INSERTITEMW
  TABM_LER_SEL       = 0x130B   # TCM_GETCURSEL
  TABM_DEF_SEL       = 0x130C   # TCM_SETCURSEL
  TABN_MUDOU         = -551'i32 # TCN_SELCHANGE
  ABAS = ["Todas", "Não lidas", "Grupos", "Arquivadas", "Ligações", "Status", "Canais"]
  ABA_STATUS = 5
  ## Duas faixas: GUIAS (setas esquerda/direita) e, só na guia Conversas, FILTROS (o Tab chega nela depois das guias).
  ## O resto do código continua usando o índice de ABAS acima (abaVirtual junta as duas faixas).
  GUIAS = ["Conversas", "Ligações", "Status", "Canais"]
  FILTROS = ["Todas", "Não lidas", "Grupos", "Arquivadas"]
  ABA_CANAIS = 6          ## canais que o usuário segue: só leitura

type
  ItemAba = object   # TCITEMW
    mask: UINT
    dwState: DWORD
    dwStateMask: DWORD
    pszText: pointer
    cchTextMax: int32
    iImage: int32
    lParam: LPARAM
  ItemStatusUi = object
    contato, chatId, tipo, texto, horario, messageId: string
    t: int64    ## quando o Status foi postado (epoch, segundos) - ordena a lista do mais novo pro mais antigo
    media: bool
    visto: bool    ## já reproduzido/aberto (confirmado ao WhatsApp)
    corFundo, corTexto: uint32
  GrupoStatusUi = object
    contato: string
    visto: bool    ## true só quando TODOS os status dela já foram vistos
    indices: seq[int]

proc naoVistosDoGrupo(g: GrupoStatusUi, itens: seq[ItemStatusUi]): int =
  for ix in g.indices:
    if ix >= 0 and ix < itens.len and not itens[ix].visto:
      inc result

proc textoLinhaGrupoStatus(g: GrupoStatusUi, itens: seq[ItemStatusUi]): string =
  let naoVistos = naoVistosDoGrupo(g, itens)
  if naoVistos > 0:
    g.contato & " — " & $naoVistos & (if naoVistos == 1: " não lida" else: " não lidas")
  else:
    g.contato & " — " & $g.indices.len & (if g.indices.len == 1: " lida" else: " lidas")

proc initCommonControls() {.stdcall, dynlib: "comctl32", importc: "InitCommonControls".}
proc setWindowThemeRaw(hwnd: HWND, pszSubAppName, pszSubIdList: pointer): clong
  {.stdcall, dynlib: "uxtheme", importc: "SetWindowTheme".}

proc notifyWinEvent(event: DWORD, hwnd: HWND, idObject, idChild: int32)
  {.stdcall, dynlib: "user32", importc: "NotifyWinEvent".}
let EVENT_OBJECT_FOCUS = DWORD(0x8005)
let EVENT_OBJECT_NAMECHANGE = DWORD(0x800C)
const
  OBJID_CLIENT = -4'i32

proc desligarVisualStyles(hwnd: HWND) =
  ## Alguns temas visuais (XP/Aero/moderno) têm um defeito conhecido em controles trackbar
  ## dentro de janelas sem DialogBox nativa: a seta do teclado move o cursor (o valor correto
  ## chega a ser lido e falado), mas o controle "escorrega" de volta pro fim da régua ao soltar
  ## a tecla, porque o retângulo do cursor temático não foi recalculado. Pedir renderização
  ## clássica (sem tema) só para este controle evita o problema.
  var vazio = utf8ToWchar("")
  discard setWindowThemeRaw(hwnd, vazio[0].addr, vazio[0].addr)

const
  ID_STATUS_LISTA = 241
  ID_STATUS_DETALHE = 242
  ID_STATUS_ANTERIOR = 243
  ID_STATUS_FECHAR = 244
  ID_STATUS_BARRA = 245
  ID_STATUS_PAUSAR = 246
  ID_STATUS_PROXIMO = 247
  ID_STATUS_VOLUME = 248
  ID_STATUS_REPRODUZIR = 249
  ID_STATUS_TEXTO = 250
  LB_RESETCONTENT_STATUS = 0x0184
  LB_SETCURSEL_STATUS = 0x0186
  LB_GETCURSEL_STATUS = 0x0188
  LBN_SELCHANGE_STATUS = 1
  LBN_DBLCLK_STATUS = 2
  LBN_SETFOCUS_STATUS = 4
  PBM_SETMARQUEE_STATUS = 0x040A
  PBS_MARQUEE_STATUS = 0x08
  TBM_SETRANGE_STATUS = 0x0406
  TBM_SETPOS_STATUS = 0x0405
  TBM_GETPOS_STATUS = 0x0400
  TBS_HORZ_STATUS = 0x0
  TBS_AUTOTICKS_STATUS = 0x1
var
  hwndJanelaStatus, hwndListaStatus, hwndCanvasStatus, hwndFecharStatus: HWND
  hwndBarraStatus: HWND
  hwndLblTextoStatus, hwndEditTextoStatus: HWND
  hwndBtnStatusReproduzir: HWND
  hwndBtnStatusAnterior, hwndBtnStatusPausar, hwndBtnStatusProximo: HWND
  hwndLblVolumeStatus, hwndTrackVolumeStatus: HWND
  itensStatus: seq[ItemStatusUi]
  gruposStatus: seq[GrupoStatusUi]
  carregandoStatus = false
  statusGrupoAtual = -1        ## grupo (pessoa) selecionado para reprodução, -1 = nenhum
  statusIdxAtual = -1          ## índice dentro de gruposStatus[statusGrupoAtual].indices
  statusVistos: HashSet[string]   ## messageId dos Status já vistos (otimista + legado); sincronizado com SQLite
  msgsVistasNestaSessao: HashSet[string] ## vistos durante a reprodução atual; só reordena ao trocar/fechar
  statusVistosCarregado = false
  statusGruposVisiveis: seq[int] ## índices de gruposStatus mostrados em hwndListConv na aba Status
  ultimoErroStatusLista = ""
  statusSincronizadoUmaVez = false

const ARQUIVO_STATUS_VISTOS = "status_vistos.json"

proc carregarStatusVistos() =
  if statusVistosCarregado: return
  statusVistosCarregado = true
  try:
    let arq = dirDados() / ARQUIVO_STATUS_VISTOS
    if fileExists(arq):
      for n in parseJson(readFile(arq)).getElems():
        statusVistos.incl n.getStr()
  except CatchableError: discard

proc statusVistoLocal(messageId: string): bool =
  if messageId.len == 0: return false
  carregarStatusVistos()
  messageId in statusVistos

proc salvarStatusVistos() =
  try:
    var arr = newJArray()
    for m in statusVistos: arr.add(%m)
    writeFile(dirDados() / ARQUIVO_STATUS_VISTOS, $arr)
  except CatchableError: discard

proc marcarStatusVistoLocal(messageId: string) =
  ## Grava na hora: é o que garante que, mesmo reiniciando o LiteZapp, o Status continua
  ## marcado como visto (a conta pode não devolver esse estado de volta de forma confiável).
  if messageId.len == 0: return
  carregarStatusVistos()
  if messageId in statusVistos: return
  statusVistos.incl messageId
  salvarStatusVistos()

proc mover(h: HWND, x, y, w, hh: int)
proc atualizarDetalheStatus()
proc atualizarTextoReproduzir()
proc atualizarBotoesPlayerStatus*()
proc voltarDaAbaStatus()
proc abrirStatusDoGrupo(grupoIx: int)
proc avancarStatus*()
proc voltarStatus()
proc alternarPausaStatus()

proc posicionarControlesStatus(hwnd: HWND) =
  if hwnd == 0: return
  var rc: RECT
  discard GetClientRect(hwnd, rc.addr)
  let w = rc.right.int
  let h = rc.bottom.int
  let xDet = min(324, w div 3 + 24)
  let wDet = w - xDet - 12
  let bw = 110
  mover(hwndBarraStatus, 12, 12, w - 24, 22)
  mover(hwndListaStatus, 12, 44, min(300, w div 3), h - 96)
  let comTexto = hwndEditTextoStatus != 0 and IsWindowVisible(hwndEditTextoStatus) != 0
  if comTexto:
    let altRot = 18
    let altCaixa = 76
    mover(hwndCanvasStatus, xDet, 44, wDet, max(120, h - 192 - altRot - altCaixa - 10))
    mover(hwndLblTextoStatus, xDet, h - 140 - altRot - altCaixa - 6, wDet, altRot)
    mover(hwndEditTextoStatus, xDet, h - 140 - altCaixa - 4, wDet, altCaixa)
  else:
    mover(hwndCanvasStatus, xDet, 44, wDet, max(120, h - 192))
  mover(hwndBtnStatusReproduzir, xDet, h - 140, wDet, 30)
  let yBtn = h - 96
  mover(hwndBtnStatusAnterior, xDet, yBtn, bw, 30)
  mover(hwndBtnStatusPausar, xDet + bw + 8, yBtn, bw, 30)
  mover(hwndBtnStatusProximo, xDet + 2 * (bw + 8), yBtn, bw, 30)
  mover(hwndLblVolumeStatus, xDet + 3 * (bw + 8), yBtn, 70, 30)
  mover(hwndTrackVolumeStatus, xDet + 3 * (bw + 8) + 74, yBtn, max(100, wDet - 3 * (bw + 8) - 74), 30)
  mover(hwndFecharStatus, w - 132, h - 42, 120, 30)

proc wndProcStatus(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  try:
    case msg
    of WM_SIZE:
      posicionarControlesStatus(hwnd)
      return 0
    of WM_COMMAND:
      let id = (wParam and 0xFFFF).int
      let code = ((wParam shr 16) and 0xFFFF).int
      if id == ID_STATUS_LISTA and code == LBN_SELCHANGE_STATUS:
        atualizarDetalheStatus()
        atualizarBotoesPlayerStatus()
        return 0
      if id == ID_STATUS_LISTA and code == LBN_DBLCLK_STATUS:
        abrirStatusDoGrupo(SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int)
        return 0
      if id == ID_STATUS_LISTA and code == LBN_SETFOCUS_STATUS:
        # O foco volta pra lista (Shift+Tab a partir de "Reproduzir Status de..."): acompanha o
        # contato que está realmente tocando agora, caso a reprodução tenha avançado para outro.
        if statusGrupoAtual >= 0 and statusGrupoAtual < gruposStatus.len and
           SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int != statusGrupoAtual:
          discard SendMessageW(hwndListaStatus, LB_SETCURSEL_STATUS, statusGrupoAtual.WPARAM, 0)
          atualizarTextoReproduzir()
        return 0
      if id == ID_STATUS_REPRODUZIR:
        abrirStatusDoGrupo(SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int)
        return 0
      if id == ID_STATUS_ANTERIOR:
        voltarStatus()
        return 0
      if id == ID_STATUS_PAUSAR:
        alternarPausaStatus()
        return 0
      if id == ID_STATUS_PROXIMO:
        avancarStatus()
        return 0
      if id == ID_STATUS_FECHAR:
        discard DestroyWindow(hwnd)
        return 0
    of WM_HSCROLL:
      if lParam != 0 and cast[HWND](lParam) == hwndTrackVolumeStatus:
        let pos = SendMessageW(hwndTrackVolumeStatus, TBM_GETPOS_STATUS, 0, 0).int
        let v = definirVolumeReproducao(pos)
        mpvDefinirVolume(v)
        falar("Volume " & $v & "%")
        return 0
    of WM_VKEYTOITEM:
      # A lista envia esta mensagem quando recebe teclas, pois usa LBS_WANTKEYBOARDINPUT.
      if (wParam.int and 0xFFFF) == VK_RETURN:
        abrirStatusDoGrupo(SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int)
        return -2 # consome Enter para não mover o foco nem ativar outro controle
      return -1
    of WM_KEYDOWN:
      if wParam == VK_ESCAPE:
        discard DestroyWindow(hwnd)
        return 0
    of WM_SETFOCUS:
      if statusGrupoAtual >= 0 and hwndCanvasStatus != 0 and IsWindowVisible(hwndCanvasStatus) != 0:
        discard SetFocus(hwndCanvasStatus)
      elif hwndListaStatus != 0 and IsWindowEnabled(hwndListaStatus) != 0 and
         IsWindowVisible(hwndListaStatus) != 0:
        discard SetFocus(hwndListaStatus)
      return 0
    of WM_CLOSE:
      discard DestroyWindow(hwnd)
      return 0
    of WM_DESTROY:
      pararMidiaStatus()
      destruirMpv()
      limparCacheStatus()
      hwndJanelaStatus = 0
      hwndListaStatus = 0
      hwndCanvasStatus = 0
      hwndLblTextoStatus = 0
      hwndEditTextoStatus = 0
      hwndFecharStatus = 0
      hwndBarraStatus = 0
      hwndBtnStatusReproduzir = 0
      hwndBtnStatusAnterior = 0
      hwndBtnStatusPausar = 0
      hwndBtnStatusProximo = 0
      hwndLblVolumeStatus = 0
      hwndTrackVolumeStatus = 0
      carregandoStatus = false
      msgsVistasNestaSessao.clear()
      statusGrupoAtual = -1
      statusIdxAtual = -1
      voltarDaAbaStatus()
      return 0
    else: discard
    DefWindowProcW(hwnd, msg, wParam, lParam)
  except Exception:
    registrarExcecao("Erro na janela de Status")
    return DefWindowProcW(hwnd, msg, wParam, lParam)

var
  hwndPai: HWND
  hFonteChat: HFONT
  hwndLblConv*, hwndListConv*: HWND
  hwndLblMsg*, hwndListMsg*, hwndLblEdit*, hwndEditMsg*: HWND
  hwndLblFix*, hwndListFix*: HWND   ## rótulo (com a contagem) + lista das mensagens fixadas
  fixLinhaIds: seq[string]          ## id de cada linha da lista de fixadas, na ordem da tela
  hwndLblCom*, hwndListCom*: HWND   ## rótulo + lista dos grupos da comunidade (só nos avisos de uma comunidade)
  hwndListMencoes*: HWND            ## lista de sugestões de `@` (flutuante acima do campo de texto)
  grupoParticipantesCache = initTable[string, seq[ParticipanteGrupo]]()
  grupoAdminCache = initTable[string, bool]()
  grupoParticipantesAberto: seq[ParticipanteGrupo]
  grupoSouAdminAberto = false
  mencoesAtivas: seq[MencaoAtiva]
  rascunhoMencoesPreEdicao: seq[MencaoAtiva]
  rascunhosMencoes = initTable[string, seq[MencaoAtiva]]()
  candidatosMencao: seq[ParticipanteGrupo]
  mencoesAberto = false
  mencaoEncadeada = false
  mencaoInicioByte = -1
  mencaoCursorByte = -1
  indiceMencao = 0
  ultimoAnunciadoMencao = ""
  ignorarMudancaEdit = false
  mapaNomesContatosGlobal = initTable[string, string]()
  mapaNomesChatAberto = initTable[string, string]()
  chatComTipo, chatComPai, chatComNome: seq[string]   ## por conversa: "C" avisos / "S" subgrupo / ""; id e nome da comunidade
  comAvisos = false                 ## a conversa aberta é o grupo de avisos de uma comunidade
  chatSoAdmin = false               ## só administrador envia aqui (avisos, ou subgrupo da comunidade com announce)
  comNomeAberta = ""                ## nome da comunidade da conversa aberta
  comMapa: seq[int]                 ## por linha da lista de grupos: -1 avisos, -2 título de seção, >= 0 índice em comIds
  chatComAnn: seq[string]           ## por conversa: "1" = só administradores enviam
  comAdmin = ""                     ## "" ainda não sei, "1" sou administrador, "0" não sou, "?" o servidor não soube dizer
  comPaiAberta = ""                 ## id da comunidade aberta
  comIds, comNomes: seq[string]     ## grupos da comunidade (sem os avisos), na ordem da lista
  comPart: seq[bool]                ## true = já participo
  comAvisouLeitura = false
  comCache = initTable[string, string]()   ## avisos -> última resposta do servidor (abre sem esperar)
  fixadasEventos: int               ## EV_FIXADAS desta conversa (os 2 primeiros são a abertura: não anunciam nada)
  hwndBtnReprod*, hwndBtnEmojis*, hwndBtnAnexar*, hwndBtnEnviar*, hwndBtnGravar*: HWND
  hwndBtnMaisOpcoes*, hwndBtnDescartar*: HWND
  hwndLblBusca*, hwndEditBusca*, hwndTabs*, hwndFiltros*: HWND
  hwndBtnOpcoesLista*: HWND   ## menu da lista de conversas; 1º na ordem do Tab (Shift+Tab a partir da pesquisa)
  estadoVoz* = 0          ## 0 = normal, 1 = gravando, 2 = gravação pronta (ouvir, descartar ou enviar)
  arqVoz = ""             ## arquivo da gravação aguardando envio
  rascunhoPreEdicao = ""  ## texto do campo antes de entrar em modo de edição de mensagem

  rascunhos* = initTable[string, string]()
  chatsPrimeiraCarga* = true
  cacheMostrado = false            ## a lista na tela veio do cache e ainda não foi trocada pela real
  msgPrimeiraCarga* = false
  naoLidasAoAbrir = 0     ## não lidas da conversa na hora de abrir: a 1ª carga põe o foco na primeira delas
  achadosTermo = ""         ## última busca dentro da conversa (Ctrl+Shift+F); F3/Shift+F3 andam pelos resultados
  achadosIds: seq[string]
  achadosLinhas: seq[string]
  achadosPos = -1
  achadosChat = ""
  chatIds*, chatNomes*, chatLinhas*: seq[string]   ## TODAS as conversas (o encaminhar usa estas)
  chatNaoLidas*: seq[int]
  chatArq*: seq[bool]            ## conversa arquivada (mesma posição de chatIds)
  chatSilAte*: seq[int64]        ## silenciada até: 0 = não, -1 = sempre, senão segundos Unix
  chatFix*: seq[bool]            ## conversa fixada
  chatGrupoFlags*: seq[string]   ## só em grupo: "0" não participa, "1" pode adicionar membros, "2" participa sem poder
  chatBloqueado*: seq[bool]
  chatFones*: seq[string]       ## telefone real do contato para seleção de membros, inclusive conversas @lid
  chatProprio*: seq[bool]        ## conversa consigo mesmo (sem opções de chamada de voz/vídeo)
  chatUltimaMsg: seq[string]     ## prévia da última mensagem (texto, ou rótulo de mídia tipo "Foto")
  chatUltimaDeMim: seq[bool]     ## a última mensagem foi enviada por mim
  chatUltimoAck: seq[int]        ## estado de entrega da última mensagem (só quando é minha)
  chatUltimoAutor: seq[string]   ## em grupo, quem enviou a última mensagem (vazio se fui eu)
  chatNomesNorm: seq[string]     ## nomes sem acento/minúsculos, para a pesquisa
  listaConvIds: seq[string]      ## o que está de fato na ListBox agora: permite atualizar sem esvaziá-la
  listaConvLinhas: seq[string]
  chatVisiveis*: seq[int]        ## linha da lista -> posição em chatIds (depois de aba e pesquisa)
  buscaIds: seq[string]          ## conversas achadas pelo conteúdo das mensagens
  buscaAnunciar = false
  chatAbertoId*, chatAbertoNome* = ""
  painelMsgAberto* = false
  ultimoLayoutW, ultimoLayoutH = 0
  msgsAtuais*: seq[MsgUi]
  linhaMsg*: seq[int]
  ultimoPayloadChats* = ""
  ultimoPayloadMsgs* = ""
  msgIdAguardandoDownload* = ""
  esperaDesde = 0'i64
  esperaAnunciada = true
  itemLigacao = 0                  ## cabeçalho: 0 = nome, 1 = dados da conversa, 2 = voz, 3 = vídeo
  textoContatoBase = ""            ## "Nome (visto por último)" que o item 0 mostra
  meusContatos = initHashSet[string]() ## ids/números do próprio contato recebidos do WPP
  chatAbertoProprio = false        ## true quando a conversa aberta é consigo mesmo
  aguardandoAudioTranscricao = initTable[string, string]() ## msgId -> chatId esperando download do áudio para transcrever

proc ehGrupoId(id: string): bool = id.endsWith("@g.us")
proc ehCanalId(id: string): bool = id.endsWith("@newsletter")

proc definirVolumeStatus(vol: int): int =
  let v = definirVolumeReproducao(vol)
  mpvDefinirVolume(v)
  if hwndTrackVolumeStatus != 0:
    discard SendMessageW(hwndTrackVolumeStatus, TBM_SETPOS_STATUS, 1, v.LPARAM)
  v

proc ajustarVolumeComFala(delta: int): int =
  result = definirVolumeStatus(volumeReproducao + delta)
  falar("Volume " & $result & "%")

proc statusJanelaAberta*(): bool = hwndJanelaStatus != 0 and IsWindowVisible(hwndJanelaStatus) != 0

proc fecharJanelaStatus*() =
  if hwndJanelaStatus != 0: discard DestroyWindow(hwndJanelaStatus)

proc processarMensagemStatus*(msg: ptr MSG): bool =
  if hwndJanelaStatus == 0: return false
  if msg.message in [WM_KEYDOWN.UINT, WM_SYSKEYDOWN.UINT]:
    let foco = GetFocus()
    let naCaixaTexto = hwndEditTextoStatus != 0 and foco == hwndEditTextoStatus
    let ctrlOn = (GetKeyState(VK_CONTROL) and 0x8000) != 0
    let shiftOn = (GetKeyState(VK_SHIFT) and 0x8000) != 0
    let altOn = (GetKeyState(VK_MENU) and 0x8000) != 0
    if msg.wParam == VK_ESCAPE:
      fecharJanelaStatus()
      return true
    if msg.wParam == VK_TAB.WPARAM and not ctrlOn and not altOn:
      let focoAtual =
        if hwndCanvasStatus != 0 and GetParent(foco) == hwndCanvasStatus: hwndCanvasStatus
        else: foco
      var visiveis: seq[HWND]
      for h in [
        hwndListaStatus,
        hwndCanvasStatus,
        hwndEditTextoStatus,
        hwndBtnStatusReproduzir,
        hwndBtnStatusAnterior,
        hwndBtnStatusPausar,
        hwndBtnStatusProximo,
        hwndTrackVolumeStatus,
        hwndFecharStatus
      ]:
        if h != 0 and IsWindowVisible(h) != 0 and IsWindowEnabled(h) != 0:
          visiveis.add h
      if visiveis.len > 0:
        let pos = visiveis.find(focoAtual)
        let prox =
          if pos < 0: 0
          elif shiftOn: (pos - 1 + visiveis.len) mod visiveis.len
          else: (pos + 1) mod visiveis.len
        discard SetFocus(visiveis[prox])
      return true
    if ctrlOn and not altOn:
      if msg.wParam == ord('A').WPARAM and not shiftOn and naCaixaTexto:
        discard SendMessageW(hwndEditTextoStatus, EM_SETSEL, 0, -1)
        return true
      if msg.wParam == VK_RIGHT.WPARAM and not naCaixaTexto:
        avancarStatus()
        return true
      if msg.wParam == VK_LEFT.WPARAM and not naCaixaTexto:
        voltarStatus()
        return true
    elif not altOn:
      if msg.wParam in [VK_RIGHT.WPARAM, VK_LEFT.WPARAM] and
         (foco == hwndCanvasStatus or (playerTemMidiaTemporal() and foco == hwndListaStatus)):
        if playerTemMidiaTemporal():
          discard buscarPlayerStatus(if msg.wParam == VK_RIGHT.WPARAM: 5.0 else: -5.0)
        return true
      if not shiftOn and msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM] and foco == hwndCanvasStatus:
        if playerTemMidiaTemporal():
          discard ajustarVolumeComFala(if msg.wParam == VK_UP.WPARAM: 5 else: -5)
        return true
      if not naCaixaTexto:
        if msg.wParam == VK_SPACE.WPARAM and
           foco notin [hwndBtnStatusReproduzir, hwndBtnStatusAnterior, hwndBtnStatusProximo, hwndFecharStatus]:
          alternarPausaStatus()
          return true
        if msg.wParam == ord('R').WPARAM:
          repetirLeituraStatus()
          return true
        if msg.wParam in [VK_PRIOR.WPARAM, ord('P').WPARAM]:
          voltarStatus()
          return true
        if msg.wParam in [VK_NEXT.WPARAM, ord('N').WPARAM]:
          avancarStatus()
          return true
  IsDialogMessage(hwndJanelaStatus, msg) != 0

proc statusEstaTocando*(): bool = statusJanelaAberta() and statusGrupoAtual >= 0 and tocando

proc normalizarTextoCaixaWindows(s: string): string =
  s.replace("\r\n", "\n").replace("\r", "\n").replace("\n", "\r\n")

proc atualizarCaixaTextoStatus() =
  ## Exibe caixa de leitura (EDIT somente leitura) somente quando o Status tiver texto ou legenda.
  if hwndEditTextoStatus == 0: return
  let texto = normalizarTextoCaixaWindows(textoCaixaStatusAtual()).strip()
  let temTexto = texto.len > 0
  if temTexto:
    if getWinText(hwndEditTextoStatus) != texto:
      setWinText(hwndEditTextoStatus, texto)
      discard SendMessageW(hwndEditTextoStatus, EM_SETSEL, 0, 0)
    discard EnableWindow(hwndEditTextoStatus, TRUE)
    if hwndLblTextoStatus != 0 and IsWindowVisible(hwndLblTextoStatus) == 0:
      discard ShowWindow(hwndLblTextoStatus, SW_SHOW)
    if IsWindowVisible(hwndEditTextoStatus) == 0:
      discard ShowWindow(hwndEditTextoStatus, SW_SHOW)
      posicionarControlesStatus(hwndJanelaStatus)
  else:
    if GetFocus() == hwndEditTextoStatus and hwndCanvasStatus != 0:
      discard SetFocus(hwndCanvasStatus)
    if getWinText(hwndEditTextoStatus).len > 0:
      setWinText(hwndEditTextoStatus, "")
    discard EnableWindow(hwndEditTextoStatus, FALSE)
    if hwndLblTextoStatus != 0 and IsWindowVisible(hwndLblTextoStatus) != 0:
      discard ShowWindow(hwndLblTextoStatus, SW_HIDE)
    if IsWindowVisible(hwndEditTextoStatus) != 0:
      discard ShowWindow(hwndEditTextoStatus, SW_HIDE)
      posicionarControlesStatus(hwndJanelaStatus)

proc atualizarBotoesPlayerStatus*() =
  # Os botões permanecem sempre habilitados para continuarem alcançáveis por Tab/setas.
  if hwndBtnStatusPausar != 0:
    let rot =
      if playerPodePausar(): (if playerStatusPausado(): "Retomar" else: "Pausar")
      else: "Reproduzir"
    setWinText(hwndBtnStatusPausar, rot)
  atualizarCaixaTextoStatus()

proc atualizarTextoReproduzir() =
  ## Nome do botão sempre reflete quem está selecionado na lista agora (ex.: "Reproduzir
  ## Status de Loanne"), já que ele é o próximo parada do Tab a partir da lista.
  if hwndBtnStatusReproduzir == 0: return
  let grupoIx = SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int
  if gruposStatus.len > 0 and grupoIx >= 0 and grupoIx < gruposStatus.len:
    setWinText(hwndBtnStatusReproduzir, "Reproduzir Status de " & gruposStatus[grupoIx].contato)
  else:
    setWinText(hwndBtnStatusReproduzir, "Reproduzir Status desta pessoa")

proc atualizarDetalheStatus() =
  let grupoIx = SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int
  atualizarTextoReproduzir()
  if gruposStatus.len == 0:
    exibirResumoStatus("Nenhum status disponível.")
    return
  if grupoIx < 0 or grupoIx >= gruposStatus.len:
    exibirResumoStatus("Selecione um contato na lista.")
    return
  if grupoIx == statusGrupoAtual: return   # já está sendo reproduzido; não sobrescreve o player
  let grupo = gruposStatus[grupoIx]
  let naoVistos = naoVistosDoGrupo(grupo, itensStatus)
  let lidas = grupo.indices.len - naoVistos
  var texto = grupo.contato & " — " &
    (if naoVistos > 0:
       $naoVistos & (if naoVistos == 1: " não lida" else: " não lidas") &
       (if lidas > 0: ", " & $lidas & (if lidas == 1: " lida" else: " lidas") else: "")
     else:
       $grupo.indices.len & (if grupo.indices.len == 1: " lida" else: " lidas")) & "\r\n\r\n"
  for statusIx in grupo.indices:
    let item = itensStatus[statusIx]
    texto.add (if item.horario.len > 0: item.horario & " — " else: "") & rotuloTipoStatus(item.tipo) &
      (if item.visto: " (lida)" else: "") & "\r\n"
  texto.add "\r\nPressione Enter, ou use o botão Reproduzir Status, para tocar os Status desta pessoa."
  exibirResumoStatus(texto)

proc agruparStatus(itens: seq[ItemStatusUi]): seq[GrupoStatusUi]
proc renderizarListaStatus(selecionarPrimeiro: bool, manterChatId: string = "", avisoVazio: string = "")
proc localizarStatusPosReagrupamento(msgIdAlvo, contatoAlvo: string)
proc chatIdGrupoAtivo(fallback = ""): string
proc podarStatusExpiradosMemoria(): bool {.discardable.}
proc marcarStatusItemVisto(messageId: string)
proc marcarItemAtualVistoEReordenar()

proc proximoItemStatusParaPrefetch(): tuple[chatId, messageId: string] =
  if statusGrupoAtual < 0 or statusGrupoAtual >= gruposStatus.len: return ("", "")
  let grupo = gruposStatus[statusGrupoAtual]
  if statusIdxAtual + 1 < grupo.indices.len:
    let it = itensStatus[grupo.indices[statusIdxAtual + 1]]
    if it.media: return (it.chatId, it.messageId)
  elif statusGrupoAtual + 1 < gruposStatus.len and gruposStatus[statusGrupoAtual + 1].indices.len > 0:
    let it = itensStatus[gruposStatus[statusGrupoAtual + 1].indices[0]]
    if it.media: return (it.chatId, it.messageId)
  ("", "")

proc tocarStatusAtual(prefixoFala = "") =
  if statusGrupoAtual < 0 or statusGrupoAtual >= gruposStatus.len: return
  let grupo = gruposStatus[statusGrupoAtual]
  if statusIdxAtual < 0 or statusIdxAtual >= grupo.indices.len: return
  let item = itensStatus[grupo.indices[statusIdxAtual]]
  if item.t > 0 and item.t < int64(epochTime()) - DURACAO_STATUS_SEG:
    let contatoAlvo = grupo.contato.toLowerAscii()
    if podarStatusExpiradosMemoria():
      localizarStatusPosReagrupamento("", contatoAlvo)
      if statusGrupoAtual < 0 or statusGrupoAtual >= gruposStatus.len or
         gruposStatus[statusGrupoAtual].indices.len == 0:
        falar("Este status expirou.")
        fecharJanelaStatus()
        return
      if statusIdxAtual < 0 or statusIdxAtual >= gruposStatus[statusGrupoAtual].indices.len:
        statusIdxAtual = 0
      renderizarListaStatus(false, chatIdGrupoAtivo())
      tocarStatusAtual(prefixoFala)
      return
  let total = grupo.indices.len
  let prox = proximoItemStatusParaPrefetch()
  if hwndJanelaStatus != 0:
    setWinText(hwndJanelaStatus, "Status de " & item.contato & " (" & $(statusIdxAtual + 1) & " de " & $total & ")")
  let focoMudou = hwndCanvasStatus != 0 and GetFocus() != hwndCanvasStatus
  let caminhoCache =
    if item.media and item.messageId.len > 0:
      buscarCacheStatusWpp(item.messageId, pastaCacheStatus())
    else: ""
  iniciarItemStatus(
    ItemPlayerStatus(
      contato: item.contato,
      chatId: item.chatId,
      tipo: item.tipo,
      texto: item.texto,
      horario: item.horario,
      messageId: item.messageId,
      media: item.media,
      jaVisto: item.visto,
      corFundo: item.corFundo,
      corTexto: item.corTexto,
      indice: statusIdxAtual + 1,
      total: total
    ),
    prox.chatId,
    prox.messageId,
    baixarMidiaStatusWpp,
    prefixoFala,
    focoMudou,
    caminhoCache
  )
  atualizarBotoesPlayerStatus()

proc podarStatusExpiradosMemoria(): bool {.discardable.} =
  ## Remove imediatamente da UI qualquer Status cujo prazo de 24h acabou de vencer.
  if itensStatus.len == 0: return false
  let corte24h = int64(epochTime()) - DURACAO_STATUS_SEG
  var ativos: seq[ItemStatusUi]
  var mudou = false
  for it in itensStatus:
    if it.t > 0 and it.t < corte24h:
      mudou = true
      continue
    ativos.add it
  if mudou:
    itensStatus = ativos
    gruposStatus = agruparStatus(itensStatus)
  mudou

proc abrirStatusDoGrupo(grupoIx: int) =
  discard podarStatusExpiradosMemoria()
  if gruposStatus.len == 0:
    falar("Nenhum status disponível.")
    return
  if grupoIx < 0 or grupoIx >= gruposStatus.len:
    falar("Selecione um contato na lista antes de reproduzir.")
    return
  let alvoContato = gruposStatus[grupoIx].contato.toLowerAscii()
  let alvoChatId =
    if gruposStatus[grupoIx].indices.len > 0: itensStatus[gruposStatus[grupoIx].indices[0]].chatId
    else: ""
  msgsVistasNestaSessao.clear()
  gruposStatus = agruparStatus(itensStatus)
  var novoIx = min(grupoIx, gruposStatus.high)
  for i, g in gruposStatus:
    if g.contato.toLowerAscii() == alvoContato:
      novoIx = i
      break
  statusGrupoAtual = novoIx
  statusIdxAtual = 0
  renderizarListaStatus(false, manterChatId = alvoChatId)
  tocarStatusAtual()

proc avancarStatus*() =
  if statusGrupoAtual < 0 or statusGrupoAtual >= gruposStatus.len: return
  if statusIdxAtual + 1 < gruposStatus[statusGrupoAtual].indices.len:
    inc statusIdxAtual
    tocarStatusAtual()
  elif statusGrupoAtual + 1 < gruposStatus.len:
    let proxContato = gruposStatus[statusGrupoAtual + 1].contato.toLowerAscii()
    let proxChatId =
      if gruposStatus[statusGrupoAtual + 1].indices.len > 0:
        itensStatus[gruposStatus[statusGrupoAtual + 1].indices[0]].chatId
      else: ""
    msgsVistasNestaSessao.clear()
    gruposStatus = agruparStatus(itensStatus)
    var novoIx = 0
    for i, g in gruposStatus:
      if g.contato.toLowerAscii() == proxContato:
        novoIx = i
        break
    statusGrupoAtual = novoIx
    statusIdxAtual = 0
    renderizarListaStatus(false, manterChatId = proxChatId)
    tocarStatusAtual("Próximo contato: " & gruposStatus[statusGrupoAtual].contato & ". ")
  else:
    pararMidiaStatus()
    falar("Fim dos status.")
    fecharJanelaStatus()

proc voltarStatus() =
  if statusGrupoAtual < 0 or statusIdxAtual <= 0:
    falar("Não há status anterior.")
    return
  dec statusIdxAtual
  tocarStatusAtual()

proc alternarPausaStatus() =
  if not alternarPausaPlayerStatus():
    falar("Este status não pode ser pausado.")
  atualizarBotoesPlayerStatus()

proc mostrarJanelaStatus(pai: HWND, focarLista = true) =
  if hwndJanelaStatus != 0:
    discard SetForegroundWindow(hwndJanelaStatus)
    return
  cbMarcarVisto = proc (chatId, messageId: string) =
    marcarStatusItemVisto(messageId)
    if chatId.len > 0 and messageId.len > 0:
      enviarComando(CMD_MARCAR_STATUS_VISTO, chatId & SEP_CAMPO & messageId)
  cbFimMidia = proc () = avancarStatus()
  cbEstadoMudou = proc () = atualizarBotoesPlayerStatus()

  let inst = GetModuleHandle(nil)
  let nomeClasse = "LiteZappStatusView"
  var wc = WNDCLASSW(lpfnWndProc: wndProcStatus, hInstance: inst,
    lpszClassName: nomeClasse, hCursor: LoadCursor(0, IDC_ARROW),
    hbrBackground: cast[HBRUSH](COLOR_WINDOW + 1))
  discard RegisterClassW(wc.addr)
  hwndJanelaStatus = CreateWindowExW(WS_EX_APPWINDOW or WS_EX_CONTROLPARENT, nomeClasse, "Status do WhatsApp",
    WS_OVERLAPPEDWINDOW or WS_VISIBLE, CW_USEDEFAULT, CW_USEDEFAULT, 900, 620,
    pai, 0, inst, nil)
  if hwndJanelaStatus == 0: return
  hwndBarraStatus = CreateWindowExW(0, "msctls_progress32", "",
    WS_CHILD or PBS_MARQUEE_STATUS, 12, 12, 876, 22, hwndJanelaStatus, cast[HMENU](ID_STATUS_BARRA), inst, nil)
  hwndListaStatus = CreateWindowExW(WS_EX_CLIENTEDGE, "LISTBOX", "",
    WS_CHILD or WS_VISIBLE or WS_TABSTOP or WS_VSCROLL or LBS_NOTIFY or LBS_NOINTEGRALHEIGHT or LBS_WANTKEYBOARDINPUT,
    12, 12, 290, 540, hwndJanelaStatus, cast[HMENU](ID_STATUS_LISTA), inst, nil)
  hwndCanvasStatus = criarCanvasStatus(hwndJanelaStatus, inst, 314, 12, 560, 440, ID_STATUS_DETALHE)
  hwndLblTextoStatus = CreateWindowExW(0, "STATIC", "Texto do status",
    WS_CHILD or SS_LEFT, 314, 356, 560, 18, hwndJanelaStatus, 0, inst, nil)
  hwndEditTextoStatus = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", "",
    WS_CHILD or WS_TABSTOP or WS_VSCROLL or ES_MULTILINE or ES_READONLY or ES_AUTOVSCROLL,
    314, 376, 560, 76, hwndJanelaStatus, cast[HMENU](ID_STATUS_TEXTO), inst, nil)
  discard EnableWindow(hwndEditTextoStatus, FALSE)
  hwndBtnStatusReproduzir = CreateWindowExW(0, "BUTTON", "Reproduzir Status desta pessoa",
    WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_DEFPUSHBUTTON,
    314, 460, 560, 32, hwndJanelaStatus, cast[HMENU](ID_STATUS_REPRODUZIR), inst, nil)
  hwndBtnStatusAnterior = CreateWindowExW(0, "BUTTON", "Anterior",
    WS_CHILD or WS_VISIBLE or WS_TABSTOP, 314, 500, 110, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_ANTERIOR), inst, nil)
  hwndBtnStatusPausar = CreateWindowExW(0, "BUTTON", "Pausar",
    WS_CHILD or WS_VISIBLE or WS_TABSTOP, 432, 500, 110, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_PAUSAR), inst, nil)
  hwndBtnStatusProximo = CreateWindowExW(0, "BUTTON", "Próximo",
    WS_CHILD or WS_VISIBLE or WS_TABSTOP, 550, 500, 110, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_PROXIMO), inst, nil)
  hwndLblVolumeStatus = CreateWindowExW(0, "STATIC", "Volume",
    WS_CHILD or WS_VISIBLE or SS_LEFT, 668, 505, 70, 20, hwndJanelaStatus, 0, inst, nil)
  hwndTrackVolumeStatus = CreateWindowExW(0, "msctls_trackbar32", "",
    WS_CHILD or WS_VISIBLE or WS_TABSTOP or TBS_HORZ_STATUS or TBS_AUTOTICKS_STATUS,
    742, 500, 130, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_VOLUME), inst, nil)
  discard SendMessageW(hwndTrackVolumeStatus, TBM_SETRANGE_STATUS, 1, (0'i32 or (100'i32 shl 16)).LPARAM)
  discard SendMessageW(hwndTrackVolumeStatus, TBM_SETPOS_STATUS, 1, volumeReproducao.LPARAM)
  desligarVisualStyles(hwndTrackVolumeStatus)
  hwndFecharStatus = CreateWindowExW(0, "BUTTON", "Fechar",
    WS_CHILD or WS_VISIBLE or WS_TABSTOP,
    754, 564, 120, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_FECHAR), inst, nil)
  discard SendMessageW(hwndListaStatus, WM_SETFONT, cast[WPARAM](GetStockObject(DEFAULT_GUI_FONT)), TRUE)
  for h in [hwndLblTextoStatus, hwndEditTextoStatus, hwndBtnStatusReproduzir, hwndBtnStatusAnterior, hwndBtnStatusPausar, hwndBtnStatusProximo, hwndLblVolumeStatus, hwndFecharStatus]:
    discard SendMessageW(h, WM_SETFONT, cast[WPARAM](GetStockObject(DEFAULT_GUI_FONT)), TRUE)
  discard SendMessageW(hwndJanelaStatus, WM_SIZE, 0, 0)
  atualizarBotoesPlayerStatus()
  discard ShowWindow(hwndJanelaStatus, SW_SHOW)
  discard UpdateWindow(hwndJanelaStatus)
  if focarLista:
    discard SetFocus(hwndListaStatus)

proc mostrarCarregandoStatus(ligado: bool) =
  carregandoStatus = ligado
  if hwndBarraStatus != 0:
    discard SendMessageW(hwndBarraStatus, PBM_SETMARQUEE_STATUS, ligado.WPARAM, 30)
    discard ShowWindow(hwndBarraStatus, if ligado: SW_SHOW else: SW_HIDE)
  if ligado:
    if statusGrupoAtual < 0:
      exibirResumoStatus("Carregando Status do WhatsApp. Aguarde...")
  else:
    atualizarBotoesPlayerStatus()

proc nomeDoContatoConhecido(chatId: string): string =
  ## A lista de conversas já traz o nome confiável do contato (resolve IDs @lid inconsistentes).
  let idx = chatIds.find(chatId)
  if idx >= 0 and idx < chatNomes.len: chatNomes[idx] else: ""

proc renderizarStatusNaListaConv(erroVazio: string = "")
proc textoContagemStatus(): string
proc abrirJanelaStatusComGrupo(pai: HWND, grupoIx: int)

proc carregarStatusDoBanco*(): bool =
  ## Carga imediata do SQLite (`is_viewed ASC, timestamp DESC`) antes da sincronização em segundo plano.
  let regs = listarStatusLocal()
  if regs.len == 0: return false
  let corte24h = int64(epochTime()) - DURACAO_STATUS_SEG
  itensStatus.setLen(0)
  for m in regs:
    if m.timestamp > 0 and m.timestamp < corte24h: continue
    let nomeConhecido = nomeDoContatoConhecido(m.authorJid)
    itensStatus.add ItemStatusUi(
      contato: (if nomeConhecido.len > 0: nomeConhecido else: m.contato),
      chatId: m.authorJid,
      tipo: m.mediaType,
      texto: m.caption,
      horario: m.horario,
      t: m.timestamp,
      messageId: m.statusId,
      media: m.media,
      visto: m.isViewed or statusVistoLocal(m.statusId),
      corFundo: m.corFundo,
      corTexto: m.corTexto
    )
  gruposStatus = agruparStatus(itensStatus)
  gruposStatus.len > 0

proc inicializarStatusCacheLocal*() =
  ## Pré-carrega os Status válidos do banco ao conectar enquanto a sincronização ativa já roda.
  if not statusSincronizadoUmaVez and itensStatus.len == 0:
    discard carregarStatusDoBanco()

proc abrirJanelaStatusComGrupo(pai: HWND, grupoIx: int) =
  ## Abre a janela de Status diretamente no contato escolhido da lista principal.
  let temGrupo = grupoIx >= 0 and grupoIx < gruposStatus.len
  mostrarJanelaStatus(pai, focarLista = not temGrupo)
  if hwndJanelaStatus == 0: return
  mostrarCarregandoStatus(carregandoStatus)
  renderizarListaStatus(false)
  if temGrupo:
    discard SendMessageW(hwndListaStatus, LB_SETCURSEL_STATUS, grupoIx.WPARAM, 0)
    discard SendMessageW(hwndListaStatus, LB_SETCARETINDEX, grupoIx.WPARAM, 0)
    abrirStatusDoGrupo(grupoIx)
  else:
    atualizarDetalheStatus()

proc analisarStatusPayload(payload: string, erro, diagTxt: var string): seq[ItemStatusUi] =
  result = @[]
  try:
    let resposta = parseJson(payload)
    if resposta{"status"}.getStr() != "success":
      erro = resposta{"message"}.getStr("Não foi possível carregar os Status.")
    else:
      let itens = resposta{"response"}
      if not itens.isNil and itens.kind == JArray:
        for item in itens.getElems():
          let chatId = item{"chatId"}.getStr()
          let nomeConhecido = nomeDoContatoConhecido(chatId)
          let messageId = item{"messageId"}.getStr()
          # "visto" vem de duas fontes: o que o próprio WhatsApp Web devolver (melhor esforço,
          # pode não existir em toda versão) OU o que o LiteZapp já confirmou e guardou em
          # disco (garantido, sobrevive a reiniciar o app).
          result.add ItemStatusUi(
            contato: (if nomeConhecido.len > 0: nomeConhecido else: item{"contact"}.getStr("Contato")),
            chatId: chatId,
            tipo: item{"type"}.getStr("Status"),
            texto: item{"text"}.getStr(),
            horario: item{"time"}.getStr(),
            t: item{"t"}.getBiggestInt(0),
            messageId: messageId,
            media: item{"media"}.getBool(false),
            visto: item{"visto"}.getBool(false) or statusVistoLocal(messageId),
            corFundo: uint32(item{"backgroundColor"}.getBiggestInt(0) and 0xFFFFFFFF'i64),
            corTexto: uint32(item{"textColor"}.getBiggestInt(0) and 0xFFFFFFFF'i64))
      let diag = resposta{"diag"}
      if not diag.isNil and diag.kind == JObject:
        let modelos = diag{"modelsFound"}.getInt(-1)
        let comMsgs = diag{"statusesWithMessages"}.getInt(-1)
        if modelos >= 0:
          diagTxt = " (diagnóstico: " & $modelos & " contato(s) com Status encontrados no WhatsApp Web, " &
            $comMsgs & " com mensagens carregadas.)"
  except CatchableError:
    erro = "Não consegui interpretar a resposta da lista de Status."

proc statusVistoParaOrdem(it: ItemStatusUi): bool =
  it.visto and it.messageId notin msgsVistasNestaSessao

proc agruparStatus(itens: seq[ItemStatusUi]): seq[GrupoStatusUi] =
  result = @[]
  var gruposPorNome = initTable[string, int]()
  for i, item in itens:
    let nome = if item.contato.strip().len > 0: item.contato.strip() else: "Contato"
    let chave = nome.toLowerAscii()
    var grupoIx: int
    if gruposPorNome.hasKey(chave):
      grupoIx = gruposPorNome[chave]
    else:
      grupoIx = result.len
      gruposPorNome[chave] = grupoIx
      result.add GrupoStatusUi(contato: nome, indices: @[])
    result[grupoIx].indices.add i
  for grupo in result.mitems:
    # Igual ao WhatsApp: não lidas primeiro (mais recentes no topo) e já lidas para o final;
    # quando todas são lidas, volta integralmente à ordem cronológica original (mais recentes no topo).
    grupo.indices.sort(proc (a, b: int): int =
      let va = statusVistoParaOrdem(itens[a])
      let vb = statusVistoParaOrdem(itens[b])
      if va != vb: return cmp(va, vb)
      let ct = cmp(itens[b].t, itens[a].t)
      if ct != 0: return ct
      cmp(a, b))
    grupo.visto = true
    for ix in grupo.indices:
      if not itens[ix].visto:
        grupo.visto = false
        break
  result.sort(proc (a, b: GrupoStatusUi): int =
    var aTodoLido = true
    for ix in a.indices:
      if not statusVistoParaOrdem(itens[ix]):
        aTodoLido = false
        break
    var bTodoLido = true
    for ix in b.indices:
      if not statusVistoParaOrdem(itens[ix]):
        bTodoLido = false
        break
    if aTodoLido != bTodoLido: return cmp(aTodoLido, bTodoLido)
    let c = cmp(itens[b.indices[0]].t, itens[a.indices[0]].t)
    if c != 0: return c
    cmp(a.contato.toLowerAscii(), b.contato.toLowerAscii()))

proc mesclarStatus(novos: seq[ItemStatusUi], reconciliarAusentes = false): bool {.discardable.} =
  ## Junta novidades sem perder o estado otimista local; na resposta completa, poda expirados/apagados.
  let agora = int64(epochTime())
  let corte24h = agora - DURACAO_STATUS_SEG
  let margemWebhook = agora - 120'i64
  var mudou = false

  if reconciliarAusentes:
    var idsSrv = initHashSet[string]()
    for item in novos:
      if item.messageId.len > 0: idsSrv.incl item.messageId
    var filtrados: seq[ItemStatusUi]
    for item in itensStatus:
      if item.t > 0 and item.t < corte24h:
        mudou = true
        continue
      if item.messageId.len > 0 and item.messageId notin idsSrv and item.t > 0 and item.t < margemWebhook:
        mudou = true
        continue
      filtrados.add item
    itensStatus = filtrados
  else:
    var ativos: seq[ItemStatusUi]
    for item in itensStatus:
      if item.t <= 0 or item.t >= corte24h: ativos.add item
      else: mudou = true
    itensStatus = ativos

  var posPorId = initTable[string, int]()
  for i, item in itensStatus:
    if item.messageId.len > 0: posPorId[item.messageId] = i
  for item in novos:
    if item.t > 0 and item.t < corte24h: continue
    if item.messageId.len > 0 and posPorId.hasKey(item.messageId):
      let ix = posPorId[item.messageId]
      if item.visto and not itensStatus[ix].visto:
        itensStatus[ix].visto = true
        marcarStatusVistoLocal(item.messageId)
        mudou = true
      continue
    if item.messageId.len > 0: posPorId[item.messageId] = itensStatus.len
    itensStatus.add item
    mudou = true
  gruposStatus = agruparStatus(itensStatus)
  if reconciliarAusentes and statusVistos.len > 0:
    var idsAtivos = initHashSet[string]()
    for it in itensStatus:
      if it.messageId.len > 0: idsAtivos.incl it.messageId
    var removeuVisto = false
    var mantidos = initHashSet[string]()
    for sid in statusVistos:
      if sid in idsAtivos: mantidos.incl sid
      else: removeuVisto = true
    if removeuVisto:
      statusVistos = mantidos
      salvarStatusVistos()
  mudou

proc localizarStatusPosReagrupamento(msgIdAlvo, contatoAlvo: string) =
  ## Mantém statusGrupoAtual e statusIdxAtual apontando para o item correto após reordenação.
  if msgIdAlvo.len > 0:
    for gIx, g in gruposStatus:
      for sIx, itemIx in g.indices:
        if itensStatus[itemIx].messageId == msgIdAlvo:
          statusGrupoAtual = gIx
          statusIdxAtual = sIx
          return
  if contatoAlvo.len > 0:
    for gIx, g in gruposStatus:
      if g.contato.toLowerAscii() == contatoAlvo:
        statusGrupoAtual = gIx
        if statusIdxAtual < 0 or statusIdxAtual >= g.indices.len:
          statusIdxAtual = 0
        return
  statusGrupoAtual = -1
  statusIdxAtual = -1

proc renderizarListaStatus(selecionarPrimeiro: bool, manterChatId: string = "", avisoVazio: string = "") =
  if hwndListaStatus == 0: return
  discard SendMessageW(hwndListaStatus, WM_SETREDRAW, 0, 0)
  try:
    discard SendMessageW(hwndListaStatus, LB_RESETCONTENT_STATUS, 0, 0)
    if gruposStatus.len == 0:
      let msgVazia = if avisoVazio.len > 0: avisoVazio else: "Nenhum status disponível."
      listaAdicionar(hwndListaStatus, msgVazia)
      discard SendMessageW(hwndListaStatus, LB_SETCURSEL_STATUS, 0, 0)
      discard SendMessageW(hwndListaStatus, LB_SETCARETINDEX, 0, 0)
      atualizarTextoReproduzir()
    else:
      var linhaDoChatId = -1
      for ix, grupo in gruposStatus:
        listaAdicionar(hwndListaStatus, textoLinhaGrupoStatus(grupo, itensStatus))
        if manterChatId.len > 0 and linhaDoChatId < 0:
          for i in grupo.indices:
            if itensStatus[i].chatId == manterChatId:
              linhaDoChatId = ix
              break
      if linhaDoChatId >= 0:
        discard SendMessageW(hwndListaStatus, LB_SETCURSEL_STATUS, linhaDoChatId.WPARAM, 0)
        discard SendMessageW(hwndListaStatus, LB_SETCARETINDEX, linhaDoChatId.WPARAM, 0)
        if statusGrupoAtual < 0: atualizarDetalheStatus()
        else: atualizarTextoReproduzir()
      elif selecionarPrimeiro:
        discard SendMessageW(hwndListaStatus, LB_SETCURSEL_STATUS, 0, 0)
        discard SendMessageW(hwndListaStatus, LB_SETCARETINDEX, 0, 0)
        atualizarDetalheStatus()
      else:
        atualizarTextoReproduzir()
  finally:
    discard SendMessageW(hwndListaStatus, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndListaStatus, nil, TRUE)
  atualizarBotoesPlayerStatus()

proc capturarReproducaoAtiva(): tuple[ativa: bool, msgId, contato: string] =
  if statusGrupoAtual >= 0 and statusGrupoAtual < gruposStatus.len:
    result.ativa = true
    result.contato = gruposStatus[statusGrupoAtual].contato.toLowerAscii()
    if statusIdxAtual >= 0 and statusIdxAtual < gruposStatus[statusGrupoAtual].indices.len:
      result.msgId = itensStatus[gruposStatus[statusGrupoAtual].indices[statusIdxAtual]].messageId

proc chatIdGrupoAtivo(fallback = ""): string =
  if statusGrupoAtual >= 0 and statusGrupoAtual < gruposStatus.len and gruposStatus[statusGrupoAtual].indices.len > 0:
    return itensStatus[gruposStatus[statusGrupoAtual].indices[0]].chatId
  fallback

proc guiaAtual(): int =
  if hwndTabs == 0: 0 else: max(0, SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int)

proc filtroAtual(): int =
  if hwndFiltros == 0: 0 else: max(0, SendMessageW(hwndFiltros, TABM_LER_SEL, 0, 0).int)

proc abaVirtual(): int =
  ## Índice em ABAS: guia Conversas = o filtro (0..3); Ligações = 4; Status = 5; Canais = 6.
  let g = guiaAtual()
  if g == 0: filtroAtual() else: 3 + g

proc filtrosVisiveis(): bool = guiaAtual() == 0

proc mostrarListaStatus*(pai: HWND, payload: string) =
  let rep = capturarReproducaoAtiva()
  let selJanelaAntes =
    if hwndListaStatus != 0: SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int else: -1
  let chatIdSelJanela =
    if selJanelaAntes >= 0 and selJanelaAntes < gruposStatus.len and gruposStatus[selJanelaAntes].indices.len > 0:
      itensStatus[gruposStatus[selJanelaAntes].indices[0]].chatId
    else: ""

  var erro = ""
  var diagTxt = ""
  let novos = analisarStatusPayload(payload, erro, diagTxt)
  var mudou = false
  if erro.len == 0:
    mudou = mesclarStatus(novos, reconciliarAusentes = true)
    ultimoErroStatusLista = ""
  else:
    ultimoErroStatusLista = erro
    if itensStatus.len == 0:
      gruposStatus = @[]
      mudou = true
  let estavaCarregando = carregandoStatus
  carregandoStatus = false
  statusSincronizadoUmaVez = true

  let abaAtual = if hwndTabs != 0: abaVirtual() else: -1
  if abaAtual == ABA_STATUS:
    let estavaVazioCarregando = statusGruposVisiveis.len == 0
    renderizarStatusNaListaConv(ultimoErroStatusLista)
    if itensStatus.len == 0:
      if estavaVazioCarregando or estavaCarregando:
        falar(if erro.len > 0: erro else: "Nenhum status disponível.")
    elif estavaVazioCarregando:
      falar(textoContagemStatus(), false)

  if hwndJanelaStatus != 0:
    if rep.ativa:
      localizarStatusPosReagrupamento(rep.msgId, rep.contato)
    else:
      statusGrupoAtual = -1
      statusIdxAtual = -1
    if estavaCarregando:
      mostrarCarregandoStatus(false)
    if hwndListaStatus != 0:
      let msgVazia = if erro.len > 0: erro else: "Nenhum status disponível" & diagTxt
      let chatManter = chatIdGrupoAtivo(chatIdSelJanela)
      renderizarListaStatus(chatManter.len == 0, manterChatId = chatManter, avisoVazio = msgVazia)
      if itensStatus.len == 0:
        exibirResumoStatus(msgVazia)
        if abaAtual != ABA_STATUS and estavaCarregando: falar(msgVazia)
      elif erro.len > 0 and estavaCarregando:
        falar("Exibindo status salvos. " & erro, false)
    if estavaCarregando or mudou:
      discard RedrawWindow(hwndJanelaStatus, nil, 0, RDW_INVALIDATE or RDW_UPDATENOW or RDW_ALLCHILDREN)
      discard SetWindowPos(hwndJanelaStatus, 0, 0, 0, 0, 0,
        SWP_NOMOVE or SWP_NOSIZE or SWP_NOZORDER or SWP_NOACTIVATE or SWP_FRAMECHANGED)
      if hwndListaStatus != 0 and not rep.ativa:
        notifyWinEvent(EVENT_OBJECT_NAMECHANGE, hwndListaStatus, OBJID_CLIENT, 1)

proc registrarStatusAoVivo*(payload: string) =
  ## Um Status novo chegou pelo webhook (tempo real), independente da janela estar aberta.
  var erro = ""
  var diagTxt = ""
  let novos = analisarStatusPayload(payload, erro, diagTxt)
  if novos.len == 0: return
  let rep = capturarReproducaoAtiva()
  if not mesclarStatus(novos): return
  if rep.ativa:
    localizarStatusPosReagrupamento(rep.msgId, rep.contato)
  if hwndTabs != 0 and abaVirtual() == ABA_STATUS:
    renderizarStatusNaListaConv()
  if hwndJanelaStatus != 0 and hwndListaStatus != 0:
    renderizarListaStatus(false, chatIdGrupoAtivo())

proc marcarStatusItemVisto(messageId: string) =
  ## Marca um Status como visto por ID, preservando a seleção/reprodução ativa após reordenar.
  if messageId.len == 0: return
  var ixAlvo = -1
  for i, item in itensStatus:
    if item.messageId == messageId:
      ixAlvo = i
      break
  if ixAlvo < 0 or itensStatus[ixAlvo].visto: return
  itensStatus[ixAlvo].visto = true
  marcarStatusVistoLocal(messageId)

  let rep = capturarReproducaoAtiva()
  let chatIdAlvo = itensStatus[ixAlvo].chatId
  if rep.ativa:
    msgsVistasNestaSessao.incl messageId

  gruposStatus = agruparStatus(itensStatus)
  if rep.ativa:
    localizarStatusPosReagrupamento(rep.msgId, rep.contato)

  if hwndTabs != 0 and abaVirtual() == ABA_STATUS:
    renderizarStatusNaListaConv()
  if hwndJanelaStatus != 0 and hwndListaStatus != 0:
    renderizarListaStatus(false, chatIdGrupoAtivo(chatIdAlvo))
    if not rep.ativa:
      atualizarDetalheStatus()

proc marcarItemAtualVistoEReordenar() =
  ## Marca o Status atual como visto e atualiza a contagem imediatamente.
  if statusGrupoAtual < 0 or statusGrupoAtual >= gruposStatus.len: return
  if statusIdxAtual < 0 or statusIdxAtual >= gruposStatus[statusGrupoAtual].indices.len: return
  let ix = gruposStatus[statusGrupoAtual].indices[statusIdxAtual]
  marcarStatusItemVisto(itensStatus[ix].messageId)

proc aoStatusVistoExterno*(statusId: string) =
  ## Atualiza a lista/contador quando um Status é marcado como visto no celular (onack).
  marcarStatusItemVisto(statusId.strip())

proc aoStatusVisto*(payload: string) =
  try:
    let resposta = parseJson(payload)
    if resposta{"status"}.getStr() == "success":
      let sid = resposta{"response", "statusId"}.getStr()
      if sid.len > 0: marcarStatusItemVisto(sid)
      else: marcarItemAtualVistoEReordenar()
  except CatchableError:
    discard

proc aoMidiaPronta*(payload: string) =
  try:
    let resposta = parseJson(payload)
    if resposta{"status"}.getStr() != "success":
      falar(resposta{"message"}.getStr("Não consegui preparar a prévia desta mídia."))
      return
    let caminho = resposta{"response", "path"}.getStr()
    if caminho.len == 0:
      falar("O WhatsApp não retornou o arquivo para visualização.")
      return
    let abriu = abrirArquivoMidia(hwndPai, caminho)
    if abriu.ok: falar("Mídia aberta no aplicativo padrão.")
    else: falar(abriu.mensagem)
  except CatchableError:
    falar("Não consegui interpretar o resultado da prévia de mídia.")

proc normalizarIdContato(id: string): string = normalizarJidContato(id)

proc ehConversaPropria*(id: string): bool =
  let norm = normalizarIdContato(id)
  if norm.len == 0 or ehGrupoId(norm): return false
  if norm in meusContatos: return true
  if not norm.endsWith("@lid"):
    let i = norm.find('@')
    let u = if i > 0: norm[0 ..< i] else: norm
    if u.len > 0 and u in meusContatos: return true
  let ix = chatIds.find(id)
  if ix >= 0 and ix < chatProprio.len and chatProprio[ix]: return true
  if norm != id:
    let ixNorm = chatIds.find(norm)
    if ixNorm >= 0 and ixNorm < chatProprio.len and chatProprio[ixNorm]: return true
  false

proc conversaArquivada*(id: string): bool =
  ## true quando a conversa (individual ou grupo) está marcada como arquivada na lista atual.
  if id.len == 0: return false
  let ix = chatIds.find(id)
  if ix >= 0 and ix < chatArq.len: return chatArq[ix]
  let norm = normalizarIdContato(id)
  if norm.len > 0 and norm != id:
    let ixNorm = chatIds.find(norm)
    if ixNorm >= 0 and ixNorm < chatArq.len: return chatArq[ixNorm]
  false

proc semOpcaoLigacao(): bool =
  comAvisos or chatAbertoProprio or ehCanalId(chatAbertoId)

proc somenteLeituraCom(): bool =
  ## Avisos de comunidade: só administrador escreve. Enquanto não sei (""), o campo fica oculto; "?" libera.
  ## Canal: o LiteZapp só lê as atualizações (sem campo de escrever).
  ehCanalId(chatAbertoId) or (chatSoAdmin and comAdmin != "1" and comAdmin != "?")

proc bloqueadoSomenteLeitura(): bool =
  if not somenteLeituraCom(): return false
  if ehCanalId(chatAbertoId):
    falar("Canal: aqui você só lê as atualizações.")
    return true
  falar(if comAdmin == "0": (if comAvisos: "Apenas administradores podem enviar mensagens neste grupo de avisos."
                             else: "Apenas administradores podem enviar mensagens neste grupo.")
        else: "Carregando. Tente de novo em instantes.")
  true

proc nomeDaConversaPorId(id: string): string =
  ## Nome mostrado na ligação (janelachamada.nim). Vazio = a conversa não está na lista.
  if id.len == 0: return ""
  if id == chatAbertoId and chatAbertoNome.len > 0: return chatAbertoNome
  for i in 0 ..< chatIds.len:
    if chatIds[i] == id and i < chatNomes.len: return chatNomes[i]
  if not ehGrupoId(id) and not id.endsWith("@lid"):
    let num = id.split('@')[0]
    for i in 0 ..< chatIds.len:
      if not ehGrupoId(chatIds[i]) and chatIds[i].split('@')[0] == num and i < chatNomes.len: return chatNomes[i]
  ""

const
  JANELA_MSGS = 150
  MSGS_POR_PAGINA = 30   ## carga inicial e cada página lida do SQLite ao rolar para cima
  LIMITE_BUSCA_FIXADA = 20000   ## teto de mensagens lidas do SQLite ao procurar uma fixada antiga

type
  SaidaMeta = object
    rotuloMatch: string
    mencionados: seq[string]
    citAutor, citTexto, citTipo: string
    citEu: bool

  Saida = object
    chave, chat, rotulo: string
    ack: int
    pronta: bool   ## enviada: some quando a mensagem real chegar no servidor
    meta: SaidaMeta

var
  todasMsgs: seq[MsgUi]
  idPrimeiraVisivel = ""
  fimHistorico = false
  aguardandoMais = false
  aguardandoDesde = 0'i64
  modoCarga = 0
  aguardaPrimeiroPayload = false   ## o 1º EV_MSGS depois de abrir pode ser menor que o que já está em tela
  saidas: seq[Saida]               ## envios ainda sem mensagem real no servidor
  proxSaidasMeta: seq[SaidaMeta]
  alvoCitMeta: tuple[autor, texto, tipo: string, eu: bool]
  progMidia = initTable[string, string]()   ## alvo (chave local ou id da mensagem) -> texto do envio/download em andamento

# Forward declarations corrigidas e sincronizadas
proc atualizarBarraVoz()
proc descartarVoz*(avisar: bool = true, moverFoco: bool = true)
proc atualizarBotaoReproduzir*()
proc preencherMsgs*(payload: string)
proc redesenharMarcas(i: int = -1)
proc atualizarConversasComMeusContatos()
proc fecharSeletorMencoes*(anunciar: bool = false)

proc listaAviso(texto: string) =
  ## Lista com um único item de texto (sem mensagem real por trás: linhaMsg fica vazio).
  discard SendMessageW(hwndListMsg, LB_RESETCONTENT, 0, 0)
  listaAdicionar(hwndListMsg, texto)
  discard SendMessageW(hwndListMsg, LB_SETCURSEL, 0, 0)

proc resetarHistorico() =
  limparSel()
  todasMsgs.setLen(0)
  idPrimeiraVisivel = ""
  fimHistorico = false
  aguardandoMais = false
  modoCarga = 0

proc mover(h: HWND, x, y, w, hh: int) =
  discard MoveWindow(h, x.int32, y.int32, max(w, 1).int32, max(hh, 1).int32, TRUE)

proc controlesChat*(): seq[HWND] =
  result = @[hwndBtnOpcoesLista, hwndLblBusca, hwndEditBusca, hwndTabs, hwndFiltros, hwndLblConv, hwndListConv, hwndLblMsg, hwndLblFix, hwndListFix, hwndLblCom, hwndListCom, hwndListMsg,
             hwndListMencoes, hwndLblEdit, hwndEditMsg, hwndBtnReprod, hwndBtnEmojis, hwndBtnAnexar, hwndBtnEnviar, hwndBtnGravar, hwndBtnMaisOpcoes, hwndBtnDescartar]
  result.add ctlItens
  result.add ctlRemover

proc botoesBarra(): seq[HWND] =
  ## Botões da barra inferior, na ordem de tela e de Tab, conforme o estado da mensagem de voz.
  case estadoVoz
  of 1: @[hwndBtnGravar, hwndBtnDescartar]                  # gravando: parar ou descartar
  of 2: @[hwndBtnReprod, hwndBtnDescartar, hwndBtnEnviar]   # pronta: ouvir, descartar ou enviar
  else: @[hwndBtnEmojis, hwndBtnAnexar, hwndBtnEnviar, hwndBtnGravar]

proc fixadasVisiveis(): bool =
  ## A área só existe (e só entra no Tab/Shift+Tab) quando a conversa tem mensagens fixadas.
  podarFixadas()
  fixadasChat.len > 0

proc controlesPainelMsg(): seq[HWND] =
  result = @[hwndLblMsg]
  if fixadasVisiveis():
    result.add hwndLblFix
    result.add hwndListFix
  if comAvisos:
    result.add hwndLblCom
    result.add hwndListCom
  result.add hwndBtnMaisOpcoes
  result.add hwndListMsg
  if not somenteLeituraCom():
    result.add hwndLblEdit
    result.add hwndEditMsg
    result.add botoesBarra()
  result.add ctlItens
  result.add ctlRemover

proc controlesChatAtivos*(): seq[HWND] =
  result = @[hwndBtnOpcoesLista, hwndLblBusca, hwndEditBusca, hwndTabs]
  if filtrosVisiveis(): result.add hwndFiltros
  result.add hwndLblConv
  result.add hwndListConv
  if painelMsgAberto: result.add controlesPainelMsg()

proc criarControlesChat*(pai: HWND, hInst: HINSTANCE, hFont: HFONT) =
  # Pré-aquece o motor de áudio (a gravação agora é por atalhos: Ctrl+R, Espaço e Esc)
  preaquecerMotorAudio()

  hwndPai = pai
  hFonteChat = hFont
  resolverNome = nomeDaConversaPorId
  ehProprio = ehConversaPropria
  iniciarChamadas(pai, hInst)   # janela da ligação (oculta até haver ligação)
  template btn(texto: string, id: int): HWND =
    CreateWindowW("BUTTON", texto, WS_CHILD or WS_TABSTOP or BS_PUSHBUTTON,
      0, 0, 0, 0, pai, cast[HMENU](id), hInst, nil)
  template rotulo(texto: string): HWND =
    CreateWindowW("STATIC", texto, WS_CHILD or SS_LEFT, 0, 0, 0, 0, pai, 0, hInst, nil)
  template campo(id: int, estilo: DWORD): HWND =
    CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", "", WS_CHILD or WS_TABSTOP or estilo,
      0, 0, 0, 0, pai, cast[HMENU](id), hInst, nil)
  template lista(id: int): HWND =
    CreateWindowExW(WS_EX_CLIENTEDGE, "LISTBOX", "", WS_CHILD or WS_VSCROLL or LBS_NOTIFY or
      LBS_NOINTEGRALHEIGHT or WS_TABSTOP, 0, 0, 0, 0, pai, cast[HMENU](id), hInst, nil)

  # ordem de criação = ordem do Tab: Mais opções das conversas -> Pesquisar -> abas -> lista de conversas
  hwndBtnOpcoesLista = btn("Mais opções", ID_BTN_OPCOES_LISTA)
  hwndLblBusca  = rotulo("Pesquisar conversas")
  hwndEditBusca = campo(ID_EDIT_BUSCA, ES_AUTOHSCROLL.DWORD)
  initCommonControls()
  hwndTabs = CreateWindowExW(0, "SysTabControl32", "Guias", WS_CHILD or WS_TABSTOP,
    0, 0, 0, 0, pai, cast[HMENU](ID_TAB_CONV), hInst, nil)
  hwndFiltros = CreateWindowExW(0, "SysTabControl32", "Filtros de conversa", WS_CHILD or WS_TABSTOP,
    0, 0, 0, 0, pai, cast[HMENU](ID_TAB_FILTROS), hInst, nil)
  for (faixa, nomes) in [(hwndTabs, @GUIAS), (hwndFiltros, @FILTROS)]:
    for i, nomeAba in nomes:
      var w = utf8ToWchar(nomeAba)
      var item: ItemAba
      item.mask = 0x0001   # TCIF_TEXT
      item.pszText = cast[pointer](w[0].addr)
      discard SendMessageW(faixa, TABM_INSERIR, i.WPARAM, cast[LPARAM](item.addr))
  hwndLblConv   = rotulo("Conversas")
  hwndListConv  = lista(ID_LIST_CONV)
  hwndLblMsg    = CreateWindowExW(0, "EDIT", "Histórico de mensagens", WS_CHILD or WS_TABSTOP or ES_READONLY or ES_AUTOHSCROLL, 0, 0, 0, 0, pai, 0, hInst, nil)
  hwndLblFix    = rotulo("Mensagens fixadas")
  hwndListFix   = lista(ID_LIST_FIX)
  hwndLblCom    = rotulo("Grupos da comunidade")
  hwndListCom   = lista(ID_LIST_COM)
  hwndBtnMaisOpcoes = btn("Mais opções", ID_BTN_MAIS_OPCOES)
  hwndListMsg   = lista(ID_LIST_MSG)
  hwndListMencoes = CreateWindowExW(WS_EX_CLIENTEDGE, "LISTBOX", "",
    WS_CHILD or WS_BORDER or WS_VSCROLL or LBS_NOINTEGRALHEIGHT or LBS_NOTIFY,
    0, 0, 0, 0, pai, cast[HMENU](ID_LIST_MENCOES), GetModuleHandleW(nil), nil)
  hwndLblEdit   = rotulo("Escrever mensagem")
  hwndEditMsg   = campo(ID_EDIT_MSG, (ES_MULTILINE or ES_AUTOVSCROLL or ES_WANTRETURN).DWORD)
  
  hwndBtnReprod = btn("Reproduzir", ID_BTN_REPROD)
  hwndBtnEmojis = btn("Emojis", ID_BTN_EMOJIS)
  hwndBtnAnexar = btn("Anexar", ID_BTN_ANEXAR)
  hwndBtnEnviar = btn("Enviar", ID_BTN_ENVIAR)
  hwndBtnGravar = btn("Mensagem de voz", ID_BTN_GRAVAR)
  hwndBtnDescartar = btn("Descartar", ID_BTN_DESCARTAR)

  for h in controlesChat():
    if h != 0: setFont(h, hFont)

proc layoutChat*(w, h: int) =
  ultimoLayoutW = w
  ultimoLayoutH = h
  let lw = if painelMsgAberto: 340 else: w
  let rw = w - lw
  let larBtnOp = min(190, lw div 2)
  mover(hwndLblBusca, 0, 0, lw - larBtnOp, 24)
  mover(hwndBtnOpcoesLista, lw - larBtnOp, 0, larBtnOp, 24)
  mover(hwndEditBusca, 0, 24, lw, 32)
  mover(hwndTabs, 0, 58, lw, 34)
  let yConv = if filtrosVisiveis(): 126 else: 94     # a faixa de filtros só ocupa espaço na guia Conversas
  mover(hwndFiltros, 0, 92, lw, 32)
  mover(hwndLblConv, 0, yConv, lw, 24)
  mover(hwndListConv, 0, yConv + 24, lw, h - yConv - 24)

  mover(hwndLblMsg, lw, 0, rw - 120, 24)
  mover(hwndBtnMaisOpcoes, lw + rw - 120, 0, 120, 24)
  
  let hFila = alturaFila()
  let base = h - hFila
  var topo = 24
  if painelMsgAberto and fixadasVisiveis():
    let nFix = min(fixadasChat.len, LIMITE_FIXADAS)
    var altItem = SendMessageW(hwndListFix, LB_GETITEMHEIGHT, 0, 0).int
    if altItem <= 0 or altItem > 100: altItem = 20
    let altFix = nFix * altItem + 8
    mover(hwndLblFix, lw, topo, rw, 22)
    topo += 22
    mover(hwndListFix, lw, topo, rw, altFix)
    topo += altFix
  if painelMsgAberto and comAvisos:
    var altItem = SendMessageW(hwndListCom, LB_GETITEMHEIGHT, 0, 0).int
    if altItem <= 0 or altItem > 100: altItem = 20
    let altCom = min(max(comMapa.len, 2), 8) * altItem + 8
    mover(hwndLblCom, lw, topo, rw, 22)
    topo += 22
    mover(hwndListCom, lw, topo, rw, altCom)
    topo += altCom
  mover(hwndListMsg, lw, topo, rw, max(base - topo - (if somenteLeituraCom(): 0 else: 140), 50))
  if mencoesAberto and candidatosMencao.len > 0 and painelMsgAberto and not somenteLeituraCom():
    var altItem = SendMessageW(hwndListMencoes, LB_GETITEMHEIGHT, 0, 0).int
    if altItem <= 0 or altItem > 100: altItem = 20
    let altMenc = min(candidatosMencao.len, 6) * altItem + 8
    mover(hwndListMencoes, lw, max(topo, base - 140 - altMenc), min(rw, 420), altMenc)
    discard EnableWindow(hwndListMencoes, TRUE)
    discard ShowWindow(hwndListMencoes, SW_SHOWNA)
    discard BringWindowToTop(hwndListMencoes)
  elif hwndListMencoes != 0:
    discard ShowWindow(hwndListMencoes, SW_HIDE)
    discard EnableWindow(hwndListMencoes, FALSE)
  mover(hwndLblEdit, lw, base - 140, rw, 24)
  mover(hwndEditMsg, lw, base - 116, rw, 56)

  let bs = botoesBarra()
  let bw = rw div bs.len
  for i, hb in bs:
    let larg = if i == bs.len - 1: rw - bw * i else: bw
    mover(hb, lw + bw * i, base - 60, larg, 60)
  posicionarFila(lw, base, rw)

proc alternarCtrl(h: HWND, visivel: bool) =
  if h == 0: return
  discard ShowWindow(h, if visivel: SW_SHOW else: SW_HIDE)
  discard EnableWindow(h, if visivel: TRUE else: FALSE)

proc atualizarBarraVoz() =
  let rotulo = if estadoVoz == 1: "Parar gravação" else: "Mensagem de voz"
  if getWinText(hwndBtnGravar) != rotulo: setWinText(hwndBtnGravar, rotulo)
  if painelMsgAberto:
    let ativos = if somenteLeituraCom(): newSeq[HWND]() else: botoesBarra()
    for hb in [hwndBtnReprod, hwndBtnDescartar, hwndBtnEmojis, hwndBtnAnexar, hwndBtnEnviar, hwndBtnGravar]:
      alternarCtrl(hb, hb in ativos)
  if ultimoLayoutW > 0: layoutChat(ultimoLayoutW, ultimoLayoutH)

proc mostrarPainelMsg*(visivel: bool) =
  painelMsgAberto = visivel
  for h in controlesPainelMsg():
    alternarCtrl(h, visivel)
  if not visivel:
    for hb in [hwndBtnReprod, hwndBtnDescartar, hwndBtnEmojis, hwndBtnAnexar, hwndBtnEnviar, hwndBtnGravar,
               hwndLblEdit, hwndEditMsg, hwndLblCom, hwndListCom]:
      alternarCtrl(hb, false)
  atualizarBarraVoz()

proc atualizarFixadasUI*() =
  ## Reflete fixadasChat na área "Mensagens fixadas": o rótulo traz a contagem ("2 mensagens fixadas") e
  ## cada linha é "remetente: prévia", da mais recente para a mais antiga. Sem fixadas, some por completo.
  if hwndListFix == 0 or hwndLblFix == 0: return
  podarFixadas()
  let n = fixadasChat.len
  let mostrar = painelMsgAberto and n > 0
  let linhaAntes = SendMessageW(hwndListFix, LB_GETCURSEL, 0, 0).int
  let idAntes = if linhaAntes >= 0 and linhaAntes < fixLinhaIds.len: fixLinhaIds[linhaAntes] else: ""
  fixLinhaIds.setLen(0)
  discard SendMessageW(hwndListFix, WM_SETREDRAW, 0, 0)
  try:
    discard SendMessageW(hwndListFix, LB_RESETCONTENT, 0, 0)
    var sel = -1
    for i, f in fixadasChat:
      listaAdicionar(hwndListFix, linhaFixada(f))
      fixLinhaIds.add f.id
      if f.id == idAntes: sel = i
    if n > 0:
      if sel < 0: sel = min(max(linhaAntes, 0), n - 1)
      discard SendMessageW(hwndListFix, LB_SETCURSEL, sel.WPARAM, 0)
  finally:
    discard SendMessageW(hwndListFix, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndListFix, nil, TRUE)
  if n > 0:
    let t = textoQtdFixadas(n)
    if getWinText(hwndLblFix) != t: setWinText(hwndLblFix, t)
  if not mostrar and GetFocus() == hwndListFix:   # o foco não pode ficar num controle que some
    discard SetFocus(if painelMsgAberto: hwndListMsg else: hwndListConv)
  alternarCtrl(hwndLblFix, mostrar)
  alternarCtrl(hwndListFix, mostrar)
  if ultimoLayoutW > 0: layoutChat(ultimoLayoutW, ultimoLayoutH)

proc descricaoFixadas*(): string =
  ## Fala do foco quando não há leitor de tela: contagem + linha atual.
  result = textoQtdFixadas(fixadasChat.len)
  let idx = SendMessageW(hwndListFix, LB_GETCURSEL, 0, 0).int
  if idx >= 0 and idx < fixLinhaIds.len: result &= ". " & listaTexto(hwndListFix, idx)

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
      listaAdicionar(hwndListCom, "Avisos da comunidade — você está aqui")
      comMapa.add(-1)
      var nPart = 0
      for i in 0 ..< comIds.len:
        if comPart[i]: inc nPart
      let nDisp = comIds.len - nPart
      if nPart > 0:
        listaAdicionar(hwndListCom, "Grupos que você participa (" & $nPart & ")")
        comMapa.add(-2)
        for i in 0 ..< comIds.len:
          if comPart[i]:
            listaAdicionar(hwndListCom, comNomes[i])
            comMapa.add i
      if nDisp > 0:
        listaAdicionar(hwndListCom, "Outros grupos para participar (" & $nDisp & ")")
        comMapa.add(-2)
        for i in 0 ..< comIds.len:
          if not comPart[i]:
            listaAdicionar(hwndListCom, comNomes[i] & " — disponível para entrar")
            comMapa.add i
      discard SendMessageW(hwndListCom, LB_SETCURSEL, min(max(linhaAntes, 0), comMapa.len - 1).WPARAM, 0)
    finally:
      discard SendMessageW(hwndListCom, WM_SETREDRAW, 1, 0)
      discard InvalidateRect(hwndListCom, nil, TRUE)
    let t = if comIds.len == 0: "Grupos da comunidade: nenhum além dos avisos"
            elif comIds.len == 1: "Grupos da comunidade: 1 grupo"
            else: "Grupos da comunidade: " & $comIds.len & " grupos"
    if getWinText(hwndLblCom) != t: setWinText(hwndLblCom, t)
  alternarCtrl(hwndLblCom, mostrar)
  alternarCtrl(hwndListCom, mostrar)
  let compor = painelMsgAberto and not somenteLeituraCom()
  alternarCtrl(hwndLblEdit, compor)
  alternarCtrl(hwndEditMsg, compor)
  if not compor:
    fecharSeletorMencoes(false)
    let f = GetFocus()
    if f == hwndEditMsg or f == hwndBtnEmojis or f == hwndBtnAnexar or f == hwndBtnEnviar or f == hwndBtnGravar:
      discard SetFocus(hwndListMsg)
  if not mostrar and GetFocus() == hwndListCom:
    discard SetFocus(hwndListMsg)
  atualizarBarraVoz()

proc definirTextoEditSilencioso(texto: string, cursorByte: int = -1) =
  ## Atualiza o texto e o cursor de `hwndEditMsg` sem disparar reabertura acidental do seletor de `@`.
  ignorarMudancaEdit = true
  try:
    setWinText(hwndEditMsg, texto)
    let posU16 = if cursorByte >= 0: byteUtf8ParaUtf16(texto, cursorByte) else: byteUtf8ParaUtf16(texto, texto.len)
    discard SendMessageW(hwndEditMsg, EM_SETSEL, posU16.WPARAM, posU16.LPARAM)
  finally:
    ignorarMudancaEdit = false

proc fecharSeletorMencoes*(anunciar: bool = false) =
  let estavaAberto = mencoesAberto
  mencoesAberto = false
  mencaoEncadeada = false
  mencaoInicioByte = -1
  mencaoCursorByte = -1
  indiceMencao = 0
  ultimoAnunciadoMencao = ""
  candidatosMencao.setLen(0)
  if hwndListMencoes != 0:
    discard SendMessageW(hwndListMencoes, LB_RESETCONTENT, 0, 0)
    discard ShowWindow(hwndListMencoes, SW_HIDE)
    discard EnableWindow(hwndListMencoes, FALSE)
  if anunciar and estavaAberto:
    falar("Menção cancelada.")

proc atualizarListaMencoesUI(abrirVisivel: bool) =
  if hwndListMencoes == 0: return
  discard SendMessageW(hwndListMencoes, WM_SETREDRAW, 0, 0)
  try:
    discard SendMessageW(hwndListMencoes, LB_RESETCONTENT, 0, 0)
    for c in candidatosMencao:
      let rot = if c.jid == JID_MENTION_ALL: "@" & c.nomeExibicao & " (todos do grupo)"
                else: c.nomeExibicao
      listaAdicionar(hwndListMencoes, rot)
    if candidatosMencao.len > 0:
      if indiceMencao < 0 or indiceMencao >= candidatosMencao.len: indiceMencao = 0
      discard SendMessageW(hwndListMencoes, LB_SETCURSEL, indiceMencao.WPARAM, 0)
  finally:
    discard SendMessageW(hwndListMencoes, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndListMencoes, nil, TRUE)
  mencoesAberto = abrirVisivel and candidatosMencao.len > 0
  if ultimoLayoutW > 0: layoutChat(ultimoLayoutW, ultimoLayoutH)

proc reconstruirMapaNomesChatAberto() =
  mapaNomesChatAberto = mapaNomesContatosGlobal
  for p in grupoParticipantesAberto:
    registrarParticipanteNoMapa(mapaNomesChatAberto, p)
  for m in todasMsgs:
    preencherMapaNomesSerializado(mapaNomesChatAberto, m.mencoesNomes, apenasAusentes = true)

proc confirmarMencaoSelecionada(encadear: bool) =
  if not mencoesAberto or indiceMencao < 0 or indiceMencao >= candidatosMencao.len: return
  let escolhido = candidatosMencao[indiceMencao]
  let textoAtual = getWinText(hwndEditMsg)
  var iniByte = mencaoInicioByte
  var fimByte = mencaoCursorByte
  if iniByte < 0 or fimByte < iniByte or fimByte > textoAtual.len:
    var selIni, selFim: DWORD
    discard SendMessageW(hwndEditMsg, EM_GETSEL, cast[WPARAM](selIni.addr), cast[LPARAM](selFim.addr))
    let cur = utf16ParaByteUtf8(textoAtual, selFim.int)
    iniByte = cur
    fimByte = cur
  let rotComEspaco = registrarMencao(mencoesAtivas, escolhido)
  let resSub = substituirTrechoMencao(textoAtual, iniByte, fimByte, rotComEspaco)
  definirTextoEditSilencioso(resSub.novoTexto, resSub.novoCursor)

  if encadear and escolhido.jid != JID_MENTION_ALL:
    let restantes = filtrarCandidatos(
      grupoParticipantesAberto, "", mencoesAtivas, meusContatos, grupoSouAdminAberto
    )
    if restantes.len > 0:
      candidatosMencao = restantes
      indiceMencao = 0
      mencaoEncadeada = true
      mencaoInicioByte = resSub.novoCursor
      mencaoCursorByte = resSub.novoCursor
      atualizarListaMencoesUI(true)
      ultimoAnunciadoMencao = candidatosMencao[0].nomeExibicao
      falar(ultimoAnunciadoMencao)
      return
  fecharSeletorMencoes(false)
  if encadear and escolhido.jid != JID_MENTION_ALL:
    falar("Todos mencionados.")
  else:
    falar(escolhido.nomeExibicao)

proc navegarSeletorMencoes(delta: int) =
  if not mencoesAberto or candidatosMencao.len == 0: return
  let n = candidatosMencao.len
  indiceMencao = (indiceMencao + delta + n) mod n
  discard SendMessageW(hwndListMencoes, LB_SETCURSEL, indiceMencao.WPARAM, 0)
  falar(candidatosMencao[indiceMencao].nomeExibicao & ", " & $(indiceMencao + 1) & " de " & $n)

proc aoDigitarMsg() =
  if ignorarMudancaEdit: return
  if modoEnvio == meEditar or chatAbertoId.len == 0 or not ehGrupoId(chatAbertoId):
    if modoEnvio != meEditar:
      sincronizarMencoesNoTexto(mencoesAtivas, getWinText(hwndEditMsg))
    if mencoesAberto: fecharSeletorMencoes(false)
    return
  let texto = getWinText(hwndEditMsg)
  sincronizarMencoesNoTexto(mencoesAtivas, texto)
  var selIni, selFim: DWORD
  discard SendMessageW(hwndEditMsg, EM_GETSEL, cast[WPARAM](selIni.addr), cast[LPARAM](selFim.addr))
  let curByte = utf16ParaByteUtf8(texto, selFim.int)
  var iniArroba = -1
  var termo = ""
  if capturarTermoMencao(texto, curByte, iniArroba, termo):
    let jaAberto = mencoesAberto
    mencaoEncadeada = false
    mencaoInicioByte = iniArroba
    mencaoCursorByte = curByte
    let cands = filtrarCandidatos(
      grupoParticipantesAberto, termo, mencoesAtivas, meusContatos, grupoSouAdminAberto
    )
    if cands.len > 0:
      candidatosMencao = cands
      if not jaAberto or indiceMencao >= candidatosMencao.len: indiceMencao = 0
      atualizarListaMencoesUI(true)
      let topoNome = candidatosMencao[0].nomeExibicao
      if not jaAberto or topoNome != ultimoAnunciadoMencao:
        ultimoAnunciadoMencao = topoNome
        falar(topoNome)
    elif jaAberto:
      fecharSeletorMencoes(false)
  elif mencoesAberto:
    if not (mencaoEncadeada and curByte == mencaoInicioByte):
      fecharSeletorMencoes(false)

proc focarListaCom() =
  if SendMessageW(hwndListCom, LB_GETCURSEL, 0, 0).int < 0:
    discard SendMessageW(hwndListCom, LB_SETCURSEL, 0, 0)
  discard SetFocus(hwndListCom)

proc sairModoEnvio(avisar: bool = true) =
  ## Cancela "responder" ou "editar": devolve o rótulo e o texto que estava no campo.
  if modoEnvio == meNormal: return
  let eraEdicao = modoEnvio == meEditar
  cancelarModoEnvio()
  if not eraEdicao:
    alvoCitMeta = ("", "", "", false)
  setWinText(hwndLblEdit, "Escrever mensagem")
  if eraEdicao:
    mencoesAtivas = rascunhoMencoesPreEdicao
    rascunhoMencoesPreEdicao.setLen(0)
    definirTextoEditSilencioso(rascunhoPreEdicao)
    sincronizarMencoesNoTexto(mencoesAtivas, rascunhoPreEdicao)
  if avisar: falar(if eraEdicao: "Edição cancelada." else: "Resposta cancelada.")

proc msgEhVoz(m: MsgUi): bool =
  m.texto.startsWith("Mensagem de voz")

proc msgEhImagemVideo(m: MsgUi): bool =
  m.chave.len == 0 and (m.texto.startsWith("Imagem") or m.texto.startsWith("Vídeo"))

proc msgEhReproduzivel(m: MsgUi): bool =
  m.chave.len == 0 and not m.texto.startsWith("Vídeo") and
    (m.ehAudio or msgEhVoz(m) or m.texto.startsWith("Áudio"))

proc qtdLinksMsg(m: MsgUi): int =
  ## Links abríveis no texto (regras em linkregras). Envio local ainda sem mensagem real e mensagem apagada: 0.
  if m.chave.len != 0 or ehApagada(m): 0 else: contarLinks(m.texto)

proc rotuloBotaoReprod(t: string) =
  if getWinText(hwndBtnReprod) != t:
    setWinText(hwndBtnReprod, t)

proc indiceMsgSelecionada*(): int =
  let row = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
  if row >= 0 and row < linhaMsg.len: linhaMsg[row] else: -1

proc linhaDaMsg(i: int): int =
  for r in 0 ..< linhaMsg.len:
    if linhaMsg[r] == i: return r
  -1

proc atualizarBotaoReproduzir*() =
  if estadoVoz == 2:
    discard EnableWindow(hwndBtnReprod, TRUE)
    if tocando and msgIdTocandoAtual == "previa":
      rotuloBotaoReprod(if pausado: "Continuar" else: "Pausar")
    else:
      rotuloBotaoReprod("Reproduzir")
    return
  let idx = indiceMsgSelecionada()
  if idx >= 0 and idx < msgsAtuais.len and msgEhReproduzivel(msgsAtuais[idx]):
    discard EnableWindow(hwndBtnReprod, TRUE)
    let id = msgsAtuais[idx].id
    if tocando and id == msgIdTocandoAtual:
      rotuloBotaoReprod(if pausado: "Continuar" else: "Pausar")
    elif msgIdAguardandoDownload == id:
      rotuloBotaoReprod("Cancelar")
    else:
      rotuloBotaoReprod("Reproduzir")
  else:
    discard EnableWindow(hwndBtnReprod, FALSE)
    rotuloBotaoReprod("Reproduzir")

proc verificarEsperaDownload*() =
  if msgIdAguardandoDownload.len == 0:
    esperaAnunciada = true
    return
  if not esperaAnunciada and esperaDesde > 0 and
     int64(GetTickCount64()) - esperaDesde > 1500:
    esperaAnunciada = true
    falar("Baixando.")

proc agendarPrefetchProximoFila*() =
  let proxIdx = indiceFilaAtual + 1
  if proxIdx >= 0 and proxIdx < filaAudios.len:
    let proxId = filaAudios[proxIdx]
    if caminhoCacheParaId(proxId).len == 0:
      enviarComando(CMD_PREFETCH_AUDIO, proxId)

proc iniciarReproducaoPorId*(msgId: string, falarInicio: bool = true) =
  for i in 0 ..< msgsAtuais.len:
    if msgsAtuais[i].id == msgId:
      let r = linhaDaMsg(i)
      if r >= 0 and SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int != r:
        discard SendMessageW(hwndListMsg, LB_SETCURSEL, r.WPARAM, 0)
      break

  let arqCache = caminhoCacheParaId(msgId)
  var erro = ""
  if arqCache.len > 0:
    msgIdAguardandoDownload = ""
    if tocarArquivoLocal(arqCache, msgId, erro):
      atualizarBotaoReproduzir()
      agendarPrefetchProximoFila()
    else:
      atualizarBotaoReproduzir()
      falar("Erro ao reproduzir: " & erro)
      pararReproducao()
  else:
    msgIdAguardandoDownload = msgId
    esperaDesde = int64(GetTickCount64())
    esperaAnunciada = not falarInicio
    atualizarBotaoReproduzir()
    enviarComando(CMD_BAIXAR_AUDIO, msgId)

proc avancarFilaAudio*() =
  if indiceFilaAtual < 0 or filaAudios.len == 0:
    atualizarBotaoReproduzir()
    return

  inc indiceFilaAtual
  if indiceFilaAtual >= filaAudios.len:
    pararReproducao()
    atualizarBotaoReproduzir()
    return

  let proxId = filaAudios[indiceFilaAtual]
  iniciarReproducaoPorId(proxId, falarInicio = false)

proc buscarNoAudioAtual*(deltaSeg: float) =
  case buscarRelativo(deltaSeg)
  of 0:
    if pausado: falar(textoPosicaoAudio())
  of 1:
    avancarFilaAudio()
  else: discard

proc reproduzirMensagemSelecionada*() =
  let idx = indiceMsgSelecionada()
  if idx < 0 or idx >= msgsAtuais.len:
    return

  let m = msgsAtuais[idx]
  if not msgEhReproduzivel(m):
    return

  if tocando and m.id == msgIdTocandoAtual:
    if pausado: discard retomarReproducao()
    else: discard pausarReproducao()
    atualizarBotaoReproduzir()
    return

  if msgIdAguardandoDownload == m.id:
    msgIdAguardandoDownload = ""
    pararReproducao()
    atualizarBotaoReproduzir()
    return

  msgIdAguardandoDownload = ""
  pararReproducao()

  velocidadeAtual = velocidadeAudio().float32   # a última escolhida com V / Shift+V
  filaAudios.setLen(0)
  filaAudios.add(m.id)

  if msgEhVoz(m):
    for i in (idx + 1) ..< msgsAtuais.len:
      if msgEhVoz(msgsAtuais[i]):
        filaAudios.add(msgsAtuais[i].id)
      else:
        break

  indiceFilaAtual = 0
  iniciarReproducaoPorId(m.id, falarInicio = true)

proc reproduzirPrevia() =
  if arqVoz.len == 0: return
  if tocando and msgIdTocandoAtual == "previa":
    if pausado: discard retomarReproducao()
    else: discard pausarReproducao()
    atualizarBotaoReproduzir()
    return
  filaAudios.setLen(0)
  indiceFilaAtual = -1
  velocidadeAtual = 1.0
  msgIdAguardandoDownload = ""
  var erro = ""
  if not tocarArquivoLocal(arqVoz, "previa", erro):
    falar("Erro ao reproduzir: " & erro)
  atualizarBotaoReproduzir()

proc descartarVoz*(avisar: bool = true, moverFoco: bool = true) =
  if estadoVoz == 0: return
  if tocando and msgIdTocandoAtual == "previa": pararReproducao()
  if gravando: discard pararGravacao(false)
  if arqVoz.len > 0:
    try: removeFile(arqVoz)
    except Exception: discard
  arqVoz = ""
  estadoVoz = 0
  atualizarBarraVoz()
  atualizarBotaoReproduzir()
  if moverFoco: discard SetFocus(hwndBtnGravar)

proc enviarVozRevisada() =
  if estadoVoz != 2 or arqVoz.len == 0 or chatAbertoId.len == 0: return
  let arq = arqVoz
  if tocando and msgIdTocandoAtual == "previa": pararReproducao()
  arqVoz = ""
  estadoVoz = 0
  atualizarBarraVoz()
  atualizarBotaoReproduzir()
  enviarComando(CMD_ENVIAR_AUDIO, chatAbertoId & SEP_CAMPO &
    (if ehGrupoId(chatAbertoId): "1" else: "0") & SEP_CAMPO & arq)

proc alternarGravacao*() =
  if chatAbertoId.len == 0:
    falar("Abra uma conversa primeiro.")
    return
  if estadoVoz == 0:
    if iniciarGravacao():
      estadoVoz = 1
      atualizarBarraVoz()
      discard SetFocus(hwndBtnGravar)
  elif estadoVoz == 1:
    let arq = pararGravacao(true)
    if arq.len > 0:
      arqVoz = arq
      estadoVoz = 2
      atualizarBarraVoz()
      atualizarBotaoReproduzir()
      discard SetFocus(hwndBtnReprod)
    else:
      estadoVoz = 0
      atualizarBarraVoz()
      discard SetFocus(hwndBtnGravar)

proc ajustarFocoVoz(foco: HWND) =
  ## Se o botão que tinha o foco sumiu da barra (mudou o estado da gravação), o foco vai para o campo.
  if foco in [hwndBtnReprod, hwndBtnEmojis, hwndBtnAnexar, hwndBtnEnviar, hwndBtnGravar, hwndBtnDescartar] and
     foco notin botoesBarra():
    discard SetFocus(hwndEditMsg)

proc atalhoGravacao(foco: HWND) =
  ## Ctrl+R: inicia a gravação; com ela em andamento, finaliza e já envia (mesmas regras e sons de antes).
  case estadoVoz
  of 0:
    if iniciarGravacao():
      estadoVoz = 1
      atualizarBarraVoz()
  of 1:
    let arq = pararGravacao(true)
    if arq.len > 0:
      arqVoz = arq
      estadoVoz = 2
      enviarVozRevisada()
    else:
      estadoVoz = 0
      atualizarBarraVoz()
      falar("Gravação muito curta. Descartada.")
  else:
    enviarVozRevisada()   # gravação pronta (veio do botão): Ctrl+R envia
  ajustarFocoVoz(foco)

proc telefoneDaConversa(): string =
  let indice = chatIds.find(chatAbertoId)
  if indice >= 0 and indice < chatFones.len and chatFones[indice].len > 0:
    return chatFones[indice]
  chatAbertoId.split('@')[0]

proc textoItemContato(): string =
  case itemLigacao
  of 1: "Dados da conversa"
  of 2: ROTULO_ITEM_VOZ
  of 3: ROTULO_ITEM_VIDEO
  else: textoContatoBase

proc mostrarItemContato() =
  ## O controle do nome do contato mostra o item escolhido: nome e visto, chamada de voz ou chamada de vídeo.
  let t = textoItemContato()
  if getWinText(hwndLblMsg) != t: setWinText(hwndLblMsg, t)

proc ligarDaConversa(video: bool) =
  ## Control L (voz) e Control Shift L (vídeo), ou Enter sobre o item no controle do nome do contato.
  if chatAbertoId.len == 0:
    falar("Abra uma conversa primeiro.")
    return
  if comAvisos:
    falar("Comunidades não têm ligação.")
    return
  if ehConversaPropria(chatAbertoId):
    chatAbertoProprio = true
    itemLigacao = 0
    mostrarItemContato()
    falar(textoNegativa("PROPRIO_NUMERO", ""))
    return
  itemLigacao = 0
  mostrarItemContato()
  solicitarLigacao(chatAbertoId, chatAbertoNome, video)

proc navegarItemContato(delta: int) =
  let maxItem = if semOpcaoLigacao(): 1 else: 3
  let novo = max(0, min(maxItem, itemLigacao + delta))
  if novo == itemLigacao:
    falar(textoItemContato())
    return
  itemLigacao = novo
  mostrarItemContato()
  falar(getWinText(hwndLblMsg))

proc atualizarEstadoProprioAberto() =
  if chatAbertoId.len == 0: return
  chatAbertoProprio = ehConversaPropria(chatAbertoId)
  if chatAbertoProprio and itemLigacao != 0:
    itemLigacao = 0
    mostrarItemContato()

proc definirMeusContatos*(payload: string) =
  meusContatos.clear()
  for parte in payload.split(SEP_CAMPO):
    let n = normalizarIdContato(parte)
    if n.len > 0: meusContatos.incl n
  atualizarEstadoProprioAberto()
  if msgsAtuais.len > 0: redesenharMarcas(-1)
  if chatIds.len > 0: atualizarConversasComMeusContatos()

proc aoParticipantesGrupo*(payload: string) =
  ## EV_PARTICIPANTES_GRUPO: groupId SEP_GRUPO souAdmin(1/0) SEP_GRUPO regs
  let p = payload.split(SEP_GRUPO, 2)
  if p.len < 3 or p[0].len == 0: return
  let gid = p[0]
  let admin = p[1] == "1"
  var lista: seq[ParticipanteGrupo]
  for reg in p[2].split(SEP_REG):
    if reg.len == 0: continue
    let f = reg.split(SEP_CAMPO)
    if f.len < 6 or f[0].len == 0: continue
    lista.add ParticipanteGrupo(
      jid: f[0], numero: f[1], nome: f[2], pushname: f[3],
      nomeExibicao: f[4], ehAdmin: f[5] == "1"
    )
  grupoParticipantesCache[gid] = lista
  grupoAdminCache[gid] = admin
  if gid == chatAbertoId:
    grupoParticipantesAberto = lista
    grupoSouAdminAberto = admin
    reconstruirMapaNomesChatAberto()
    if msgsAtuais.len > 0: redesenharMarcas(-1)
    if mencoesAberto: aoDigitarMsg()

proc aoContatosGrupo*(payload: string) =
  ## A resposta da agenda chega à interface; seleção múltipla funciona por teclado e leitor de tela.
  let partes = payload.split(SEP_GRUPO, 1)
  if partes.len < 2:
    falar("Não consegui carregar os contatos.")
    return
  var numeros, nomes: seq[string]
  for reg in partes[1].split(SEP_REG):
    let f = reg.split(SEP_CAMPO, 1)
    if f.len < 2 or f[0].len == 0: continue
    numeros.add f[0]
    nomes.add f[1] & " (" & f[0] & ")"
  if numeros.len == 0:
    falar("Não há contatos disponíveis para criar o grupo.")
    return
  let marcados = escolherContatos(hwndPai, "Contatos do grupo " & partes[0], nomes, "Criar grupo")
  var escolhidos: seq[string]
  for k in marcados:
    if k >= 0 and k < numeros.len: escolhidos.add numeros[k]
  if escolhidos.len == 0:
    falar("Criação do grupo cancelada.")
    discard SetFocus(hwndBtnOpcoesLista)
    return
  enviarComando(CMD_CRIAR_GRUPO, partes[0] & SEP_CAMPO & escolhidos.join($SEP_REG))
  falar("Criando o grupo.")
  discard SetFocus(hwndBtnOpcoesLista)

proc atualizarStatusContato*(payload: string) =
  let f = payload.split(SEP_CAMPO, 1)
  if f.len < 2 or chatAbertoId.len == 0 or f[0] != chatAbertoId: return
  let status = f[1].strip()
  textoContatoBase = if status.len > 0: chatAbertoNome & " (" & status & ")" else: chatAbertoNome
  if itemLigacao == 0: mostrarItemContato()   # com uma opção de ligação à vista, o visto só atualiza por baixo

proc carregarComunidade(payload, avisos: string) =
  ## payload = COM SEP_GRUPO idAvisos SEP_GRUPO admin SEP_GRUPO regs (reg = id SEP_CAMPO nome SEP_CAMPO p|d)
  let p = payload.split(SEP_GRUPO)
  if p.len < 4 or p[1] != avisos: return
  comAdmin = p[2]
  comIds.setLen(0)
  comNomes.setLen(0)
  comPart.setLen(0)
  for reg in p[3].split(SEP_REG):
    if reg.len == 0: continue
    let f = reg.split(SEP_CAMPO)
    if f.len < 3 or f[0].len == 0: continue
    comIds.add f[0]
    comNomes.add f[1]
    comPart.add(f[2] == "p")

proc abrirChat(id, nome: string) =
  ## Abre uma conversa (da lista ou a partir de uma mensagem de grupo).
  sairModoEnvio(false)
  fecharSeletorMencoes(false)
  if chatAbertoId.len > 0:
    rascunhos[chatAbertoId] = getWinText(hwndEditMsg)
    if mencoesAtivas.len > 0: rascunhosMencoes[chatAbertoId] = mencoesAtivas
    else: rascunhosMencoes.del(chatAbertoId)
  mencoesAtivas.setLen(0)
  msgIdAguardandoDownload = ""
  pararReproducao()
  descartarVoz(false, false)
  resetarHistorico()
  chatAbertoId = id
  chatAbertoNome = nome
  block comunidade:
    var tipoCom = ""
    var paiCom = ""
    var annCom = ""
    comNomeAberta = ""
    let ix = chatIds.find(id)
    if ix >= 0 and ix < chatComTipo.len:
      tipoCom = chatComTipo[ix]
      paiCom = chatComPai[ix]
      if ix < chatComNome.len: comNomeAberta = chatComNome[ix]
      if ix < chatComAnn.len: annCom = chatComAnn[ix]
    comAvisos = tipoCom == "C" and paiCom.len > 0
    chatSoAdmin = comAvisos or (tipoCom == "S" and annCom == "1")
    comMapa.setLen(0)
    comPaiAberta = if comAvisos: paiCom else: ""
    comAdmin = ""
    comAvisouLeitura = false
    comIds.setLen(0)
    comNomes.setLen(0)
    comPart.setLen(0)
    if chatSoAdmin and comCache.hasKey(id): carregarComunidade(comCache[id], id)
  fixadasChat.setLen(0)
  fixadasEventos = 0
  atualizarFixadasUI()
  msgsAtuais.setLen(0)
  linhaMsg.setLen(0)
  ultimoPayloadMsgs = ""
  msgPrimeiraCarga = true
  aguardaPrimeiroPayload = true
  block:
    let ixNL = chatIds.find(id)
    naoLidasAoAbrir = if ixNL >= 0 and ixNL < chatNaoLidas.len: max(0, chatNaoLidas[ixNL]) else: 0

  let rascunho = rascunhos.getOrDefault(chatAbertoId, "")
  mencoesAtivas = rascunhosMencoes.getOrDefault(chatAbertoId, @[])
  sincronizarMencoesNoTexto(mencoesAtivas, rascunho)
  definirTextoEditSilencioso(rascunho)
  if ehGrupoId(chatAbertoId):
    grupoParticipantesAberto = grupoParticipantesCache.getOrDefault(chatAbertoId, @[])
    grupoSouAdminAberto = grupoAdminCache.getOrDefault(chatAbertoId, false)
  else:
    grupoParticipantesAberto.setLen(0)
    grupoSouAdminAberto = false
  reconstruirMapaNomesChatAberto()

  # CARGA INICIAL SÍNCRONA: as 30 mais novas direto do SQLite local, antes de pedir qualquer coisa
  # ao thread do WPPConnect (que pode estar ocupado numa sincronização). A lista é montada de uma
  # vez, ainda oculta, e já nasce com itens: o leitor de tela nunca vê lista vazia.
  let local = payloadMsgsLocal(chatAbertoId, max(MSGS_POR_PAGINA, min(naoLidasAoAbrir + 10, 500)))
  if local.len > 0:
    preencherMsgs(local)
  else:
    listaAviso("Carregando mensagens.")   # banco sem este chat ainda: nunca deixa a lista vazia

  mostrarPainelMsg(true)
  atualizarBotaoReproduzir()
  itemLigacao = 0
  chatAbertoProprio = ehConversaPropria(chatAbertoId)
  textoContatoBase = if ehCanalId(chatAbertoId): chatAbertoNome & " — canal, somente leitura"
                     elif comAvisos: chatAbertoNome & " — comunidade"
                     elif comNomeAberta.len > 0: chatAbertoNome & " — grupo da comunidade " & comNomeAberta
                     else: chatAbertoNome
  mostrarItemContato()
  atualizarComunidadeUI()
  if chatSoAdmin: enviarComando(CMD_COMUNIDADE, chatAbertoId & SEP_CAMPO & (if comAvisos: comPaiAberta else: chatAbertoId))

  enviarComando(CMD_ABRIR, chatAbertoId & SEP_CAMPO &
    (if ehGrupoId(chatAbertoId): "1" else: "0") & SEP_CAMPO & chatAbertoNome)
  if not ehCanalId(chatAbertoId):          # canal não tem "digitando" nem mensagens fixadas
    enviarComando(CMD_PRESENCA, chatAbertoId)
    enviarComando(CMD_LISTAR_FIXADAS, chatAbertoId & SEP_CAMPO & (if ehGrupoId(chatAbertoId): "1" else: "0"))

  discard SetFocus(if somenteLeituraCom(): hwndListMsg else: hwndEditMsg)

proc abaStatusAtiva*(): bool =
  hwndTabs != 0 and abaVirtual() == ABA_STATUS

proc rotuloBuscaAtual*(): string =
  if abaStatusAtiva(): "Pesquisar status" else: "Pesquisar conversas"

proc textoContagemStatus(): string =
  if statusGruposVisiveis.len == 0:
    if carregandoStatus: "Carregando status..."
    elif ultimoErroStatusLista.len > 0: ultimoErroStatusLista
    else: "Nenhum status disponível."
  elif statusGruposVisiveis.len == 1: "1 contato com status."
  else: $statusGruposVisiveis.len & " contatos com status."

proc renderizarStatusNaListaConv(erroVazio: string = "") =
  ## Exibe os Status diretamente na lista principal (no lugar das conversas) quando a aba Status está ativa.
  discard podarStatusExpiradosMemoria()
  if hwndLblConv != 0: setWinText(hwndLblConv, "Status")
  if hwndLblBusca != 0: setWinText(hwndLblBusca, "Pesquisar status")
  if hwndListConv == 0: return
  let q = normalizarBusca(getWinText(hwndEditBusca).strip())
  let selAntes = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  let nomeSelAntes =
    if selAntes >= 0 and selAntes < statusGruposVisiveis.len and statusGruposVisiveis[selAntes] < gruposStatus.len:
      gruposStatus[statusGruposVisiveis[selAntes]].contato.toLowerAscii()
    else: ""

  chatVisiveis.setLen(0)
  statusGruposVisiveis.setLen(0)
  listaConvIds.setLen(0)
  listaConvLinhas.setLen(0)

  var linhas: seq[string]
  var pos = 0
  for ix, g in gruposStatus:
    if q.len > 0 and q notin normalizarBusca(g.contato): continue
    statusGruposVisiveis.add ix
    linhas.add textoLinhaGrupoStatus(g, itensStatus)
    if nomeSelAntes.len > 0 and g.contato.toLowerAscii() == nomeSelAntes:
      pos = linhas.len - 1

  let novas =
    if linhas.len == 0:
      @[if erroVazio.len > 0: erroVazio
        elif carregandoStatus: "Carregando status..."
        else: "Nenhum status disponível."]
    else:
      linhas

  let totalAtual = SendMessageW(hwndListConv, LB_GETCOUNT, 0, 0).int
  if totalAtual == novas.len:
    var igual = true
    for i in 0 ..< totalAtual:
      if listaTexto(hwndListConv, i) != novas[i]:
        igual = false
        break
    if igual: return

  discard SendMessageW(hwndListConv, WM_SETREDRAW, 0, 0)
  try:
    for l in novas: listaAdicionar(hwndListConv, l)
    discard SendMessageW(hwndListConv, LB_SETCURSEL, (totalAtual + pos).WPARAM, 0)
    for _ in 0 ..< totalAtual:
      discard SendMessageW(hwndListConv, LB_DELETESTRING, 0, 0)
    discard SendMessageW(hwndListConv, LB_SETCURSEL, pos.WPARAM, 0)
    discard SendMessageW(hwndListConv, LB_SETCARETINDEX, pos.WPARAM, 0)
    if nomeSelAntes.len == 0:
      discard SendMessageW(hwndListConv, LB_SETTOPINDEX, 0, 0)
  finally:
    discard SendMessageW(hwndListConv, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndListConv, nil, TRUE)

proc abrirConversaSelecionada*() =
  let linha = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  if hwndTabs != 0 and abaVirtual() == ABA_STATUS:
    if linha < 0 or linha >= statusGruposVisiveis.len:
      falar(textoContagemStatus())
      return
    abrirJanelaStatusComGrupo(hwndPai, statusGruposVisiveis[linha])
    return
  if linha < 0 or linha >= chatVisiveis.len:
    return
  let idx = chatVisiveis[linha]
  if idx >= chatIds.len:
    return
  abrirChat(chatIds[idx], chatNomes[idx])

proc abrirConversaDoAutor(m: MsgUi): bool =
  ## Grupo: abre a conversa particular com quem enviou a mensagem (salvo ou não nos contatos).
  let jid = autorDoId(m.id)
  if jid.len == 0:
    falar("Não foi possível identificar o autor desta mensagem.")
    return false
  let num = jid.split('@')[0]
  var id = jid
  var nome = if m.remetente.len > 0: m.remetente else: num
  for i in 0 ..< chatIds.len:
    if chatIds[i] == jid or chatIds[i].split('@')[0] == num:
      id = chatIds[i]
      if i < chatNomes.len: nome = chatNomes[i]
      break
  abrirChat(id, nome)
  falar("Conversa com " & nome & ".")
  true

proc enviarTexto*() =
  if chatAbertoId.len == 0: return
  if bloqueadoSomenteLeitura(): return
  fecharSeletorMencoes(false)
  let texto = getWinText(hwndEditMsg).strip()
  if texto.len == 0 and fila.len == 0 and estadoVoz != 2:
    return
  if modoEnvio == meEditar:
    if texto.len > 0: enviarEdicao(chatAbertoId, alvoEnvioId, texto)
    sairModoEnvio(false)
    discard SetFocus(hwndEditMsg)
    return
  if estadoVoz == 2: enviarVozRevisada()
  let ehGrp = ehGrupoId(chatAbertoId)
  let grp = if ehGrp: "1" else: "0"

  var temAnexoLegenda = false
  for a in fila:
    if a.categoria != "Áudio":
      temAnexoLegenda = true
      break

  var textoEnvio = texto
  var mencoesCsv = ""
  var mencoesEnvioJids: seq[string]
  if ehGrp and texto.len > 0 and mencoesAtivas.len > 0 and not temAnexoLegenda:
    let prep = prepararEnvioComMencoes(
      texto, mencoesAtivas, grupoParticipantesAberto, meusContatos, grupoSouAdminAberto
    )
    textoEnvio = prep.textoEnvio
    mencoesEnvioJids = prep.jids
    if prep.jids.len > 0:
      mencoesCsv = prep.jids.join(",")
  for sep in [SEP_CAMPO, SEP_REG, SEP_GRUPO, '\x1c']:
    textoEnvio = textoEnvio.replace(sep, ' ')

  var legendaUsada = false
  if fila.len > 0:
    for a in fila:
      var leg = ""
      if not legendaUsada and textoEnvio.len > 0 and a.categoria != "Áudio":
        leg = textoEnvio
        legendaUsada = true
      enviarComando(CMD_ANEXO, chatAbertoId & SEP_CAMPO & grp & SEP_CAMPO & a.caminho &
        SEP_CAMPO & a.categoria & SEP_CAMPO & leg)
    limparFila()
    if ultimoLayoutW > 0: layoutChat(ultimoLayoutW, ultimoLayoutH)

  let rotuloSaida = textoEnvio.replace('\r', ' ').replace('\n', ' ')
  if textoEnvio.len > 0 and not legendaUsada:
    if proxSaidasMeta.len > 32: proxSaidasMeta.delete(0)
    if modoEnvio == meResponder:
      proxSaidasMeta.add SaidaMeta(
        rotuloMatch: rotuloSaida,
        mencionados: mencoesEnvioJids,
        citAutor: alvoCitMeta.autor,
        citTexto: alvoCitMeta.texto,
        citTipo: alvoCitMeta.tipo,
        citEu: alvoCitMeta.eu
      )
      enviarResposta(chatAbertoId, alvoEnvioId, textoEnvio, mencoesCsv)
      sairModoEnvio(false)
    else:
      proxSaidasMeta.add SaidaMeta(rotuloMatch: rotuloSaida, mencionados: mencoesEnvioJids)
      var cmdPayload = chatAbertoId & SEP_CAMPO & grp & SEP_CAMPO & textoEnvio
      if mencoesCsv.len > 0: cmdPayload &= SEP_CAMPO & mencoesCsv
      enviarComando(CMD_ENVIAR, cmdPayload)

  mencoesAtivas.setLen(0)
  rascunhos.del(chatAbertoId)
  rascunhosMencoes.del(chatAbertoId)
  definirTextoEditSilencioso("")
  discard SetFocus(hwndEditMsg)

proc processarAreaDeTransferenciaNoCampo*(): bool =
  let arqs = arquivosDaAreaDeTransferencia()
  if arqs.len == 0:
    if pastasIgnoradas > 0:
      falar("Pastas não podem ser enviadas. Compacte em um arquivo zip.")
      return true
    return false
  if chatAbertoId.len == 0: return true
  var adicionados = 0
  var motivos: seq[string]
  for arq in arqs:
    let res = adicionarAnexo(arq)
    if res.len == 0: inc adicionados
    elif res notin motivos: motivos.add res
  if adicionados > 0:
    reconstruirControles(hwndPai, hFonteChat, painelMsgAberto)
    if ultimoLayoutW > 0: layoutChat(ultimoLayoutW, ultimoLayoutH)
  var fala = ""
  if adicionados == 1: fala = fila[^1].nome & " adicionado."
  elif adicionados > 1: fala = $adicionados & " arquivos adicionados."
  if adicionados > 0: fala &= " " & $fila.len & " na fila."
  for m in motivos: fala &= " " & m
  falar(fala.strip())
  true

proc abrirSeletorEmojisConversa*() =
  if chatAbertoId.len == 0:
    falar("Abra uma conversa primeiro.")
    return
  if bloqueadoSomenteLeitura(): return
  var selIni, selFim: DWORD
  discard SendMessageW(hwndEditMsg, EM_GETSEL, cast[WPARAM](selIni.addr), cast[LPARAM](selFim.addr))
  abrirSeletorEmojis(hwndPai, hFonteChat, proc(simbolo: string) =
    var w = utf8ToWchar(simbolo)
    let u16Len = max(0, w.len - 1).DWORD
    discard SendMessageW(hwndEditMsg, EM_SETSEL, selIni.WPARAM, selFim.LPARAM)
    discard SendMessageW(hwndEditMsg, EM_REPLACESEL, 1, cast[LPARAM](w[0].addr))
    selIni += u16Len
    selFim = selIni
  )
  discard SetFocus(hwndEditMsg)
  discard SendMessageW(hwndEditMsg, EM_SETSEL, selIni.WPARAM, selFim.LPARAM)

proc contatosParaEscolher(numeros, rotulos: var seq[string]) =
  ## Contatos das conversas (sem repetir número), como "Nome (número)", para escolherContatos.
  var vistos = initHashSet[string]()
  for j in 0 ..< chatIds.len:
    if j >= chatNomes.len or j >= chatFones.len: continue
    let numero = chatFones[j]
    if numero.len < 8 or numero in vistos: continue
    vistos.incl numero
    numeros.add numero
    let nome = if chatNomes[j].strip().len > 0: chatNomes[j].strip() else: numero
    rotulos.add nome & " (" & numero & ")"

proc enviarContatoPeloAnexar() =
  var numeros, rotulos: seq[string]
  contatosParaEscolher(numeros, rotulos)
  let marcados = escolherContatos(hwndPai, "Enviar contato para " & chatAbertoNome, rotulos, "Enviar")
  var ids: seq[string]
  for k in marcados:
    if k >= 0 and k < numeros.len: ids.add numeros[k] & "@c.us"
  if ids.len == 0: return
  falar(if ids.len == 1: "Enviando contato." else: "Enviando " & $ids.len & " contatos.", false)
  enviarComando(CMD_ENVIAR_CONTATO, chatAbertoId & SEP_CAMPO & (if ehGrupoId(chatAbertoId): "1" else: "0") &
    SEP_CAMPO & ids.join($SEP_REG))

proc enviarLocalPeloAnexar() =
  var lat, lng: float
  var nome, endereco: string
  if not escolherLocalizacao(hwndPai, chatAbertoNome, lat, lng, nome, endereco): return
  falar("Enviando localização.", false)
  enviarComando(CMD_ENVIAR_LOCAL, chatAbertoId & SEP_CAMPO & (if ehGrupoId(chatAbertoId): "1" else: "0") &
    SEP_CAMPO & $lat & SEP_CAMPO & $lng & SEP_CAMPO & nome.replace($SEP_CAMPO, " ") & SEP_CAMPO &
    endereco.replace($SEP_CAMPO, " "))

proc enviarVozModificadaPeloAnexar() =
  if estadoVoz != 0:
    falar("Termine ou descarte a mensagem de voz que está gravando antes.")
    return
  pararReproducao()                 # nada da conversa tocando nem avançando sozinho por trás da janela
  filaAudios.setLen(0)
  indiceFilaAtual = -1
  atualizarBotaoReproduzir()
  let arq = gravarComModificador(hwndPai, chatAbertoNome)
  if arq.len == 0: return
  enviarComando(CMD_ENVIAR_AUDIO, chatAbertoId & SEP_CAMPO &
    (if ehGrupoId(chatAbertoId): "1" else: "0") & SEP_CAMPO & arq)

proc escolherAnexoComMenu*() =
  if chatAbertoId.len == 0:
    falar("Abra uma conversa primeiro.")
    return
  if bloqueadoSomenteLeitura(): return

  let hMenu = CreatePopupMenu()
  AppendMenuW(hMenu, MF_STRING, 2001, "&Foto ou vídeo")
  AppendMenuW(hMenu, MF_STRING, 2002, "&Documento")
  AppendMenuW(hMenu, MF_STRING, 2003, "&Áudio")
  AppendMenuW(hMenu, MF_STRING, 2004, "&Qualquer arquivo")
  AppendMenuW(hMenu, MF_STRING, 2005, "&Enquete")
  AppendMenuW(hMenu, MF_STRING, 2006, "&Contato")
  AppendMenuW(hMenu, MF_STRING, 2007, "&Localização")
  AppendMenuW(hMenu, MF_STRING, 2008, "Áudio com &modificador de voz")
  AppendMenuW(hMenu, MF_STRING, 2010, "Figurinhas fa&voritas")
  AppendMenuW(hMenu, MF_STRING, 2009, "A&gendar mensagem")

  var rc: RECT
  GetWindowRect(hwndBtnAnexar, rc.addr)
  falar("Anexar. Foto ou vídeo, documento, áudio, qualquer arquivo, enquete, contato, localização " &
        "áudio com modificador de voz, figurinhas favoritas ou agendar mensagem.")
  let cmd = TrackPopupMenu(hMenu, 0x0020 or 0x0100 or 0x0080, rc.left, rc.top, 0, hwndPai, nil)
  DestroyMenu(hMenu)

  var tipo = ""
  case cmd
  of 2001: tipo = "Midia"
  of 2002: tipo = "Documento"
  of 2003: tipo = "Áudio"
  of 2004: tipo = "Todos"
  of 2005:
    # Enquete não é arquivo: abre a janela de criar (pergunta, opções, várias respostas) para a conversa aberta.
    criarEnquete(hwndPai, chatAbertoId, ehGrupoId(chatAbertoId), chatAbertoNome)
    discard SetFocus(hwndEditMsg)
    return
  of 2006:
    enviarContatoPeloAnexar()
    discard SetFocus(hwndEditMsg)
    return
  of 2007:
    enviarLocalPeloAnexar()
    discard SetFocus(hwndEditMsg)
    return
  of 2008:
    enviarVozModificadaPeloAnexar()
    discard SetFocus(hwndEditMsg)
    return
  of 2009:
    # Leva o texto já digitado no campo; se agendou, o campo fica limpo (a mensagem sai depois, sozinha).
    if agendarMensagemDialogo(hwndPai, chatAbertoId, chatAbertoNome, ehGrupoId(chatAbertoId),
                              getWinText(hwndEditMsg)):
      definirTextoEditSilencioso("")
    discard SetFocus(hwndEditMsg)
    return
  of 2010:
    abrirFigurinhasFavoritas(chatAbertoId, chatAbertoNome)
    discard SetFocus(hwndEditMsg)
    return
  else:
    discard SetFocus(hwndBtnAnexar)
    return

  let escolhidos = escolherArquivos(hwndPai, tipo)
  if escolhidos.len == 0:
    discard SetFocus(hwndBtnAnexar)
    return
  let forcada = if tipo == "Documento": "Documento" else: ""
  var adicionados = 0
  var motivos: seq[string]
  for arq in escolhidos:
    let res = adicionarAnexo(arq, forcada)
    if res.len == 0: inc adicionados
    elif res notin motivos: motivos.add res
  if adicionados > 0:
    reconstruirControles(hwndPai, hFonteChat, painelMsgAberto)
    if ultimoLayoutW > 0: layoutChat(ultimoLayoutW, ultimoLayoutH)
  var fala = ""
  if adicionados == 1: fala = fila[^1].nome & " adicionado."
  elif adicionados > 1: fala = $adicionados & " arquivos adicionados."
  for m in motivos: fala &= " " & m
  falar(fala.strip())
  discard SetFocus(hwndEditMsg)

proc nomeGuiaAtual*(): string = GUIAS[min(guiaAtual(), GUIAS.high)]

proc nomeFiltroAtual*(): string = FILTROS[min(filtroAtual(), FILTROS.high)]

proc nomeAbaAtual*(): string =
  ## "Conversas, Não lidas" na guia Conversas; senão só o nome da guia.
  if guiaAtual() == 0: GUIAS[0] & ", " & nomeFiltroAtual() else: nomeGuiaAtual()

proc listaInserirEm(lista: HWND, i: int, texto: string) =
  var w = utf8ToWchar(texto)
  discard SendMessageW(lista, LB_INSERTSTRING, i.WPARAM, cast[LPARAM](w[0].addr))

type
  LigGui = object
    t: int64
    perdidas: int
    ultimo: string

var
  ligResumo: Table[string, LigGui]   ## conversa -> resumo das ligações (aba "Ligações")
  ligCarregadoEm: float
  ultimaAbaFiltro = -1
  ultimaAbaConversas = 0

proc carregarLigacoes() =
  ligResumo.clear()
  ligCarregadoEm = epochTime()
  let p = ligacoesLocal()
  if p.len == 0: return
  for reg in p.split(SEP_REG):
    let f = reg.split(SEP_CAMPO)
    if f.len < 4 or f[0].len == 0: continue
    var r = LigGui(ultimo: f[3])
    try:
      r.t = parseBiggestInt(f[1])
      r.perdidas = parseInt(f[2])
    except ValueError: discard
    ligResumo[f[0]] = r

proc linhaLigacao(id, nome: string): string =
  ## "Maria — 2 ligações perdidas" (perdidas seguidas, como o WhatsApp agrupa) ou a última ligação.
  let r = ligResumo.getOrDefault(id)
  result = nome
  if r.perdidas == 1: result &= " — 1 ligação perdida"
  elif r.perdidas > 1: result &= " — " & $r.perdidas & " ligações perdidas"
  else: result &= " — última: " & r.ultimo.toLowerAscii()

proc aplicarFiltroConversas(manterId: string = "") =
  ## Monta a lista visível: aba escolhida + texto da pesquisa (nome ou conteúdo das mensagens).
  let q = normalizarBusca(getWinText(hwndEditBusca).strip())
  let aba = abaVirtual()
  if aba == ABA_STATUS:
    ultimaAbaFiltro = aba
    renderizarStatusNaListaConv(ultimoErroStatusLista)
    return
  if hwndLblConv != 0: setWinText(hwndLblConv, if aba == ABA_CANAIS: "Canais" else: "Conversas")
  if hwndLblBusca != 0: setWinText(hwndLblBusca, if aba == ABA_CANAIS: "Pesquisar canais" else: "Pesquisar conversas")
  if aba >= 0 and aba < ABAS.len:
    ultimaAbaConversas = aba
  statusGruposVisiveis.setLen(0)
  var idSel = manterId
  if idSel.len == 0:
    let sel = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
    if sel >= 0 and sel < chatVisiveis.len and chatVisiveis[sel] < chatIds.len:
      idSel = chatIds[chatVisiveis[sel]]

  if aba == 4 and (ultimaAbaFiltro != 4 or epochTime() - ligCarregadoEm > 10.0): carregarLigacoes()
  ultimaAbaFiltro = aba
  chatVisiveis.setLen(0)
  var novosIds, novasLinhas: seq[string]
  for i in 0 ..< chatIds.len:
    let arq = i < chatArq.len and chatArq[i]
    let canal = ehCanalId(chatIds[i])
    if aba == ABA_CANAIS:
      if not canal: continue
    elif canal and (q.len == 0 or aba == 4): continue   # canais só na aba própria (ou na pesquisa)
    elif aba == 4:
      if chatIds[i] notin ligResumo: continue
    elif aba == 3:
      if not arq: continue
    elif arq and q.len == 0: continue        # arquivadas só aparecem na aba própria (ou na pesquisa)
    if aba == 1 and chatNaoLidas[i] == 0: continue
    if aba == 2 and not ehGrupoId(chatIds[i]): continue
    if q.len > 0 and q notin chatNomesNorm[i] and chatIds[i] notin buscaIds: continue
    chatVisiveis.add i
  if aba == 4:                               # ligação mais recente primeiro
    chatVisiveis.sort(proc (a, b: int): int = cmp(ligResumo[chatIds[b]].t, ligResumo[chatIds[a]].t))
  for i in chatVisiveis:
    novosIds.add chatIds[i]
    novasLinhas.add(if aba == 4: linhaLigacao(chatIds[i], chatNomes[i]) else: chatLinhas[i])

  var pos = 0                      # sem seleção anterior: cai na primeira conversa
  if idSel.len > 0:
    for r, i in chatVisiveis:
      if chatIds[i] == idSel:
        pos = r
        break

  # A ListBox NUNCA fica vazia no meio da atualização: com a lista vazia e em foco, o leitor de tela
  # fala "desconhecido". Mesma ordem de conversas: troca só as linhas que mudaram. Ordem diferente:
  # insere as novas no fim e só então remove as antigas.
  discard SendMessageW(hwndListConv, WM_SETREDRAW, 0, 0)
  try:
    let totalAtual = SendMessageW(hwndListConv, LB_GETCOUNT, 0, 0).int
    if novosIds.len > 0 and totalAtual > 0:
      if totalAtual == listaConvIds.len and novosIds == listaConvIds:
        for i in 0 ..< novosIds.len:
          if novasLinhas[i] != listaConvLinhas[i]:
            discard SendMessageW(hwndListConv, LB_DELETESTRING, i.WPARAM, 0)
            listaInserirEm(hwndListConv, i, novasLinhas[i])
      else:
        for l in novasLinhas: listaAdicionar(hwndListConv, l)
        discard SendMessageW(hwndListConv, LB_SETCURSEL, (totalAtual + pos).WPARAM, 0)
        for _ in 0 ..< totalAtual:
          discard SendMessageW(hwndListConv, LB_DELETESTRING, 0, 0)
    else:
      discard SendMessageW(hwndListConv, LB_RESETCONTENT, 0, 0)
      for l in novasLinhas: listaAdicionar(hwndListConv, l)
    listaConvIds = novosIds
    listaConvLinhas = novasLinhas
    if chatVisiveis.len > 0:
      # Sempre reafirma seleção, cursor de foco e rolagem. O Windows ajusta esses índices por conta própria
      # a cada LB_DELETESTRING/INSERTSTRING; comparar só o LB_GETCURSEL deixava o cursor de foco (que o
      # leitor de tela anuncia) e o topo da rolagem onde as exclusões os largaram, no fim da lista.
      discard SendMessageW(hwndListConv, LB_SETCURSEL, pos.WPARAM, 0)
      discard SendMessageW(hwndListConv, LB_SETCARETINDEX, pos.WPARAM, 0)
      if idSel.len == 0:   # sem conversa anterior a preservar: começa no topo da lista
        discard SendMessageW(hwndListConv, LB_SETTOPINDEX, 0, 0)
  finally:
    discard SendMessageW(hwndListConv, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndListConv, nil, TRUE)

proc sufixoDaConversa(i: int): string =
  if i < 0 or i >= chatComTipo.len or i >= chatComNome.len: return ""
  if chatComTipo[i] == "C": return " — comunidade"
  if chatComTipo[i] == "S" and chatComNome[i].len > 0: return " — grupo da comunidade " & chatComNome[i]
  ""

proc linhaDaConversa(nome: string, n: int, silAte: int64, fixada: bool, com: string = "",
                      ultimaMsg: string = "", ultimaDeMim: bool = false, ultimoAck: int = ACK_DESCONHECIDO,
                      ultimoAutor: string = "", grupo: bool = false): string =
  result = nome & com
  if ultimaMsg.len > 0:
    if ultimaDeMim:
      let status = textoStatus(false, ultimoAck, "", grupo)
      let pref = if ultimaMsg.startsWith("Você mencionou ") or ultimaMsg.startsWith("Você respondeu "): ": " else: ": Você: "
      result &= pref & ultimaMsg & (if status.len > 0: " — " & status else: "")
    elif ultimoAutor.len > 0:
      result &= ": " & ultimoAutor & ": " & ultimaMsg
    else:
      result &= ": " & ultimaMsg
  if fixada: result &= " — fixada"
  if n == 1: result &= " — 1 mensagem não lida"
  elif n > 1: result &= " — " & $n & " mensagens não lidas"
  if silAte == -1 or silAte > int64(epochTime()): result &= " — silenciada"

proc atualizarConversasComMeusContatos() =
  if chatIds.len == 0: return
  let selAntes = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  let idSel = if selAntes >= 0 and selAntes < chatVisiveis.len and chatVisiveis[selAntes] < chatIds.len:
                chatIds[chatVisiveis[selAntes]]
              else: ""
  for i in 0 ..< chatIds.len:
    if i >= chatNomes.len or i >= chatNaoLidas.len or i >= chatSilAte.len or i >= chatFix.len or
       i >= chatUltimaMsg.len or i >= chatUltimaDeMim.len or i >= chatUltimoAck.len or i >= chatUltimoAutor.len:
      break
    let previaLimpa = limparMencoesNoTexto(chatUltimaMsg[i], mapaNomesContatosGlobal, meusContatos)
    if i < chatLinhas.len:
      chatLinhas[i] = linhaDaConversa(chatNomes[i], chatNaoLidas[i], chatSilAte[i], chatFix[i],
        sufixoDaConversa(i), previaLimpa, chatUltimaDeMim[i], chatUltimoAck[i],
        chatUltimoAutor[i], ehGrupoId(chatIds[i]))
  aplicarFiltroConversas(idSel)

proc textoContagemConversas(): string =
  let abaAtual = abaVirtual()
  if abaAtual == ABA_STATUS: return textoContagemStatus()
  let n = chatVisiveis.len
  let semBusca = getWinText(hwndEditBusca).strip().len == 0
  if abaAtual == ABA_CANAIS:
    return if n == 0 and semBusca: "Nenhum canal. Para seguir, use Mais opções das conversas, Procurar canais para seguir."
           elif n == 0: "Nenhum canal encontrado."
           elif n == 1: "1 canal."
           else: $n & " canais."
  if n == 0 and abaAtual == 3 and semBusca: "Nenhuma conversa arquivada."
  elif n == 0 and abaAtual == 4 and semBusca: "Nenhuma ligação registrada."
  elif n == 0: "Nenhuma conversa encontrada."
  elif n == 1: "1 conversa."
  else: $n & " conversas."

proc aoDigitarBusca() =
  buscaIds.setLen(0)
  discard KillTimer(hwndPai, TIMER_BUSCA_ID)
  aplicarFiltroConversas()                 # nomes: filtra na hora, a cada tecla
  if getWinText(hwndEditBusca).strip().len >= 2:
    discard SetTimer(hwndPai, TIMER_BUSCA_ID, 600, nil)   # conteúdo: só quando parar de digitar

proc dispararBuscaConteudo(anunciar: bool) =
  let q = getWinText(hwndEditBusca).strip()
  discard KillTimer(hwndPai, TIMER_BUSCA_ID)
  if abaStatusAtiva():
    aplicarFiltroConversas()
    if anunciar: falar(textoContagemStatus())
    return
  if q.len < 2:
    if anunciar: falar(textoContagemConversas())
    return
  buscaAnunciar = anunciar
  enviarComando(CMD_BUSCAR, q)
  if anunciar: falar("Pesquisando.")

proc aoResultadoBusca*(payload: string) =
  let p = payload.split(SEP_GRUPO, 1)
  if p.len < 2 or p[0] != getWinText(hwndEditBusca).strip(): return   # pesquisa já ficou velha
  buscaIds.setLen(0)
  for id in p[1].split(SEP_REG):
    if id.len > 0: buscaIds.add id
  aplicarFiltroConversas()
  if buscaAnunciar:
    buscaAnunciar = false
    falar(textoContagemConversas())

proc tratarTimerChat*(id: int): bool =
  if id == TIMER_BUSCA_ID:
    dispararBuscaConteudo(false)
    return true
  false

proc voltarDaAbaStatus() =
  ## Ao fechar a janela de Status, reordena vistos para o fim, atualiza a aba Status e devolve o foco.
  msgsVistasNestaSessao.clear()
  gruposStatus = agruparStatus(itensStatus)
  if hwndTabs != 0 and abaVirtual() == ABA_STATUS:
    renderizarStatusNaListaConv(ultimoErroStatusLista)
    if hwndListConv != 0: discard SetFocus(hwndListConv)
  elif chatIds.len > 0:
    aplicarFiltroConversas()

proc listaConvProvisoria*(texto: string) =
  ## Lista de conversas com uma única linha informativa (ex.: "Carregando conversas."), para o leitor
  ## de tela não ler "desconhecido" numa lista vazia. Zera também o estado interno da lista, para
  ## nenhuma linha dela ser confundida com uma conversa real (Enter nela não abre nada).
  chatVisiveis.setLen(0)
  statusGruposVisiveis.setLen(0)
  listaConvIds.setLen(0)
  listaConvLinhas.setLen(0)
  ultimoPayloadChats = ""
  discard SendMessageW(hwndListConv, LB_RESETCONTENT, 0, 0)
  listaAdicionar(hwndListConv, texto)
  discard SendMessageW(hwndListConv, LB_SETCURSEL, 0, 0)

proc aplicarSelecaoAba(anunciarSempre: bool) =
  if hwndTabs == 0: return
  if abaVirtual() == ABA_STATUS:
    ultimoErroStatusLista = ""
    if not statusSincronizadoUmaVez or itensStatus.len == 0:
      discard carregarStatusDoBanco()
    if not carregandoStatus:
      carregandoStatus = true
      enviarComando(CMD_LISTAR_STATUS)
    renderizarStatusNaListaConv()
    falar((if anunciarSempre or not leitorDeTelaAtivo(): "Status. " else: "") & textoContagemStatus(), anunciarSempre)
    return
  aplicarFiltroConversas()
  falar((if anunciarSempre or not leitorDeTelaAtivo(): nomeAbaAtual() & ". " else: "") & textoContagemConversas(), anunciarSempre)

proc atualizarFaixaFiltros() =
  ## Mostra a faixa de filtros só na guia Conversas e reorganiza a lista abaixo dela.
  if hwndFiltros == 0: return
  let vis = filtrosVisiveis() and IsWindowVisible(hwndTabs) != 0
  if (IsWindowVisible(hwndFiltros) != 0) != vis:
    if not vis and GetFocus() == hwndFiltros: discard SetFocus(hwndTabs)
    discard ShowWindow(hwndFiltros, if vis: SW_SHOW else: SW_HIDE)
    discard EnableWindow(hwndFiltros, if vis: TRUE else: FALSE)
  if ultimoLayoutW > 0: layoutChat(ultimoLayoutW, ultimoLayoutH)

proc selecionarGuia*(g: int, focoAtual: HWND = 0) =
  ## Ctrl+1..Ctrl+4: Conversas, Ligações, Status, Canais. Anuncia a guia e a contagem.
  if hwndTabs == 0 or g < 0 or g >= GUIAS.len: return
  discard SendMessageW(hwndTabs, TABM_DEF_SEL, g.WPARAM, 0)
  atualizarFaixaFiltros()
  if focoAtual != 0 and focoAtual notin [hwndTabs, hwndFiltros, hwndListConv, hwndEditBusca] and hwndListConv != 0:
    discard SetFocus(hwndListConv)
  aplicarSelecaoAba(anunciarSempre = true)

proc selecionarFiltro*(f: int, focoAtual: HWND = 0) =
  ## Ctrl+Shift+1..Ctrl+Shift+4: Todas, Não lidas, Grupos, Arquivadas (vai para a guia Conversas).
  if hwndFiltros == 0 or f < 0 or f >= FILTROS.len: return
  discard SendMessageW(hwndTabs, TABM_DEF_SEL, 0, 0)
  discard SendMessageW(hwndFiltros, TABM_DEF_SEL, f.WPARAM, 0)
  atualizarFaixaFiltros()
  if focoAtual != 0 and focoAtual notin [hwndTabs, hwndFiltros, hwndListConv, hwndEditBusca] and hwndListConv != 0:
    discard SetFocus(hwndListConv)
  aplicarSelecaoAba(anunciarSempre = true)

proc selecionarAbaPorIndice*(idx: int, focoAtual: HWND = 0) =
  ## Índice antigo de ABAS (0..6), para quem ainda pede uma aba pelo número.
  if idx < 0 or idx >= ABAS.len: return
  if idx < FILTROS.len: selecionarFiltro(idx, focoAtual) else: selecionarGuia(idx - 3, focoAtual)

proc tratarNotifyChat*(lParam: LPARAM): bool =
  ## WM_NOTIFY: troca de guia (Conversas / Ligações / Status / Canais) ou de filtro (Todas / Não lidas / Grupos / Arquivadas).
  if lParam == 0: return false
  let nm = cast[ptr NMHDR](lParam)
  if (nm.hwndFrom == hwndTabs or nm.hwndFrom == hwndFiltros) and cast[int32](nm.code) == TABN_MUDOU:
    if nm.hwndFrom == hwndTabs: atualizarFaixaFiltros()
    aplicarSelecaoAba(anunciarSempre = false)
    return true
  false

proc preencherChats*(payload: string, doCache: bool = false) =
  if payload == ultimoPayloadChats:
    if not doCache: cacheMostrado = false     # a lista real é igual à salva: nada a refazer
    return
  ultimoPayloadChats = payload

  var novosIds, novosNomes, novasLinhas, novosNorm: seq[string]
  var novosNL: seq[int]
  var novosArq: seq[bool]
  var novosSil: seq[int64]
  var novosFix: seq[bool]
  var novosProprio: seq[bool]
  var novosBloqueados: seq[bool]
  var novosFones: seq[string]
  var novosFlags, novosComTipo, novosComPai, novosComNome, novosComAnn: seq[string]
  var novosUltimaMsg: seq[string]
  var novosUltimaDeMim: seq[bool]
  var novosUltimoAck: seq[int]
  var novosUltimoAutor: seq[string]
  for reg in payload.split(SEP_REG):
    if reg.len == 0: continue
    let f = reg.split(SEP_CAMPO)
    if f.len < 3: continue
    var n = 0
    try: n = parseInt(f[2])
    except ValueError: discard
    novosIds.add f[0]
    novosNomes.add f[1]
    novosNorm.add normalizarBusca(f[1])
    novosNL.add n
    var sil = 0'i64
    if f.len >= 5:
      try: sil = parseBiggestInt(f[4])
      except ValueError: discard
    let fix = f.len >= 6 and f[5] == "1"
    novosArq.add(f.len >= 4 and f[3] == "1")
    novosSil.add sil
    novosFix.add fix
    novosFlags.add(if f.len >= 7: f[6] else: "")
    novosComTipo.add(if f.len >= 8: f[7] else: "")
    novosComPai.add(if f.len >= 9: f[8] else: "")
    novosComNome.add(if f.len >= 10: f[9] else: "")
    novosComAnn.add(if f.len >= 11: f[10] else: "")
    novosProprio.add(f.len >= 12 and f[11] == "1")
    novosBloqueados.add(f.len >= 17 and f[16] == "1")
    novosFones.add(if f.len >= 18: f[17] else: "")
    let ultimaMsg = if f.len >= 13: f[12] else: ""
    let ultimaDeMim = f.len >= 14 and f[13] == "1"
    var ultimoAck = ACK_DESCONHECIDO
    if f.len >= 15:
      try: ultimoAck = parseInt(f[14])
      except ValueError: discard
    let ultimoAutor = if f.len >= 16: f[15] else: ""
    novosUltimaMsg.add ultimaMsg
    novosUltimaDeMim.add ultimaDeMim
    novosUltimoAck.add ultimoAck
    novosUltimoAutor.add ultimoAutor
    let sufCom = if f.len >= 8 and f[7] == "C": " — comunidade"
                 elif f.len >= 10 and f[7] == "S" and f[9].len > 0: " — grupo da comunidade " & f[9]
                 else: ""
    if not ehGrupoId(f[0]) and f[1].len > 0 and not pareceTelefone(f[1]):
      adicionarMapaNomes(mapaNomesContatosGlobal, f[0], f[1])
    let previaLimpa = limparMencoesNoTexto(ultimaMsg, mapaNomesContatosGlobal, meusContatos)
    novasLinhas.add linhaDaConversa(f[1], n, sil, fix, sufCom, previaLimpa, ultimaDeMim, ultimoAck,
                                     ultimoAutor, ehGrupoId(f[0]))

  # Lista salva (cache) é só uma prévia: quando a lista real chega pela primeira vez, a seleção volta
  # ao topo (conversa mais recente) em vez de ficar presa na que estava no topo do cache antigo.
  let soltarSelecao = (not doCache) and cacheMostrado
  if doCache: cacheMostrado = true
  elif soltarSelecao: cacheMostrado = false
  let selAntes = if soltarSelecao: -1 else: SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  let idSel = if selAntes >= 0 and selAntes < chatVisiveis.len and chatVisiveis[selAntes] < chatIds.len:
                chatIds[chatVisiveis[selAntes]]
              else: ""

  chatIds = novosIds
  chatNomes = novosNomes
  chatLinhas = novasLinhas
  chatNomesNorm = novosNorm
  chatNaoLidas = novosNL
  chatArq = novosArq
  chatSilAte = novosSil
  chatFix = novosFix
  chatGrupoFlags = novosFlags
  chatComTipo = novosComTipo
  chatComPai = novosComPai
  chatComNome = novosComNome
  chatComAnn = novosComAnn
  chatProprio = novosProprio
  chatBloqueado = novosBloqueados
  chatFones = novosFones
  chatUltimaMsg = novosUltimaMsg
  chatUltimaDeMim = novosUltimaDeMim
  chatUltimoAck = novosUltimoAck
  chatUltimoAutor = novosUltimoAutor
  atualizarEstadoProprioAberto()
  aplicarFiltroConversas(idSel)

  if chatsPrimeiraCarga:
    chatsPrimeiraCarga = false
    if chatVisiveis.len > 0 and IsWindowVisible(hwndListConv) != 0:
      discard SetFocus(hwndListConv)

proc chaveProgresso(id: string): string =
  ## "local:N" (envio ainda sem mensagem real) ou só o hash do id (o mesmo com _out/_in, @lid ou @c.us).
  if id.startsWith("local:"): id else: idBaseMsg(id)

proc textoProgressoMsg(m: MsgUi): string =
  ## Texto de envio/download em andamento ("" se não há).
  if m.chave.len > 0 and progMidia.hasKey(m.chave): return progMidia[m.chave]
  if m.id.len > 0: return progMidia.getOrDefault(chaveProgresso(m.id))

proc formatarLinhaBase(m: MsgUi): string =
  let sel = if marcada(m.id): "Selecionada, " else: ""
  if msgEhVoz(m):
    let dur = if m.duracao > 0: " (" & textoDuracao(m.duracao) & ")" else: ""
    let temCit = m.citAutor.len > 0 or m.citEu or m.citTexto.len > 0 or m.citTipo.len > 0
    if not m.euMesmo and not ehGrupoId(chatAbertoId) and not temCit and m.mencionados.len == 0:
      return sel & "Botão reproduzir mensagem de voz" & dur
    let quemVoz = if m.euMesmo: "Você" elif ehGrupoId(chatAbertoId): m.remetente else: chatAbertoNome
    let rotVoz = if m.euMesmo: "botão mensagem de voz" & dur else: "botão reproduzir mensagem de voz" & dur
    return formatarTextoMsgComContexto(
      sel, quemVoz, rotVoz, m.euMesmo, m.mencionados,
      m.citAutor, m.citTexto, m.citTipo, m.citEu, true, "", mapaNomesChatAberto, meusContatos
    )

  let quemBase = if m.euMesmo: "Você" else: m.remetente
  var sufixo = ""
  if msgEhReproduzivel(m):
    let dur = if m.duracao > 0: " (" & textoDuracao(m.duracao) & ")" else: ""
    sufixo = dur & " [Reproduzir]"
  else:
    let nLinks = qtdLinksMsg(m)
    if nLinks > 0: sufixo = " " & rotuloLinks(nLinks)
  formatarTextoMsgComContexto(
    sel, quemBase, m.texto, m.euMesmo, m.mencionados,
    m.citAutor, m.citTexto, m.citTipo, m.citEu, false, sufixo, mapaNomesChatAberto, meusContatos
  )

proc formatarLinhaMsg(m: MsgUi): string =
  ## Linha da mensagem + estado (fixada / favoritada / transcrição), para o leitor de tela dizer sem abrir o menu.
  result = formatarLinhaBase(m)
  if m.id.len == 0: return
  var marcas: seq[string]
  if estaFixada(m.id): marcas.add "fixada"
  if estaFavoritada(m.id): marcas.add "favoritada"
  if marcas.len > 0: result &= " (" & marcas.join(", ") & ")"
  if msgEhVoz(m):
    if m.transcricao.len > 0:
      result &= " | Transcrição: " & m.transcricao
    elif m.transcrevendo:
      result &= " - Transcrevendo..."

proc formatarRodapeMsg(m: MsgUi): string =
  # Em andamento, o rodapé mostra só o progresso; a linha com o nome do arquivo não muda.
  let prog = textoProgressoMsg(m)
  if prog.len > 0: return prog
  if m.euMesmo:
    let h = if m.horaAck.len > 0: m.horaAck else: m.hora
    result = textoStatus(m.ehAudio or msgEhVoz(m), m.ack, h, ehGrupoId(chatAbertoId))
  elif m.hora.len > 0:
    result = m.hora

proc formatarLinhaCompleta(m: MsgUi): string =
  ## Mensagem + estado, numa linha só (como no WhatsApp): "Você, botão mensagem de voz — entregue às 15:03".
  result = formatarLinhaMsg(m)
  let rodape = formatarRodapeMsg(m)
  if rodape.len > 0: result &= " — " & rodape

proc listaSubstituir(lista: HWND, i: int, texto: string) =
  discard SendMessageW(lista, LB_DELETESTRING, i.WPARAM, 0)
  var w = utf8ToWchar(texto)
  discard SendMessageW(lista, LB_INSERTSTRING, i.WPARAM, cast[LPARAM](w[0].addr))

proc indiceTodas(id: string): int =
  for i in 0 ..< todasMsgs.len:
    if todasMsgs[i].id == id: return i
  -1

proc ultimaLinhaDaMsg(i: int): int =
  for r in countdown(linhaMsg.len - 1, 0):
    if linhaMsg[r] == i: return r
  -1

proc reconstruirLista(inicio: int, selId: string, selUltima: bool, irParaFim: bool) =
  let ini = max(0, min(inicio, max(todasMsgs.len - 1, 0)))
  discard SendMessageW(hwndListMsg, WM_SETREDRAW, 0, 0)
  try:
    discard SendMessageW(hwndListMsg, LB_RESETCONTENT, 0, 0)
    msgsAtuais.setLen(0)
    if todasMsgs.len > 0: msgsAtuais = todasMsgs[ini .. ^1]
    idPrimeiraVisivel = if msgsAtuais.len > 0: msgsAtuais[0].id else: ""
    linhaMsg.setLen(0)
    for i, m in msgsAtuais:
      listaAdicionar(hwndListMsg, formatarLinhaCompleta(m))
      linhaMsg.add(i)
    var sel = -1
    if not irParaFim and selId.len > 0:
      for i, m in msgsAtuais:
        if m.id == selId:
          sel = if selUltima: ultimaLinhaDaMsg(i) else: linhaDaMsg(i)
          break
    if sel < 0 and linhaMsg.len > 0: sel = linhaMsg.len - 1
    if sel >= 0: discard SendMessageW(hwndListMsg, LB_SETCURSEL, sel.WPARAM, 0)
  finally:
    discard SendMessageW(hwndListMsg, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndListMsg, nil, TRUE)
  atualizarBotaoReproduzir()

proc msgsDoCorpo(corpo: string): seq[MsgUi] =
  for reg in corpo.split(SEP_REG):
    if reg.len == 0: continue
    let f = reg.split(SEP_CAMPO)
    if f.len < 6: continue
    let txt = f[3]
    let ehAud = not txt.startsWith("Vídeo") and
      ((f[5] == "1") or txt.startsWith("Mensagem de voz") or txt.startsWith("Áudio"))
    var ack = ACK_DESCONHECIDO
    var dur = 0
    if f.len >= 8:
      try:
        ack = parseInt(f[6])
        dur = parseInt(f[7])
      except ValueError: discard
    var mencion: seq[string]
    if f.len >= 10 and f[9].len > 0:
      for j in f[9].split(','):
        let jt = j.strip()
        if jt.len > 0: mencion.add jt
    let menNomes = if f.len >= 11: f[10] else: ""
    if menNomes.len > 0:
      preencherMapaNomesSerializado(mapaNomesChatAberto, menNomes, apenasAusentes = true)
    result.add MsgUi(
      id: f[0],
      euMesmo: f[1] == "1",
      remetente: f[2],
      texto: txt,
      hora: f[4],
      ehAudio: ehAud,
      ack: ack,
      duracao: dur,
      horaAck: (if f.len >= 9: f[8] else: ""),
      mencionados: mencion,
      mencoesNomes: menNomes,
      citAutor: (if f.len >= 12: f[11] else: ""),
      citTexto: (if f.len >= 13: f[12] else: ""),
      citTipo: (if f.len >= 14: f[13] else: ""),
      citEu: (f.len >= 15 and f[14] == "1"),
      transcricao: (if f.len >= 16: f[15] else: "")
    )

proc mesmaMsg(a, b: MsgUi): bool =
  if a.id.len > 0 or b.id.len > 0: a.id == b.id
  else: a.hora == b.hora and a.remetente == b.remetente and a.texto == b.texto

proc msgsLocais(): seq[MsgUi] =
  for s in saidas:
    if s.chat == chatAbertoId:
      result.add MsgUi(chave: s.chave, remetente: "Você", texto: s.rotulo, euMesmo: true,
                       ehAudio: s.rotulo.startsWith("Mensagem de voz"), ack: s.ack,
                       mencionados: s.meta.mencionados, citAutor: s.meta.citAutor,
                       citTexto: s.meta.citTexto, citTipo: s.meta.citTipo, citEu: s.meta.citEu)

proc refrescarLocais() =
  if chatAbertoId.len == 0: return
  let selAntes = indiceMsgSelecionada()
  let selId = if selAntes >= 0 and selAntes < msgsAtuais.len: msgsAtuais[selAntes].id else: ""
  let estavaNoFim = selAntes < 0 or selAntes >= msgsAtuais.len - 1
  var reais: seq[MsgUi]
  for m in todasMsgs:
    if m.chave.len == 0: reais.add m
  todasMsgs = reais & msgsLocais()
  var inicio = if idPrimeiraVisivel.len > 0: indiceTodas(idPrimeiraVisivel) else: -1
  if inicio < 0: inicio = max(0, todasMsgs.len - JANELA_MSGS)
  reconstruirLista(inicio, selId, false, estavaNoFim)

proc descartarSaidasProntas(chat: string) =
  var restantes: seq[Saida]
  for s in saidas:
    if not (s.pronta and s.chat == chat): restantes.add s
  saidas = restantes

proc preencherMsgs*(payload: string) =
  if payload == ultimoPayloadMsgs: return
  let p = payload.split(SEP_GRUPO, 1)
  if p.len < 2 or p[0] != chatAbertoId: return
  ultimoPayloadMsgs = payload

  var novas = msgsDoCorpo(p[1])

  descartarSaidasProntas(p[0])
  if novas.len == 0:
    var haReais = false
    for m in todasMsgs:
      if m.chave.len == 0:
        haReais = true
        break
    if haReais:
      # A conversa foi apagada/esvaziada no WhatsApp: a tela acompanha.
      resetarHistorico()
      msgsAtuais.setLen(0)
      linhaMsg.setLen(0)
      if msgsLocais().len > 0: refrescarLocais()
      else: listaAviso("Nenhuma mensagem nesta conversa.")
    elif msgsLocais().len > 0: refrescarLocais()
    elif linhaMsg.len == 0 and todasMsgs.len == 0:
      listaAviso("Nenhuma mensagem nesta conversa.")   # troca o "Carregando..."
    return

  # O 1º payload do thread depois de abrir traz só as 300 mais novas. Se o usuário já rolou além
  # disso lendo páginas locais, não deixa o histórico encolher (nem a lista pular).
  if aguardaPrimeiroPayload:
    aguardaPrimeiroPayload = false
    if todasMsgs.len > 0:
      for i in 0 ..< todasMsgs.len:
        if mesmaMsg(todasMsgs[i], novas[0]):
          if i > 0: novas = todasMsgs[0 ..< i] & novas
          break

  let selAntes = indiceMsgSelecionada()
  let selId = if selAntes >= 0 and selAntes < msgsAtuais.len: msgsAtuais[selAntes].id else: ""
  let estavaNoFim = selAntes < 0 or selAntes >= msgsAtuais.len - 1
  let primeiroAntes = idPrimeiraVisivel
  var idUltimaAntes = ""
  for i in countdown(todasMsgs.high, 0):
    if todasMsgs[i].chave.len == 0:
      idUltimaAntes = todasMsgs[i].id
      break
  var transAntigas = initTable[string, tuple[txt: string, emCurso: bool]]()
  for m in todasMsgs:
    if m.id.len > 0 and (m.transcricao.len > 0 or m.transcrevendo):
      transAntigas[m.id] = (m.transcricao, m.transcrevendo)
  for m in novas.mitems:
    if m.id.len == 0: continue
    if aguardandoAudioTranscricao.hasKey(m.id) or transcricaoEmAndamento(m.id):
      m.transcrevendo = true
    elif transAntigas.hasKey(m.id):
      if m.transcricao.len == 0 and transAntigas[m.id].txt.len > 0:
        m.transcricao = transAntigas[m.id].txt
      if transAntigas[m.id].emCurso and m.transcricao.len == 0:
        m.transcrevendo = true
  todasMsgs = novas
  # Mensagem nova de outra pessoa na conversa aberta, com a janela em uso: new-message-1.
  # (idUltimaAntes vazio = conversa recém-aberta ou histórico carregando: não toca.)
  if idUltimaAntes.len > 0 and novas[^1].id.len > 0 and novas[^1].id != idUltimaAntes and
     not novas[^1].euMesmo and GetForegroundWindow() == hwndPai:
    tocarSom(sNovaNaConversa)

  todasMsgs.add msgsLocais()
  var inicio = if primeiroAntes.len > 0: indiceTodas(primeiroAntes) else: -1
  if inicio < 0: inicio = max(0, todasMsgs.len - JANELA_MSGS)
  var alvo = selId
  var alvoUltima = false
  var irFim = estavaNoFim and not aguardandoMais

  if aguardandoMais and inicio > 0:
    aguardandoMais = false
    irFim = false
    if modoCarga == 2:
      inicio = 0
      alvo = todasMsgs[0].id
    else:
      alvo = todasMsgs[inicio - 1].id
      alvoUltima = true
      inicio = max(0, inicio - JANELA_MSGS)
    modoCarga = 0

  var avisoNaoLidas = ""
  if naoLidasAoAbrir > 0 and todasMsgs.len > 0:
    # Conta, do fim para o começo, só mensagens reais de outras pessoas (as minhas não ficam "não lidas").
    var k = todasMsgs.len
    var achadas = 0
    while k > 0 and achadas < naoLidasAoAbrir:
      dec k
      if todasMsgs[k].chave.len == 0 and not todasMsgs[k].euMesmo: inc achadas
    if achadas == naoLidasAoAbrir:
      alvo = todasMsgs[k].id
      alvoUltima = false
      irFim = false
      inicio = min(inicio, max(0, k - 3))
      avisoNaoLidas = (if naoLidasAoAbrir == 1: "1 mensagem não lida." else: $naoLidasAoAbrir & " mensagens não lidas.") &
                      " Foco na primeira."
    else:
      avisoNaoLidas = $naoLidasAoAbrir & " mensagens não lidas."
    naoLidasAoAbrir = 0
  reconstruirLista(inicio, alvo, alvoUltima, irFim)
  msgPrimeiraCarga = false
  if avisoNaoLidas.len > 0: falar(avisoNaoLidas, false)

proc substituirLinha(r: int, texto: string) =
  ## Troca o texto de uma linha da lista de mensagens mantendo a seleção.
  let atual = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
  discard SendMessageW(hwndListMsg, WM_SETREDRAW, 0, 0)
  listaSubstituir(hwndListMsg, r, texto)
  if atual >= 0: discard SendMessageW(hwndListMsg, LB_SETCURSEL, atual.WPARAM, 0)
  discard SendMessageW(hwndListMsg, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(hwndListMsg, nil, TRUE)

proc atualizarEstadoTranscricaoUi(msgId, texto: string, emCurso: bool,
                                  anunciarConclusao: bool = false, erroTexto: string = "") =
  var achouNaLista = false
  for m in todasMsgs.mitems:
    if m.id == msgId:
      m.transcrevendo = emCurso
      if texto.len > 0: m.transcricao = texto
  for i in 0 ..< msgsAtuais.len:
    if msgsAtuais[i].id != msgId: continue
    achouNaLista = true
    msgsAtuais[i].transcrevendo = emCurso
    if texto.len > 0: msgsAtuais[i].transcricao = texto
    let r = linhaDaMsg(i)
    if r >= 0:
      let novaLinha = formatarLinhaCompleta(msgsAtuais[i])
      substituirLinha(r, novaLinha)
      if anunciarConclusao:
        if GetFocus() == hwndListMsg and indiceMsgSelecionada() == i:
          notifyWinEvent(EVENT_OBJECT_NAMECHANGE, hwndListMsg, OBJID_CLIENT, int32(r + 1))
          notifyWinEvent(EVENT_OBJECT_FOCUS, hwndListMsg, OBJID_CLIENT, int32(r + 1))
          if texto.len > 0 and not leitorDeTelaAtivo():
            falar(novaLinha, false)
        elif texto.len > 0:
          falar("Transcrição concluída: " & texto, false)
    break
  if anunciarConclusao:
    if erroTexto.len > 0:
      falar(erroTexto, false)
    elif not achouNaLista and texto.len > 0:
      falar("Transcrição concluída: " & texto, false)

proc explicarTranscricaoIndisponivel() =
  ## Diz o que falta para transcrever e oferece abrir a configuração certa (Sim/Não lido pelo leitor de tela).
  if transcricaoAtivaNasConfigs() and transcricaoUsaModeloLocal() and downloadModeloEmAndamento():
    falar("O modelo de transcrição ainda está sendo baixado. Logo estará pronto.")
    return
  let motivo =
    if not transcricaoAtivaNasConfigs(): "A transcrição de mensagens de voz está desligada."
    elif not transcricaoUsaModeloLocal(): "Falta a chave de API do serviço de transcrição online."
    else: "O modelo de transcrição offline ainda não foi baixado."
  let r = MessageBoxW(hwndPai, motivo & " Abrir as configurações de transcrição agora?",
                      "Transcrever mídia", (MB_YESNO or MB_ICONQUESTION).UINT)
  if r == IDYES:
    abrirTranscricoesPelaMensagem(hwndPai)
    if transcricaoDisponivel():
      falar("Transcrição pronta. Aperte Control T na mensagem de voz.", false)
  discard SetFocus(hwndListMsg)

proc transcreverMensagemSelecionada*() =
  ## Ctrl+T ou menu: inicia transcrição sob demanda ou exibe/anuncia o texto já salvo.
  let idx = indiceMsgSelecionada()
  if idx < 0 or idx >= msgsAtuais.len: return
  let m = msgsAtuais[idx]
  if m.chave.len != 0 or m.id.len == 0 or not msgEhVoz(m) or ehApagada(m):
    falar("Selecione uma mensagem de voz para transcrever.")
    return

  var jaSalva = m.transcricao.strip()
  if jaSalva.len == 0: jaSalva = lerTranscricaoBanco(m.id).strip()
  if jaSalva.len == 0 and not transcricaoDisponivel():
    explicarTranscricaoIndisponivel()
    return

  var pronta = m.transcricao.strip()
  if pronta.len == 0:
    pronta = lerTranscricaoBanco(m.id).strip()
  if pronta.len > 0:
    atualizarEstadoTranscricaoUi(m.id, pronta, false)
    falar("Transcrição: " & pronta)
    return

  if m.transcrevendo or transcricaoEmAndamento(m.id) or aguardandoAudioTranscricao.hasKey(m.id):
    falar("Transcrevendo...")
    return

  atualizarEstadoTranscricaoUi(m.id, "", true)
  falar("Transcrevendo...")

  let arq = caminhoCacheParaId(m.id)
  if arq.len > 0:
    if not solicitarTranscricao(m.id, chatAbertoId, arq, hwndPai):
      atualizarEstadoTranscricaoUi(m.id, "", false, true, "Não foi possível iniciar a transcrição.")
  else:
    aguardandoAudioTranscricao[m.id] = chatAbertoId
    enviarComando(CMD_PREFETCH_AUDIO, m.id)

proc aoAudioParaTranscricao*(msgId, caminho: string) =
  if not aguardandoAudioTranscricao.hasKey(msgId): return
  let chatOrig = aguardandoAudioTranscricao[msgId]
  aguardandoAudioTranscricao.del(msgId)
  if caminho.len > 0 and fileExists(caminho):
    if not solicitarTranscricao(msgId, chatOrig, caminho, hwndPai):
      atualizarEstadoTranscricaoUi(msgId, "", false, true, "Não foi possível iniciar a transcrição.")
  else:
    atualizarEstadoTranscricaoUi(msgId, "", false, true, "Não foi possível baixar este áudio para transcrever.")

proc tratarResultadosTranscricao*() =
  var res: ResultadoTranscricao
  while proximoResultadoTranscricao(res):
    if res.ok and res.texto.len > 0:
      atualizarEstadoTranscricaoUi(res.msgId, res.texto, false, true)
    else:
      let msgErro = if res.erro.len > 0: res.erro else: "Não foi possível transcrever o áudio."
      atualizarEstadoTranscricaoUi(res.msgId, "", false, true, msgErro)

proc aoSaida*(payload: string) =
  ## EV_SAIDA: estado de um envio. Só atualiza a linha na tela; nada é falado.
  let f = payload.split(SEP_CAMPO, 3)
  if f.len < 4: return
  let chave = f[0]
  var k = -1
  for i in 0 ..< saidas.len:
    if saidas[i].chave == chave:
      k = i
      break
  if f[2] == "f":
    if k >= 0: saidas.delete(k)
    if f[1] == chatAbertoId: refrescarLocais()
    return
  let ack = case f[2]
    of "p": ACK_PENDENTE
    of "e": ACK_RELOGIO
    else: ACK_ENVIADA
  if k < 0:
    var mMeta = SaidaMeta()
    for idxMeta in 0 ..< proxSaidasMeta.len:
      if proxSaidasMeta[idxMeta].rotuloMatch.strip() == f[3].strip():
        mMeta = proxSaidasMeta[idxMeta]
        proxSaidasMeta.delete(idxMeta)
        break
    saidas.add Saida(chave: chave, chat: f[1], rotulo: f[3], ack: ack, pronta: f[2] == "x", meta: mMeta)
    if f[1] == chatAbertoId: refrescarLocais()
    return
  saidas[k].ack = ack
  saidas[k].pronta = f[2] == "x"
  if f[1] != chatAbertoId: return
  for m in todasMsgs.mitems:
    if m.chave == chave: m.ack = ack
  for i in 0 ..< msgsAtuais.len:
    if msgsAtuais[i].chave != chave: continue
    msgsAtuais[i].ack = ack
    let r = linhaDaMsg(i)
    if r >= 0: substituirLinha(r, formatarLinhaCompleta(msgsAtuais[i]))
    return

proc atualizarRodapeProgresso(i: int) =
  ## Atualiza a linha da mensagem i (texto + estado, numa linha só) mantendo a seleção.
  let r = linhaDaMsg(i)
  if r >= 0: substituirLinha(r, formatarLinhaCompleta(msgsAtuais[i]))

proc aoProgressoMidia*(payload: string) =
  ## EV_MIDIA_PROG: alvo, pct (-1 = terminou), texto pronto e (envio) o id real da mensagem.
  ## Só muda o rodapé; nada é falado. No envio, a linha local ("local:N") e a mensagem real recebem o mesmo texto.
  let f = payload.split(SEP_CAMPO, 3)
  if f.len < 3 or f[0].len == 0: return
  var chaves = @[chaveProgresso(f[0])]
  if f.len > 3 and f[3].len > 0: chaves.add chaveProgresso(f[3])
  let pct = try: parseInt(f[1]) except ValueError: -1
  var mudou = false
  for k in chaves:
    if pct < 0:
      if progMidia.hasKey(k):
        progMidia.del(k)
        mudou = true
    elif progMidia.getOrDefault(k) != f[2]:
      progMidia[k] = f[2]
      mudou = true
  if not mudou: return
  for i in 0 ..< msgsAtuais.len:
    let m = msgsAtuais[i]
    if (m.chave.len > 0 and m.chave in chaves) or (m.id.len > 0 and chaveProgresso(m.id) in chaves):
      atualizarRodapeProgresso(i)

proc pedirMaisAntigas(modo: int) =
  if chatAbertoId.len == 0: return
  if fimHistorico:
    falar("Início da conversa.", false)
    return
  let agora = int64(GetTickCount64())
  if aguardandoMais and agora - aguardandoDesde < 20000: return
  aguardandoMais = true
  aguardandoDesde = agora
  modoCarga = modo
  enviarComando(CMD_MAIS_ANTIGAS, chatAbertoId)
  falar("Carregando mensagens mais antigas.", false)

proc aoFimHistorico*(idChat: string) =
  if idChat != chatAbertoId: return
  fimHistorico = true
  if aguardandoMais:
    aguardandoMais = false
    modoCarga = 0
    falar("Início da conversa.", false)

proc paginarLocal(): bool =
  ## Topo da lista em memória: lê do SQLite a página anterior (30) e injeta no topo, sem rede e
  ## sem falar nada. A seleção fica na mensagem logo acima da que era a primeira, então a leitura
  ## continua de onde parou, sem salto.
  if chatAbertoId.len == 0 or todasMsgs.len == 0 or todasMsgs[0].id.len == 0: return false
  let corpo = payloadMsgsLocal(chatAbertoId, MSGS_POR_PAGINA, todasMsgs[0].id)
  let p = corpo.split(SEP_GRUPO, 1)
  if p.len < 2: return false
  var velhas: seq[MsgUi]
  let comparar = min(todasMsgs.len, 100)   # repetidas só existem na borda (mesmo horário)
  for m in msgsDoCorpo(p[1]):
    var repetida = false
    for i in 0 ..< comparar:
      if mesmaMsg(todasMsgs[i], m):
        repetida = true
        break
    if not repetida: velhas.add m
  if velhas.len == 0 or velhas[^1].id.len == 0: return false
  let ancora = velhas[^1].id
  todasMsgs = velhas & todasMsgs
  reconstruirLista(0, ancora, true, false)
  if not leitorDeTelaAtivo():
    let r = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
    if r >= 0: falar(listaTexto(hwndListMsg, r))
  true

proc subirMensagens(): bool =
  let row = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
  if row > 0 or todasMsgs.len == 0: return false
  let ini = indiceTodas(idPrimeiraVisivel)
  if ini > 0:
    reconstruirLista(max(0, ini - JANELA_MSGS), todasMsgs[ini - 1].id, true, false)
    if not leitorDeTelaAtivo():
      let r = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
      if r >= 0: falar(listaTexto(hwndListMsg, r))
    return true
  if paginarLocal(): return true      # 1º: SQLite local (instantâneo)
  pedirMaisAntigas(1)                 # 2º: só se o banco local acabou, busca no servidor
  true

proc irParaMaisAntiga() =
  if todasMsgs.len == 0: return
  reconstruirLista(0, todasMsgs[0].id, false, false)
  if not leitorDeTelaAtivo():
    falar(listaTexto(hwndListMsg, 0))
  if not fimHistorico: pedirMaisAntigas(2)

proc irParaMaisRecente() =
  if linhaMsg.len == 0: return
  let r = linhaMsg.len - 1
  discard SendMessageW(hwndListMsg, LB_SETCURSEL, r.WPARAM, 0)
  atualizarBotaoReproduzir()
  if not leitorDeTelaAtivo(): falar(listaTexto(hwndListMsg, r))

proc limparEstadoChat*() =
  liberarLeituraLocal()    # chamado no fim do logout (EV_DESCONECTADO): o banco novo já existe
  msgIdAguardandoDownload = ""
  pararReproducao()
  descartarVoz(false, false)
  sairModoEnvio(false)
  fecharSeletorMencoes(false)
  chatAbertoId = ""
  chatAbertoProprio = false
  meusContatos.clear()
  grupoParticipantesCache.clear()
  grupoAdminCache.clear()
  grupoParticipantesAberto.setLen(0)
  grupoSouAdminAberto = false
  mencoesAtivas.setLen(0)
  rascunhoMencoesPreEdicao.setLen(0)
  rascunhosMencoes.clear()
  mapaNomesContatosGlobal.clear()
  mapaNomesChatAberto.clear()
  comAvisos = false
  chatSoAdmin = false
  comPaiAberta = ""
  comAdmin = ""
  comCache.clear()
  limparFila()
  resetarHistorico()
  painelMsgAberto = false
  saidas.setLen(0)
  proxSaidasMeta.setLen(0)
  alvoCitMeta = ("", "", "", false)
  progMidia.clear()
  aguardandoAudioTranscricao.clear()
  fecharJanelaStatus()
  statusVistos.clear()
  statusVistosCarregado = false
  itensStatus.setLen(0)
  gruposStatus.setLen(0)
  statusGruposVisiveis.setLen(0)
  ultimoErroStatusLista = ""
  statusSincronizadoUmaVez = false
  if hwndLblConv != 0: setWinText(hwndLblConv, "Conversas")
  if hwndLblBusca != 0: setWinText(hwndLblBusca, "Pesquisar conversas")
  ultimoPayloadMsgs = ""
  chatIds.setLen(0)
  chatNomes.setLen(0)
  chatLinhas.setLen(0)
  chatNaoLidas.setLen(0)
  chatProprio.setLen(0)
  chatBloqueado.setLen(0)
  chatFones.setLen(0)
  chatUltimaMsg.setLen(0)
  chatUltimaDeMim.setLen(0)
  chatUltimoAck.setLen(0)
  chatUltimoAutor.setLen(0)
  chatNomesNorm.setLen(0)
  chatVisiveis.setLen(0)
  listaConvIds.setLen(0)
  listaConvLinhas.setLen(0)
  buscaIds.setLen(0)
  discard SendMessageW(hwndTabs, TABM_DEF_SEL, 0, 0)
  if hwndFiltros != 0: discard SendMessageW(hwndFiltros, TABM_DEF_SEL, 0, 0)
  atualizarFaixaFiltros()
  setWinText(hwndEditBusca, "")
  msgsAtuais.setLen(0)
  linhaMsg.setLen(0)
  discard SendMessageW(hwndListConv, LB_RESETCONTENT, 0, 0)
  discard SendMessageW(hwndListMsg, LB_RESETCONTENT, 0, 0)
  fixadasChat.setLen(0)
  atualizarFixadasUI()

proc alvosMsgs(): seq[MsgUi] =
  if selIds.len > 0:
    for m in todasMsgs:
      if marcada(m.id): result.add m
  else:
    let i = indiceMsgSelecionada()
    if i >= 0 and i < msgsAtuais.len and msgsAtuais[i].chave.len == 0: result.add msgsAtuais[i]

proc redesenharMarcas(i: int = -1) =
  let atual = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
  discard SendMessageW(hwndListMsg, WM_SETREDRAW, 0, 0)
  for k in 0 ..< msgsAtuais.len:
    if i < 0 or i == k:
      let r = linhaDaMsg(k)
      if r >= 0: listaSubstituir(hwndListMsg, r, formatarLinhaCompleta(msgsAtuais[k]))
  if atual >= 0: discard SendMessageW(hwndListMsg, LB_SETCURSEL, atual.WPARAM, 0)
  discard SendMessageW(hwndListMsg, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(hwndListMsg, nil, TRUE)

proc redesenharMsgsPorId(ids: seq[string]) =
  ## Reescreve só as linhas das mensagens cujo estado (fixada/favoritada) mudou. Aceita o id da tela ou a
  ## chave (chaveMsg): o servidor pode mandar o id da fixada sem o sufixo _out/_in.
  for k in 0 ..< msgsAtuais.len:
    if msgsAtuais[k].id in ids or chaveMsg(msgsAtuais[k].id) in ids: redesenharMarcas(k)

proc aoComunidade*(payload: string) =
  ## Resposta do CMD_COMUNIDADE (chega pelo EV_FIXADAS com o prefixo "COM").
  let p = payload.split(SEP_GRUPO)
  if p.len < 4 or p[1] != chatAbertoId or not chatSoAdmin: return
  carregarComunidade(payload, chatAbertoId)
  comCache[chatAbertoId] = payload
  atualizarComunidadeUI()
  if comAdmin == "0" and not comAvisouLeitura:
    comAvisouLeitura = true
    falar(if comAvisos: "Apenas administradores podem enviar mensagens neste grupo de avisos."
          else: "Apenas administradores podem enviar mensagens neste grupo.")

proc aoFixadas*(payload: string) =
  ## EV_FIXADAS: lista real de fixadas da conversa (confirma ou corrige o estado otimista).
  if payload.startsWith("COM" & SEP_GRUPO):
    aoComunidade(payload)
    return
  var chat = ""
  let lista = lerFixadas(payload, chat)
  if chat.len == 0 or chat != chatAbertoId: return
  inc fixadasEventos
  var antes, depois, mudou: seq[string]   # chaves (chaveMsg): o mesmo id pode vir com ou sem _out/_in
  var novas: seq[MsgFixada]
  for f in fixadasChat: antes.add chaveMsg(f.id)
  for f in lista:
    let k = chaveMsg(f.id)
    depois.add k
    if k notin antes:
      novas.add f
      mudou.add k
  fixadasChat = lista
  atualizarFixadasUI()
  for k in antes:
    if k notin depois: mudou.add k
  if mudou.len > 0: redesenharMsgsPorId(mudou)
  # Fixada por outro aparelho (o celular) com a conversa aberta: avisa. Fixar aqui já entra na lista antes do evento.
  if fixadasEventos > 2 and novas.len > 0:
    falar(if novas.len == 1: "Mensagem fixada. " & linhaFixada(novas[0]) else: $novas.len & " mensagens fixadas.")

proc aoFavoritas*(payload: string) =
  ## EV_FAVORITAS: ids que falharam; desfaz o estado otimista e atualiza as linhas.
  aplicarResultadoFavoritar(payload)
  let f = payload.split(SEP_CAMPO, 1)
  if f.len == 2: redesenharMsgsPorId(f[1].split(','))

proc alternarModoSel() =
  if chatAbertoId.len == 0: return
  if modoSel:
    limparSel()
    redesenharMarcas()
    falar("Seleção cancelada.")
  else:
    modoSel = true
    falar("Modo de seleção ativado. Pressione Espaço nas mensagens para selecionar.")

proc marcarMsgFocada() =
  let i = indiceMsgSelecionada()
  if i < 0 or i >= msgsAtuais.len or msgsAtuais[i].id.len == 0: return
  modoSel = true
  let ficou = alternarMarca(msgsAtuais[i].id)
  redesenharMarcas(i)
  let n = selIds.len
  falar((if ficou: "Selecionada, " else: "Desmarcada, ") & $n & (if n == 1: " item na fila" else: " itens na fila"))

proc apagarAlvos() =
  ## Delete: mostra "Apagar para mim" / "Apagar para todos" (só se todas forem suas) e executa na hora.
  let ms = alvosMsgs()
  if ms.len == 0: return
  let op = perguntarApagar(hwndPai, podeApagarParaTodos(ms))
  if op == oaNenhuma:
    falar("Cancelado.")
  elif apagarMsgs(hwndPai, chatAbertoId, ms, op == oaParaTodos):
    limparSel()
    atualizarFixadasUI()   # apagar a mensagem fixada tira a fixação (apagarMsgs já a tirou da lista)
    redesenharMarcas()
  discard SetFocus(hwndListMsg)

proc encaminharAlvos() =
  let ms = alvosMsgs()
  if ms.len > 0 and encaminharMsgs(hwndPai, hFonteChat, chatAbertoId, ms, chatIds, chatNomes):
    limparSel()
    redesenharMarcas()
  discard SetFocus(hwndListMsg)

proc trechoMsg(m: MsgUi): string =
  let t = m.texto.replace("\n", " ").strip()
  if t.len <= 40: return t
  var n = 40
  while n > 0 and (ord(t[n]) and 0xC0) == 0x80: dec n   # não corta no meio de um caractere UTF-8
  t[0 ..< n] & "..."

proc iniciarResposta(m: MsgUi) =
  if m.id.len == 0: return
  modoEnvio = meResponder
  alvoEnvioId = m.id
  let quem = if m.euMesmo: "você" else: m.remetente
  alvoCitMeta = (
    autor: (if m.euMesmo: "Você" else: m.remetente),
    texto: limparMencoesNoTexto(m.texto, mapaNomesChatAberto, meusContatos),
    tipo: (if msgEhVoz(m): "ptt" else: "chat"),
    eu: m.euMesmo
  )
  setWinText(hwndLblEdit, "Respondendo a " & quem & ": " & trechoMsg(m))
  discard SetFocus(hwndEditMsg)
  falar("Respondendo a " & quem & ". Digite a resposta e pressione Enter. Esc cancela.")

proc iniciarEdicao(m: MsgUi) =
  if m.id.len == 0: return
  fecharSeletorMencoes(false)
  if modoEnvio != meEditar:
    rascunhoPreEdicao = getWinText(hwndEditMsg)
    rascunhoMencoesPreEdicao = mencoesAtivas
  mencoesAtivas.setLen(0)
  modoEnvio = meEditar
  alvoEnvioId = m.id
  setWinText(hwndLblEdit, "Editando mensagem")
  definirTextoEditSilencioso(m.texto)
  discard SetFocus(hwndEditMsg)
  discard SendMessageW(hwndEditMsg, EM_SETSEL, 0, -1)
  falar("Editando mensagem. Altere o texto e pressione Enter. Esc cancela.")

proc responderEmParticular(m: MsgUi) =
  ## Abre a conversa particular com o autor e deixa no campo a referência à mensagem do grupo.
  if not abrirConversaDoAutor(m): return
  let ref0 = "Sobre \"" & trechoMsg(m) & "\": "
  setWinText(hwndEditMsg, ref0)
  discard SetFocus(hwndEditMsg)
  discard SendMessageW(hwndEditMsg, EM_SETSEL, ref0.len.WPARAM, ref0.len.LPARAM)

proc abrirLinkDaMensagem(m: MsgUi, forcarPergunta: bool = false) =
  ## Enter, duplo clique ou menu: abre o link da mensagem no navegador padrão do Windows. A lista de mensagens é
  ## a mesma em qualquer conversa (particular, grupo, comunidade, avisos), então isto vale para todas.
  ## Regras em linkregras.nim; aviso, botões e escolha entre vários links em msgmenu.abrirLinksDaMensagem.
  if qtdLinksMsg(m) == 0: return
  discard abrirLinksDaMensagem(hwndPai, m.texto, forcarPergunta)
  discard SetFocus(hwndListMsg)   # o diálogo devolve o foco à janela; a lista de mensagens segue de onde estava

proc lerTextoCompleto(m: MsgUi) =
  ## Enter numa mensagem de texto (ou "Ler texto completo" no menu): abre o texto só de leitura para ler
  ## com calma, selecionar e copiar. Na mensagem de voz transcrita, abre a transcrição.
  let texto = textoCopiavel(m)
  if texto.len == 0: return
  let autor = if m.euMesmo: "Você" elif m.remetente.len > 0: m.remetente else: chatAbertoNome
  let tipo = if m.texto.startsWith("Mensagem de voz"): "Transcrição da mensagem de " else: "Mensagem de "
  mostrarTextoMensagem(hwndPai, tipo & autor & (if m.hora.len > 0: ", " & m.hora else: ""), texto)
  discard SetFocus(hwndListMsg)

proc visualizarMidia(m: MsgUi) =
  if not msgEhImagemVideo(m) or m.id.len == 0: return
  falar("Preparando a prévia da mídia.", false)
  enviarComando(CMD_SALVAR_MIDIA, m.id & SEP_CAMPO & "\x02PREVIEW\x02")

proc tocarFigurinha(m: MsgUi) =
  ## Enter/Espaço/duplo clique numa figurinha: toca o som dela (se tiver). De novo, para.
  if tocando and msgIdTocandoAtual == m.id:
    pararReproducao()
    atualizarBotaoReproduzir()
    return
  pararReproducao()
  filaAudios.setLen(0)          # o som da figurinha não puxa os próximos áudios da conversa
  indiceFilaAtual = -1
  msgIdAguardandoDownload = ""
  enviarComando(CMD_FIGURINHA_SOM, m.id)

proc aoSomFigurinha*(s: string) =
  ## EV_FIGURINHA_SOM: msgId SEP_CAMPO arquivo SEP_CAMPO descrição.
  let f = s.split(SEP_CAMPO)
  if f.len < 2 or f[1].len == 0: return
  var erro = ""
  if not tocarArquivoLocal(f[1], f[0], erro):
    falar("Erro ao reproduzir o som da figurinha: " & erro)
  atualizarBotaoReproduzir()

proc enviarAgendadasVencidas*() =
  ## Temporizador do main (com a tela de conversas aberta): manda as agendadas que chegaram na hora.
  let agora = getTime().toUnix
  for a in tirarVencidas(agora):
    var texto = a.texto
    for sep in [SEP_CAMPO, SEP_REG, SEP_GRUPO, '\x1c']:
      texto = texto.replace(sep, ' ')
    enviarComando(CMD_ENVIAR, a.chatId & SEP_CAMPO & (if a.grupo: "1" else: "0") & SEP_CAMPO & texto)
    let atraso = agora - a.quando > 180
    falar("Mensagem agendada enviada para " & a.nome &
          (if atraso: ", com atraso, porque o LiteZapp estava fechado na hora marcada." else: "."), false)

proc abrirMenuMensagem() =
  ## Tecla Aplicação: opções iguais ao WhatsApp (regras em msgmenu.acoesDisponiveis).
  let alvos = alvosMsgs()
  if alvos.len == 0: return
  let grupo = ehGrupoId(chatAbertoId)
  var emoji = ""
  let acao = escolherAcaoMsg(hwndPai, alvos, grupo, emoji, ehCanalId(chatAbertoId))
  case acao
  of amDados: mostrarDadosMsg(hwndPai, alvos[0], grupo, meusContatos, mapaNomesChatAberto)
  of amResponder: iniciarResposta(alvos[0])
  of amResponderPrivado: responderEmParticular(alvos[0])
  of amAbrirConversa: discard abrirConversaDoAutor(alvos[0])
  of amAbrirLink: abrirLinkDaMensagem(alvos[0])
  of amConfirmarLinks:
    discard definirConfirmarAbertura(true)
    falar("Vou voltar a perguntar antes de abrir links.")
  of amLerTexto: lerTextoCompleto(alvos[0])
  of amCopiar:
    if copiarMsgs(hwndPai, alvos) and selIds.len > 0:
      limparSel()
      redesenharMarcas()
  of amReagir: reagirMsg(chatAbertoId, alvos[0].id, emoji)
  of amEncaminhar: encaminharAlvos()
  of amFixar:
    fixarMsg(hwndPai, chatAbertoId, alvos[0])
    atualizarFixadasUI()
    redesenharMsgsPorId(@[alvos[0].id])
  of amFavoritar:
    favoritarMsgs(chatAbertoId, alvos)
    if selIds.len > 0:
      limparSel()
      redesenharMarcas()
    else:
      redesenharMsgsPorId(@[alvos[0].id])
  of amEditar: iniciarEdicao(alvos[0])
  of amVisualizar: visualizarMidia(alvos[0])
  of amTranscrever: transcreverMensagemSelecionada()
  of amAbrirEnquete: abrirEnquete(alvos[0].id)
  of amTocarFigurinha: tocarFigurinha(alvos[0])
  of amFavoritarFigurinha:
    var nomeFig = ""
    if pedirNomeFigurinha(hwndPai, "Adicionar figurinha às favoritas", "", nomeFig):
      enviarComando(CMD_FIGURINHA_FAVORITAR, alvos[0].id & SEP_CAMPO & "1" & SEP_CAMPO & nomeFig)
      falar("Adicionando às favoritas.", false)
  of amReacoesCanal:
    falar("Buscando reações.", false)
    enviarComando(CMD_CANAL_REACOES, alvos[0].id)
  of amSalvar: salvarMidia(alvos[0])
  of amDenunciar: discard denunciarMsg(hwndPai, chatAbertoId, alvos[0])
  of amApagar: apagarAlvos()
  of amNenhuma: discard
  if acao in {amDados, amConfirmarLinks, amCopiar, amLerTexto, amReagir, amReacoesCanal, amFixar, amFavoritar, amVisualizar, amTranscrever, amSalvar, amDenunciar, amNenhuma}:
    discard SetFocus(hwndListMsg)

proc abrirMenuLista() =
  ## Botão "Mais opções": novo grupo, nova comunidade, marcar como lidas, favoritas.
  ## (Arquivadas e Ligações ficam nas abas, junto de Todas, Não lidas e Grupos.)
  let acao = escolherAcaoLista(hwndPai)
  if acao == alNovoGrupo:
    let nome = perguntarNomeGrupo(hwndPai)
    if nome.len > 0:
      enviarComando(CMD_LISTAR_CONTATOS, nome.replace(SEP_GRUPO, ' ').replace(SEP_CAMPO, ' '))
  elif acao == alAgendadas:
    abrirAgendadas(hwndPai)
  elif acao == alProcurarCanais:
    procurarCanais(hwndPai)
  elif acao != alNenhuma:
    executarAcaoLista(hwndPai, acao)
  discard SetFocus(hwndBtnOpcoesLista)

proc aplicarEfeitoConv(info: ConversaInfo, ef: EfeitoConv) =
  ## Atualiza a tela na hora; a lista que o WPP manda logo depois confirma o mesmo estado.
  let i = chatIds.find(info.id)
  if i < 0 or i >= chatArq.len or i >= chatSilAte.len or i >= chatFix.len or i >= chatLinhas.len: return
  let linhaAntes = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  if ef.mudouSil: chatSilAte[i] = ef.silAte
  if ef.mudouFix: chatFix[i] = ef.fix
  if ef.mudouArq: chatArq[i] = ef.arq
  if ef.mudouSil or ef.mudouFix:
    let ultima = if i < chatUltimaMsg.len: chatUltimaMsg[i] else: ""
    let deMim = i < chatUltimaDeMim.len and chatUltimaDeMim[i]
    let ack = if i < chatUltimoAck.len: chatUltimoAck[i] else: ACK_DESCONHECIDO
    let autor = if i < chatUltimoAutor.len: chatUltimoAutor[i] else: ""
    chatLinhas[i] = linhaDaConversa(chatNomes[i], chatNaoLidas[i], chatSilAte[i], chatFix[i], sufixoDaConversa(i),
                                     ultima, deMim, ack, autor, ehGrupoId(info.id))
  aplicarFiltroConversas(info.id)
  if ef.mudouArq and chatVisiveis.len > 0:       # a conversa saiu desta aba: o foco fica na vizinha
    let nova = min(max(linhaAntes, 0), chatVisiveis.len - 1)
    discard SendMessageW(hwndListConv, LB_SETCURSEL, nova.WPARAM, 0)
    discard SendMessageW(hwndListConv, LB_SETCARETINDEX, nova.WPARAM, 0)

proc menuDaConversa(idx: int, focoDepois: HWND)

proc abrirMenuConversa() =
  ## Tecla Aplicação numa conversa da lista: bloquear, adicionar aos contatos, limpar, arquivar, fixar, silenciar.
  ## Canal: informações, silenciar e deixar de seguir.
  let linha = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  if linha < 0 or linha >= chatVisiveis.len: return
  menuDaConversa(chatVisiveis[linha], hwndListConv)

proc abrirMenuConversaAberta() =
  ## Botão "Mais opções" da conversa aberta: o mesmo menu da tecla Aplicação na lista.
  let idx = chatIds.find(chatAbertoId)
  if idx < 0:
    falar("Esta conversa não está na lista.")
    return
  menuDaConversa(idx, hwndBtnMaisOpcoes)

proc menuDaConversa(idx: int, focoDepois: HWND) =
  if idx < 0 or idx >= chatIds.len or idx >= chatNomes.len: return
  var totalFix = 0
  for fx in chatFix:
    if fx: inc totalFix
  let info = ConversaInfo(id: chatIds[idx], nome: chatNomes[idx], grupo: ehGrupoId(chatIds[idx]),
                          arquivada: idx < chatArq.len and chatArq[idx],
                          silenciadaAte: (if idx < chatSilAte.len: chatSilAte[idx] else: 0'i64),
                          fixada: idx < chatFix.len and chatFix[idx], totalFixadas: totalFix,
                          grupoFlags: (if idx < chatGrupoFlags.len: chatGrupoFlags[idx] else: ""),
                          bloqueado: idx < chatBloqueado.len and chatBloqueado[idx],
                          canal: ehCanalId(chatIds[idx]))
  var duracao = dsNenhuma
  let acao = escolherAcaoConversa(hwndPai, info, duracao)
  var apagarMidias = false
  if acao == acLimparConversa and not perguntarLimpar(hwndPai, info.nome, apagarMidias):
    discard SetFocus(focoDepois)
    return
  if acao == acAdicionarMembros:
    var numeros, nomesC: seq[string]
    contatosParaEscolher(numeros, nomesC)
    let marcados = escolherContatos(hwndPai, "Adicionar membros a " & info.nome, nomesC)
    var escolhidos: seq[string]
    for k in marcados:
      if k >= 0 and k < numeros.len: escolhidos.add numeros[k]
    adicionarMembros(info, escolhidos)
    discard SetFocus(focoDepois)
    return
  if acao != acNenhuma:
    aplicarEfeitoConv(info, executarAcaoConversa(hwndPai, acao, info, duracao, apagarMidias))
  discard SetFocus(focoDepois)

proc focarListaFixadas() =
  ## Tab / Shift+Tab chegando na área: começa sempre pela mais recente.
  if SendMessageW(hwndListFix, LB_GETCOUNT, 0, 0).int > 0:
    discard SendMessageW(hwndListFix, LB_SETCURSEL, 0, 0)
  discard SetFocus(hwndListFix)

proc fixadaSelecionada(): int =
  let r = SendMessageW(hwndListFix, LB_GETCURSEL, 0, 0).int
  if r >= 0 and r < fixLinhaIds.len: r else: -1

proc carregarAteMsg(id: string): bool =
  ## A fixada é mais antiga que o histórico em memória: lê do SQLite local, numa só consulta, tudo o que
  ## vem antes da primeira mensagem carregada e acrescenta apenas o trecho até a procurada.
  if chatAbertoId.len == 0 or todasMsgs.len == 0 or todasMsgs[0].id.len == 0: return false
  try:
    let corpo = payloadMsgsLocal(chatAbertoId, LIMITE_BUSCA_FIXADA, todasMsgs[0].id)
    let p = corpo.split(SEP_GRUPO, 1)
    if p.len < 2: return false
    let velhas = msgsDoCorpo(p[1])
    var pos = -1
    for k in countdown(velhas.len - 1, 0):
      if velhas[k].id == id:
        pos = k
        break
    if pos < 0: return false
    var novas: seq[MsgUi]
    let comparar = min(todasMsgs.len, 100)   # repetidas só existem na borda
    for k in pos ..< velhas.len:
      var repetida = false
      for i in 0 ..< comparar:
        if mesmaMsg(todasMsgs[i], velhas[k]):
          repetida = true
          break
      if not repetida: novas.add velhas[k]
    if novas.len == 0: return false
    todasMsgs = novas & todasMsgs
    return true
  except Exception:
    return false

proc irParaMsgId(id: string): bool =
  ## Leva o foco para a mensagem `id` na lista da conversa (carrega do SQLite se for antiga). false = não achou.
  if id.len == 0 or chatAbertoId.len == 0: return false
  var i = indiceTodas(id)
  if i < 0 and carregarAteMsg(id): i = indiceTodas(id)
  if i < 0: return false
  let ini = indiceTodas(idPrimeiraVisivel)
  var linha = -1
  if ini >= 0 and i >= ini: linha = linhaDaMsg(i - ini)
  if linha < 0:
    reconstruirLista(max(0, i - 20), id, false, false)
  else:
    discard SendMessageW(hwndListMsg, LB_SETCURSEL, linha.WPARAM, 0)
    atualizarBotaoReproduzir()
  discard SetFocus(hwndListMsg)
  true

proc irParaResultadoBusca(pos: int) =
  if pos < 0 or pos >= achadosIds.len: return
  achadosPos = pos
  let prefixo = "Resultado " & $(pos + 1) & " de " & $achadosIds.len & ". "
  if irParaMsgId(achadosIds[pos]):
    let r = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
    falar(prefixo & (if r >= 0: listaTexto(hwndListMsg, r) else: achadosLinhas[pos]))
  else:
    falar(prefixo & achadosLinhas[pos] & ". Essa mensagem é antiga demais para mostrar na conversa.")

proc abrirDadosDaConversa() =
  ## Enter em "Dados da conversa" no cabeçalho: janela com Geral, Mídia, Áudios, Documentos, Links, Favoritas
  ## e Participantes (grupo). Ao fechar com "Ir para a mensagem" ou "Conversar", a ação continua aqui.
  if chatAbertoId.len == 0: return
  let r = mostrarDadosConversaCompleta(hwndPai, chatAbertoId, chatAbertoNome, telefoneDaConversa(),
                                       ehGrupoId(chatAbertoId))
  case r.acao
  of adcIrMensagem:
    if irParaMsgId(r.msgId):
      let i = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
      if i >= 0: falar(listaTexto(hwndListMsg, i))
    else:
      falar("Essa mensagem é antiga demais para mostrar na conversa.")
      discard SetFocus(hwndLblMsg)
  of adcConversar:
    let num = r.participante.split('@')[0]
    var id = r.participante
    var nome = r.nome
    for i in 0 ..< chatIds.len:
      if chatIds[i] == r.participante or chatIds[i].split('@')[0] == num:
        id = chatIds[i]
        if i < chatNomes.len: nome = chatNomes[i]
        break
    abrirChat(id, nome)
    falar("Conversa com " & nome & ".")
  of adcNenhuma:
    discard SetFocus(hwndLblMsg)

proc abrirBuscaNaConversa() =
  if chatAbertoId.len == 0:
    falar("Abra uma conversa primeiro.")
    return
  let r = buscarNaConversa(hwndPai, chatAbertoId, chatAbertoNome, if achadosChat == chatAbertoId: achadosTermo else: "")
  if r.termo.len > 0:
    achadosTermo = r.termo
    achadosIds = r.ids
    achadosLinhas = r.linhas
    achadosChat = chatAbertoId
    achadosPos = -1
  if r.escolha >= 0:
    irParaResultadoBusca(r.escolha)
  else:
    discard SetFocus(hwndListMsg)

proc andarNaBusca(passo: int) =
  ## F3 = próximo resultado (mais antigo), Shift+F3 = anterior (mais novo).
  if achadosChat != chatAbertoId or achadosIds.len == 0:
    falar("Nenhuma busca nesta conversa. Ctrl+Shift+F para buscar.")
    return
  let novo = achadosPos + passo
  if novo < 0:
    falar("Este é o resultado mais novo. " & $achadosIds.len & " resultados para " & achadosTermo & ".")
    return
  if novo >= achadosIds.len:
    falar("Não há mais resultados para " & achadosTermo & ".")
    return
  irParaResultadoBusca(novo)

proc irParaMsgFixada(id: string) =
  ## Enter numa fixada: leva o foco para essa mensagem na lista de mensagens da conversa.
  if id.len == 0 or chatAbertoId.len == 0: return
  var i = indiceTodas(id)
  if i < 0 and carregarAteMsg(id): i = indiceTodas(id)
  if i < 0:
    falar("Esta mensagem fixada não está no histórico carregado. Role a conversa para cima para carregar mais mensagens.")
    return
  let ini = indiceTodas(idPrimeiraVisivel)
  var linha = -1
  if ini >= 0 and i >= ini: linha = linhaDaMsg(i - ini)
  if linha < 0:
    reconstruirLista(max(0, i - 20), id, false, false)
  else:
    discard SendMessageW(hwndListMsg, LB_SETCURSEL, linha.WPARAM, 0)
    atualizarBotaoReproduzir()
  discard SetFocus(hwndListMsg)

proc irParaFixadaSelecionada() =
  let r = fixadaSelecionada()
  if r < 0:
    falar("Nenhuma mensagem fixada selecionada.")
    return
  irParaMsgFixada(fixLinhaIds[r])

proc desafixarFixadaSelecionada() =
  let r = fixadaSelecionada()
  if r < 0: return
  let id = fixLinhaIds[r]
  desafixarMsg(chatAbertoId, id)
  atualizarFixadasUI()           # se era a última, a área some e o foco vai para as mensagens
  redesenharMsgsPorId(@[id])

proc abrirGrupoDaComunidade() =
  ## Enter na lista de grupos: avisos = volta para as mensagens; grupo onde já participo = abre; senão pede entrada.
  let r = SendMessageW(hwndListCom, LB_GETCURSEL, 0, 0).int
  if r < 0 or r >= comMapa.len: return
  let m = comMapa[r]
  if m == -1:
    discard SetFocus(hwndListMsg)
    falar("Avisos da comunidade.")
    return
  if m == -2:
    falar(listaTexto(hwndListCom, r))
    return
  let i = m
  if i >= comIds.len: return
  if comPart[i]:
    abrirChat(comIds[i], comNomes[i])
    falar("Grupo " & comNomes[i] & ".")
  else:
    if MessageBoxW(hwndPai, "Pedir para entrar no grupo " & comNomes[i] & "? Se o grupo exigir aprovação, um administrador precisará aceitar.",
                   "Entrar no grupo", MB_YESNO or MB_ICONQUESTION) == IDYES:
      falar("Enviando solicitação.")
      enviarComando(CMD_ENTRAR_SUBGRUPO, comIds[i] & SEP_CAMPO & comPaiAberta & SEP_CAMPO & chatAbertoId)

proc tratarTeclaChat*(msg: MSG, foco: HWND): bool =
  if foco == hwndEditMsg and msg.message == WM_PASTE:
    if processarAreaDeTransferenciaNoCampo():
      return true

  if (foco == hwndListMsg or foco == hwndListFix or foco == hwndListCom) and msg.message == WM_CHAR and (msg.wParam == VK_SPACE.WPARAM or msg.wParam == VK_RETURN.WPARAM):
    return true

  if (foco == hwndEditMsg or foco == hwndListMencoes) and msg.message == WM_CHAR and mencoesAberto:
    if msg.wParam in [VK_RETURN.WPARAM, VK_TAB.WPARAM, VK_ESCAPE.WPARAM, 10.WPARAM, 13.WPARAM]:
      return true

  if foco == hwndEditMsg and mencoesAberto and
     (msg.message == WM_LBUTTONUP or (msg.message == WM_KEYUP and
      msg.wParam in [VK_LEFT.WPARAM, VK_RIGHT.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM])):
    let texto = getWinText(hwndEditMsg)
    var selIni, selFim: DWORD
    discard SendMessageW(hwndEditMsg, EM_GETSEL, cast[WPARAM](selIni.addr), cast[LPARAM](selFim.addr))
    let curByte = utf16ParaByteUtf8(texto, selFim.int)
    var iniArroba = -1
    var termo = ""
    if not capturarTermoMencao(texto, curByte, iniArroba, termo) and
       not (mencaoEncadeada and curByte == mencaoInicioByte):
      fecharSeletorMencoes(false)
    return false

  if msg.message != WM_KEYDOWN: return false

  let ctrlOn = (GetKeyState(VK_CONTROL) and 0x8000) != 0
  let altOn = (GetKeyState(VK_MENU) and 0x8000) != 0

  let shiftOn = (GetKeyState(VK_SHIFT) and 0x8000) != 0
  let repetidaTecla = (msg.lParam and (1 shl 30)) != 0

  # --- seletor incremental de menções (`@`) mantendo foco no campo de edição ---
  if mencoesAberto and (foco == hwndEditMsg or foco == hwndListMencoes) and not altOn:
    if msg.wParam == VK_DOWN and not ctrlOn and not shiftOn:
      navegarSeletorMencoes(1)
      return true
    if msg.wParam == VK_UP and not ctrlOn and not shiftOn:
      navegarSeletorMencoes(-1)
      return true
    if msg.wParam == VK_ESCAPE and not ctrlOn:
      fecharSeletorMencoes(true)
      discard SetFocus(hwndEditMsg)
      return true
    if msg.wParam == VK_TAB:
      if not ctrlOn and not shiftOn:
        if not repetidaTecla: confirmarMencaoSelecionada(false)
        discard SetFocus(hwndEditMsg)
        return true
      fecharSeletorMencoes(false)
    if msg.wParam == VK_RETURN and not shiftOn:
      if not repetidaTecla: confirmarMencaoSelecionada(ctrlOn)
      discard SetFocus(hwndEditMsg)
      return true

  # --- mensagem de voz: Ctrl+R inicia / finaliza e envia, Espaço pausa e retoma, Esc cancela ---
  if ctrlOn and not altOn and not shiftOn and msg.wParam == ord('R').WPARAM:
    if mencoesAberto: fecharSeletorMencoes(false)
    if chatAbertoId.len == 0:
      if not repetidaTecla: falar("Abra uma conversa primeiro.")
    elif not repetidaTecla:
      if not bloqueadoSomenteLeitura(): atalhoGravacao(foco)
    return true
  if chatAbertoId.len > 0 and estadoVoz == 1 and not ctrlOn and not altOn and msg.wParam == VK_SPACE:
    if not repetidaTecla: discard alternarPausaGravacao()
    return true

  # --- ligações: Control L = voz, Control Shift L = vídeo, Control D = microfone (durante a ligação) ---
  if ctrlOn and not altOn and msg.wParam == ord('L').WPARAM:
    if not repetidaTecla: ligarDaConversa(shiftOn)
    return true
  if ctrlOn and not altOn and not shiftOn and msg.wParam == ord('D').WPARAM and chamadaAtiva():
    if not repetidaTecla: alternarMicrofoneLigacao()
    return true
  # Cabeçalho do contato: nome -> dados da conversa -> chamadas de voz e vídeo.
  if foco == hwndLblMsg and chatAbertoId.len > 0 and not ctrlOn and not altOn and not shiftOn:
    if msg.wParam == VK_RIGHT or msg.wParam == VK_DOWN:
      navegarItemContato(1)
      return true
    if msg.wParam == VK_LEFT or msg.wParam == VK_UP:
      navegarItemContato(-1)
      return true
    if msg.wParam == VK_RETURN:
      if not repetidaTecla:
        case itemLigacao
        of 0: falar(textoContatoBase)
        of 1: abrirDadosDaConversa()
        of 2, 3: ligarDaConversa(itemLigacao == 3)
        else: discard
      return true

  # --- pesquisa ---
  if foco == hwndEditBusca and not altOn and not ctrlOn:
    if msg.wParam == VK_DOWN:
      if chatVisiveis.len > 0 or statusGruposVisiveis.len > 0:
        discard SetFocus(hwndListConv)
        if SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int < 0:
          discard SendMessageW(hwndListConv, LB_SETCURSEL, 0, 0)
      else:
        falar(textoContagemConversas())
      return true
    if msg.wParam == VK_UP:
      return true                      # é o topo: não deixa o Windows pular para outro controle
    if msg.wParam == VK_RETURN:
      dispararBuscaConteudo(true)
      return true
    if msg.wParam == VK_ESCAPE:
      if getWinText(hwndEditBusca).len > 0:
        setWinText(hwndEditBusca, "")
        falar("Pesquisa limpa.")
      else:
        discard SetFocus(hwndListConv)
      return true
  # --- opções das conversas: botão (Enter, Espaço ou seta para baixo) e tecla Aplicação na lista ---
  if foco == hwndBtnOpcoesLista and not ctrlOn and not altOn and not shiftOn and
     (msg.wParam == VK_RETURN or msg.wParam == VK_SPACE or msg.wParam == VK_DOWN):
    if not repetidaTecla: abrirMenuLista()
    return true
  if foco == hwndListConv and msg.wParam == VK_APPS and not ctrlOn and not altOn:
    if not repetidaTecla: abrirMenuConversa()
    return true
  # seta para cima na primeira conversa -> pesquisar (como no WhatsApp)
  if foco == hwndListConv and msg.wParam == VK_UP and not ctrlOn and not altOn and not shiftOn:
    if SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int <= 0:
      discard SetFocus(hwndEditBusca)
      falar(rotuloBuscaAtual() & ".")
      return true
  if chatAbertoId.len > 0 and ctrlOn and shiftOn and not altOn and msg.wParam == ord('F').WPARAM:
    if not repetidaTecla: abrirBuscaNaConversa()
    return true
  if chatAbertoId.len > 0 and msg.wParam == VK_F3 and not ctrlOn and not altOn:
    if not repetidaTecla: andarNaBusca(if shiftOn: -1 else: 1)
    return true
  if ctrlOn and not altOn and msg.wParam == ord('F').WPARAM and foco != hwndEditMsg:
    discard SetFocus(hwndEditBusca)
    falar(rotuloBuscaAtual() & ".")
    return true

  if ctrlOn and not altOn:
    # Ctrl+1..4 = guias (Conversas, Ligações, Status, Canais); Ctrl+Shift+1..4 = filtros da guia Conversas.
    let k = msg.wParam.int
    let n =
      if k >= ord('1') and k <= ord('9'): k - ord('1')
      elif k >= VK_NUMPAD1 and k <= VK_NUMPAD9: k - VK_NUMPAD1
      else: -1
    if n >= 0 and n < (if shiftOn: FILTROS.len else: GUIAS.len):
      if not repetidaTecla:
        if shiftOn: selecionarFiltro(n, foco) else: selecionarGuia(n, foco)
      return true

  if foco == hwndEditMsg and not altOn and
     ((ctrlOn and msg.wParam == ord('V').WPARAM) or (shiftOn and not ctrlOn and msg.wParam == VK_INSERT)):
    if processarAreaDeTransferenciaNoCampo():
      return true

  if msg.wParam == VK_ESCAPE:
    if estadoVoz != 0:
      let estavaGravando = estadoVoz == 1
      descartarVoz(true, false)
      ajustarFocoVoz(foco)
      falar(if estavaGravando: "Gravação cancelada." else: "Gravação descartada.")
      return true
    if modoSel:
      alternarModoSel()
      return true
    if modoEnvio != meNormal:
      sairModoEnvio(true)
      discard SetFocus(hwndEditMsg)
      return true
    if chatAbertoId.len > 0 or foco != hwndListConv:
      sairModoEnvio(false)
      fecharSeletorMencoes(false)
      if chatAbertoId.len > 0:
        rascunhos[chatAbertoId] = getWinText(hwndEditMsg)
        if mencoesAtivas.len > 0: rascunhosMencoes[chatAbertoId] = mencoesAtivas
        else: rascunhosMencoes.del(chatAbertoId)
      mencoesAtivas.setLen(0)
      msgIdAguardandoDownload = ""
      pararReproducao()
      atualizarBotaoReproduzir()
      enviarComando(CMD_FECHAR_CHAT)
      itemLigacao = 0
      chatAbertoId = ""
      chatAbertoProprio = false
      limparFila()
      resetarHistorico()
      ultimoPayloadMsgs = ""
      mostrarPainelMsg(false)
      fixadasChat.setLen(0)
      atualizarFixadasUI()
      discard SetFocus(hwndListConv)
      falar(if abaStatusAtiva(): "Status." else: "Conversas.")
      return true

  # --- emojis: Ctrl+Shift+E (não conflita com Ctrl+E de encaminhar) ---
  if ctrlOn and shiftOn and not altOn and msg.wParam == ord('E').WPARAM:
    if not repetidaTecla: abrirSeletorEmojisConversa()
    return true

  if foco == hwndListMsg and not altOn:
    let repetida = (msg.lParam and (1 shl 30)) != 0
    if msg.wParam == ord('E').WPARAM and ctrlOn and not shiftOn:
      if not repetida: encaminharAlvos()
      return true
    if msg.wParam == ord('T').WPARAM and ctrlOn and not shiftOn:
      if not repetida: transcreverMensagemSelecionada()
      return true
    if msg.wParam == VK_SPACE and ctrlOn:
      if not repetida: marcarMsgFocada()
      return true
    if (msg.wParam == ord('M').WPARAM and not ctrlOn) or (msg.wParam == VK_SPACE and modoSel):
      if not repetida: marcarMsgFocada()
      return true

  if chatAbertoId.len > 0 and (msg.wParam == ord('E').WPARAM or msg.wParam == ord('e').WPARAM) and
     (foco == hwndListMsg or foco == hwndLblMsg or foco == hwndBtnMaisOpcoes or foco == hwndBtnReprod or
      foco == hwndBtnEmojis or foco == hwndBtnAnexar or foco == hwndBtnEnviar or foco == hwndBtnGravar):
    if not ctrlOn and not altOn:
      discard SetFocus(hwndEditMsg)
      return true

  if foco == hwndListMsg and ctrlOn and not altOn:
    if msg.wParam == VK_HOME:
      irParaMaisAntiga()
      return true
    if msg.wParam == VK_END:
      irParaMaisRecente()
      return true
  if foco == hwndListMsg and (msg.wParam == VK_UP or msg.wParam == VK_PRIOR) and not ctrlOn and not altOn:
    if subirMensagens(): return true

  # --- área "Mensagens fixadas": Enter vai até a mensagem, Delete desafixa ---
  if foco == hwndListFix and chatAbertoId.len > 0 and not altOn and not ctrlOn and not shiftOn:
    if msg.wParam == VK_RETURN:
      if not repetidaTecla: irParaFixadaSelecionada()
      return true
    if msg.wParam == VK_DELETE:
      if not repetidaTecla: desafixarFixadaSelecionada()
      return true

  # --- área "Grupos da comunidade": Enter abre o grupo ou pede entrada ---
  if foco == hwndListCom and chatAbertoId.len > 0 and not altOn and not ctrlOn and not shiftOn:
    if msg.wParam == VK_RETURN:
      if not repetidaTecla: abrirGrupoDaComunidade()
      return true

  if msg.wParam == VK_TAB:
    if foco == hwndLblMsg and itemLigacao != 0:   # saiu do controle: volta a mostrar o nome do contato
      itemLigacao = 0
      mostrarItemContato()
    let shift = (GetKeyState(VK_SHIFT) and 0x8000) != 0
    var cadeia: seq[HWND] = @[hwndEditMsg]
    cadeia.add botoesBarra()
    for i in 0 ..< min(ctlItens.len, ctlRemover.len):
      cadeia.add ctlItens[i]
      cadeia.add ctlRemover[i]
    let pos = cadeia.find(foco)
    if pos >= 0:
      if shift:
        if pos == 0:
          discard SetFocus(hwndListMsg)
          let total = SendMessageW(hwndListMsg, LB_GETCOUNT, 0, 0).int
          if total > 0 and SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int < 0:
            discard SendMessageW(hwndListMsg, LB_SETCURSEL, (total - 1).WPARAM, 0)
        else:
          discard SetFocus(cadeia[pos - 1])
      else:
        if pos == cadeia.len - 1:
          return true
        else:
          discard SetFocus(cadeia[pos + 1])
      return true
    if shift:
      for i in 0 ..< ctlItens.len:
        if foco == ctlItens[i]:
          if i == 0: discard SetFocus(hwndBtnGravar)
          else: discard SetFocus(ctlRemover[i - 1])
          return true
        if foco == ctlRemover[i]:
          discard SetFocus(ctlItens[i])
          return true
      if foco == hwndLblMsg or foco == hwndBtnMaisOpcoes:
        return true
      elif foco == hwndListFix:
        discard SetFocus(hwndLblMsg)
        return true
      elif foco == hwndListCom:
        if fixadasVisiveis() and IsWindowVisible(hwndListFix) != 0: focarListaFixadas()
        else: discard SetFocus(hwndLblMsg)
        return true
      elif foco == hwndListMsg:
        if comAvisos and IsWindowVisible(hwndListCom) != 0: focarListaCom()
        elif fixadasVisiveis() and IsWindowVisible(hwndListFix) != 0: focarListaFixadas()
        else: discard SetFocus(hwndLblMsg)
        return true
      elif foco == hwndEditMsg:
        discard SetFocus(hwndListMsg)
        let total = SendMessageW(hwndListMsg, LB_GETCOUNT, 0, 0).int
        if total > 0:
          var sel = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
          if sel < 0 or sel >= total: sel = total - 1
          discard SendMessageW(hwndListMsg, LB_SETCURSEL, sel.WPARAM, 0)
        return true
      elif foco == hwndBtnGravar:
        discard SetFocus(hwndBtnEnviar)
        return true
      elif foco == hwndBtnEnviar:
        discard SetFocus(hwndBtnAnexar)
        return true
      elif foco == hwndBtnAnexar:
        discard SetFocus(hwndBtnEmojis)
        return true
      elif foco == hwndBtnEmojis:
        discard SetFocus(hwndEditMsg)
        return true
      elif foco == hwndBtnReprod:
        discard SetFocus(hwndBtnAnexar)
        return true
    else:
      for i in 0 ..< ctlItens.len:
        if foco == ctlItens[i]:
          discard SetFocus(ctlRemover[i])
          return true
        if foco == ctlRemover[i]:
          if i + 1 < ctlItens.len:
            discard SetFocus(ctlItens[i + 1])
          else:
            return true
          return true
      if foco == hwndBtnGravar and ctlItens.len > 0:
        discard SetFocus(ctlItens[0])
        return true
      if foco == hwndLblMsg:
        if fixadasVisiveis() and IsWindowVisible(hwndListFix) != 0: focarListaFixadas()
        elif comAvisos and IsWindowVisible(hwndListCom) != 0: focarListaCom()
        else: discard SetFocus(hwndListMsg)
        return true
      elif foco == hwndListFix:
        if comAvisos and IsWindowVisible(hwndListCom) != 0: focarListaCom()
        else: discard SetFocus(hwndListMsg)
        return true
      elif foco == hwndBtnMaisOpcoes or foco == hwndListCom:
        discard SetFocus(hwndListMsg)
        return true
      elif foco == hwndListMsg:
        if somenteLeituraCom(): return true
        discard SetFocus(hwndEditMsg)
        return true
      elif foco == hwndEditMsg:
        discard SetFocus(hwndBtnEmojis)
        return true
      elif foco == hwndBtnEmojis:
        discard SetFocus(hwndBtnAnexar)
        return true
      elif foco == hwndBtnAnexar:
        discard SetFocus(hwndBtnEnviar)
        return true
      elif foco == hwndBtnEnviar:
        discard SetFocus(hwndBtnGravar)
        return true
      elif foco == hwndBtnGravar or foco == hwndBtnReprod:
        return true

  if msg.wParam == VK_DELETE and not ctrlOn and not altOn:
    for i in 0 ..< ctlItens.len:
      if foco == ctlItens[i] or foco == ctlRemover[i]:
        discard SendMessageW(hwndPai, WM_COMMAND, (ID_REMOVER_BASE + i).WPARAM, 0)
        return true

  if msg.wParam == VK_F5:
    if hwndTabs != 0 and abaVirtual() == ABA_STATUS:
      if not carregandoStatus:
        carregandoStatus = true
        enviarComando(CMD_LISTAR_STATUS)
      falar("Atualizando status.")
      return true
    enviarComando(CMD_ATUALIZAR)
    falar("Atualizando conversas.")
    return true

  if foco == hwndListMsg and msg.wParam == VK_APPS:
    if not repetidaTecla: abrirMenuMensagem()
    return true

  if foco == hwndListMsg and msg.wParam == VK_DELETE and not ctrlOn and not shiftOn and not altOn:
    if not repetidaTecla: apagarAlvos()
    return true

  if foco == hwndListMsg and msg.wParam == ord('V').WPARAM and not ctrlOn and not altOn:
    # V sobe e Shift+V desce a velocidade; fica salva para os próximos áudios (menos na prévia da gravação).
    falar(mudarVelocidade(if shiftOn: -1 else: 1))
    if msgIdTocandoAtual != "previa": definirVelocidadeAudio(velocidadeAtual.float)
    return true

  if tocando and foco != hwndEditMsg and (msg.wParam == VK_RIGHT or msg.wParam == VK_LEFT) and
     (GetKeyState(VK_SHIFT) and 0x8000) != 0:
    let passo = if (GetKeyState(VK_CONTROL) and 0x8000) != 0: 30.0 else: 5.0
    buscarNoAudioAtual(if msg.wParam == VK_RIGHT: passo else: -passo)
    return true

  if tocando and foco == hwndListMsg and msg.wParam == ord('T').WPARAM:
    let t = textoPosicaoAudio()
    if t.len > 0: falar(t)
    return true

  if foco == hwndListMsg and (msg.wParam == VK_RETURN or msg.wParam == VK_SPACE):
    if (msg.lParam and (1 shl 30)) == 0:
      let idx = indiceMsgSelecionada()
      if idx >= 0 and idx < msgsAtuais.len:
        if msg.wParam == VK_RETURN and msgEhImagemVideo(msgsAtuais[idx]):
          visualizarMidia(msgsAtuais[idx])
        elif msg.wParam == VK_RETURN and msgEhEnquete(msgsAtuais[idx]):
          abrirEnquete(msgsAtuais[idx].id)
        elif msgEhFigurinha(msgsAtuais[idx]):
          tocarFigurinha(msgsAtuais[idx])
        elif msgEhReproduzivel(msgsAtuais[idx]):
          reproduzirMensagemSelecionada()
        elif msg.wParam == VK_RETURN and qtdLinksMsg(msgsAtuais[idx]) > 0:
          abrirLinkDaMensagem(msgsAtuais[idx], shiftOn)   # Shift+Enter mostra o aviso mesmo com "não perguntar mais"
        elif msg.wParam == VK_RETURN and podeCopiar(msgsAtuais[idx]):
          lerTextoCompleto(msgsAtuais[idx])
        else:
          falar(listaTexto(hwndListMsg, SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int))
    return true

  if msg.wParam == VK_RETURN or msg.wParam == VK_SPACE:
    if foco == hwndListConv:
      if msg.wParam == VK_RETURN:
        abrirConversaSelecionada()
        return true
    if foco == hwndEditMsg:
      if msg.wParam == VK_RETURN:
        if (GetKeyState(VK_SHIFT) and 0x8000) != 0: return false
        enviarTexto()
        return true
    # Aciona botões da barra e anexos tanto com Enter quanto com Espaço
    for b in @[hwndBtnReprod, hwndBtnEmojis, hwndBtnAnexar, hwndBtnEnviar, hwndBtnGravar, hwndBtnDescartar] & ctlRemover:
      if foco == b:
        if (msg.lParam and (1 shl 30)) == 0:
          discard SendMessageW(foco, BM_CLICK, 0, 0)
        return true

  false

proc pedirDesconectar*() =
  ## Item do menu principal (Alt): pergunta e, se confirmado, desconecta o aparelho.
  if MessageBoxW(hwndPai, "Desconectar este aparelho do WhatsApp?", "Confirmar",
                 MB_YESNO or MB_ICONQUESTION) == IDYES:
    enviarComando(CMD_SAIR)

proc tratarComandoChat*(id, code: int): bool =
  if id == ID_EDIT_BUSCA:
    if code == EN_MUDOU: aoDigitarBusca()
    return true
  if id == ID_EDIT_MSG:
    if code == EN_MUDOU: aoDigitarMsg()
    return true
  if id == ID_LIST_MENCOES:
    if code == LBN_DBLCLK:
      let idx = SendMessageW(hwndListMencoes, LB_GETCURSEL, 0, 0).int
      if idx >= 0 and idx < candidatosMencao.len:
        indiceMencao = idx
        confirmarMencaoSelecionada(false)
      discard SetFocus(hwndEditMsg)
      return true
    if code == LBN_SELCHANGE:
      let idx = SendMessageW(hwndListMencoes, LB_GETCURSEL, 0, 0).int
      if idx >= 0 and idx < candidatosMencao.len:
        indiceMencao = idx
        falar(candidatosMencao[idx].nomeExibicao & ", " & $(idx + 1) & " de " & $candidatosMencao.len)
      discard SetFocus(hwndEditMsg)
      return true
    return false
  if id >= ID_REMOVER_BASE and id < ID_REMOVER_BASE + MAX_FILA:
    let index = id - ID_REMOVER_BASE
    if index >= 0 and index < fila.len:
      let nomeRemovido = fila[index].nome
      removerAnexo(index)
      reconstruirControles(hwndPai, hFonteChat, painelMsgAberto)
      if ultimoLayoutW > 0: layoutChat(ultimoLayoutW, ultimoLayoutH)
      if fila.len > 0 and ctlRemover.len > 0:
        discard SetFocus(ctlRemover[min(index, min(fila.len, ctlRemover.len) - 1)])
      else: discard SetFocus(hwndEditMsg)
      falar("Removido " & nomeRemovido & ". " &
        (if fila.len == 0: "Fila vazia." else: $fila.len & " na fila."))
    return true

  if code == LBN_DBLCLK and id == ID_LIST_FIX:
    irParaFixadaSelecionada()
    return true
  if code == LBN_SELCHANGE and id == ID_LIST_FIX:
    if not leitorDeTelaAtivo():
      let idx = SendMessageW(hwndListFix, LB_GETCURSEL, 0, 0).int
      if idx >= 0: falar(listaTexto(hwndListFix, idx))
    return true
  if code == LBN_DBLCLK and id == ID_LIST_COM:
    abrirGrupoDaComunidade()
    return true
  if code == LBN_SELCHANGE and id == ID_LIST_COM:
    if not leitorDeTelaAtivo():
      let idx = SendMessageW(hwndListCom, LB_GETCURSEL, 0, 0).int
      if idx >= 0: falar(listaTexto(hwndListCom, idx))
    return true
  if code == LBN_DBLCLK and id == ID_LIST_CONV:
    abrirConversaSelecionada()
    return true
  if code == LBN_DBLCLK and id == ID_LIST_MSG:
    let idx = indiceMsgSelecionada()
    if idx >= 0 and idx < msgsAtuais.len and msgEhImagemVideo(msgsAtuais[idx]):
      visualizarMidia(msgsAtuais[idx])
    elif idx >= 0 and idx < msgsAtuais.len and msgEhEnquete(msgsAtuais[idx]):
      abrirEnquete(msgsAtuais[idx].id)
    elif idx >= 0 and idx < msgsAtuais.len and msgEhFigurinha(msgsAtuais[idx]):
      tocarFigurinha(msgsAtuais[idx])
    elif idx >= 0 and idx < msgsAtuais.len and not msgEhReproduzivel(msgsAtuais[idx]) and
         qtdLinksMsg(msgsAtuais[idx]) > 0:
      abrirLinkDaMensagem(msgsAtuais[idx])
    else:
      reproduzirMensagemSelecionada()
    return true
  if code == LBN_SELCHANGE and id == ID_LIST_CONV:
    if not leitorDeTelaAtivo():
      let idx = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
      if idx >= 0: falar(listaTexto(hwndListConv, idx))
    return true
  if code == LBN_SELCHANGE and id == ID_LIST_MSG:
    atualizarBotaoReproduzir()
    if not leitorDeTelaAtivo():
      let idx = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
      if idx >= 0: falar(listaTexto(hwndListMsg, idx))
    return true

  case id
  of ID_BTN_OPCOES_LISTA:
    abrirMenuLista()
    return true
  of ID_BTN_MAIS_OPCOES:
    abrirMenuConversaAberta()
    return true
  of ID_BTN_REPROD:
    if estadoVoz == 2: reproduzirPrevia()
    else: reproduzirMensagemSelecionada()
    return true
  of ID_BTN_DESCARTAR:
    descartarVoz()
    return true
  of ID_BTN_EMOJIS:
    abrirSeletorEmojisConversa()
    return true
  of ID_BTN_ANEXAR:
    escolherAnexoComMenu()
    return true
  of ID_BTN_ENVIAR:
    enviarTexto()
    return true
  of ID_BTN_GRAVAR:
    alternarGravacao()
    return true
  else:
    return false
