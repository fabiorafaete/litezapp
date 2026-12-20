## Part of chatview.nim (`include`: same module, same variables and same order).
## Leaving the account: nothing of it may stay on the screen or in memory.

proc limparEstadoChat*() =
  liberarLeituraLocal()    # chamado no fim do logout (EV_DESCONECTADO): o banco novo já existe
  forgetCalls()
  msgIdAguardandoDownload = ""
  pararReproducao()
  pararMidiaChat()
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
  grupoMetaAberto = MetaGrupoUI()
  grupoMetaCache.clear()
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
  transcricoesAutomaticas.clear()
  fecharJanelaStatus()
  resetStatusData()
  if hwndLblConv != 0: setWinText(hwndLblConv, nomesGuias()[TAB_CHATS])
  definirRotuloBusca(rotuloBuscaAtual())
  ultimoPayloadMsgs = ""
  chats.setLen(0)
  modoTrancadas = false
  setSecretCode("")              # the next account must not inherit this one's code
  chatVisiveis.setLen(0)
  listaConvIds.setLen(0)
  listaConvLinhas.setLen(0)
  buscaIds.setLen(0)
  discard SendMessageW(hwndTabs, TABM_DEF_SEL, 0, 0)
  marcarFiltro(FILTER_ALL)
  ultimaChaveLista = -1
  setWinText(hwndEditBusca, "")
  msgsAtuais.setLen(0)
  linhaMsg.setLen(0)
  linhasTela.setLen(0)
  esquecerTitulosVideo()
  discard SendMessageW(hwndListConv, LB_RESETCONTENT, 0, 0)
  listaAdicionar(hwndListConv, t("Carregando...", "Loading...", "Cargando..."))
  listaAviso(t("Carregando...", "Loading...", "Cargando..."))
  fixadasChat.setLen(0)
  atualizarFixadasUI()
