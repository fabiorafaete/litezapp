## Switching tabs and filters, and what is announced.

import winim/lean
import std/strutils
import accessibility, winutil, wppapi, call_screen_window, new_status, status_data, status_sync, chat_list,
  calls_tab, saved_contacts, create_call_link, i18n
import channels_tab, chat_access, chat_controls, chat_layout, chat_list_state, chat_list_view, chat_opening,
  chat_tab_info, chat_windows

var anuncioListaNaFila = false

var anuncioListaComNome = false

var anuncioListaComGuia = false

proc voltarDaAbaStatus*() =
  ## Ao fechar a janela de Status, atualiza a aba Status e devolve o foco.
  gruposStatus = agruparStatus(itensStatus)
  if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == TAB_STATUS:
    renderizarStatusNaListaConv(ultimoErroStatusLista)
    if hwndListConv != 0: discard SetFocus(hwndListConv)
  elif chats.len > 0:
    aplicarFiltroConversas()

proc chaveListaAtual*(): int =
  ## Guia e, em Conversas, o filtro. Trocar qualquer um deles limpa a pesquisa.
  let g = indiceGuia()
  if g == TAB_CHATS: g * 10 + indiceFiltro() else: g * 10

proc limparBuscaAoTrocarAba(chaveNova: int) =
  ## A pesquisa vale só para a guia e o filtro em que foi digitada: ao trocar, o campo é apagado.
  if chaveNova == ultimaChaveLista: return
  if hwndEditBusca == 0 or getWinText(hwndEditBusca).len == 0: return
  buscaIds.setLen(0)
  buscaAnunciar = false
  discard KillTimer(hwndPai, TIMER_BUSCA_ID)
  limpandoBusca = true
  setWinText(hwndEditBusca, "")
  limpandoBusca = false

proc anunciarGuia(nome, contagem: string, anunciarNome: bool) =
  ## Nome e contagem saem pelo leitor que estiver aberto (NVDA ou JAWS).
  let prefixo = if anunciarNome or not leitorDeTelaAtivo(): nome & ". " else: ""
  falar(prefixo & contagem, anunciarNome or not leitorDeTelaAtivo())

proc pedirAnuncioLista(comNome: bool, comGuia = false) =
  ## Vários cliques de filtro no mesmo instante viram um anúncio só, o do filtro que ficou marcado.
  if comNome: anuncioListaComNome = true
  if comGuia: anuncioListaComGuia = true
  if anuncioListaNaFila or hwndPai == 0: return
  anuncioListaNaFila = true
  discard PostMessageW(hwndPai, UINT(WM_ANUNCIO_LISTA), 0, 0)

proc concluirAnuncioLista*() =
  anuncioListaNaFila = false
  let comNome = anuncioListaComNome
  let comGuia = anuncioListaComGuia
  anuncioListaComNome = false
  anuncioListaComGuia = false
  if indiceGuia() == TAB_STATUS:
    anunciarGuia(t("Status", "Status", "Estados"), textoContagemStatus(), comNome)
  elif indiceGuia() == TAB_CHATS:
    # Ao chegar à guia, diz também o filtro marcado: "Conversas, Todas. 120 conversas."
    if comGuia and (comNome or not leitorDeTelaAtivo()):
      anunciarGuia(nomeAbaAtual() & ", " & nomeFiltroAtual(), textoContagemConversas(), true)
    elif comGuia:
      anunciarGuia("", nomeFiltroAtual() & ". " & textoContagemConversas(), false)
    else:
      anunciarGuia(nomeFiltroAtual(), textoContagemConversas(), comNome)
  else:
    anunciarGuia(nomeAbaAtual(), textoContagemConversas(), comNome)

proc aplicarSelecaoAba(anunciarSempre: bool) =
  if hwndTabs == 0: return
  if ultimoLayoutW > 0: layoutChat(ultimoLayoutW, ultimoLayoutH)
  limparBuscaAoTrocarAba(chaveListaAtual())
  ultimaChaveLista = chaveListaAtual()
  if indiceGuia() == TAB_STATUS:
    ultimaAbaFiltro = TAB_STATUS
    ultimoErroStatusLista = ""
    if not statusSincronizadoUmaVez: requestStatusList()
    renderizarStatusNaListaConv()
    anunciarGuia(t("Status", "Status", "Estados"), textoContagemStatus(), anunciarSempre)
    return
  if indiceGuia() == TAB_CHANNELS: pedirCanais(forcar = true)   # pega o que mudou no celular
  aplicarFiltroConversas()
  if indiceGuia() == TAB_CHATS:
    pedirAnuncioLista(anunciarSempre, comGuia = true)
  else:
    anunciarGuia(nomeAbaAtual(), textoContagemConversas(), anunciarSempre)

