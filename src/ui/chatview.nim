## Tela de Chat e Regras de Navegação Acessível Limpa.
import winim/lean
import std/[strutils, os, tables, sets, json, sequtils]
import acessibilidade, winutil, wppapi, audio, msgstatus, msgacoes, msgmenu, message_kinds, anexos, sons, janelachamada
import convmenu, convregras, emojiview, mencoes, transcricao, statusplayer, contatos, novaconversa, novostatus, statusmodal, statusviewers
import dadoscontato, dadosgrupo, gruporegras, grupoacoes, metaiaregras, novogrupo, comunidaderegras, telacomunidade
import enquete, agendar
import linkswhatsapp
from linkregras import contarLinks, rotuloLinks, rotuloLinksDoTexto, definirConfirmarAbertura, abrirArquivoMidia, extrairLinks
import mediaplayer, midiaregras, regras_player, videoweb, titulosvideo
from cripto import conferirSenhaUsuario
from protobuf_mini import decodificarSenhaUsuario
from config import nil
from std/times import epochTime, now, DateTime
from std/algorithm import sort
from chamadas import TEXTO_PROPRIO_NUMERO, ChamadaAtiva, ParticipanteChamada,
  TEXTO_LIGACAO_TERMINOU, pessoasDaChamadaAtiva, nomesCurtos, listarNomes, resumirNomes, carregarPerfis
import registroligacoes, telaligacao, criarlinkchamada, linkwhatsapp, convites
from neonize_ffi import neonizeConvitesDisponivel
from telefones import formatarFoneLimpo
from registro import registrarExcecao
import i18n
from dados import dirDados, StatusMetaInfo, alternarReacaoMsg, formatarReacoesMsg, minhaReacaoNaMsg
from banco import lerTranscricaoBanco, lerTitulosVideo, lerPerfisLigacao, DURACAO_STATUS_SEG
export msgacoes
export WM_MIDIA_CHAT, WM_VIDEO_WEB, WM_TITULO_VIDEO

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
  ID_TAB_CONV        = 232   # guias: Conversas / Arquivadas / Status / Comunidades / Ligações / Canais
  ID_BTN_OPCOES_LISTA = 233  # botão "Mais opções das conversas"
  ID_BTN_NOVO_STATUS  = 234  # botão "Novo status" (exibido apenas na guia Status)
  ID_BTN_CRIAR_LINK   = 240  # botão "Criar link de chamada" (exibido apenas na guia Ligações)
  ID_RAD_TODAS        = 235   # filtro Todas (botão de opção)
  ID_RAD_NAO_LIDAS    = 236
  ID_RAD_GRUPOS       = 237
  ID_BTN_LIGAR        = 239   # "Ligar" no cabeçalho: menu com chamada de voz e de vídeo
  ID_BTN_DADOS        = 214   # nome no alto da conversa: abre os dados do contato ou do grupo
  ID_BTN_AUDIO_PC     = 238   # "Gravar áudio do computador" (abre menu, não grava na hora)
  TIMER_BUSCA_ID     = 2     # espera 0,6 s sem digitar para pesquisar dentro das mensagens
  TIMER_MINHA_PRESENCA_ID = 7701   # de tempos em tempos: avisa os outros que estou digitando ou gravando
  TIMER_DIGITANDO_ID = 7     # "digitando" que não recebeu o aviso de parou: some sozinho
  EN_MUDOU           = 0x0300
  # mensagens do controle de abas (SysTabControl32), definidas aqui para não depender de outro módulo
  TABM_INSERIR       = 0x133E   # TCM_INSERTITEMW
  TABM_LER_SEL       = 0x130B   # TCM_GETCURSEL
  TABM_DEF_SEL       = 0x130C   # TCM_SETCURSEL
  TABN_MUDOU         = -551'i32 # TCN_SELCHANGE
  ABA_CONVERSAS = 0
  ABA_ARQUIVADAS = 1
  ABA_STATUS = 2
  ABA_COMUNIDADES = 3
  ABA_LIGACOES = 4
  ABA_CANAIS = 5
  N_GUIAS = 6
  N_FILTROS = 3
  FILTRO_TODAS = 0
  FILTRO_NAO_LIDAS = 1
  FILTRO_GRUPOS = 2
  WM_ANUNCIO_LISTA* = WM_APP + 81   ## um só anúncio da contagem, depois que o filtro assentou
  WM_CARGA_HISTORICO* = WM_APP + 82 ## histórico local da conversa recém-aberta, fora do foco inicial
  LINHA_SEM_CONVERSA = -1            # em chatVisiveis: linha da guia Ligações (quem é está em listaConvIds)
  LINHA_TRANCADAS = -2               # em chatVisiveis: "Conversas trancadas, N" (Enter entra nelas)
  LINHA_SAIR_TRANCADAS = -3          # em chatVisiveis: "Voltar para as conversas" (dentro das trancadas)
  ID_LINHA_TRANCADAS = "__trancadas__"
  ID_LINHA_SAIR_TRANCADAS = "__sair_trancadas__"
  PREFIXO_ID_LIGACAO = "__ligacao__:"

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
    result = t("Meu status — ", "My status — ", "Mi estado — ") & (if n == 1: t("1 atualização", "1 update", "1 actualización") else: $n & t(" atualizações", " updates", " actualizaciones"))
    if hora.len > 0: result &= " — " & hora
    if maxViews == 1: result &= t(" — 1 visualização", " — 1 view", " — 1 visualización")
    elif maxViews > 1: result &= " — " & $maxViews & t(" visualizações", " views", " visualizaciones")
    if maxCurt == 1: result &= t(" — ❤️ 1 curtida", " — ❤️ 1 like", " — ❤️ 1 me gusta")
    elif maxCurt > 1: result &= " — ❤️ " & $maxCurt & t(" curtidas", " likes", " me gusta")
    return
  let naoVistos = naoVistosDoGrupo(g, itens)
  if naoVistos > 0:
    g.contato & " — " & $naoVistos & (if naoVistos == 1: t(" não lida", " unread", " no leída") else: t(" não lidas", " unread", " no leídas"))
  else:
    g.contato & " — " & $g.indices.len & (if g.indices.len == 1: t(" lida", " read", " leída") else: t(" lidas", " read", " leídas"))

