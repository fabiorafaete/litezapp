## Tela de Chat e Regras de Navegação Acessível Limpa.
import winim/lean
import std/[strutils, os, tables, sets, json]
import acessibilidade, winutil, wppapi, audio, msgstatus, msgacoes, msgmenu, anexos, sons, janelachamada
import convmenu, convregras, emojiview, mencoes, transcricao, statusplayer, contatos, novaconversa, novostatus
from linkregras import contarLinks, rotuloLinks, definirConfirmarAbertura, abrirArquivoMidia
from std/times import epochTime
from std/algorithm import sort
from chamadas import ROTULO_ITEM_VOZ, ROTULO_ITEM_VIDEO, TEXTO_PROPRIO_NUMERO
from registro import registrarExcecao
from dados import dirDados, StatusMetaInfo, alternarReacaoMsg, formatarReacoesMsg, minhaReacaoNaMsg
from banco import lerTranscricaoBanco, DURACAO_STATUS_SEG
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
  ID_TAB_CONV        = 232   # abas: Todas / Não lidas / Grupos
  ID_BTN_OPCOES_LISTA = 233  # botão "Mais opções das conversas"
  ID_BTN_NOVO_STATUS  = 234  # botão "Novo status" (exibido apenas na guia Status)
  TIMER_BUSCA_ID     = 2     # espera 0,6 s sem digitar para pesquisar dentro das mensagens
  EN_MUDOU           = 0x0300
  # mensagens do controle de abas (SysTabControl32), definidas aqui para não depender de outro módulo
  TABM_INSERIR       = 0x133E   # TCM_INSERTITEMW
  TABM_LER_SEL       = 0x130B   # TCM_GETCURSEL
  TABM_DEF_SEL       = 0x130C   # TCM_SETCURSEL
  TABN_MUDOU         = -551'i32 # TCN_SELCHANGE
  ABAS = ["Todas", "Não lidas", "Grupos", "Arquivadas", "Ligações", "Status"]
  ABA_STATUS = 5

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
    fromMe: bool   ## status publicado por mim
    viewCount: int ## total de visualizações conhecidas (meu status)
    curtidasCount: int ## total de curtidas ❤️ recebidas (meu status)
    reacaoMinha: string ## curtida ❤️ enviada por mim neste status
    corFundo, corTexto: uint32
  GrupoStatusUi = object
    contato: string
    visto: bool    ## true só quando TODOS os status dela já foram vistos
    fromMe: bool   ## grupo "Meu status" (sempre no topo)
    indices: seq[int]

proc naoVistosDoGrupo(g: GrupoStatusUi, itens: seq[ItemStatusUi]): int =
  for ix in g.indices:
    if ix >= 0 and ix < itens.len and not itens[ix].visto:
      inc result

proc textoLinhaGrupoStatus(g: GrupoStatusUi, itens: seq[ItemStatusUi]): string =
  if g.fromMe:
    let n = g.indices.len
    var maxViews = 0
    var maxCurt = 0
    for ix in g.indices:
      if ix >= 0 and ix < itens.len:
        if itens[ix].viewCount > maxViews: maxViews = itens[ix].viewCount
        if itens[ix].curtidasCount > maxCurt: maxCurt = itens[ix].curtidasCount
    let hora = if n > 0 and g.indices[^1] >= 0 and g.indices[^1] < itens.len: itens[g.indices[^1]].horario else: ""
    result = "Meu status — " & (if n == 1: "1 atualização" else: $n & " atualizações")
    if hora.len > 0: result &= " — " & hora
    if maxViews == 1: result &= " — 1 visualização"
    elif maxViews > 1: result &= " — " & $maxViews & " visualizações"
    if maxCurt == 1: result &= " — ❤️ 1 curtida"
    elif maxCurt > 1: result &= " — ❤️ " & $maxCurt & " curtidas"
    return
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
  ID_STATUS_TEXTO = 250
  ID_STATUS_VISTOS = 251
  ID_STATUS_EXCLUIR = 252
  ID_STATUS_RESPONDER = 253
  ID_STATUS_RESP_EDIT = 254
  ID_STATUS_RESP_ENVIAR = 255
  ID_STATUS_RESP_CANCELAR = 256
  ID_STATUS_RESP_VOZ = 257
  ID_STATUS_RESP_REPROD = 258
  ID_STATUS_RESP_EMOJIS = 259
  ID_STATUS_CURTIR = 260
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
  hwndBtnStatusAnterior, hwndBtnStatusPausar, hwndBtnStatusProximo: HWND
  hwndBtnStatusVistos, hwndBtnStatusExcluir: HWND
  hwndBtnStatusResponder, hwndBtnStatusCurtir: HWND
  hwndLblRespStatus, hwndEditRespStatus, hwndBtnRespEmojisStatus, hwndBtnRespVozStatus,
    hwndBtnRespReprodStatus, hwndBtnRespEnviarStatus, hwndBtnRespCancelarStatus: HWND
  hwndLblVolumeStatus, hwndTrackVolumeStatus: HWND
  statusRespAberta = false
  statusPausadoParaResposta = false
  statusVozEstado = 0          ## 0 = normal, 1 = gravando resposta, 2 = gravação pronta
  statusVozArq = ""
  focarMeuStatusAoAtualizar = false
  statusExcluindoId = ""
  statusConsultandoVistosId = ""
  statusRespondendoId = ""
  statusCurtidaPrev = initTable[string, string]()
  itensStatus: seq[ItemStatusUi]
  gruposStatus: seq[GrupoStatusUi]
  carregandoStatus = false
  statusGrupoAtual = -1        ## grupo (pessoa) selecionado para reprodução, -1 = nenhum
  statusIdxAtual = -1          ## índice dentro de gruposStatus[statusGrupoAtual].indices
  statusGrupoVeioDeRecentes = false ## true se o contato aberto veio de Atualizações Recentes (não lidos)
  filaRecentesSessao: seq[string]   ## chaves (minúsculas) dos contatos na fila de não lidos da sessão
  posFilaRecentesSessao = -1        ## posição atual em filaRecentesSessao
  statusVistos: HashSet[string]   ## messageId dos Status já vistos (otimista + legado); sincronizado com SQLite
  statusVistosCarregado = false
  statusGruposVisiveis: seq[int] ## índices de gruposStatus mostrados em hwndListConv na aba Status
  ultimoErroStatusLista = ""
  statusSincronizadoUmaVez = false
  statusRemovidosRecentes = initTable[string, float]()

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
proc abaStatusAtiva*(): bool
proc aplicarSelecaoAba(anunciarSempre: bool)
proc ehConversaPropria*(id: string): bool
proc buscarEmMapaPorId(mapa: Table[string, string], id: string): string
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
  let comResp = statusRespAberta
  let altResp = if not comResp: 0 elif statusVozEstado == 0: 112 else: 64
  let altTexto = if comTexto: 100 else: 0
  let hCanvas = max(90, h - 192 - altTexto - altResp)
  mover(hwndCanvasStatus, xDet, 44, wDet, hCanvas)
  var yPos = 44 + hCanvas + 6
  if comTexto:
    mover(hwndLblTextoStatus, xDet, yPos, wDet, 18)
    mover(hwndEditTextoStatus, xDet, yPos + 20, wDet, 76)
    yPos += altTexto
  if comResp:
    mover(hwndLblRespStatus, xDet, yPos, wDet, 18)
    if statusVozEstado == 0:
      mover(hwndEditRespStatus, xDet, yPos + 20, wDet, 52)
      let yB = yPos + 76
      mover(hwndBtnRespEmojisStatus, xDet, yB, 90, 30)
      mover(hwndBtnRespVozStatus, xDet + 98, yB, 140, 30)
      mover(hwndBtnRespEnviarStatus, xDet + 246, yB, 96, 30)
      mover(hwndBtnRespCancelarStatus, xDet + 350, yB, 96, 30)
    else:
      let yB = yPos + 22
      if statusVozEstado == 1:
        mover(hwndBtnRespVozStatus, xDet, yB, 150, 30)
        mover(hwndBtnRespCancelarStatus, xDet + 158, yB, 110, 30)
      else:
        mover(hwndBtnRespReprodStatus, xDet, yB, 160, 30)
        mover(hwndBtnRespEnviarStatus, xDet + 168, yB, 96, 30)
        mover(hwndBtnRespCancelarStatus, xDet + 272, yB, 100, 30)
  let yBtn = h - 96
  mover(hwndBtnStatusAnterior, xDet, yBtn, bw, 30)
  mover(hwndBtnStatusPausar, xDet + bw + 8, yBtn, bw, 30)
  mover(hwndBtnStatusProximo, xDet + 2 * (bw + 8), yBtn, bw, 30)
  mover(hwndLblVolumeStatus, xDet + 3 * (bw + 8), yBtn, 70, 30)
  mover(hwndTrackVolumeStatus, xDet + 3 * (bw + 8) + 74, yBtn, max(100, wDet - 3 * (bw + 8) - 74), 30)
  mover(hwndBtnStatusVistos, xDet, h - 42, 180, 30)
  mover(hwndBtnStatusExcluir, xDet + 188, h - 42, 160, 30)
  mover(hwndBtnStatusResponder, xDet, h - 42, 130, 30)
  mover(hwndBtnStatusCurtir, xDet + 138, h - 42, 130, 30)
  mover(hwndFecharStatus, w - 132, h - 42, 120, 30)

proc consultarQuemViuStatusAtual()
proc excluirMeuStatusAtual()
proc abrirBarraRespostaStatus(focarTexto: bool = true)
proc descartarVoz*(avisar: bool = true, moverFoco: bool = true)
proc fecharBarraRespostaStatus(restaurarFoco: bool, retomarPlayback: bool = true)
proc enviarRespostaStatusAtual()
proc alternarGravacaoStatus()
proc reproduzirPreviaStatus()
proc descartarVozStatus(atualizarUi: bool = true)
proc atualizarBotaoReprodStatus()
proc cancelarOuDescartarRespostaStatus()
proc abrirSeletorEmojisStatus()
proc reagirStatusAtualCom(emoji: string)
proc alternarCurtirStatusAtual()
proc meuStatusAtivo(): bool
proc statusItemEmFoco(itemOut: var ItemStatusUi): bool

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
        # O foco volta pra lista (Shift+Tab a partir dos botões): acompanha o
        # contato que está realmente tocando agora, caso a reprodução tenha avançado para outro.
        if statusGrupoAtual >= 0 and statusGrupoAtual < gruposStatus.len and
           SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int != statusGrupoAtual:
          discard SendMessageW(hwndListaStatus, LB_SETCURSEL_STATUS, statusGrupoAtual.WPARAM, 0)
          atualizarTextoReproduzir()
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
      if id == ID_STATUS_VISTOS:
        consultarQuemViuStatusAtual()
        return 0
      if id == ID_STATUS_EXCLUIR:
        excluirMeuStatusAtual()
        return 0
      if id == ID_STATUS_RESPONDER:
        abrirBarraRespostaStatus()
        return 0
      if id == ID_STATUS_CURTIR:
        alternarCurtirStatusAtual()
        return 0
      if id == ID_STATUS_RESP_EMOJIS:
        abrirSeletorEmojisStatus()
        return 0
      if id == ID_STATUS_RESP_VOZ:
        alternarGravacaoStatus()
        return 0
      if id == ID_STATUS_RESP_REPROD:
        reproduzirPreviaStatus()
        return 0
      if id == ID_STATUS_RESP_ENVIAR:
        enviarRespostaStatusAtual()
        return 0
      if id == ID_STATUS_RESP_CANCELAR:
        cancelarOuDescartarRespostaStatus()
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
        if statusRespAberta: fecharBarraRespostaStatus(true)
        else: discard DestroyWindow(hwnd)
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
      descartarVozStatus(atualizarUi = false)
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
      hwndBtnStatusAnterior = 0
      hwndBtnStatusPausar = 0
      hwndBtnStatusProximo = 0
      hwndBtnStatusVistos = 0
      hwndBtnStatusExcluir = 0
      hwndBtnStatusResponder = 0
      hwndBtnStatusCurtir = 0
      hwndLblRespStatus = 0
      hwndEditRespStatus = 0
      hwndBtnRespEmojisStatus = 0
      hwndBtnRespVozStatus = 0
      hwndBtnRespReprodStatus = 0
      hwndBtnRespEnviarStatus = 0
      hwndBtnRespCancelarStatus = 0
      hwndLblVolumeStatus = 0
      hwndTrackVolumeStatus = 0
      statusRespAberta = false
      statusPausadoParaResposta = false
      statusVozEstado = 0
      statusVozArq = ""
      statusRespondendoId = ""
      carregandoStatus = false
      statusGrupoAtual = -1
      statusIdxAtual = -1
      statusGrupoVeioDeRecentes = false
      filaRecentesSessao.setLen(0)
      posFilaRecentesSessao = -1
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
  mapaNomesSalvos = initTable[string, string]()
  mapaLidFoneUi = initTable[string, string]()
  contatosSalvosLista: seq[ItemContatoUi]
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
  hwndLblBusca*, hwndEditBusca*, hwndTabs*: HWND
  hwndBtnOpcoesLista*: HWND
  hwndBtnNovoStatus*: HWND   ## menu da lista de conversas; 1º na ordem do Tab (Shift+Tab a partir da pesquisa)
  estadoVoz* = 0          ## 0 = normal, 1 = gravando, 2 = gravação pronta (ouvir, descartar ou enviar)
  arqVoz = ""             ## arquivo da gravação aguardando envio
  rascunhoPreEdicao = ""  ## texto do campo antes de entrar em modo de edição de mensagem

  rascunhos* = initTable[string, string]()
  chatsPrimeiraCarga* = true
  cacheMostrado = false            ## a lista na tela veio do cache e ainda não foi trocada pela real
  msgPrimeiraCarga* = false
  chatIds*, chatNomes*, chatLinhas*: seq[string]   ## TODAS as conversas (o encaminhar usa estas)
  chatNaoLidas*: seq[int]
  chatArq*: seq[bool]            ## conversa arquivada (mesma posição de chatIds)
  chatSilAte*: seq[int64]        ## silenciada até: 0 = não, -1 = sempre, senão segundos Unix
  chatFix*: seq[bool]            ## conversa fixada
  chatGrupoFlags*: seq[string]   ## só em grupo: "0" não participa, "1" pode adicionar membros, "2" participa sem poder
  chatProprio*: seq[bool]        ## conversa consigo mesmo (sem opções de chamada de voz/vídeo)
  chatUltimaMsg: seq[string]     ## prévia da última mensagem (texto, ou rótulo de mídia tipo "Foto")
  chatUltimaDeMim: seq[bool]     ## a última mensagem foi enviada por mim
  chatUltimoAck: seq[int]        ## estado de entrega da última mensagem (só quando é minha)
  chatUltimoAutor: seq[string]   ## em grupo, quem enviou a última mensagem (vazio se fui eu)
  chatNomesNorm: seq[string]     ## nomes sem acento/minúsculos, para a pesquisa
  chatTelefones: seq[string]     ## dígitos com DDI de chats 1:1 (inclui resolvidos de @lid)
  listaConvIds: seq[string]      ## o que está de fato na ListBox agora: permite atualizar sem esvaziá-la
  listaConvLinhas: seq[string]
  chatVisiveis*: seq[int]        ## linha da lista -> posição em chatIds (depois de aba e pesquisa)
                                 ## (>= chatIds.len: contato sem conversa achado na pesquisa, em buscaContatos)
  buscaContatos: seq[ItemContatoUi]   ## contatos sem conversa que casam com a pesquisa atual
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
  itemLigacao = 0                  ## controle do nome do contato: 0 = nome e visto, 1 = chamada de voz, 2 = chamada de vídeo
  textoContatoBase = ""            ## "Nome (visto por último)" que o item 0 mostra
  meusContatos = initHashSet[string]() ## ids/números do próprio contato recebidos do WPP
  chatAbertoProprio = false        ## true quando a conversa aberta é consigo mesmo
  aguardandoAudioTranscricao = initTable[string, string]() ## msgId -> chatId esperando download do áudio para transcrever

