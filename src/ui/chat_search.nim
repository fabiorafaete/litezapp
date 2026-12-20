## Search field of the list, and the timers of this window.

import winim/lean
import std/strutils
import acessibilidade, winutil, wppapi, chat_list, i18n
import chat_header, chat_list_state, chat_list_view, chat_tab_info, chat_windows, typing_state

proc aoDigitarBusca*() =
  if limpandoBusca: return
  buscaIds.setLen(0)
  discard KillTimer(hwndPai, TIMER_BUSCA_ID)
  aplicarFiltroConversas()                 # nomes: filtra na hora, a cada tecla
  if getWinText(hwndEditBusca).strip().len >= 2:
    discard SetTimer(hwndPai, TIMER_BUSCA_ID, 600, nil)   # conteúdo: só quando parar de digitar

proc dispararBuscaConteudo*(anunciar: bool) =
  let q = getWinText(hwndEditBusca).strip()
  discard KillTimer(hwndPai, TIMER_BUSCA_ID)
  if abaStatusAtiva():
    aplicarFiltroConversas()
    if anunciar: falar(textoContagemStatus())
    return
  if q.len < 2 or SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == TAB_CALLS:   # ligações: já filtradas
    if anunciar: falar(textoContagemConversas())
    return
  buscaAnunciar = anunciar
  enviarComando(CMD_BUSCAR, q)
  if anunciar: falar(t("Pesquisando.", "Searching.", "Buscando."))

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
  if id == TIMER_DIGITANDO_ID:
    limparDigitando()
    return true
  if id == TIMER_MINHA_PRESENCA_ID:
    atualizarMinhaPresenca()
    return true
  false