var
  hwndPai: HWND
  hFonteChat: HFONT
  hwndLblConv*, hwndListConv*: HWND
  hwndBtnDados*, hwndListMsg*, hwndLblEdit*, hwndEditMsg*: HWND
  hwndLblHist*: HWND         ## rótulo da lista de mensagens: é dele que o leitor de tela tira o nome da lista
  historicoVisitado = false  ## já entrou na lista desta conversa: ao voltar, o foco fica na mensagem em que estava
  naoLidasAoEntrar* = 0      ## quantas não lidas a conversa tinha ao ser aberta (a lista zera isso ao marcar como lida)
  hwndLblFix*, hwndListFix*: HWND   ## rótulo (com a contagem) + lista das mensagens fixadas
  fixLinhaIds: seq[string]          ## id de cada linha da lista de fixadas, na ordem da tela
  hwndLblCom*, hwndListCom*: HWND   ## rótulo + lista dos grupos da comunidade (só nos avisos de uma comunidade)
  hwndListMencoes*: HWND            ## lista de sugestões de `@` (flutuante acima do campo de texto)
  grupoParticipantesCache = initTable[string, seq[ParticipanteGrupo]]()
  grupoAdminCache = initTable[string, bool]()
  grupoParticipantesAberto: seq[ParticipanteGrupo]
  grupoSouAdminAberto = false
  grupoMetaCache = initTable[string, MetaGrupoUI]()   ## descrição, permissões e temporárias de cada grupo
  grupoMetaAberto: MetaGrupoUI
  buscaConvTermo = ""               ## "Pesquisar" do Mais opções: último texto e última mensagem achada
  buscaConvUltimoId = ""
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
  alvoOrigemChat = ""              ## responder em particular: o grupo da mensagem citada
  chatSoAdmin = false               ## só administrador envia aqui (avisos, ou subgrupo da comunidade com announce)
  comNomeAberta = ""                ## nome da comunidade da conversa aberta
  comMapa: seq[int]                 ## por linha da lista de grupos: -1 avisos, -2 título de seção, >= 0 índice em comIds
  chatComAnn: seq[string]           ## por conversa: "1" = só administradores enviam
  comAdmin = ""                     ## "" ainda não sei, "1" sou administrador, "0" não sou, "?" o servidor não soube dizer
  comPaiAberta = ""                 ## id da comunidade aberta
  comIds, comNomes: seq[string]     ## grupos da comunidade (sem os avisos), na ordem da lista
  comPart: seq[bool]                ## true = já participo
  comPedido: seq[bool]              ## true = pedi para entrar (aguarda um admin)
  comAvisouLeitura = false
  comCache = initTable[string, string]()   ## avisos -> última resposta do servidor (abre sem esperar)
  versaoComunidade = initTable[string, int]()   ## avisos -> sobe a cada resposta: a tela Comunidade aberta se refaz
  fixadasEventos: int               ## EV_FIXADAS desta conversa (os 2 primeiros são a abertura: não anunciam nada)
  hwndBtnReprod*, hwndBtnEmojis*, hwndBtnAnexar*, hwndBtnEnviar*, hwndBtnGravar*: HWND
  hwndBtnAudioPc*: HWND   ## menu: todo o sistema ou aplicativos escolhidos
  hwndBtnMaisOpcoes*, hwndBtnDescartar*, hwndBtnLigar*: HWND
  hwndAvisoSoAdmin*: HWND   ## no lugar do campo de escrever, quando só admins enviam (somente leitura, focável)
  hwndLblBusca*, hwndEditBusca*, hwndTabs*: HWND
  hwndQuadroFiltros*: HWND   ## quadro "Filtros" em volta dos botões de opção
  hwndRadTodas*, hwndRadNaoLidas*, hwndRadGrupos*: HWND   ## filtros da guia Conversas (um marcado)
  hwndBtnOpcoesLista*: HWND
  hwndBtnNovoStatus*: HWND   ## só na guia Status, entre as guias e a lista
  hwndBtnCriarLink*: HWND    ## só na guia Ligações, entre as guias e a lista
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
  chatUltimoT: seq[int64]        ## horário (segundos Unix) da última mensagem
  chatUltimaDuracao: seq[int]    ## duração em segundos da última mensagem (áudio/vídeo/voz); 0 se não for mídia com duração
  chatTrancada: seq[bool]        ## conversa trancada: fora da lista, só em "Conversas trancadas"
  modoTrancadas: bool            ## a guia Conversas mostra só as trancadas
  codigoTrancadas: string        ## código secreto do WhatsApp (UserPassword em bytes); vazio = sem código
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
  dicaCabecalhoAtual = ""          ## dica que o botão do nome já mostra
  statusContatoAberto = ""         ## status da conversa aberta (online, visto por último...)
  digitandoAberto = ""             ## "digitando" / "gravando áudio" da conversa aberta (some com o aviso de parou)
  meusContatos = initHashSet[string]() ## ids/números do próprio contato recebidos do WPP
  chatAbertoProprio = false        ## true quando a conversa aberta é consigo mesmo
  aguardandoAudioTranscricao = initTable[string, string]() ## msgId -> chatId esperando download do áudio para transcrever
  transcricoesAutomaticas = initHashSet[string]()  ## transcrições pedidas sozinhas (Configurações): erro não é falado
  hwndPainelVideo*: HWND           ## saída do vídeo da conversa (libmpv): oculto, aparece só enquanto um vídeo toca
  midiaMsgId = ""                  ## mensagem de áudio/vídeo carregada na libmpv (tocando ou pausada)
  midiaAguardandoId = ""           ## mensagem de áudio/vídeo esperando o download para começar
  midiaEsperaDesde = 0'i64
  midiaEsperaAnunciada = true

