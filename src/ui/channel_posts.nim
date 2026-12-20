## A channel opened as a read-only chat.

import winim/lean
import std/[strutils, tables]
import accessibility, wppapi, audio, message_tools, group_rules, i18n
import channel_screen, channels_tab, chat_header, chat_layout, chat_windows, community_groups_list,
  group_state, media_state, mention_picker, mention_state, message_history, message_rows, open_chat_state,
  typing_state, voice_playback, voice_recording
from std/algorithm import sort

var canalPrimeiraCarga = false

proc limparCampoCanal(s: string): string =
  s.multiReplace(($SEP_GRUPO, " "), ($SEP_REG, " "), ($SEP_CAMPO, " "))

proc payloadDoCanal(canal: string): string =
  ## Mesmo formato que o núcleo manda em EV_MSGS: a mais antiga primeiro.
  let k = canalPorId(canal)
  let nome = if k >= 0: canaisLista[k].nome else: t("Canal", "Channel", "Canal")
  let itens = atualizacoesCanal.getOrDefault(canal, @[])
  var regs: seq[string]
  for i in countdown(itens.high, 0):
    let a = itens[i]
    var texto = textoAtualizacaoCurta(a.tipo, a.texto, a.arquivo)
    if a.visualizacoes > 0:
      texto &= ". " & (if a.visualizacoes == 1: t("1 visualização", "1 view", "1 visualización")
                       else: numeroFalado(a.visualizacoes) & t(" visualizações", " views", " visualizaciones"))
    var reac: seq[string]
    let meu = minhaReacaoCanal.getOrDefault(canal & "/" & $a.serverId, "")
    for r in a.reacoes: reac.add r.emoji & ":" & $r.quantos & ":" & (if r.emoji == meu: "1" else: "0")
    let f = @[$a.serverId, "0", limparCampoCanal(nome), limparCampoCanal(texto), "", "0", "", "", "",
              "", "", "", "", "", "", "", reac.join("|")]
    regs.add f.join($SEP_CAMPO)
  canal & $SEP_GRUPO & regs.join($SEP_REG)

proc mostrarAtualizacoesDoCanalAberto() =
  ## EV_CANAL_ATUALIZACOES do canal aberto: preenche a lista de mensagens.
  let canal = chatAbertoId
  if not canal.endsWith("@newsletter"): return
  let erro = erroAtualizacoesCanal.getOrDefault(canal, "")
  if atualizacoesCanal.getOrDefault(canal, @[]).len == 0:
    listaAviso(if erro.len > 0: t("Não foi possível carregar as postagens. ", "Could not load the posts. ",
                                  "No se pudieron cargar las publicaciones. ") & erro
               else: t("Nenhuma postagem neste canal.", "No posts in this channel.", "Ninguna publicación en este canal."))
    return
  preencherMsgs(payloadDoCanal(canal))
  if canalPrimeiraCarga:
    canalPrimeiraCarga = false
    irParaUltimaMensagem()

proc aoCanalAtualizacoes*(payload: string) =
  ## EV_CANAL_ATUALIZACOES: idCanal SEP_GRUPO erro SEP_GRUPO regs. A mais recente fica em cima.
  let p = payload.split(SEP_GRUPO, 2)
  if p.len < 3 or p[0].len == 0: return
  var itens: seq[AtualizacaoCanalUi]
  if p[2].len > 0:
    for reg in p[2].split(SEP_REG):
      let f = reg.split(SEP_CAMPO)
      if f.len < 6: continue
      var a = AtualizacaoCanalUi(serverId: (try: parseBiggestInt(f[0]) except ValueError: 0'i64), tipo: f[1], texto: f[2],
                                 arquivo: f[3], visualizacoes: (try: parseBiggestInt(f[4]) except ValueError: 0'i64))
      if f[5].len > 0:
        for par in f[5].split(','):
          let k = par.rfind(':')
          if k > 0: a.reacoes.add (emoji: par[0 ..< k], quantos: (try: parseBiggestInt(par[k + 1 .. ^1]) except ValueError: 0'i64))
      itens.add a
  itens.sort(proc (a, b: AtualizacaoCanalUi): int = cmp(b.serverId, a.serverId))
  atualizacoesCanal[p[0]] = itens
  erroAtualizacoesCanal[p[0]] = p[1]
  versaoAtualizacoesCanal[p[0]] = versaoAtualizacoesCanal.getOrDefault(p[0], 0) + 1
  if p[0] == chatAbertoId: mostrarAtualizacoesDoCanalAberto()

proc abrirCanalComoConversa(ix: int) =
  ## Enter num canal: abre como uma conversa (postagens na lista, a mais nova embaixo). Sem campo de
  ## escrever. Tecla Aplicação numa postagem: copiar, abrir link e reagir. Mais opções: dados do canal.
  if ix < 0 or ix >= canaisLista.len: return
  let c = canaisLista[ix]
  if chatAbertoId.len > 0 and not chatAbertoId.endsWith("@newsletter"):
    enviarComando(CMD_FECHAR_CHAT)   # o núcleo deixa de marcar como lidas as mensagens da conversa anterior
  sairModoEnvio(false)
  fecharSeletorMencoes(false)
  guardarRascunho()
  mencoesAtivas.setLen(0)
  msgIdAguardandoDownload = ""
  pararReproducao()
  pararMidiaChat()
  descartarVoz(false, false)
  resetarHistorico()
  chatAbertoId = c.id
  chatAbertoNome = c.nome
  comNomeAberta = ""
  comAvisos = false
  comPaiAberta = ""
  chatSoAdmin = true          # canal: só leitura aqui
  comAdmin = "0"
  comAvisouLeitura = true     # sem o aviso de "só admins enviam"
  comMapa.setLen(0)
  comIds.setLen(0)
  comNomes.setLen(0)
  comPart.setLen(0)
  comPedido.setLen(0)
  fixadasChat.setLen(0)
  fixadasEventos = 0
  atualizarFixadasUI()
  msgsAtuais.setLen(0)
  linhaMsg.setLen(0)
  ultimoPayloadMsgs = ""
  msgPrimeiraCarga = true
  aguardaPrimeiroPayload = true
  definirTextoEditSilencioso("")
  grupoParticipantesAberto.setLen(0)
  grupoSouAdminAberto = false
  grupoMetaAberto = MetaGrupoUI()
  canalPrimeiraCarga = true
  if atualizacoesCanal.getOrDefault(c.id, @[]).len > 0: mostrarAtualizacoesDoCanalAberto()
  else: listaAviso(t("Carregando...", "Loading...", "Cargando..."))
  mostrarPainelMsg(true)
  atualizarBotaoReproduzir()
  chatAbertoProprio = false
  statusContatoAberto = ""
  digitandoAberto = ""
  atualizarTextoCabecalho()
  atualizarComunidadeUI()
  enviarComando(CMD_CANAL_ATUALIZACOES, c.id)
  irParaUltimaMensagem()

proc abrirCanalSelecionado*() =
  let linha = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  if linha < 0 or linha >= canaisVisiveis.len:
    falar(textoContagemCanais())
    return
  let ix = canaisVisiveis[linha]
  if ix == LINHA_SEGUIR_LINK: seguirCanalPeloLink()
  elif ix >= 0: abrirCanalComoConversa(ix)
  else: falar(textoContagemCanais())