proc ehGrupoId(id: string): bool = id.endsWith("@g.us")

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

proc statusItemEmFoco(itemOut: var ItemStatusUi): bool =
  if statusGrupoAtual >= 0 and statusGrupoAtual < gruposStatus.len and
     statusIdxAtual >= 0 and statusIdxAtual < gruposStatus[statusGrupoAtual].indices.len:
    let ix = gruposStatus[statusGrupoAtual].indices[statusIdxAtual]
    if ix >= 0 and ix < itensStatus.len:
      itemOut = itensStatus[ix]
      return true
  if hwndListaStatus != 0:
    let sel = SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int
    if sel >= 0 and sel < gruposStatus.len and gruposStatus[sel].indices.len > 0:
      let ix = gruposStatus[sel].indices[0]
      if ix >= 0 and ix < itensStatus.len:
        itemOut = itensStatus[ix]
        return true
  false

proc meuStatusAtivo(): bool =
  var it: ItemStatusUi
  statusItemEmFoco(it) and it.fromMe

proc definirControlesBarraRespStatus(visivel: bool) =
  let flag: WINBOOL = if visivel: TRUE else: FALSE
  let cmdShow: int32 = if visivel: SW_SHOW.int32 else: SW_HIDE.int32
  for h in [hwndLblRespStatus, hwndEditRespStatus, hwndBtnRespEmojisStatus,
            hwndBtnRespVozStatus, hwndBtnRespReprodStatus,
            hwndBtnRespEnviarStatus, hwndBtnRespCancelarStatus]:
    if h != 0:
      discard EnableWindow(h, flag)
      discard ShowWindow(h, cmdShow)

proc atualizarBotaoReprodStatus() =
  if hwndBtnRespReprodStatus == 0 or statusVozEstado != 2: return
  let rot =
    if tocando and msgIdTocandoAtual == "previa_status":
      if pausado: "Continuar" else: "Pausar"
    else:
      "Reproduzir gravação"
  if getWinText(hwndBtnRespReprodStatus) != rot:
    setWinText(hwndBtnRespReprodStatus, rot)

proc atualizarControlesVozStatus() =
  if not statusRespAberta: return
  let rotVoz = if statusVozEstado == 1: "Parar gravação" else: "Mensagem de voz"
  if hwndBtnRespVozStatus != 0 and getWinText(hwndBtnRespVozStatus) != rotVoz:
    setWinText(hwndBtnRespVozStatus, rotVoz)
  let rotCanc = if statusVozEstado == 0: "Cancelar" else: "Descartar"
  if hwndBtnRespCancelarStatus != 0 and getWinText(hwndBtnRespCancelarStatus) != rotCanc:
    setWinText(hwndBtnRespCancelarStatus, rotCanc)
  let lbl =
    case statusVozEstado
    of 1: "Gravando"
    of 2: "Gravação pronta"
    else: "Resposta"
  if hwndLblRespStatus != 0 and getWinText(hwndLblRespStatus) != lbl:
    setWinText(hwndLblRespStatus, lbl)
  let showText = statusVozEstado == 0
  let showVoz = statusVozEstado in {0, 1}
  let showReprod = statusVozEstado == 2
  let showEnviar = statusVozEstado in {0, 2}
  for par in [(hwndLblRespStatus, true), (hwndEditRespStatus, showText),
              (hwndBtnRespEmojisStatus, showText),
              (hwndBtnRespVozStatus, showVoz), (hwndBtnRespReprodStatus, showReprod),
              (hwndBtnRespEnviarStatus, showEnviar), (hwndBtnRespCancelarStatus, true)]:
    if par[0] != 0:
      discard EnableWindow(par[0], if par[1]: TRUE else: FALSE)
      discard ShowWindow(par[0], if par[1]: SW_SHOW.int32 else: SW_HIDE.int32)
  atualizarBotaoReprodStatus()
  if hwndJanelaStatus != 0: posicionarControlesStatus(hwndJanelaStatus)

proc descartarVozStatus(atualizarUi: bool = true) =
  if statusVozEstado == 0 and statusVozArq.len == 0: return
  if tocando and msgIdTocandoAtual == "previa_status": pararReproducao()
  if gravando: discard pararGravacao(false)
  if statusVozArq.len > 0:
    try: removeFile(statusVozArq)
    except Exception: discard
  statusVozArq = ""
  statusVozEstado = 0
  if atualizarUi and statusRespAberta:
    atualizarControlesVozStatus()

proc retomarPlaybackPosResposta() =
  if statusPausadoParaResposta:
    statusPausadoParaResposta = false
    if playerPodePausar() and playerStatusPausado():
      discard definirPausaPlayerStatus(false, anunciar = false)
      atualizarBotoesPlayerStatus()

proc pausarPlaybackParaResposta() =
  if playerPodePausar() and not playerStatusPausado() and
     definirPausaPlayerStatus(true, anunciar = false):
    statusPausadoParaResposta = true
    atualizarBotoesPlayerStatus()

proc fecharBarraRespostaStatus(restaurarFoco: bool, retomarPlayback: bool = true) =
  descartarVozStatus(atualizarUi = false)
  let estavaAberta = statusRespAberta
  statusRespAberta = false
  definirControlesBarraRespStatus(false)
  if hwndEditRespStatus != 0: setWinText(hwndEditRespStatus, "")
  if estavaAberta:
    posicionarControlesStatus(hwndJanelaStatus)
    if restaurarFoco:
      if hwndCanvasStatus != 0 and IsWindowVisible(hwndCanvasStatus) != 0:
        discard SetFocus(hwndCanvasStatus)
      elif hwndBtnStatusResponder != 0 and IsWindowVisible(hwndBtnStatusResponder) != 0:
        discard SetFocus(hwndBtnStatusResponder)
      falar("Resposta cancelada.")
  if retomarPlayback:
    retomarPlaybackPosResposta()
  else:
    statusPausadoParaResposta = false

proc abrirBarraRespostaStatus(focarTexto: bool = true) =
  var it: ItemStatusUi
  if statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.fromMe or it.messageId.len == 0:
    return
  pausarPlaybackParaResposta()
  statusRespAberta = true
  if hwndEditRespStatus != 0: setWinText(hwndEditRespStatus, "")
  atualizarControlesVozStatus()
  if focarTexto:
    if hwndEditRespStatus != 0: discard SetFocus(hwndEditRespStatus)
    if not leitorDeTelaAtivo() and not nvdaAtivo():
      falar("Resposta.")

proc abrirSeletorEmojisStatus() =
  abrirSeletorEmojisParaEdit(hwndJanelaStatus, hFonteChat, hwndEditRespStatus)

proc finalizarBarraRespostaEnvio(restaurarFocoCanvas: bool = true) =
  statusRespAberta = false
  definirControlesBarraRespStatus(false)
  if hwndEditRespStatus != 0: setWinText(hwndEditRespStatus, "")
  posicionarControlesStatus(hwndJanelaStatus)
  if restaurarFocoCanvas and hwndCanvasStatus != 0 and IsWindowVisible(hwndCanvasStatus) != 0:
    discard SetFocus(hwndCanvasStatus)
  retomarPlaybackPosResposta()

proc enviarVozStatusRevisada() =
  var it: ItemStatusUi
  if statusVozEstado != 2 or statusVozArq.len == 0 or
     statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.fromMe or it.messageId.len == 0:
    return
  let arq = statusVozArq
  if tocando and msgIdTocandoAtual == "previa_status": pararReproducao()
  statusVozArq = ""
  statusVozEstado = 0
  statusRespondendoId = it.messageId
  responderStatusVoz(it.chatId, it.messageId, arq)
  finalizarBarraRespostaEnvio()

proc reproduzirPreviaStatus() =
  if statusVozEstado != 2 or statusVozArq.len == 0: return
  if tocando and msgIdTocandoAtual == "previa_status":
    if pausado: discard retomarReproducao()
    else: discard pausarReproducao()
    atualizarBotaoReprodStatus()
    return
  filaAudios.setLen(0)
  indiceFilaAtual = -1
  velocidadeAtual = 1.0
  msgIdAguardandoDownload = ""
  var erro = ""
  if not tocarArquivoLocal(statusVozArq, "previa_status", erro):
    falar("Erro ao reproduzir: " & erro)
  atualizarBotaoReprodStatus()

proc iniciarGravacaoStatusInterno() =
  if estadoVoz != 0: descartarVoz(false, false)
  if not statusRespAberta: abrirBarraRespostaStatus(focarTexto = false)
  else: pausarPlaybackParaResposta()
  if iniciarGravacao():
    statusVozEstado = 1
    atualizarControlesVozStatus()
    if hwndBtnRespVozStatus != 0: discard SetFocus(hwndBtnRespVozStatus)

proc alternarGravacaoStatus() =
  var it: ItemStatusUi
  if statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.fromMe or it.messageId.len == 0:
    return
  if statusVozEstado == 0:
    iniciarGravacaoStatusInterno()
  elif statusVozEstado == 1:
    let arq = pararGravacao(true)
    if arq.len > 0:
      statusVozArq = arq
      statusVozEstado = 2
      atualizarControlesVozStatus()
      if hwndBtnRespReprodStatus != 0: discard SetFocus(hwndBtnRespReprodStatus)
    else:
      statusVozEstado = 0
      atualizarControlesVozStatus()
      falar("Gravação muito curta. Descartada.")
      if hwndBtnRespVozStatus != 0: discard SetFocus(hwndBtnRespVozStatus)

proc atalhoGravacaoStatus() =
  ## Ctrl+R no Status: inicia gravação; se já está gravando ou pronta, envia imediatamente.
  var it: ItemStatusUi
  if statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.fromMe or it.messageId.len == 0:
    return
  case statusVozEstado
  of 0:
    iniciarGravacaoStatusInterno()
  of 1:
    let arq = pararGravacao(true)
    if arq.len > 0:
      statusVozArq = arq
      statusVozEstado = 2
      enviarVozStatusRevisada()
    else:
      statusVozEstado = 0
      atualizarControlesVozStatus()
      falar("Gravação muito curta. Descartada.")
  else:
    enviarVozStatusRevisada()

proc cancelarOuDescartarRespostaStatus() =
  if statusVozEstado != 0:
    let estavaGravando = statusVozEstado == 1
    descartarVozStatus(atualizarUi = true)
    if hwndEditRespStatus != 0 and IsWindowVisible(hwndEditRespStatus) != 0:
      discard SetFocus(hwndEditRespStatus)
    falar(if estavaGravando: "Cancelado." else: "Gravação descartada.")
  else:
    fecharBarraRespostaStatus(true)

proc enviarRespostaStatusAtual() =
  if statusVozEstado == 2:
    enviarVozStatusRevisada()
    return
  if statusVozEstado == 1:
    atalhoGravacaoStatus()
    return
  var it: ItemStatusUi
  if statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.fromMe or it.messageId.len == 0:
    falar("Nenhum status válido para responder.")
    return
  let txt = if hwndEditRespStatus != 0: getWinText(hwndEditRespStatus).strip() else: ""
  if txt.len == 0:
    falar("Digite a resposta primeiro.")
    if hwndEditRespStatus != 0: discard SetFocus(hwndEditRespStatus)
    return
  statusRespondendoId = it.messageId
  responderStatus(it.chatId, it.messageId, txt)
  finalizarBarraRespostaEnvio()

proc reagirStatusAtualCom(emoji: string) =
  var it: ItemStatusUi
  if statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.messageId.len == 0:
    falar("Abra um status para reagir.")
    return
  if it.fromMe:
    falar("Você só pode reagir aos status de outros contatos.")
    return
  let previa = if it.texto.strip().len > 0: it.texto.strip() else: "[" & it.tipo & "]"
  reagirStatus(it.chatId, it.messageId, emoji, it.contato, previa, kind = "quick")
  falar(emoji)

proc alternarCurtirStatusAtual() =
  var it: ItemStatusUi
  if statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.messageId.len == 0:
    falar("Abra um status para curtir.")
    return
  if it.fromMe:
    falar("Você só pode curtir os status de outros contatos.")
    return
  let prevLike = it.reacaoMinha
  let remover = prevLike in ["❤️", "❤", "💚", "🩷"]
  let emojiFinal = if remover: "" else: "❤️"
  statusCurtidaPrev[it.messageId] = prevLike
  for item in itensStatus.mitems:
    if item.messageId == it.messageId:
      item.reacaoMinha = emojiFinal
      break
  atualizarReacaoItemAtualPlayer(it.messageId, emojiFinal)
  atualizarBotoesPlayerStatus()
  let previa = if it.texto.strip().len > 0: it.texto.strip() else: "[" & it.tipo & "]"
  reagirStatus(it.chatId, it.messageId, emojiFinal, it.contato, previa, kind = "like")
  falar(if remover: "Curtida removida." else: "Curtido ❤️")