proc pararMidiaChat*()   # chatview_audio.inc: para a mensagem de áudio/vídeo e libera a libmpv
proc atualizarLinhaMidia(msgId: string)   # chatview_midia.inc: refaz o rótulo do botão na linha
proc posicionarPainelVideo()              # chatview_midia.inc: painel de vídeo no canto da conversa
# chatview_videoweb.inc: vídeo de link tocado na conversa (botão "Reproduzir vídeo" acima da mensagem)
proc linhasDaMsg(m: MsgUi): seq[string]
proc posicaoBotaoVideo(r: int): int
proc carregarTitulosVideo(msgs: openArray[MsgUi])
proc pedirTitulosQueFaltam()
proc esquecerTitulosVideo()
proc pararVideoDeLink()
proc atualizarBotoesVideo(msgId = "", url = "")
# chatview_status_videoweb.inc: vídeo de link num Status de texto (toca sozinho, como um Status de vídeo)
proc videoWebNoStatus(): bool
proc posicionarPainelVideoStatus()
proc definirVolumeVideoWebStatus(vol: int)
proc pararVideoWebStatus()
proc iniciarVideoWebStatus(item: ItemStatusUi)
proc alternarPausaVideoWebStatus()
proc saltarVideoWebStatus(segundos: int)
proc falarTempoVideoWebStatus()
proc aoEventoVideoWebStatus()
proc nomesGuias*(): array[N_GUIAS, string] =
  [t("Conversas", "Chats", "Chats"),
   t("Arquivadas", "Archived", "Archivadas"),
   t("Status", "Status", "Estados"),
   t("Comunidades", "Communities", "Comunidades"),
   t("Ligações", "Calls", "Llamadas"),
   t("Canais", "Channels", "Canales")]