proc abrirNovoStatus*() =
  ## Abre o diálogo modal acessível "Novo status".
  if hwndPai == 0: return
  enviarComando(CMD_LISTAR_CONTATOS)
  abrirNovoStatusDialogo(hwndPai, hFonteChat, addressBook, proc(tipo: string) =
    if hwndTabs != 0 and not abaStatusAtiva():
      discard SendMessageW(hwndTabs, TABM_DEF_SEL, TAB_STATUS.WPARAM, 0)
    aplicarSelecaoAba(anunciarSempre = false)
  )

proc aplicarSelecaoFiltro*(anunciarSempre: bool) =
  ## Filtros só existem na guia Conversas. Anuncia só a contagem do filtro marcado.
  if not naGuiaConversas(): return
  limparBuscaAoTrocarAba(chaveListaAtual())
  ultimaChaveLista = chaveListaAtual()
  aplicarFiltroConversas()
  pedirAnuncioLista(anunciarSempre)

proc selecionarAbaPorIndice*(idx: int, focoAtual: HWND = 0, irParaLista = false) =
  ## Seleciona uma guia (Ctrl+1..Ctrl+6) e anuncia a guia, o filtro marcado (em Conversas) e a contagem.
  ## irParaLista (Ctrl+1..Ctrl+6): o foco sempre cai na lista. Sem ele (Ctrl+Tab), nas guias, na pesquisa ou
  ## no filtro que continua na tela o foco fica onde está.
  if hwndTabs == 0 or idx < 0 or idx >= TAB_TOTAL: return
  discard SendMessageW(hwndTabs, TABM_DEF_SEL, idx.WPARAM, 0)
  let fica = not irParaLista and (focoAtual in [hwndTabs, hwndListConv, hwndEditBusca] or
             (ehBotaoFiltro(focoAtual) and idx == TAB_CHATS))
  aplicarSelecaoAba(anunciarSempre = true)
  # Só depois de montar a lista da guia: o leitor de tela lê a linha certa, e não a da guia anterior.
  if focoAtual != 0 and not fica and hwndListConv != 0:
    if SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int < 0 and
       SendMessageW(hwndListConv, LB_GETCOUNT, 0, 0).int > 0:
      discard SendMessageW(hwndListConv, LB_SETCURSEL, 0, 0)
    discard SetFocus(hwndListConv)

proc tratarNotifyChat*(lParam: LPARAM): bool =
  ## WM_NOTIFY: troca de guia ou de filtro (Todas / Não lidas / Grupos).
  if lParam == 0: return false
  let nm = cast[ptr NMHDR](lParam)
  if cast[int32](nm.code) != TABN_MUDOU: return false
  if nm.hwndFrom == hwndTabs:
    aplicarSelecaoAba(anunciarSempre = false)
    return true
  false

proc abrirCriarLink*() =
  ## Botão "Criar link de chamada" (guia Ligações).
  if hwndPai == 0: return
  let escolha = mostrarCriarLinkChamada(hwndPai)
  if escolha.entrar and escolha.link.len > 0:
    entrarNoLinkChamada(escolha.link, escolha.video, ord(escolha.aprovacao))
  elif hwndBtnCriarLink != 0 and IsWindowVisible(hwndBtnCriarLink) != 0:
    discard SetFocus(hwndBtnCriarLink)

proc abrirConversaDaLigacao*(id, nome: string) {.nimcall.} =
  ## "Abrir conversa com..." no menu de um participante da ligação: a conversa particular, salva ou não.
  if id.len == 0 or hwndPai == 0: return
  let num = id.split('@')[0]
  var alvo = id
  var titulo = nome
  for c in chats:
    if c.id == id or c.id.split('@')[0] == num:
      alvo = c.id
      titulo = c.name
      break
  discard SetForegroundWindow(hwndPai)
  abrirChat(alvo, titulo)
  falar(t("Conversa com ", "Chat with ", "Chat con ") & titulo & ".")

proc redesenharAbaLigacoes() {.nimcall.} =
  ## Uma ligação em grupo ficou ativa, mudou de participantes ou acabou: a aba Ligações (se aberta) se refaz.
  if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == TAB_CALLS: aplicarFiltroConversas()

proc aoMudarRegistroLigacoes*() =
  ## EV_LIGACOES: uma ligação terminou aqui ou chegou do celular.
  forgetCalls()
  redesenharAbaLigacoes()

aoMudarChamadasAtivas = redesenharAbaLigacoes

callPeople = CallPeople(
  isSaved: proc (id: string): bool {.nimcall.} = findName(savedNames, id).len > 0,
  chatName: nomeDaConversaPorId)