proc processarMensagemStatus*(msg: ptr MSG): bool =
  if hwndJanelaStatus == 0: return false
  let foco = GetFocus()
  let naCaixaTexto = hwndEditTextoStatus != 0 and foco == hwndEditTextoStatus
  let naCaixaResp = hwndEditRespStatus != 0 and foco == hwndEditRespStatus
  let ctrlOn = (GetKeyState(VK_CONTROL) and 0x8000) != 0
  let shiftOn = (GetKeyState(VK_SHIFT) and 0x8000) != 0
  let altOn = (GetKeyState(VK_MENU) and 0x8000) != 0

  if msg.message in [WM_CHAR.UINT, WM_SYSCHAR.UINT]:
    if altOn and (msg.wParam == ord('r').WPARAM or msg.wParam == ord('R').WPARAM or
                  msg.wParam == ord('v').WPARAM or msg.wParam == ord('V').WPARAM):
      return true
    if naCaixaResp and msg.message == WM_CHAR and msg.wParam == VK_RETURN.WPARAM and not shiftOn:
      return true
    if not naCaixaResp and not statusRespAberta and not ctrlOn and not altOn and not shiftOn and
       statusGrupoAtual >= 0 and not meuStatusAtivo() and
       (msg.wParam in ord('1').WPARAM .. ord('8').WPARAM or
        msg.wParam == ord('r').WPARAM or msg.wParam == ord('R').WPARAM or
        msg.wParam == ord('l').WPARAM or msg.wParam == ord('L').WPARAM or
        (msg.wParam == VK_RETURN.WPARAM and foco != hwndListaStatus and
         foco notin [hwndBtnStatusAnterior, hwndBtnStatusPausar,
                     hwndBtnStatusProximo, hwndBtnStatusVistos, hwndBtnStatusExcluir,
                     hwndBtnStatusResponder, hwndBtnStatusCurtir, hwndFecharStatus])):
      return true
    return IsDialogMessage(hwndJanelaStatus, msg) != 0

  if msg.message in [WM_KEYDOWN.UINT, WM_SYSKEYDOWN.UINT]:
    let rep = (msg.lParam and (1 shl 30)) != 0
    if msg.wParam == VK_ESCAPE:
      if statusVozEstado != 0:
        cancelarOuDescartarRespostaStatus()
      elif statusRespAberta:
        fecharBarraRespostaStatus(true)
      else:
        fecharJanelaStatus()
      return true
    if statusVozEstado == 1 and msg.wParam == VK_SPACE and not ctrlOn and not altOn:
      if not rep: discard alternarPausaGravacao()
      return true
    if naCaixaResp:
      if msg.wParam == VK_RETURN and not shiftOn and not ctrlOn and not altOn:
        if not rep: enviarRespostaStatusAtual()
        return true
      if msg.wParam == ord('A').WPARAM and ctrlOn and not altOn and not shiftOn:
        discard SendMessageW(hwndEditRespStatus, EM_SETSEL, 0, -1)
        return true
      if not (msg.wParam == ord('R').WPARAM and ctrlOn and not altOn and not shiftOn) and
         msg.wParam != VK_TAB:
        return false
    if msg.wParam in [VK_RETURN.WPARAM, VK_SPACE.WPARAM] and not rep and not ctrlOn and not altOn and
       foco in [hwndBtnStatusAnterior, hwndBtnStatusPausar,
                hwndBtnStatusProximo, hwndBtnStatusVistos, hwndBtnStatusExcluir,
                hwndBtnStatusResponder, hwndBtnStatusCurtir, hwndBtnRespEmojisStatus, hwndBtnRespVozStatus,
                hwndBtnRespReprodStatus, hwndBtnRespEnviarStatus, hwndBtnRespCancelarStatus,
                hwndFecharStatus]:
      discard SendMessageW(foco, BM_CLICK, 0, 0)
      return true
    if msg.wParam == VK_DELETE.WPARAM and not rep and not ctrlOn and not altOn and not shiftOn and
       not naCaixaTexto and meuStatusAtivo():
      excluirMeuStatusAtual()
      return true
    if altOn and not ctrlOn and not shiftOn:
      if msg.wParam == ord('R').WPARAM and not rep and not meuStatusAtivo():
        if statusGrupoAtual < 0:
          falar("Reproduza o status de um contato para reagir.")
        else:
          let focoAnt = foco
          var emojiEsc = ""
          let escolheu = escolherReacaoRapida(hwndJanelaStatus, true, emojiEsc)
          if focoAnt != 0 and IsWindow(focoAnt) != 0 and IsWindowVisible(focoAnt) != 0:
            discard SetFocus(focoAnt)
          if escolheu:
            reagirStatusAtualCom(emojiEsc)
        return true
      if msg.wParam == ord('V').WPARAM and not rep and meuStatusAtivo():
        consultarQuemViuStatusAtual()
        return true
    if msg.wParam == VK_TAB.WPARAM and not ctrlOn and not altOn:
      let focoAtual =
        if hwndCanvasStatus != 0 and GetParent(foco) == hwndCanvasStatus: hwndCanvasStatus
        else: foco
      var visiveis: seq[HWND]
      let ordem =
        if meuStatusAtivo():
          @[
            hwndBtnStatusVistos,
            hwndBtnStatusExcluir,
            hwndBtnStatusAnterior,
            hwndBtnStatusProximo,
            hwndFecharStatus,
            hwndListaStatus,
            hwndCanvasStatus,
            hwndEditTextoStatus,
            hwndBtnStatusPausar,
            hwndTrackVolumeStatus
          ]
        else:
          @[
            hwndListaStatus,
            hwndCanvasStatus,
            hwndEditTextoStatus,
            hwndEditRespStatus,
            hwndBtnRespEmojisStatus,
            hwndBtnRespVozStatus,
            hwndBtnRespReprodStatus,
            hwndBtnRespEnviarStatus,
            hwndBtnRespCancelarStatus,
            hwndBtnStatusResponder,
            hwndBtnStatusCurtir,
            hwndBtnStatusAnterior,
            hwndBtnStatusPausar,
            hwndBtnStatusProximo,
            hwndTrackVolumeStatus,
            hwndFecharStatus
          ]
      for h in ordem:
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
      if msg.wParam == ord('R').WPARAM and not shiftOn and not rep and not meuStatusAtivo() and statusGrupoAtual >= 0:
        atalhoGravacaoStatus()
        return true
      if msg.wParam == VK_RIGHT.WPARAM and not naCaixaTexto:
        avancarStatus()
        return true
      if msg.wParam == VK_LEFT.WPARAM and not naCaixaTexto:
        voltarStatus()
        return true
    elif not altOn and not shiftOn and not statusRespAberta and statusGrupoAtual >= 0 and not meuStatusAtivo():
      let k = msg.wParam.int
      if k == ord('L') and not naCaixaTexto:
        if not rep: alternarCurtirStatusAtual()
        return true
      let dig =
        if k >= ord('1') and k <= ord('8'): k - ord('1')
        elif k >= VK_NUMPAD1 and k <= VK_NUMPAD8: k - VK_NUMPAD1
        else: -1
      if dig >= 0 and dig < REACOES_STATUS.len:
        if not rep: reagirStatusAtualCom(REACOES_STATUS[dig][1])
        return true
    if not altOn:
      if msg.wParam in [VK_RIGHT.WPARAM, VK_LEFT.WPARAM] and
         (foco == hwndCanvasStatus or (playerTemMidiaTemporal() and foco == hwndListaStatus)):
        if playerTemMidiaTemporal():
          discard buscarPlayerStatus(if msg.wParam == VK_RIGHT.WPARAM: 5.0 else: -5.0)
        return true
      if not shiftOn and msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM] and foco == hwndCanvasStatus:
        if playerTemMidiaTemporal():
          discard ajustarVolumeComFala(if msg.wParam == VK_UP.WPARAM: 5 else: -5)
        return true
      if msg.wParam == VK_RETURN and not shiftOn and not ctrlOn and not altOn and not rep and
         not statusRespAberta and statusGrupoAtual >= 0 and not meuStatusAtivo() and
         foco != hwndListaStatus:
        abrirBarraRespostaStatus()
        return true
      if not naCaixaTexto and msg.wParam == VK_SPACE.WPARAM and
         foco notin [hwndBtnStatusAnterior, hwndBtnStatusProximo,
                     hwndBtnStatusVistos, hwndBtnStatusExcluir, hwndBtnStatusResponder, hwndFecharStatus]:
        alternarPausaStatus()
        return true
      if msg.wParam == ord('R').WPARAM and not shiftOn and not rep:
        if statusGrupoAtual >= 0 and not meuStatusAtivo() and not statusRespAberta:
          abrirBarraRespostaStatus()
        else:
          repetirLeituraStatus()
        return true
      if not naCaixaTexto and msg.wParam == ord('L').WPARAM:
        repetirLeituraStatus()
        return true
      if not naCaixaTexto:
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
    let rot = if playerPodePausar() and not playerStatusPausado(): "Pausar" else: "Reproduzir"
    setWinText(hwndBtnStatusPausar, rot)
  let meu = meuStatusAtivo()
  var itAtivo: ItemStatusUi
  let temTerceiro = statusGrupoAtual >= 0 and statusItemEmFoco(itAtivo) and not itAtivo.fromMe
  for b in [hwndBtnStatusVistos, hwndBtnStatusExcluir]:
    if b != 0:
      discard EnableWindow(b, if meu: TRUE else: FALSE)
      discard ShowWindow(b, if meu: SW_SHOW else: SW_HIDE)
  if hwndBtnStatusResponder != 0:
    discard EnableWindow(hwndBtnStatusResponder, if temTerceiro: TRUE else: FALSE)
    discard ShowWindow(hwndBtnStatusResponder, if temTerceiro: SW_SHOW else: SW_HIDE)
  if hwndBtnStatusCurtir != 0:
    let curtido = temTerceiro and itAtivo.reacaoMinha in ["❤️", "❤", "💚", "🩷"]
    setWinText(hwndBtnStatusCurtir, if curtido: "Curtido ❤️" else: "Curtir ❤️")
    discard EnableWindow(hwndBtnStatusCurtir, if temTerceiro: TRUE else: FALSE)
    discard ShowWindow(hwndBtnStatusCurtir, if temTerceiro: SW_SHOW else: SW_HIDE)
  if not temTerceiro and statusRespAberta:
    fecharBarraRespostaStatus(false)
  atualizarCaixaTextoStatus()

proc atualizarTextoReproduzir() =
  ## Seleção da lista mudou: o botão único Reproduzir/Pausar acompanha.
  atualizarBotoesPlayerStatus()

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
    let visTxt =
      if grupo.fromMe:
        (if item.viewCount == 1: " — 1 visualização"
         elif item.viewCount > 1: " — " & $item.viewCount & " visualizações"
         else: "")
      elif item.visto: " (lida)"
      else: ""
    texto.add (if item.horario.len > 0: item.horario & " — " else: "") & rotuloTipoStatus(item.tipo) & visTxt & "\r\n"
  texto.add "\r\nPressione Enter, ou use o botão Reproduzir Status, para tocar os Status desta pessoa."
  exibirResumoStatus(texto)

proc agruparStatus(itens: seq[ItemStatusUi]): seq[GrupoStatusUi]
proc renderizarListaStatus(selecionarPrimeiro: bool, manterChatId: string = "", avisoVazio: string = "")
proc localizarStatusPosReagrupamento(msgIdAlvo, contatoAlvo: string)
proc chatIdGrupoAtivo(fallback = ""): string
proc podarStatusExpiradosMemoria(): bool {.discardable.}
proc marcarStatusItemVisto(messageId: string)
proc marcarItemAtualVistoEReordenar()

proc acharGrupoPorChave(chave: string): int =
  let k = chave.toLowerAscii()
  for i, g in gruposStatus:
    if g.contato.toLowerAscii() == k:
      return i
  -1

proc primeiroIdxNaoVisto(g: GrupoStatusUi): int =
  for sIx, itemIx in g.indices:
    if itemIx >= 0 and itemIx < itensStatus.len and not itensStatus[itemIx].visto:
      return sIx
  0

proc proximoContatoNaoLidoNaFila(): tuple[posFila, grupoIx: int] =
  result = (-1, -1)
  if not statusGrupoVeioDeRecentes: return
  for p in (posFilaRecentesSessao + 1) ..< filaRecentesSessao.len:
    let gx = acharGrupoPorChave(filaRecentesSessao[p])
    if gx >= 0 and not gruposStatus[gx].fromMe and naoVistosDoGrupo(gruposStatus[gx], itensStatus) > 0:
      return (p, gx)
  for gx, g in gruposStatus:
    if not g.fromMe and naoVistosDoGrupo(g, itensStatus) > 0:
      let ch = g.contato.toLowerAscii()
      if ch notin filaRecentesSessao:
        filaRecentesSessao.add ch
        return (filaRecentesSessao.high, gx)