proc nomesFiltros*(): array[N_FILTROS, string] =
  [t("Todas", "All", "Todas"),
   t("Não lidas", "Unread", "No leídas"),
   t("Grupos", "Groups", "Grupos")]

# Partes da tela (na ordem em que o código depende uma da outra):
include "chatview_status.inc"
include "chatview_tela.inc"
include "chatview_canais.inc"
include "chatview_audio.inc"
include "chatview_conversas.inc"
include "chatview_mensagens.inc"
include "chatview_midia.inc"
include "chatview_videoweb.inc"
include "chatview_status_videoweb.inc"
include "chatview_acoes.inc"
include "chatview_keys_common.inc"
include "chatview_keys_messages.inc"
include "chatview_keys_conversation.inc"
include "chatview_keys_navigation.inc"
include "chatview_teclado.inc"

proc aplicarTextosChat*() =
  ## Troca só o texto visível. Não recria janela, não mexe na ordem do Tab nem nos ids.
  if hwndTabs == 0: return
  let guias = nomesGuias()
  for i, nome in guias:
    var w = utf8ToWchar(nome)
    var item: ItemAba
    item.mask = 0x0001
    item.pszText = cast[pointer](w[0].addr)
    discard SendMessageW(hwndTabs, 0x133F, i.WPARAM, cast[LPARAM](item.addr))
  let filtros = nomesFiltros()
  # Teclas de acesso (Alt+letra): letras que não repetem entre os controles visíveis juntos, nem com a barra
  # de menus (M, C, J; em inglês M, S, H; em espanhol M, A, Y). Uma letra por controle em cada idioma.
  for (h, letras) in [
      (hwndBtnOpcoesLista, t("O", "O", "O")), (hwndLblBusca, t("P", "C", "B")),
      (hwndRadTodas, t("T", "A", "T")), (hwndRadNaoLidas, t("N", "U", "N")), (hwndRadGrupos, t("U", "G", "G")),
      (hwndBtnNovoStatus, t("N", "W", "N")), (hwndBtnCriarLink, t("K", "K", "C")),
      (hwndLblConv, t("S", "TA", "S")), (hwndBtnMaisOpcoes, t("A", "P", "P")), (hwndBtnLigar, t("L", "L", "L")),
      (hwndLblFix, t("F", "D", "F")), (hwndLblHist, t("H", "Y", "H")), (hwndLblEdit, t("D", "I", "I")),
      (hwndBtnEmojis, t("I", "J", "J")), (hwndBtnAnexar, t("X", "F", "D")), (hwndBtnEnviar, t("V", "N", "V")),
      (hwndBtnGravar, t("ZG", "VE", "ZD")), (hwndBtnAudioPc, t("G", "R", "U")),
      (hwndBtnReprod, t("Z", "B", "U")), (hwndBtnDescartar, t("E", "R", "E"))]:
    definirTecla(h, letras)
  if hwndQuadroFiltros != 0: setWinText(hwndQuadroFiltros, t("Filtros", "Filters", "Filtros"))
  if hwndRadTodas != 0: setWinText(hwndRadTodas, filtros[0])
  if hwndRadNaoLidas != 0: setWinText(hwndRadNaoLidas, filtros[1])
  if hwndRadGrupos != 0: setWinText(hwndRadGrupos, filtros[2])
  if hwndBtnNovoStatus != 0: setWinText(hwndBtnNovoStatus, t("Novo status", "New status", "Nuevo estado"))
  if hwndBtnCriarLink != 0: setWinText(hwndBtnCriarLink, ROTULO_CRIAR_LINK)
  if hwndLblConv != 0: setWinText(hwndLblConv, nomeAbaAtual())
  definirRotuloBusca(rotuloBuscaAtual())
  if hwndBtnOpcoesLista != 0: setWinText(hwndBtnOpcoesLista, t("Mais opções", "More options", "Más opciones"))
  if chatAbertoId.len > 0: atualizarTextoCabecalho()
  if hwndLblHist != 0: setWinText(hwndLblHist, rotuloHistorico())
  if hwndAvisoSoAdmin != 0: definirNomeAcessivel(hwndAvisoSoAdmin, t("Aviso", "Notice", "Aviso"))
  if hwndListMencoes != 0: definirNomeAcessivel(hwndListMencoes, t("Sugestões de menção", "Mention suggestions", "Sugerencias de mención"))
  if hwndLblFix != 0: setWinText(hwndLblFix, t("Mensagens fixadas", "Pinned messages", "Mensajes fijados"))
  if hwndLblCom != 0: setWinText(hwndLblCom, t("Grupos da comunidade", "Community groups", "Grupos de la comunidad"))
  if hwndBtnMaisOpcoes != 0: setWinText(hwndBtnMaisOpcoes, t("Mais opções", "More options", "Más opciones"))
  if hwndBtnLigar != 0: setWinText(hwndBtnLigar, t("Ligar", "Call", "Llamar"))
  if hwndLblEdit != 0:
    if modoEnvio == meEditar:
      setWinText(hwndLblEdit, t("Editando mensagem", "Editing message", "Editando mensaje"))
    elif modoEnvio == meResponder:
      let quem = if alvoCitMeta.eu: t("você", "you", "tú") else: semNumeroOculto(alvoCitMeta.autor)
      let trecho = alvoCitMeta.texto.replace("\n", " ").strip()
      var n = min(40, trecho.len)
      while n > 0 and n < trecho.len and (ord(trecho[n]) and 0xC0) == 0x80: dec n
      let curto = if n >= trecho.len: trecho else: trecho[0 ..< n] & "..."
      setWinText(hwndLblEdit, t("Respondendo a ", "Replying to ", "Respondiendo a ") & escaparTecla(quem & ": " & curto))
    else:
      setWinText(hwndLblEdit, rotuloCampoMsg())
  if hwndBtnEmojis != 0: setWinText(hwndBtnEmojis, t("Emojis", "Emojis", "Emojis"))
  if hwndBtnAnexar != 0: setWinText(hwndBtnAnexar, t("Anexar", "Attach file", "Adjuntar"))
  if hwndBtnEnviar != 0: setWinText(hwndBtnEnviar, t("Enviar", "Send", "Enviar"))
  if hwndBtnAudioPc != 0:
    setWinText(hwndBtnAudioPc, t("Gravar áudio do sistema", "Record system audio", "Grabar audio del sistema"))
    nomeBotaoAudioPc(false)
  if hwndBtnDescartar != 0: setWinText(hwndBtnDescartar, t("Descartar", "Discard", "Descartar"))
  atualizarBarraVoz()
  atualizarBotaoReproduzir()
  atualizarBotoesVideo()

aoMudarIdioma(aplicarTextosChat)