proc proximoItemStatusParaPrefetch(): tuple[chatId, messageId: string] =
  if statusGrupoAtual < 0 or statusGrupoAtual >= gruposStatus.len: return ("", "")
  let grupo = gruposStatus[statusGrupoAtual]
  if statusIdxAtual + 1 < grupo.indices.len:
    let it = itensStatus[grupo.indices[statusIdxAtual + 1]]
    if it.media: return (it.chatId, it.messageId)
  elif statusGrupoVeioDeRecentes:
    let prox = proximoContatoNaoLidoNaFila()
    if prox.grupoIx >= 0:
      let gProx = gruposStatus[prox.grupoIx]
      if gProx.indices.len > 0:
        let sIx = primeiroIdxNaoVisto(gProx)
        let it = itensStatus[gProx.indices[sIx]]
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
  fecharBarraRespostaStatus(false, retomarPlayback = false)
  iniciarItemStatus(
    ItemPlayerStatus(
      contato: item.contato,
      chatId: item.chatId,
      tipo: item.tipo,
      texto: item.texto,
      horario: item.horario,
      messageId: item.messageId,
      media: item.media,
      jaVisto: item.visto or item.fromMe,
      fromMe: item.fromMe,
      viewCount: item.viewCount,
      curtidasCount: item.curtidasCount,
      reacaoMinha: item.reacaoMinha,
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
  gruposStatus = agruparStatus(itensStatus)
  var novoIx = acharGrupoPorChave(alvoContato)
  if novoIx < 0: novoIx = min(grupoIx, gruposStatus.high)
  let gSel = gruposStatus[novoIx]
  filaRecentesSessao.setLen(0)
  posFilaRecentesSessao = -1
  statusGrupoVeioDeRecentes = not gSel.fromMe and naoVistosDoGrupo(gSel, itensStatus) > 0
  if statusGrupoVeioDeRecentes:
    for cg in gruposStatus:
      if not cg.fromMe and naoVistosDoGrupo(cg, itensStatus) > 0:
        filaRecentesSessao.add cg.contato.toLowerAscii()
    posFilaRecentesSessao = filaRecentesSessao.find(alvoContato)
    statusIdxAtual = primeiroIdxNaoVisto(gSel)
  else:
    statusIdxAtual = 0
  statusGrupoAtual = novoIx
  renderizarListaStatus(false, manterChatId = alvoChatId)
  tocarStatusAtual()

proc avancarStatus*() =
  if statusGrupoAtual < 0 or statusGrupoAtual >= gruposStatus.len: return
  if statusIdxAtual + 1 < gruposStatus[statusGrupoAtual].indices.len:
    inc statusIdxAtual
    tocarStatusAtual()
  elif statusGrupoVeioDeRecentes:
    gruposStatus = agruparStatus(itensStatus)
    let prox = proximoContatoNaoLidoNaFila()
    if prox.grupoIx >= 0:
      posFilaRecentesSessao = prox.posFila
      statusGrupoAtual = prox.grupoIx
      statusIdxAtual = primeiroIdxNaoVisto(gruposStatus[prox.grupoIx])
      renderizarListaStatus(false, manterChatId = chatIdGrupoAtivo())
      tocarStatusAtual("Próximo contato: " & gruposStatus[statusGrupoAtual].contato & ". ")
    else:
      pararMidiaStatus()
      falar("Fim dos status.")
      fecharJanelaStatus()
  else:
    pararMidiaStatus()
    falar("Fim dos status.")
    fecharJanelaStatus()

proc voltarStatus() =
  if statusGrupoAtual < 0:
    falar("Não há status anterior.")
    return
  if statusIdxAtual > 0:
    dec statusIdxAtual
    tocarStatusAtual()
    return
  if statusGrupoVeioDeRecentes and posFilaRecentesSessao > 0:
    gruposStatus = agruparStatus(itensStatus)
    for p in countdown(posFilaRecentesSessao - 1, 0):
      let prevG = acharGrupoPorChave(filaRecentesSessao[p])
      if prevG >= 0 and gruposStatus[prevG].indices.len > 0:
        posFilaRecentesSessao = p
        statusGrupoAtual = prevG
        statusIdxAtual = gruposStatus[prevG].indices.high
        renderizarListaStatus(false, manterChatId = chatIdGrupoAtivo())
        tocarStatusAtual()
        return
  falar("Não há status anterior.")

proc alternarPausaStatus() =
  ## Botão único Reproduzir/Pausar (e Espaço): contato da lista ainda não aberto = começa a tocar os
  ## Status dele; senão pausa ou retoma o que está tocando.
  let sel = if hwndListaStatus != 0: SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int else: -1
  if sel >= 0 and sel != statusGrupoAtual:
    abrirStatusDoGrupo(sel)
  elif statusGrupoAtual < 0:
    falar("Selecione um contato na lista de Status.")
  elif not alternarPausaPlayerStatus():
    falar("Este status não pode ser pausado.")
  atualizarBotoesPlayerStatus()

proc retomarStatusSeAguardandoConexao*() =
  if hwndJanelaStatus != 0 and statusGrupoAtual >= 0 and playerAguardandoConexao():
    tocarStatusAtual()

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
  hwndBtnStatusAnterior = CreateWindowExW(0, "BUTTON", "Anterior",
    WS_CHILD or WS_VISIBLE or WS_TABSTOP, 314, 500, 110, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_ANTERIOR), inst, nil)
  hwndBtnStatusPausar = CreateWindowExW(0, "BUTTON", "Reproduzir",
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
  hwndBtnStatusVistos = CreateWindowExW(0, "BUTTON", "Ver quem viu",
    WS_CHILD or WS_TABSTOP, 314, 564, 180, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_VISTOS), inst, nil)
  hwndBtnStatusExcluir = CreateWindowExW(0, "BUTTON", "Excluir status",
    WS_CHILD or WS_TABSTOP, 502, 564, 160, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_EXCLUIR), inst, nil)
  hwndBtnStatusResponder = CreateWindowExW(0, "BUTTON", "Responder",
    WS_CHILD or WS_TABSTOP, 314, 564, 130, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESPONDER), inst, nil)
  hwndBtnStatusCurtir = CreateWindowExW(0, "BUTTON", "Curtir ❤️",
    WS_CHILD or WS_TABSTOP, 452, 564, 130, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_CURTIR), inst, nil)
  hwndLblRespStatus = CreateWindowExW(0, "STATIC", "Resposta",
    WS_CHILD or SS_LEFT, 314, 370, 560, 18, hwndJanelaStatus, 0, inst, nil)
  hwndEditRespStatus = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", "",
    WS_CHILD or WS_TABSTOP or WS_VSCROLL or ES_MULTILINE or ES_AUTOVSCROLL or ES_WANTRETURN,
    314, 390, 560, 52, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESP_EDIT), inst, nil)
  hwndBtnRespEmojisStatus = CreateWindowExW(0, "BUTTON", "Emojis",
    WS_CHILD or WS_TABSTOP, 314, 446, 90, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESP_EMOJIS), inst, nil)
  hwndBtnRespVozStatus = CreateWindowExW(0, "BUTTON", "Mensagem de voz",
    WS_CHILD or WS_TABSTOP, 412, 446, 140, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESP_VOZ), inst, nil)
  hwndBtnRespReprodStatus = CreateWindowExW(0, "BUTTON", "Reproduzir gravação",
    WS_CHILD or WS_TABSTOP, 314, 446, 160, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESP_REPROD), inst, nil)
  hwndBtnRespEnviarStatus = CreateWindowExW(0, "BUTTON", "Enviar",
    WS_CHILD or WS_TABSTOP, 560, 446, 96, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESP_ENVIAR), inst, nil)
  hwndBtnRespCancelarStatus = CreateWindowExW(0, "BUTTON", "Cancelar",
    WS_CHILD or WS_TABSTOP, 664, 446, 96, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESP_CANCELAR), inst, nil)
  for h in [hwndLblRespStatus, hwndEditRespStatus, hwndBtnRespEmojisStatus,
            hwndBtnRespVozStatus, hwndBtnRespReprodStatus,
            hwndBtnRespEnviarStatus, hwndBtnRespCancelarStatus]:
    discard EnableWindow(h, FALSE)
  statusRespAberta = false
  statusPausadoParaResposta = false
  statusVozEstado = 0
  statusVozArq = ""
  hwndFecharStatus = CreateWindowExW(0, "BUTTON", "Fechar",
    WS_CHILD or WS_VISIBLE or WS_TABSTOP,
    754, 564, 120, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_FECHAR), inst, nil)
  discard SendMessageW(hwndListaStatus, WM_SETFONT, cast[WPARAM](GetStockObject(DEFAULT_GUI_FONT)), TRUE)
  for h in [hwndLblTextoStatus, hwndEditTextoStatus, hwndBtnStatusAnterior,
            hwndBtnStatusPausar, hwndBtnStatusProximo, hwndBtnStatusVistos, hwndBtnStatusExcluir,
            hwndBtnStatusResponder, hwndBtnStatusCurtir, hwndLblRespStatus, hwndEditRespStatus,
            hwndBtnRespEmojisStatus, hwndBtnRespVozStatus, hwndBtnRespReprodStatus,
            hwndBtnRespEnviarStatus, hwndBtnRespCancelarStatus,
            hwndLblVolumeStatus, hwndFecharStatus]:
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
      exibirResumoStatus("Carregando status...")
  else:
    atualizarBotoesPlayerStatus()

proc nomeDoContatoConhecido(chatId: string): string =
  ## A lista de conversas já traz o nome confiável do contato (resolve IDs @lid inconsistentes).
  let idx = chatIds.find(chatId)
  if idx >= 0 and idx < chatNomes.len: chatNomes[idx] else: ""

proc renderizarStatusNaListaConv(erroVazio: string = "")
proc textoContagemStatus(): string
proc abrirJanelaStatusComGrupo(pai: HWND, grupoIx: int)

proc iniciarSincronizacaoStatusAoConectar*() =
  ## Carrega Status diretamente da sessão ao conectar e mantém em memória com atualizações ao vivo.
  statusSincronizadoUmaVez = false
  ultimoErroStatusLista = ""
  itensStatus.setLen(0)
  gruposStatus.setLen(0)
  statusGruposVisiveis.setLen(0)
  if abaStatusAtiva():
    renderizarStatusNaListaConv()
  if not carregandoStatus:
    carregandoStatus = true
    enviarComando(CMD_LISTAR_STATUS)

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
          let meu = item{"fromMe"}.getBool(false) or ehConversaPropria(chatId)
          let nomeConhecido = if meu: "Meu status" else: nomeDoContatoConhecido(chatId)
          let messageId = item{"messageId"}.getStr()
          # "visto" vem de duas fontes: o que o próprio WhatsApp Web devolver (melhor esforço,
          # pode não existir em toda versão) OU o que o LiteZapp já confirmou e guardou em
          # disco (garantido, sobrevive a reiniciar o app).
          let rawReac = item{"myReaction"}.getStr("")
          let curtidaMinha = if rawReac in ["❤️", "❤", "💚", "🩷"]: "❤️" else: ""
          var nCurtidas = 0
          let rArr = item{"reactions"}
          if not rArr.isNil and rArr.kind == JArray:
            for rIt in rArr:
              if rIt{"emoji"}.getStr("").len > 0: inc nCurtidas
          result.add ItemStatusUi(
            contato: (if nomeConhecido.len > 0: nomeConhecido else: item{"contact"}.getStr("Contato")),
            chatId: chatId,
            tipo: item{"type"}.getStr("Status"),
            texto: item{"text"}.getStr(),
            horario: item{"time"}.getStr(),
            t: item{"t"}.getBiggestInt(0),
            messageId: messageId,
            media: item{"media"}.getBool(false),
            visto: item{"visto"}.getBool(false) or meu or statusVistoLocal(messageId),
            fromMe: meu,
            viewCount: item{"viewCount"}.getInt(0),
            curtidasCount: nCurtidas,
            reacaoMinha: curtidaMinha,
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

proc agruparStatus(itens: seq[ItemStatusUi]): seq[GrupoStatusUi] =
  result = @[]
  var gruposPorNome = initTable[string, int]()
  for i, item in itens:
    let nome = if item.fromMe: "Meu status"
               elif item.contato.strip().len > 0: item.contato.strip()
               else: "Contato"
    # Agrupa pelo contato (chatId), não pelo nome: dois contatos com o mesmo nome não viram um só.
    let chave = if item.fromMe: "__meu_status__"
                elif item.chatId.len > 0: item.chatId
                else: nome.toLowerAscii()
    var grupoIx: int
    if gruposPorNome.hasKey(chave):
      grupoIx = gruposPorNome[chave]
    else:
      grupoIx = result.len
      gruposPorNome[chave] = grupoIx
      result.add GrupoStatusUi(contato: nome, fromMe: item.fromMe, indices: @[])
    result[grupoIx].indices.add i
  for grupo in result.mitems:
    # Ordem cronológica natural (mais antigo -> mais recente) para o player e para a navegação.
    grupo.indices.sort(proc (a, b: int): int =
      let ct = cmp(itens[a].t, itens[b].t)
      if ct != 0: return ct
      cmp(a, b))
    grupo.visto = true
    for ix in grupo.indices:
      if not itens[ix].visto:
        grupo.visto = false
        break
  result.sort(proc (a, b: GrupoStatusUi): int =
    if a.fromMe != b.fromMe: return cmp(b.fromMe, a.fromMe)   # Meu status sempre no topo
    if a.visto != b.visto: return cmp(a.visto, b.visto)       # Não lidos primeiro, 100% lidos depois
    let ta = itens[a.indices[^1]].t
    let tb = itens[b.indices[^1]].t
    let c = cmp(tb, ta)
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
  let agoraF = epochTime()
  for item in novos:
    if item.t > 0 and item.t < corte24h: continue
    if item.messageId.len > 0 and statusRemovidosRecentes.hasKey(item.messageId):
      if agoraF < statusRemovidosRecentes[item.messageId]: continue
      statusRemovidosRecentes.del(item.messageId)
    if item.messageId.len > 0 and posPorId.hasKey(item.messageId):
      let ix = posPorId[item.messageId]
      if item.visto and not itensStatus[ix].visto:
        itensStatus[ix].visto = true
        marcarStatusVistoLocal(item.messageId)
        mudou = true
      if item.fromMe and not itensStatus[ix].fromMe:
        itensStatus[ix].fromMe = true
        itensStatus[ix].contato = "Meu status"
        mudou = true
      if item.viewCount > itensStatus[ix].viewCount:
        itensStatus[ix].viewCount = item.viewCount
        mudou = true
      if item.curtidasCount != itensStatus[ix].curtidasCount:
        itensStatus[ix].curtidasCount = item.curtidasCount
        mudou = true
      if item.reacaoMinha.len > 0 and itensStatus[ix].reacaoMinha != item.reacaoMinha:
        itensStatus[ix].reacaoMinha = item.reacaoMinha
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
  var aindaConectando = false
  try:
    aindaConectando = parseJson(payload){"status"}.getStr() == "loading"
  except CatchableError: discard
  if aindaConectando:
    carregandoStatus = true
    ultimoErroStatusLista = ""
    if abaStatusAtiva():
      renderizarStatusNaListaConv()
    if hwndJanelaStatus != 0 and hwndListaStatus != 0 and itensStatus.len == 0:
      mostrarCarregandoStatus(true)
      renderizarListaStatus(true, avisoVazio = "Carregando status...")
    return
  let novos = analisarStatusPayload(payload, erro, diagTxt)
  var mudou = false
  if erro.len == 0:
    mudou = mesclarStatus(novos, reconciliarAusentes = true)
    ultimoErroStatusLista = ""
    statusSincronizadoUmaVez = true
    var agendados = 0
    let pastaCache = pastaCacheStatus()
    for g in gruposStatus:
      if g.fromMe or g.indices.len == 0: continue
      var idxAlvo = g.indices[0]
      for idx in g.indices:
        if not itensStatus[idx].visto:
          idxAlvo = idx
          break
      let it = itensStatus[idxAlvo]
      if it.media and it.chatId.len > 0 and it.messageId.len > 0 and
         buscarCacheStatusWpp(it.messageId, pastaCache).len == 0:
        agendarPrefetchStatus(it.chatId, it.messageId, baixarMidiaStatusWpp)
        inc agendados
        if agendados >= 8: break
  else:
    ultimoErroStatusLista = erro
    if itensStatus.len == 0:
      gruposStatus = @[]
      mudou = true
  let estavaCarregando = carregandoStatus
  carregandoStatus = false

  let abaAtual = if hwndTabs != 0: SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int else: -1
  if abaAtual == ABA_STATUS:
    let estavaVazioCarregando = statusGruposVisiveis.len == 0
    renderizarStatusNaListaConv(ultimoErroStatusLista)
    if focarMeuStatusAoAtualizar:
      focarMeuStatusAoAtualizar = false
      if gruposStatus.len > 0 and gruposStatus[0].fromMe:
        let nMeu = gruposStatus[0].indices.len
        for visIx, gIx in statusGruposVisiveis:
          if gIx == 0 and hwndListConv != 0:
            discard SendMessageW(hwndListConv, LB_SETCURSEL, visIx.WPARAM, 0)
            discard SendMessageW(hwndListConv, LB_SETCARETINDEX, visIx.WPARAM, 0)
            discard SetFocus(hwndListConv)
            break
        falar("Meu status, " & (if nMeu == 1: "1 atualização" else: $nMeu & " atualizações") & ", agora.", false)
    elif itensStatus.len == 0:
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
        falar(erro, false)
    if erro.len == 0 and statusGrupoAtual >= 0 and playerAguardandoConexao():
      tocarStatusAtual()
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
  if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == ABA_STATUS:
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
  # A ordem da lista só muda quando ela é carregada de novo: ao ver, só atualiza "lida"/"não lidas",
  # sem tirar o contato do lugar enquanto a pessoa navega.
  for g in gruposStatus.mitems:
    if ixAlvo in g.indices:
      g.visto = true
      for ix in g.indices:
        if not itensStatus[ix].visto:
          g.visto = false
          break

  if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == ABA_STATUS:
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

proc consultarQuemViuStatusAtual() =
  var it: ItemStatusUi
  if not statusItemEmFoco(it) or not it.fromMe or it.messageId.len == 0:
    falar("Selecione um status publicado por você para ver quem visualizou.")
    return
  statusConsultandoVistosId = it.messageId
  falar("Consultando visualizações...")
  enviarComando(CMD_VISTOS_STATUS, it.messageId)

proc excluirMeuStatusAtual() =
  var it: ItemStatusUi
  if not statusItemEmFoco(it) or not it.fromMe or it.messageId.len == 0:
    falar("Selecione um status seu para excluir.")
    return
  let paiDlg = if hwndJanelaStatus != 0: hwndJanelaStatus else: hwndPai
  if not confirmarSimNaoAcessivel(paiDlg, hFonteChat, "Excluir status",
      "Excluir este status? Ele sai para todos que podem vê-lo.",
      "Não, manter", "Sim, excluir"):
    return
  statusExcluindoId = it.messageId
  falar("Excluindo status...")
  enviarComando(CMD_REMOVER_STATUS, it.messageId)

proc aoResultadoPublicarStatus*(payload: string) =
  var ok = false
  var kind = ""
  var msg = ""
  try:
    let j = parseJson(payload)
    ok = j{"status"}.getStr() == "success"
    kind = j{"kind"}.getStr()
    msg = j{"message"}.getStr()
  except CatchableError:
    ok = false
    msg = "Não foi possível publicar. Seu conteúdo continua aqui."
  if ok:
    focarMeuStatusAoAtualizar = true
    notificarPublicacaoStatus(true, kind, "")
    if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int != ABA_STATUS:
      discard SendMessageW(hwndTabs, TABM_DEF_SEL, ABA_STATUS.WPARAM, 0)
    renderizarStatusNaListaConv()
  else:
    notificarPublicacaoStatus(false, kind, msg)

proc aoResultadoRemoverStatus*(payload: string) =
  var ok = false
  var sid = ""
  var msg = ""
  try:
    let j = parseJson(payload)
    ok = j{"status"}.getStr() == "success"
    sid = j{"statusId"}.getStr()
    msg = j{"message"}.getStr()
  except CatchableError: discard
  statusExcluindoId = ""
  if not ok:
    falar(if msg.len > 0: msg else: "Não foi possível excluir este status.")
    return
  if sid.len > 0:
    statusRemovidosRecentes[sid] = epochTime() + 60.0
    for i in countdown(itensStatus.high, 0):
      if itensStatus[i].messageId == sid:
        itensStatus.delete(i)
    gruposStatus = agruparStatus(itensStatus)
  if hwndTabs != 0 and abaStatusAtiva():
    renderizarStatusNaListaConv()
  let msgFinal = if msg.len > 0: msg else: "Status excluído."
  if hwndJanelaStatus != 0:
    var temMeu = false
    for g in gruposStatus:
      if g.fromMe and g.indices.len > 0:
        temMeu = true
        break
    if gruposStatus.len == 0 or not temMeu:
      fecharJanelaStatus()
      falar(msgFinal, false)
    else:
      statusGrupoAtual = 0
      statusIdxAtual = 0
      statusGrupoVeioDeRecentes = false
      filaRecentesSessao.setLen(0)
      posFilaRecentesSessao = -1
      renderizarListaStatus(false, chatIdGrupoAtivo())
      tocarStatusAtual(msgFinal & " ")
  else:
    falar(msgFinal)

proc aoResultadoVistosStatus*(payload: string) =
  var supported = false
  var total = 0
  var msgIndisp = "Lista de quem viu indisponível nesta versão."
  var viewers: seq[VisualizadorStatus]
  var sid = ""
  try:
    let j = parseJson(payload)
    sid = j{"statusId"}.getStr()
    let resp = j{"response"}
    if not resp.isNil and resp.kind == JObject:
      supported = resp{"supported"}.getBool(false)
      total = resp{"total"}.getInt(0)
      let m = resp{"message"}.getStr()
      if m.len > 0: msgIndisp = m
      let arr = resp{"viewers"}
      if not arr.isNil and arr.kind == JArray:
        for v in arr.getElems():
          let jidV = v{"jid"}.getStr()
          let nomeCon = nomeDoContatoConhecido(jidV)
          let nomeSalvo = buscarEmMapaPorId(mapaNomesSalvos, jidV)
          let nomeRaw = v{"name"}.getStr()
          let nomeFinal =
            if nomeSalvo.len > 0: nomeSalvo
            elif nomeCon.len > 0: nomeCon
            elif nomeRaw.len > 0: nomeRaw
            else: jidV
          viewers.add VisualizadorStatus(
            jid: jidV, nome: nomeFinal, horario: v{"time"}.getStr(),
            reacao: v{"reaction"}.getStr(""), t: v{"t"}.getBiggestInt(0))
  except CatchableError:
    supported = false
  statusConsultandoVistosId = ""
  if sid.len > 0 and supported:
    var curtV = 0
    for v in viewers:
      if v.reacao.len > 0: inc curtV
    for it in itensStatus.mitems:
      if it.messageId == sid:
        it.viewCount = total
        it.curtidasCount = curtV
    atualizarCurtidasItemAtualPlayer(sid, curtV)
    if abaStatusAtiva():
      renderizarStatusNaListaConv()
    if hwndJanelaStatus != 0 and hwndListaStatus != 0:
      renderizarListaStatus(false, chatIdGrupoAtivo())
      if statusGrupoAtual < 0: atualizarDetalheStatus()
  let paiDlg = if hwndJanelaStatus != 0 and IsWindowVisible(hwndJanelaStatus) != 0: hwndJanelaStatus else: hwndPai
  abrirVisualizadoresStatusDialogo(paiDlg, hFonteChat, viewers, total, supported, msgIndisp, sid)

proc aoResultadoResponderStatus*(payload: string) =
  statusRespondendoId = ""
  var ok = false
  var msg = ""
  try:
    let j = parseJson(payload)
    ok = j{"status"}.getStr() == "success"
    msg = j{"message"}.getStr()
  except CatchableError: discard
  if ok:
    falar(if msg.len > 0: msg else: "Resposta enviada.")
  else:
    falar(if msg.len > 0: msg else: "Não foi possível responder a este status.")

proc aoResultadoReacaoStatus*(payload: string) =
  try:
    let j = parseJson(payload)
    if j{"status"}.getStr() != "success":
      let sidErr = j{"statusId"}.getStr()
      if j{"kind"}.getStr() == "like" and sidErr.len > 0 and statusCurtidaPrev.hasKey(sidErr):
        let prev = statusCurtidaPrev[sidErr]
        statusCurtidaPrev.del(sidErr)
        for it in itensStatus.mitems:
          if it.messageId == sidErr:
            it.reacaoMinha = prev
            break
        atualizarReacaoItemAtualPlayer(sidErr, prev)
        if hwndJanelaStatus != 0: atualizarBotoesPlayerStatus()
      let msg = j{"message"}.getStr()
      if msg.len > 0: falar(msg)
      return
    let sid = j{"statusId"}.getStr()
    statusCurtidaPrev.del(sid)
    let emoji = j{"emoji"}.getStr()
    let kind = j{"kind"}.getStr("like")
    let fromMe = j{"fromMe"}.getBool(true)
    if fromMe:
      if kind == "like":
        let valLike = if emoji in ["❤️", "❤", "💚", "🩷"]: "❤️" else: ""
        for it in itensStatus.mitems:
          if it.messageId == sid:
            it.reacaoMinha = valLike
            break
        atualizarReacaoItemAtualPlayer(sid, valLike)
        if hwndJanelaStatus != 0: atualizarBotoesPlayerStatus()
    else:
      let jid = j{"senderJid"}.getStr()
      let nomeRaw = j{"senderName"}.getStr()
      let nomeCon = nomeDoContatoConhecido(jid)
      let nomeSalvo = buscarEmMapaPorId(mapaNomesSalvos, jid)
      let nome = if nomeSalvo.len > 0: nomeSalvo
                 elif nomeCon.len > 0: nomeCon
                 elif nomeRaw.len > 0: nomeRaw
                 else: jid
      let ts = j{"t"}.getBiggestInt(int64(epochTime()))
      let curtCnt = j{"curtidasCount"}.getInt(-1)
      if curtCnt >= 0:
        for it in itensStatus.mitems:
          if it.messageId == sid:
            it.curtidasCount = curtCnt
            break
        atualizarCurtidasItemAtualPlayer(sid, curtCnt)
      atualizarReacaoViewerAberto(sid, jid, nome, emoji, "", ts)
  except CatchableError:
    discard

proc abrirNovoStatus*() =
  ## Abre o diálogo modal acessível "Novo status".
  if hwndPai == 0: return
  enviarComando(CMD_LISTAR_CONTATOS)
  abrirNovoStatusDialogo(hwndPai, hFonteChat, contatosSalvosLista, proc(tipo: string) =
    if hwndTabs != 0 and not abaStatusAtiva():
      discard SendMessageW(hwndTabs, TABM_DEF_SEL, ABA_STATUS.WPARAM, 0)
    aplicarSelecaoAba(anunciarSempre = false)
  )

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
  comAvisos or chatAbertoProprio

proc somenteLeituraCom(): bool =
  ## Avisos de comunidade: só administrador escreve. Enquanto não sei (""), o campo fica oculto; "?" libera.
  chatSoAdmin and comAdmin != "1" and comAdmin != "?"

proc bloqueadoSomenteLeitura(): bool =
  if not somenteLeituraCom(): return false
  falar(if comAdmin == "0": (if comAvisos: "Apenas administradores podem enviar mensagens neste grupo de avisos."
                             else: "Apenas administradores podem enviar mensagens neste grupo.")
        else: "Carregando. Tente de novo em instantes.")
  true

proc buscarEmMapaPorId(mapa: Table[string, string], id: string): string =
  let jNorm = normalizarJidContato(id)
  for c in [id, jNorm, parteUsuarioJid(jNorm)]:
    if c.len > 0 and mapa.hasKey(c):
      let t = mapa[c].strip()
      if t.len > 0: return t
  if not ehGrupoId(id):
    let dig = if jNorm.endsWith("@lid"): mapaLidFoneUi.getOrDefault(jNorm) else: extrairNumeroJid(jNorm)
    if dig.len >= 8:
      let alt = chaveBrAlternativa(dig)
      for c in [dig & "@c.us", dig, alt & "@c.us", alt]:
        if c.len > 0 and mapa.hasKey(c):
          let t = mapa[c].strip()
          if t.len > 0: return t
  ""

proc adicionarContatoNosMapas(jid, nome: string, salvo: bool = true) =
  if salvo:
    adicionarMapaNomes(mapaNomesSalvos, jid, nome)
  adicionarMapaNomes(mapaNomesContatosGlobal, jid, nome)
  if not ehGrupoId(jid) and not jid.endsWith("@lid"):
    let dig = extrairNumeroJid(jid)
    if dig.len >= 8:
      let alt = chaveBrAlternativa(dig)
      if alt.len > 0:
        if salvo:
          adicionarMapaNomes(mapaNomesSalvos, alt & "@c.us", nome)
        adicionarMapaNomes(mapaNomesContatosGlobal, alt & "@c.us", nome)

proc removerContatoDosMapas(jid: string) =
  let jNorm = normalizarJidContato(jid)
  for c in [jid, jNorm, parteUsuarioJid(jNorm)]:
    if c.len > 0:
      mapaNomesSalvos.del(c)
      mapaNomesContatosGlobal.del(c)   # senão o nome salvo antigo continuava nas mensagens e menções
  if not ehGrupoId(jid) and not jNorm.endsWith("@lid"):
    let dig = extrairNumeroJid(jNorm)
    if dig.len >= 8:
      let alt = chaveBrAlternativa(dig)
      for c in [dig & "@c.us", dig, alt & "@c.us", alt]:
        if c.len > 0: mapaNomesSalvos.del(c)

proc criarItemContato(jid, nomeCompleto: string): ItemContatoUi =
  let (nm, sb) = dividirNomeSobrenome(nomeCompleto)
  ItemContatoUi(jid: jid, digitos: digitosTelefone(jid), nomeCompleto: nomeCompleto,
                nome: nm, sobrenome: sb, salvo: true)

proc definirContatosSalvos*(payload: string) =
  ## Popula mapa e lista única de contatos salvos sincronizados com `/all-contacts`.
  if payload.len == 0:
    mapaNomesSalvos.clear()
    contatosSalvosLista.setLen(0)
    return
  var vistos, vistosNomes = initHashSet[string]()
  var novaLista: seq[ItemContatoUi]
  for reg in payload.split(SEP_REG):
    let f = reg.split(SEP_CAMPO, 2)
    if f.len < 2: continue
    let jid = f[0].strip()
    let nome = f[1].strip()
    let salvo = if f.len >= 3: f[2].strip() == "s" else: true
    if jid.len == 0 or nome.len == 0 or pareceTelefone(nome): continue
    adicionarContatoNosMapas(jid, nome, salvo)
    if not salvo: continue
    let jidLista = if '@' in jid: jid
                   elif extrairNumeroJid(jid).len >= 8: extrairNumeroJid(jid) & "@c.us"
                   else: ""
    if jidLista.len == 0 or ehGrupoId(jidLista) or jidLista == "status@broadcast" or
       jidLista.endsWith("@broadcast") or jidLista.endsWith("@newsletter"): continue
    let chave = chaveCanonicaContato(jidLista)
    let nmNorm = normalizarBusca(nome)
    if chave.len > 0 and chave notin vistos and nmNorm notin vistosNomes:
      vistos.incl chave
      vistosNomes.incl nmNorm
      novaLista.add criarItemContato(jidLista, nome)
  contatosSalvosLista = move(novaLista)
  atualizarContatosNovaConversa(contatosSalvosLista)
  atualizarContatosNovoStatus(contatosSalvosLista)
  atualizarNomeChamada()

proc salvarContatoLocalUi(idAnterior, jid, nomeCompleto: string) =
  if idAnterior.len > 0 and chaveCanonicaContato(idAnterior) != chaveCanonicaContato(jid):
    removerContatoDosMapas(idAnterior)
    let ixAnt = acharIndiceContato(contatosSalvosLista, idAnterior)
    if ixAnt >= 0: contatosSalvosLista.delete(ixAnt)
  adicionarContatoNosMapas(jid, nomeCompleto)
  let item = criarItemContato(jid, nomeCompleto)
  let ix = acharIndiceContato(contatosSalvosLista, jid)
  if ix >= 0: contatosSalvosLista[ix] = item
  else: contatosSalvosLista.add item
  atualizarNomeChamada()

proc removerContatoLocalUi(jid: string) =
  removerContatoDosMapas(jid)
  let ix = acharIndiceContato(contatosSalvosLista, jid)
  if ix >= 0: contatosSalvosLista.delete(ix)

proc aoResultadoContato*(payload: string) =
  let f = payload.split(SEP_CAMPO, 4)
  if f.len < 5: return
  let ok = f[0] == "1"
  let acao = f[1]
  let jid = f[2]
  let nome = f[3]
  let msgErro = f[4]
  if ok:
    if acao in ["a", "e"] and jid.len > 0 and nome.len > 0:
      salvarContatoLocalUi("", jid, nome)
    elif acao == "r" and jid.len > 0:
      removerContatoLocalUi(jid)
  notificarResultadoContato(ok, acao, jid, nome, msgErro)

proc nomeDaConversaPorId(id: string): string =
  ## Nome mostrado na ligação (janelachamada.nim): prioriza contato salvo; vazio = desconhecido/não salvo.
  if id.len == 0: return ""
  let salvo = buscarEmMapaPorId(mapaNomesSalvos, id)
  if salvo.len > 0: return salvo
  var fallback = ""
  if id == chatAbertoId and chatAbertoNome.len > 0:
    if not pareceTelefone(chatAbertoNome): return chatAbertoNome
    fallback = chatAbertoNome
  for i in 0 ..< chatIds.len:
    if chatIds[i] == id and i < chatNomes.len and chatNomes[i].len > 0:
      if not pareceTelefone(chatNomes[i]): return chatNomes[i]
      if fallback.len == 0: fallback = chatNomes[i]
  if not ehGrupoId(id) and not id.endsWith("@lid"):
    let num = extrairNumeroJid(id)
    let alt = chaveBrAlternativa(num)
    for i in 0 ..< chatIds.len:
      if not ehGrupoId(chatIds[i]) and not chatIds[i].endsWith("@lid") and i < chatNomes.len:
        let u = extrairNumeroJid(chatIds[i])
        if u.len > 0 and (u == num or (alt.len > 0 and u == alt)) and chatNomes[i].len > 0:
          if not pareceTelefone(chatNomes[i]): return chatNomes[i]
          if fallback.len == 0: fallback = chatNomes[i]
  let noMapa = buscarEmMapaPorId(mapaNomesContatosGlobal, id)
  if noMapa.len > 0 and not pareceTelefone(noMapa): return noMapa
  fallback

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
  linhasTela: seq[string]          ## texto de cada linha de hwndListMsg (atualização incremental)
  saidas: seq[Saida]               ## envios ainda sem mensagem real no servidor
  proxSaidasMeta: seq[SaidaMeta]
  alvoCitMeta: tuple[autor, texto, tipo: string, eu: bool]
  progMidia = initTable[string, string]()   ## alvo (chave local ou id da mensagem) -> texto do envio/download em andamento

# Forward declarations corrigidas e sincronizadas
proc atualizarBarraVoz()
proc atualizarBotaoReproduzir*()
proc preencherMsgs*(payload: string)
proc redesenharMarcas(i: int = -1)
proc atualizarConversasComMeusContatos()
proc fecharSeletorMencoes*(anunciar: bool = false)

proc listaAviso(texto: string) =
  ## Lista com um único item de texto (sem mensagem real por trás: linhaMsg fica vazio).
  discard SendMessageW(hwndListMsg, LB_RESETCONTENT, 0, 0)
  linhasTela.setLen(0)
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
  result = @[hwndBtnOpcoesLista, hwndLblBusca, hwndEditBusca, hwndTabs, hwndBtnNovoStatus, hwndLblConv, hwndListConv, hwndLblMsg, hwndLblFix, hwndListFix, hwndLblCom, hwndListCom, hwndListMsg,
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
  if abaStatusAtiva() and hwndBtnNovoStatus != 0:
    result.add hwndBtnNovoStatus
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
  hwndTabs = CreateWindowExW(0, "SysTabControl32", "Filtrar conversas", WS_CHILD or WS_TABSTOP,
    0, 0, 0, 0, pai, cast[HMENU](ID_TAB_CONV), hInst, nil)
  for i, nomeAba in ABAS:
    var w = utf8ToWchar(nomeAba)
    var item: ItemAba
    item.mask = 0x0001   # TCIF_TEXT
    item.pszText = cast[pointer](w[0].addr)
    discard SendMessageW(hwndTabs, TABM_INSERIR, i.WPARAM, cast[LPARAM](item.addr))
  hwndBtnNovoStatus = btn("Novo status", ID_BTN_NOVO_STATUS)
  hwndLblConv   = rotulo("Conversas")
  hwndListConv  = lista(ID_LIST_CONV)
  hwndLblMsg    = CreateWindowExW(0, "EDIT", "Histórico de mensagens", WS_CHILD or WS_TABSTOP or ES_READONLY or ES_AUTOHSCROLL, 0, 0, 0, 0, pai, 0, hInst, nil)
  hwndLblFix    = rotulo("Mensagens fixadas")
  hwndListFix   = lista(ID_LIST_FIX)
  hwndLblCom    = rotulo("Grupos da comunidade")
  hwndListCom   = lista(ID_LIST_COM)
  hwndBtnMaisOpcoes = btn("Mais opções", ID_BTN_MAIS_OPCOES)
  hwndListMsg   = lista(ID_LIST_MSG)
  # Listas nascem com uma linha "Carregando..." (vazias, o leitor de tela anunciaria "desconhecido").
  for h in [hwndListConv, hwndListMsg]:
    listaAdicionar(h, "Carregando...")
    discard SendMessageW(h, LB_SETCURSEL, 0, 0)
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
  let naAbaStatus = abaStatusAtiva()
  if hwndBtnNovoStatus != 0:
    discard ShowWindow(hwndBtnNovoStatus, if naAbaStatus: SW_SHOW else: SW_HIDE)
    discard EnableWindow(hwndBtnNovoStatus, if naAbaStatus: TRUE else: FALSE)
  if naAbaStatus:
    mover(hwndBtnNovoStatus, 0, 94, lw, 30)
    mover(hwndLblConv, 0, 126, lw, 22)
    mover(hwndListConv, 0, 148, lw, h - 148)
  else:
    mover(hwndLblConv, 0, 94, lw, 24)
    mover(hwndListConv, 0, 118, lw, h - 118)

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
  # @lid com telefone conhecido: menção "@<lid>" (também em mensagens antigas) mostra o nome salvo ou o
  # telefone formatado, e não os dígitos do @lid.
  for lid, fone in mapaLidFoneUi:
    if mapaNomesChatAberto.hasKey(lid) or fone.len < 8: continue
    let nome = buscarEmMapaPorId(mapaNomesChatAberto, fone & "@c.us")
    adicionarMapaNomes(mapaNomesChatAberto, lid, if nome.len > 0: nome else: formatarFoneLimpo(fone))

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
  atualizarBotaoReprodStatus()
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

proc notificarAudioReproduzido*(msgId: string) =
  if chatAbertoId.len == 0 or msgId.len == 0: return
  for m in msgsAtuais:
    if m.id == msgId:
      if not m.euMesmo:
        enviarComando(CMD_MARCAR_REPRODUZIDO, chatAbertoId & SEP_CAMPO & msgId)
      return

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
      notificarAudioReproduzido(msgId)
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

  velocidadeAtual = 1.0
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

proc textoItemContato(): string =
  if itemLigacao == 1: ROTULO_ITEM_VOZ
  elif itemLigacao == 2: ROTULO_ITEM_VIDEO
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
    falar(TEXTO_PROPRIO_NUMERO)
    return
  itemLigacao = 0
  mostrarItemContato()
  solicitarLigacao(chatAbertoId, chatAbertoNome, video)

proc navegarItemContato(delta: int) =
  let maxItem = if semOpcaoLigacao(): 0 else: 2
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

proc aoFonesDosLids*(payload: string) =
  ## EV_LID_FONES: telefone dos @lid mencionados na conversa aberta (mensagens antigas sem o nome guardado).
  var mudou = false
  for reg in payload.split(SEP_REG):
    let f = reg.split(SEP_CAMPO, 1)
    if f.len < 2: continue
    let lid = normalizarJidContato(f[0])
    let dig = extrairNumeroJid(f[1])
    if lid.len == 0 or dig.len < 8 or mapaLidFoneUi.getOrDefault(lid) == dig: continue
    mapaLidFoneUi[lid] = dig
    mudou = true
  if mudou and chatAbertoId.len > 0:
    reconstruirMapaNomesChatAberto()
    if msgsAtuais.len > 0: redesenharMarcas(-1)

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
  # ao thread do Neonize (que pode estar ocupado numa sincronização). A lista é montada de uma
  # vez, ainda oculta, e já nasce com itens: o leitor de tela nunca vê lista vazia.
  let local = payloadMsgsLocal(chatAbertoId, MSGS_POR_PAGINA)
  if local.len > 0:
    preencherMsgs(local)
  else:
    listaAviso("Carregando...")   # banco sem este chat ainda: nunca deixa a lista vazia

  mostrarPainelMsg(true)
  atualizarBotaoReproduzir()
  itemLigacao = 0
  chatAbertoProprio = ehConversaPropria(chatAbertoId)
  textoContatoBase = if comAvisos: chatAbertoNome & " — comunidade"
                     elif comNomeAberta.len > 0: chatAbertoNome & " — grupo da comunidade " & comNomeAberta
                     else: chatAbertoNome
  mostrarItemContato()
  atualizarComunidadeUI()
  if chatSoAdmin: enviarComando(CMD_COMUNIDADE, chatAbertoId & SEP_CAMPO & (if comAvisos: comPaiAberta else: chatAbertoId))

  enviarComando(CMD_ABRIR, chatAbertoId & SEP_CAMPO &
    (if ehGrupoId(chatAbertoId): "1" else: "0") & SEP_CAMPO & chatAbertoNome)
  enviarComando(CMD_PRESENCA, chatAbertoId)
  enviarComando(CMD_LISTAR_FIXADAS, chatAbertoId & SEP_CAMPO & (if ehGrupoId(chatAbertoId): "1" else: "0"))

  discard SetFocus(if somenteLeituraCom(): hwndListMsg else: hwndEditMsg)

proc abaStatusAtiva*(): bool =
  hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == ABA_STATUS

proc rotuloBuscaAtual*(): string =
  if abaStatusAtiva(): "Pesquisar nos status" else: "Pesquisar conversas"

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
  if hwndLblBusca != 0: setWinText(hwndLblBusca, "Pesquisar nos status")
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
  if GetFocus() == hwndListConv and pos >= 0:
    notifyWinEvent(EVENT_OBJECT_NAMECHANGE, hwndListConv, OBJID_CLIENT, int32(pos + 1))

proc abrirConversaSelecionada*() =
  let linha = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == ABA_STATUS:
    if linha < 0 or linha >= statusGruposVisiveis.len:
      falar(textoContagemStatus())
      return
    abrirJanelaStatusComGrupo(hwndPai, statusGruposVisiveis[linha])
    return
  if linha < 0 or linha >= chatVisiveis.len:
    return
  let idx = chatVisiveis[linha]
  if idx >= chatIds.len:
    let k = idx - chatIds.len
    if k < buscaContatos.len:
      let c = buscaContatos[k]
      let nomeC = if c.nomeCompleto.len > 0: c.nomeCompleto else: c.digitos
      abrirChat(c.jid, nomeC)
      falar("Conversa com " & nomeC & ".")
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

proc abrirNovaConversa*() =
  ## Abre a janela acessível "Nova conversa" (Ctrl+N ou Menu > Nova conversa).
  if hwndPai == 0: return
  let focoAntes = GetFocus()
  enviarComando(CMD_LISTAR_CONTATOS)
  var abriu = false
  abrirNovaConversaDialogo(
    hwndPai, hFonteChat, contatosSalvosLista,
    proc (jid, nome: string) =
      abriu = true
      abrirChat(jid, nome)
      falar("Conversa com " & nome & "."),
    proc (idAnt, jid, nomeCompleto: string) =
      salvarContatoLocalUi(idAnt, jid, nomeCompleto),
    proc (jid: string) =
      removerContatoLocalUi(jid),
    ddiPadrao = ddiPadraoDeIds(meusContatos)
  )
  if not abriu:
    let destino = if focoAntes != 0 and focoAntes != hwndPai and
                     IsChild(hwndPai, focoAntes) != 0 and
                     IsWindowVisible(focoAntes) != 0 and
                     IsWindowEnabled(focoAntes) != 0:
                    focoAntes
                  elif chatAbertoId.len > 0: hwndEditMsg
                  else: hwndListConv
    discard SetFocus(destino)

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
  abrirSeletorEmojisParaEdit(hwndPai, hFonteChat, hwndEditMsg)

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

  var rc: RECT
  GetWindowRect(hwndBtnAnexar, rc.addr)
  falar("Anexar. Foto ou vídeo, documento, áudio ou qualquer arquivo.")
  let cmd = TrackPopupMenu(hMenu, 0x0020 or 0x0100 or 0x0080, rc.left, rc.top, 0, hwndPai, nil)
  DestroyMenu(hMenu)

  var tipo = ""
  case cmd
  of 2001: tipo = "Midia"
  of 2002: tipo = "Documento"
  of 2003: tipo = "Áudio"
  of 2004: tipo = "Todos"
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

proc nomeAbaAtual*(): string =
  let i = SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int
  if i >= 0 and i < ABAS.len: ABAS[i] else: ABAS[0]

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
  let aba = SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int
  if aba == ABA_STATUS:
    ultimaAbaFiltro = aba
    renderizarStatusNaListaConv(ultimoErroStatusLista)
    return
  if hwndLblConv != 0: setWinText(hwndLblConv, "Conversas")
  if hwndLblBusca != 0: setWinText(hwndLblBusca, "Pesquisar conversas")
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
    if aba == 4:
      if chatIds[i] notin ligResumo: continue
    elif aba == 3:
      if not arq: continue
    elif arq and q.len == 0: continue        # arquivadas só aparecem na aba própria (ou na pesquisa)
    if aba == 1 and chatNaoLidas[i] == 0: continue
    if aba == 2 and not ehGrupoId(chatIds[i]): continue
    if q.len > 0 and q notin chatNomesNorm[i] and chatIds[i] notin buscaIds: continue
    chatVisiveis.add i
  buscaContatos.setLen(0)
  if q.len > 0 and aba == 0:
    # Contatos sem conversa não ficam na lista principal; só aparecem aqui, na pesquisa.
    var numerosComConversa = initHashSet[string]()
    for id in chatIds: numerosComConversa.incl id.split('@')[0]
    var qDig = ""
    for ch in q:
      if ch in {'0'..'9'}: qDig.add ch
    for c in contatosSalvosLista:
      let num = c.jid.split('@')[0]
      if c.jid.len == 0 or num in numerosComConversa: continue
      let casaNome = q in normalizarBusca(c.nomeCompleto)
      let casaNum = qDig.len >= 3 and qDig in c.digitos
      if not (casaNome or casaNum): continue
      chatVisiveis.add chatIds.len + buscaContatos.len
      buscaContatos.add c
  if aba == 4:                               # ligação mais recente primeiro
    chatVisiveis.sort(proc (a, b: int): int = cmp(ligResumo[chatIds[b]].t, ligResumo[chatIds[a]].t))
  for i in chatVisiveis:
    if i >= chatIds.len:
      let c = buscaContatos[i - chatIds.len]
      let nomeC = if c.nomeCompleto.len > 0: c.nomeCompleto else: c.digitos
      novosIds.add c.jid
      novasLinhas.add nomeC & " — contato, sem conversa"
      continue
    novosIds.add chatIds[i]
    novasLinhas.add(if aba == 4: linhaLigacao(chatIds[i], chatNomes[i]) else: chatLinhas[i])

  var pos = 0                      # sem seleção anterior: cai na primeira conversa
  if idSel.len > 0:
    for r, i in chatVisiveis:
      if i < chatIds.len and chatIds[i] == idSel:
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
      if novasLinhas.len == 0:
        # Nunca vazia (o leitor diria "desconhecido"): linha informativa que não é conversa.
        listaAdicionar(hwndListConv, if chatIds.len == 0: "Carregando..."
                                     elif q.len > 0: "Nenhuma conversa encontrada."
                                     else: "Nenhuma conversa nesta aba.")
        discard SendMessageW(hwndListConv, LB_SETCURSEL, 0, 0)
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
  let abaAtual = SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int
  if abaAtual == ABA_STATUS: return textoContagemStatus()
  let nContatos = buscaContatos.len
  let n = chatVisiveis.len - nContatos
  let semBusca = getWinText(hwndEditBusca).strip().len == 0
  if nContatos > 0:
    let tConv = if n == 1: "1 conversa" else: $n & " conversas"
    let tCont = if nContatos == 1: "1 contato sem conversa" else: $nContatos & " contatos sem conversa"
    return tConv & " e " & tCont & "."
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
  ## Ao fechar a janela de Status, atualiza a aba Status e devolve o foco.
  gruposStatus = agruparStatus(itensStatus)
  if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == ABA_STATUS:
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
  if ultimoLayoutW > 0: layoutChat(ultimoLayoutW, ultimoLayoutH)
  if SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == ABA_STATUS:
    ultimoErroStatusLista = ""
    if not statusSincronizadoUmaVez and not carregandoStatus:
      carregandoStatus = true
      enviarComando(CMD_LISTAR_STATUS)
    renderizarStatusNaListaConv()
    falar((if anunciarSempre or not leitorDeTelaAtivo(): "Status. " else: "") & textoContagemStatus(), anunciarSempre)
    return
  aplicarFiltroConversas()
  falar((if anunciarSempre or not leitorDeTelaAtivo(): nomeAbaAtual() & ". " else: "") & textoContagemConversas(), anunciarSempre)

proc selecionarAbaPorIndice*(idx: int, focoAtual: HWND = 0) =
  ## Seleciona uma guia de filtro (Ctrl+1..Ctrl+9) e anuncia o filtro e a contagem.
  if hwndTabs == 0 or idx < 0 or idx >= ABAS.len: return
  discard SendMessageW(hwndTabs, TABM_DEF_SEL, idx.WPARAM, 0)
  if focoAtual != 0 and focoAtual notin [hwndTabs, hwndListConv, hwndEditBusca] and hwndListConv != 0:
    discard SetFocus(hwndListConv)
  aplicarSelecaoAba(anunciarSempre = true)

proc tratarNotifyChat*(lParam: LPARAM): bool =
  ## WM_NOTIFY: troca de aba (Todas / Não lidas / Grupos / Arquivadas / Ligações / Status).
  if lParam == 0: return false
  let nm = cast[ptr NMHDR](lParam)
  if nm.hwndFrom == hwndTabs and cast[int32](nm.code) == TABN_MUDOU:
    aplicarSelecaoAba(anunciarSempre = false)
    return true
  false

proc preencherChats*(payload: string, doCache: bool = false) =
  let limpandoProvisoria = payload.len == 0 and ultimoPayloadChats.len == 0 and
                           listaConvIds.len == 0 and SendMessageW(hwndListConv, LB_GETCOUNT, 0, 0).int > 0
  if payload == ultimoPayloadChats and not limpandoProvisoria:
    if not doCache: cacheMostrado = false     # a lista real é igual à salva: nada a refazer
    return
  ultimoPayloadChats = payload

  var novosIds, novosNomes, novasLinhas, novosNorm, novosTelefones: seq[string]
  var novosNL: seq[int]
  var novosArq: seq[bool]
  var novosSil: seq[int64]
  var novosFix: seq[bool]
  var novosProprio: seq[bool]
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
    let ultimaMsg = if f.len >= 13: f[12] else: ""
    let ultimaDeMim = f.len >= 14 and f[13] == "1"
    var ultimoAck = ACK_DESCONHECIDO
    if f.len >= 15:
      try: ultimoAck = parseInt(f[14])
      except ValueError: discard
    let ultimoAutor = if f.len >= 16: f[15] else: ""
    let foneChat = if f.len >= 17: f[16] else: ""
    if f[0].endsWith("@lid") and foneChat.len >= 8:
      let jLid = normalizarJidContato(f[0])
      if jLid.len > 0: mapaLidFoneUi[jLid] = foneChat
    novosTelefones.add foneChat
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
  chatTelefones = novosTelefones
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
  chatUltimaMsg = novosUltimaMsg
  chatUltimaDeMim = novosUltimaDeMim
  chatUltimoAck = novosUltimoAck
  chatUltimoAutor = novosUltimoAutor
  atualizarEstadoProprioAberto()
  aplicarFiltroConversas(idSel)
  atualizarNomeChamada()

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
    # Transcrevendo (também de novo, com outro modelo) vale sobre o texto antigo; se falhar, o antigo volta.
    if m.transcrevendo:
      result &= " - Transcrevendo..."
    elif m.transcricao.len > 0:
      result &= " | Transcrição: " & m.transcricao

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
  ## Mensagem + reação + estado, numa linha só (como no WhatsApp): "Você: Oi — 👍 2 — entregue às 15:03".
  result = formatarLinhaMsg(m)
  if ehApagada(m): return   # como no WhatsApp: apagada não mostra reações, horário nem confirmação de entrega
  let reacTxt = formatarReacoesMsg(m.reacoes)
  if reacTxt.len > 0: result &= " — " & reacTxt
  let rodape = formatarRodapeMsg(m)
  if rodape.len > 0: result &= " — " & rodape

proc listaSubstituir(lista: HWND, i: int, texto: string) =
  discard SendMessageW(lista, LB_DELETESTRING, i.WPARAM, 0)
  var w = utf8ToWchar(texto)
  discard SendMessageW(lista, LB_INSERTSTRING, i.WPARAM, cast[LPARAM](w[0].addr))
  if lista == hwndListMsg and i >= 0 and i < linhasTela.len: linhasTela[i] = texto

proc indiceTodas(id: string): int =
  for i in 0 ..< todasMsgs.len:
    if todasMsgs[i].id == id: return i
  -1

proc ultimaLinhaDaMsg(i: int): int =
  for r in countdown(linhaMsg.len - 1, 0):
    if linhaMsg[r] == i: return r
  -1

proc mesmaMsg(a, b: MsgUi): bool

proc reconstruirLista(inicio: int, selId: string, selUltima: bool, irParaFim: bool) =
  let ini = max(0, min(inicio, max(todasMsgs.len - 1, 0)))
  # Mesma janela com mensagens novas no fim e/ou linhas alteradas: troca só essas linhas e acrescenta
  # as novas. Sem LB_RESETCONTENT o leitor de tela não perde a posição e a lista não pisca.
  let nAnt = msgsAtuais.len
  var incremental = nAnt > 0 and todasMsgs.len - ini >= nAnt and linhasTela.len == nAnt and
                    linhaMsg.len == nAnt and SendMessageW(hwndListMsg, LB_GETCOUNT, 0, 0).int == nAnt
  if incremental:
    for i in 0 ..< nAnt:
      if not mesmaMsg(msgsAtuais[i], todasMsgs[ini + i]):
        incremental = false
        break
  discard SendMessageW(hwndListMsg, WM_SETREDRAW, 0, 0)
  try:
    if incremental:
      msgsAtuais = todasMsgs[ini .. ^1]
      for i in 0 ..< nAnt:
        let txt = formatarLinhaCompleta(msgsAtuais[i])
        if txt != linhasTela[i]: listaSubstituir(hwndListMsg, i, txt)
      for i in nAnt ..< msgsAtuais.len:
        let txt = formatarLinhaCompleta(msgsAtuais[i])
        listaAdicionar(hwndListMsg, txt)
        linhasTela.add txt
        linhaMsg.add(i)
    else:
      discard SendMessageW(hwndListMsg, LB_RESETCONTENT, 0, 0)
      msgsAtuais.setLen(0)
      if todasMsgs.len > 0: msgsAtuais = todasMsgs[ini .. ^1]
      linhaMsg.setLen(0)
      linhasTela.setLen(0)
      for i, m in msgsAtuais:
        let txt = formatarLinhaCompleta(m)
        listaAdicionar(hwndListMsg, txt)
        linhasTela.add txt
        linhaMsg.add(i)
      if msgsAtuais.len == 0: listaAviso("Carregando...")
    idPrimeiraVisivel = if msgsAtuais.len > 0: msgsAtuais[0].id else: ""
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
      transcricao: (if f.len >= 16: f[15] else: ""),
      reacoes: (if f.len >= 17: f[16] else: "")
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
  # "+chat": só o trecho final da conversa (a 1ª mensagem já está em tela); o resto é mantido.
  let cauda = payload.len > 0 and payload[0] == '+'
  let p = (if cauda: payload[1 .. ^1] else: payload).split(SEP_GRUPO, 1)
  if p.len < 2 or p[0] != chatAbertoId: return
  ultimoPayloadMsgs = payload

  var novas = msgsDoCorpo(p[1])

  descartarSaidasProntas(p[0])
  if cauda and novas.len == 0: return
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
  if aguardaPrimeiroPayload or cauda:
    if not cauda: aguardaPrimeiroPayload = false
    if todasMsgs.len > 0:
      for i in countdown(todasMsgs.high, 0):   # no trecho final a âncora está perto do fim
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

  reconstruirLista(inicio, alvo, alvoUltima, irFim)
  msgPrimeiraCarga = false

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

proc transcreverMensagemSelecionada*() =
  ## Ctrl+T ou menu: transcreve sob demanda; se já houver transcrição, transcreve de novo com o
  ## modelo escolhido agora (útil depois de trocar a qualidade nas Configurações).
  if not transcricaoDisponivel():
    if not transcricaoAtivaNasConfigs():
      falar("Ative a transcrição nas configurações de Conversas.")
    else:
      falar("O modelo de transcrição ainda não está disponível.")
    return

  let idx = indiceMsgSelecionada()
  if idx < 0 or idx >= msgsAtuais.len: return
  let m = msgsAtuais[idx]
  if m.chave.len != 0 or m.id.len == 0 or not msgEhVoz(m) or ehApagada(m):
    falar("Selecione uma mensagem de voz para transcrever.")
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
  if saidas[k].pronta:
    # A mensagem real já chegou antes deste aviso (mesma fila de eventos): tira a cópia local agora.
    descartarSaidasProntas(f[1])
    refrescarLocais()
    return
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
  mapaNomesSalvos.clear()
  mapaLidFoneUi.clear()
  contatosSalvosLista.setLen(0)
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
  chatUltimaMsg.setLen(0)
  chatUltimaDeMim.setLen(0)
  chatUltimoAck.setLen(0)
  chatUltimoAutor.setLen(0)
  chatNomesNorm.setLen(0)
  chatTelefones.setLen(0)
  chatVisiveis.setLen(0)
  listaConvIds.setLen(0)
  listaConvLinhas.setLen(0)
  buscaIds.setLen(0)
  discard SendMessageW(hwndTabs, TABM_DEF_SEL, 0, 0)
  setWinText(hwndEditBusca, "")
  msgsAtuais.setLen(0)
  linhaMsg.setLen(0)
  linhasTela.setLen(0)
  discard SendMessageW(hwndListConv, LB_RESETCONTENT, 0, 0)
  listaAdicionar(hwndListConv, "Carregando...")
  listaAviso("Carregando...")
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
  # Conversa comigo mesmo: "para mim" já apaga de vez; "para todos" não faz sentido.
  let op = perguntarApagar(hwndPai, podeApagarParaTodos(ms) and not ehConversaPropria(chatAbertoId))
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
  # Conversa individual: o mesmo nome da lista de conversas (número formatado se não estiver salvo).
  let autorNome = if m.euMesmo: "Você"
                  elif not ehGrupoId(chatAbertoId) and chatAbertoNome.len > 0: chatAbertoNome
                  else: formatarSeFone(m.remetente)
  let quem = if m.euMesmo: "você" else: autorNome
  alvoCitMeta = (
    autor: autorNome,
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

proc visualizarMidia(m: MsgUi) =
  if not msgEhImagemVideo(m) or m.id.len == 0: return
  falar("Preparando a prévia da mídia.", false)
  enviarComando(CMD_SALVAR_MIDIA, m.id & SEP_CAMPO & "\x02PREVIEW\x02")

proc atualizarReacaoNaListaUi(msgId, reacoesNovas: string, anunciarLista: bool = false) =
  for m in todasMsgs.mitems:
    if m.id == msgId:
      m.reacoes = reacoesNovas
      break
  for i in 0 ..< msgsAtuais.len:
    if msgsAtuais[i].id != msgId: continue
    if msgsAtuais[i].reacoes == reacoesNovas: return
    msgsAtuais[i].reacoes = reacoesNovas
    let r = linhaDaMsg(i)
    if r >= 0:
      substituirLinha(r, formatarLinhaCompleta(msgsAtuais[i]))
      if anunciarLista and GetFocus() == hwndListMsg and indiceMsgSelecionada() == i:
        notifyWinEvent(EVENT_OBJECT_NAMECHANGE, hwndListMsg, OBJID_CLIENT, int32(r + 1))
    break

proc aoReacaoMsgAtualizada*(payload: string) =
  let f = payload.split(SEP_CAMPO, 2)
  if f.len < 3 or f[0] != chatAbertoId or f[1].len == 0: return
  atualizarReacaoNaListaUi(f[1], f[2], anunciarLista = true)

proc reagirMsgSelecionadaCom(emoji: string) =
  let idx = indiceMsgSelecionada()
  if idx < 0 or idx >= msgsAtuais.len:
    falar("Selecione uma mensagem para reagir.")
    return
  let m = msgsAtuais[idx]
  if ehApagada(m) or m.id.startsWith("lzstreact_"):
    falar("Não é possível reagir a esta mensagem.")
    return
  if m.id.len == 0:
    falar("Aguarde o envio da mensagem antes de reagir.")
    return
  let alt = alternarReacaoMsg(m.reacoes, emoji)
  atualizarReacaoNaListaUi(m.id, alt.nova, anunciarLista = false)
  reagirMsg(chatAbertoId, m.id, alt.emojiFinal, anunciarPadrao = false)
  falar(if alt.removida: "Reação removida." else: alt.emojiFinal)

proc abrirMenuMensagem() =
  ## Tecla Aplicação: opções iguais ao WhatsApp (regras em msgmenu.acoesDisponiveis).
  let alvos = alvosMsgs()
  if alvos.len == 0: return
  let grupo = ehGrupoId(chatAbertoId)
  var emoji = ""
  let acao = escolherAcaoMsg(hwndPai, alvos, grupo, emoji)
  case acao
  of amDados: mostrarDadosMsg(hwndPai, alvos[0], grupo, meusContatos, mapaNomesChatAberto)
  of amResponder: iniciarResposta(alvos[0])
  of amResponderPrivado: responderEmParticular(alvos[0])
  of amAbrirConversa: discard abrirConversaDoAutor(alvos[0])
  of amAbrirLink: abrirLinkDaMensagem(alvos[0])
  of amConfirmarLinks:
    discard definirConfirmarAbertura(true)
    falar("Vou voltar a perguntar antes de abrir links.")
  of amCopiar:
    if copiarMsgs(hwndPai, alvos) and selIds.len > 0:
      limparSel()
      redesenharMarcas()
  of amReagir:
    if emoji.len == 0:
      let cur = minhaReacaoNaMsg(alvos[0].reacoes)
      if cur.len > 0: reagirMsgSelecionadaCom("")
      else: reagirMsg(chatAbertoId, alvos[0].id, "")
    else:
      reagirMsgSelecionadaCom(emoji)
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
  of amSalvar: salvarMidia(alvos[0])
  of amDenunciar: discard denunciarMsg(hwndPai, chatAbertoId, alvos[0])
  of amApagar: apagarAlvos()
  of amNenhuma: discard
  if acao in {amDados, amConfirmarLinks, amCopiar, amReagir, amFixar, amFavoritar, amVisualizar, amTranscrever, amSalvar, amDenunciar, amNenhuma}:
    discard SetFocus(hwndListMsg)

proc abrirMenuLista() =
  ## Botão "Mais opções": novo grupo, nova comunidade, marcar como lidas, favoritas.
  ## (Arquivadas e Ligações ficam nas abas, junto de Todas, Não lidas e Grupos.)
  let acao = escolherAcaoLista(hwndPai)
  if acao != alNenhuma: executarAcaoLista(hwndPai, acao)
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

proc abrirMenuConversa() =
  ## Tecla Aplicação numa conversa da lista: bloquear, adicionar aos contatos, limpar, arquivar, fixar, silenciar.
  let linha = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  if linha < 0 or linha >= chatVisiveis.len: return
  let idx = chatVisiveis[linha]
  if idx >= chatIds.len or idx >= chatNomes.len: return
  var totalFix = 0
  for fx in chatFix:
    if fx: inc totalFix
  let salvoAgenda = if mapaNomesSalvos.len > 0:
                      (if buscarEmMapaPorId(mapaNomesSalvos, chatIds[idx]).len > 0: 1'i8 else: 0'i8)
                    else: -1'i8
  let info = ConversaInfo(id: chatIds[idx], nome: chatNomes[idx], grupo: ehGrupoId(chatIds[idx]),
                          arquivada: idx < chatArq.len and chatArq[idx],
                          silenciadaAte: (if idx < chatSilAte.len: chatSilAte[idx] else: 0'i64),
                          fixada: idx < chatFix.len and chatFix[idx], totalFixadas: totalFix,
                          grupoFlags: (if idx < chatGrupoFlags.len: chatGrupoFlags[idx] else: ""),
                          salvoAgenda: salvoAgenda)
  var duracao = dsNenhuma
  let acao = escolherAcaoConversa(hwndPai, info, duracao)
  var apagarMidias = false
  if acao in {acLimparConversa, acApagarConversa} and
     not perguntarLimpar(hwndPai, nomeDaConversa(info), apagarMidias, apagar = acao == acApagarConversa):
    discard SetFocus(hwndListConv)
    return
  if acao == acAdicionarContato:
    var numDig = digitosTelefone(info.id)
    if numDig.len < 8 and idx < chatTelefones.len and chatTelefones[idx].len >= 8:
      numDig = chatTelefones[idx]
    if numDig.len < 8:
      numDig = mapaLidFoneUi.getOrDefault(normalizarJidContato(info.id))
    if numDig.len < 8 and pareceTelefone(info.nome):
      let nv = normalizarNumeroContato(info.nome)
      if nv.ok and nv.digitos.len >= 8: numDig = nv.digitos
    let numIni = if numDig.len >= 8: "+" & numDig else: ""
    var perfilCand = buscarEmMapaPorId(mapaNomesContatosGlobal, info.id)
    if perfilCand.len == 0 or pareceTelefone(perfilCand):
      perfilCand = if not pareceTelefone(info.nome): info.nome else: ""
    perfilCand = perfilCand.strip(chars = {'~', ' '})
    if pareceTelefone(perfilCand): perfilCand = ""
    abrirNovaConversaDialogo(
      hwndPai, hFonteChat, contatosSalvosLista, nil,
      proc (idAnt, jid, nomeCompleto: string) =
        salvarContatoLocalUi(idAnt, jid, nomeCompleto)
        let chAlvo = chaveCanonicaContato(jid)
        for ci in 0 ..< chatIds.len:
          if chatIds[ci] == jid or chatIds[ci] == info.id or
             (chAlvo.len > 0 and chaveCanonicaContato(chatIds[ci]) == chAlvo):
            if ci < chatNomes.len: chatNomes[ci] = nomeCompleto
            if ci < chatNomesNorm.len: chatNomesNorm[ci] = normalizarBusca(nomeCompleto)
        atualizarConversasComMeusContatos(),
      nil,
      ddiPadrao = ddiPadraoDeIds(meusContatos),
      diretoNovoContato = true,
      numeroInicialDireto = numIni,
      nomePerfilDireto = perfilCand
    )
    discard SetFocus(hwndListConv)
    return
  if acao == acAdicionarMembros:
    var numeros, nomesC: seq[string]
    for j in 0 ..< chatIds.len:
      if chatIds[j].endsWith("@c.us") and j < chatNomes.len:
        numeros.add chatIds[j].split('@')[0]
        nomesC.add chatNomes[j]
    let marcados = escolherContatos(hwndPai, "Adicionar membros a " & info.nome, nomesC)
    var escolhidos: seq[string]
    for k in marcados:
      if k >= 0 and k < numeros.len: escolhidos.add numeros[k]
    adicionarMembros(info, escolhidos)
    discard SetFocus(hwndListConv)
    return
  if acao != acNenhuma:
    aplicarEfeitoConv(info, executarAcaoConversa(hwndPai, acao, info, duracao, apagarMidias))
  discard SetFocus(hwndListConv)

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

  if foco == hwndListMsg and msg.message in [WM_CHAR.UINT, WM_SYSCHAR.UINT]:
    let altChar = (GetKeyState(VK_MENU) and 0x8000) != 0
    let ctrlChar = (GetKeyState(VK_CONTROL) and 0x8000) != 0
    if altChar and not ctrlChar and (msg.wParam == ord('r').WPARAM or msg.wParam == ord('R').WPARAM):
      return true
    if not altChar and not ctrlChar and msg.wParam in ord('1').WPARAM .. ord('6').WPARAM:
      return true
    if not altChar and not ctrlChar and (msg.wParam == ord('r').WPARAM or msg.wParam == ord('R').WPARAM):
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

  if msg.message notin [WM_KEYDOWN.UINT, WM_SYSKEYDOWN.UINT]: return false

  let ctrlOn = (GetKeyState(VK_CONTROL) and 0x8000) != 0
  let altOn = (GetKeyState(VK_MENU) and 0x8000) != 0

  let shiftOn = (GetKeyState(VK_SHIFT) and 0x8000) != 0
  let repetidaTecla = (msg.lParam and (1 shl 30)) != 0

  if foco == hwndListMsg and altOn and not ctrlOn and not shiftOn and msg.wParam == ord('R').WPARAM:
    if not repetidaTecla:
      var emojiEsc = ""
      let escolheu = escolherReacaoRapida(hwndPai, false, emojiEsc)
      discard SetFocus(hwndListMsg)
      if escolheu:
        reagirMsgSelecionadaCom(emojiEsc)
    return true

  if msg.message == WM_SYSKEYDOWN: return false

  if foco == hwndListMsg and not ctrlOn and not altOn and not shiftOn:
    let k = msg.wParam.int
    let dig =
      if k >= ord('1') and k <= ord('6'): k - ord('1')
      elif k >= VK_NUMPAD1 and k <= VK_NUMPAD6: k - VK_NUMPAD1
      else: -1
    if dig >= 0 and dig < REACOES_CHAT.len:
      if not repetidaTecla:
        reagirMsgSelecionadaCom(REACOES_CHAT[dig][1])
      return true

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

  # --- ligações: Control L = voz, Control Shift L = vídeo; durante a ligação Control D = microfone e
  #     Control E = câmera (vale mais que o Control E de encaminhar) ---
  if ctrlOn and not altOn and msg.wParam == ord('L').WPARAM:
    if not repetidaTecla: ligarDaConversa(shiftOn)
    return true
  if ctrlOn and not altOn and not shiftOn and msg.wParam == ord('D').WPARAM and chamadaAtiva():
    if not repetidaTecla: alternarMicrofoneLigacao()
    return true
  if ctrlOn and not altOn and not shiftOn and msg.wParam == ord('E').WPARAM and chamadaAtiva():
    if not repetidaTecla: alternarCameraLigacao()
    return true
  # Controle do nome do contato: as setas percorrem nome -> chamada de voz -> chamada de vídeo; Enter liga.
  if foco == hwndLblMsg and chatAbertoId.len > 0 and not ctrlOn and not altOn and not shiftOn:
    if msg.wParam == VK_RIGHT or msg.wParam == VK_DOWN:
      navegarItemContato(1)
      return true
    if msg.wParam == VK_LEFT or msg.wParam == VK_UP:
      navegarItemContato(-1)
      return true
    if msg.wParam == VK_RETURN:
      if not repetidaTecla:
        if itemLigacao == 0: falar(textoContatoBase)
        else: ligarDaConversa(itemLigacao == 2)
      return true

  # --- pesquisa ---
  if foco == hwndEditBusca and not altOn and not ctrlOn:
    if msg.wParam == VK_DOWN:
      if abaStatusAtiva() and hwndBtnNovoStatus != 0 and IsWindowEnabled(hwndBtnNovoStatus) != 0:
        discard SetFocus(hwndBtnNovoStatus)
        if not leitorDeTelaAtivo(): falar("Novo status, botão.")
        return true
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
  # --- botão Novo status (guia Status) ---
  if foco == hwndBtnNovoStatus and not ctrlOn and not altOn and not shiftOn:
    if msg.wParam == VK_UP:
      discard SetFocus(hwndEditBusca)
      falar(rotuloBuscaAtual() & ".")
      return true
    if msg.wParam == VK_DOWN:
      discard SetFocus(hwndListConv)
      if SendMessageW(hwndListConv, LB_GETCOUNT, 0, 0).int > 0 and
         SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int < 0:
        discard SendMessageW(hwndListConv, LB_SETCURSEL, 0, 0)
      return true
    if msg.wParam == VK_RETURN or msg.wParam == VK_SPACE:
      if not repetidaTecla: abrirNovoStatus()
      return true
  # --- opções das conversas: botão (Enter, Espaço ou seta para baixo) e tecla Aplicação na lista ---
  if foco == hwndBtnOpcoesLista and not ctrlOn and not altOn and not shiftOn and
     (msg.wParam == VK_RETURN or msg.wParam == VK_SPACE or msg.wParam == VK_DOWN):
    if not repetidaTecla: abrirMenuLista()
    return true
  if foco == hwndListConv and msg.wParam == VK_APPS and not ctrlOn and not altOn:
    if not repetidaTecla: abrirMenuConversa()
    return true
  # seta para cima na primeira conversa -> pesquisar (ou botão Novo status na guia Status)
  if foco == hwndListConv and msg.wParam == VK_UP and not ctrlOn and not altOn and not shiftOn:
    if SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int <= 0:
      if abaStatusAtiva() and hwndBtnNovoStatus != 0 and IsWindowEnabled(hwndBtnNovoStatus) != 0:
        discard SetFocus(hwndBtnNovoStatus)
        if not leitorDeTelaAtivo(): falar("Novo status, botão.")
      else:
        discard SetFocus(hwndEditBusca)
        falar(rotuloBuscaAtual() & ".")
      return true
  if ctrlOn and not altOn and msg.wParam == ord('F').WPARAM and foco != hwndEditMsg:
    discard SetFocus(hwndEditBusca)
    falar(rotuloBuscaAtual() & ".")
    return true

  if ctrlOn and not altOn and not shiftOn:
    let k = msg.wParam.int
    let abaIdx =
      if k >= ord('1') and k <= ord('9'): k - ord('1')
      elif k >= VK_NUMPAD1 and k <= VK_NUMPAD9: k - VK_NUMPAD1
      else: -1
    if abaIdx >= 0 and abaIdx < ABAS.len:
      if not repetidaTecla:
        selecionarAbaPorIndice(abaIdx, foco)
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
      falar(if estavaGravando: "Cancelado." else: "Gravação descartada.")
      return true
    if modoSel:
      alternarModoSel()
      return true
    if foco == hwndListMsg and progMidia.len > 0:
      # Esc na mensagem que está enviando/baixando cancela a transferência (o arquivo parcial é apagado).
      let idx = indiceMsgSelecionada()
      if idx >= 0 and idx < msgsAtuais.len and textoProgressoMsg(msgsAtuais[idx]).len > 0 and
         cancelarTransferenciaAtual():
        falar("Cancelando.")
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
    if msg.wParam == ord('R').WPARAM and not ctrlOn and not shiftOn:
      if not repetida and not bloqueadoSomenteLeitura():
        let idxR = indiceMsgSelecionada()
        if idxR >= 0 and idxR < msgsAtuais.len and not ehApagada(msgsAtuais[idxR]) and
           msgsAtuais[idxR].id.len > 0 and not msgsAtuais[idxR].id.startsWith("lzstreact_"):
          iniciarResposta(msgsAtuais[idxR])
        else:
          falar("Não é possível responder a esta mensagem.")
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

  if msg.wParam == VK_TAB and not ctrlOn and not altOn:
    if foco == hwndLblMsg and itemLigacao != 0:   # saiu do controle: volta a mostrar o nome do contato
      itemLigacao = 0
      mostrarItemContato()
    let shift = (GetKeyState(VK_SHIFT) and 0x8000) != 0
    if abaStatusAtiva() and hwndBtnNovoStatus != 0 and IsWindowEnabled(hwndBtnNovoStatus) != 0:
      if not shift and foco == hwndEditBusca:
        discard SetFocus(hwndBtnNovoStatus)
        return true
      if not shift and foco == hwndBtnNovoStatus:
        discard SetFocus(hwndListConv)
        return true
      if shift and foco == hwndListConv:
        discard SetFocus(hwndBtnNovoStatus)
        return true
      if shift and foco == hwndBtnNovoStatus:
        discard SetFocus(hwndEditBusca)
        return true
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
    if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == ABA_STATUS:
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

  if foco == hwndListMsg and msg.wParam == ord('V').WPARAM:
    falar(alternarVelocidade())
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
        elif msgEhReproduzivel(msgsAtuais[idx]):
          reproduzirMensagemSelecionada()
        elif msg.wParam == VK_RETURN and qtdLinksMsg(msgsAtuais[idx]) > 0:
          abrirLinkDaMensagem(msgsAtuais[idx], shiftOn)   # Shift+Enter mostra o aviso mesmo com "não perguntar mais"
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
  of ID_BTN_NOVO_STATUS:
    abrirNovoStatus()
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
