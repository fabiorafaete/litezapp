## Calls tab: the calls kept in the history and what Enter and the menu do on each one. The list itself belongs to
## chatview.nim, which fills `callPeople` (who is who) and shows the rows returned by `callRows`.

import std/[strutils, times]
import winim/lean
import accessibility, chat_list, i18n, shortcut_names, shortcut_rules, call_screen_window, whatsapp_link_dialog, mentions, message_popup, call_log, call_details,
  phone_numbers, wppapi
from database import lerPerfisLigacao
from calls import ChamadaAtiva, ParticipanteChamada, TEXTO_LIGACAO_TERMINOU, carregarPerfis, listarNomes,
  nomesCurtos, pessoasDaChamadaAtiva, resumirNomes

type
  CallPeople* = object
    isSaved*: proc (id: string): bool {.nimcall.}       ## in the address book
    chatName*: proc (id: string): string {.nimcall.}    ## name of a chat or group ("" = unknown)

template ROTULO_LIMPAR_LIGACOES*: string = t("Limpar registro de ligações", "Clear call history", "Vaciar registro de llamadas")

var
  callPeople*: CallPeople
  savedCalls: seq[RegistroLigacao]   ## from the newest to the oldest
  callsLoaded = false

proc forgetCalls*() =
  ## The history changed (or another account came in): read it again next time.
  callsLoaded = false

proc loadCalls() =
  if callsLoaded: return
  savedCalls = ligacoesLocal()
  carregarPerfis(lerPerfisLigacao())   # people not saved and without a chat: the name they chose
  callsLoaded = true

# ------------------------------------------------------------------ names

proc person(id: string, pn = ""): tuple[nome: string, salvo: bool] =
  (nomeParticipante(ParticipanteChamada(id: id, pn: pn)),
   callPeople.isSaved(id) or (pn.len > 0 and callPeople.isSaved(pn)))

proc othersIn(call: ChamadaAtiva): seq[tuple[id, pn: string]] =
  for p in pessoasDaChamadaAtiva(call.lista):
    if not souEu(p.id, p.pn): result.add p

proc shortNames(call: ChamadaAtiva): seq[string] =
  var people: seq[tuple[nome: string, salvo: bool]]
  for p in othersIn(call): people.add person(p.id, p.pn)
  nomesCurtos(people)

proc callTitle(call: RegistroLigacao): string =
  ## The group (or who took part, if you left it), the people of a group call made only of contacts, or the
  ## other person.
  if call.grupoId.len > 0:
    let name = callPeople.chatName(call.grupoId)
    if name.len > 0: return name
  if not call.grupo: return person(call.peer).nome
  if call.pessoas.len == 0: return t("Grupo", "Group", "Grupo")
  var people: seq[tuple[nome: string, salvo: bool]]
  for id in call.pessoas: people.add person(id)
  resumirNomes(nomesCurtos(people))

# ------------------------------------------------------------------ rows

proc rowText(call: RegistroLigacao, now: DateTime): string =
  if ehLink(call): textoLinhaLink(call, now)
  else: semNumeroOculto(textoRegistro(call, callTitle(call), now))

proc findCall*(rowId: string, call: var RegistroLigacao): bool =
  if not rowId.startsWith(CALL_ROW_PREFIX): return false
  for x in savedCalls:
    if x.id == rowId[CALL_ROW_PREFIX.len .. ^1]:
      call = x
      return true

proc callRows*(query: string): tuple[ids, texts: seq[string]] =
  ## Group calls going on first, as in WhatsApp, then the call links created here (newest first), then the history.
  ## A call keeps its row id when it ends, so the selection stays on it. `query` comes normalized.
  loadCalls()
  template add(id, text: string) =
    let shown = text
    if query.len == 0 or query in normalizarTextoBusca(shown):
      result.ids.add CALL_ROW_PREFIX & id
      result.texts.add shown
  var active: seq[string]
  for a in listaChamadasAtivas():
    active.add a.id
    add(a.id, textoLinhaAtiva(shortNames(a), a.video))
  let now = now()
  for c in savedCalls:
    if ehLink(c): add(c.id, rowText(c, now))
  for c in savedCalls:
    if c.id notin active and not ehLink(c): add(c.id, rowText(c, now))

# ------------------------------------------------------------------ actions

proc readDetails(id: string, details: var DetalheLigacao): bool =
  ## The call as it is now: going on, if it can still be joined, or the one in the history.
  var active: ChamadaAtiva
  if acharChamadaAtiva(id, active):
    var names: seq[string]
    for p in othersIn(active): names.add semNumeroOculto(person(p.id, p.pn).nome)
    details = detalheAtiva(names)
    return true
  var call: RegistroLigacao
  if not findCall(CALL_ROW_PREFIX & id, call): return false
  let title = semNumeroOculto(callTitle(call))
  if call.grupo:
    var names: seq[string]
    for p in call.pessoas: names.add semNumeroOculto(person(p).nome)
    details = detalheEncerrada(call, (if call.grupoId.len > 0: t("Ligação em grupo: ", "Group call: ", "Llamada en grupo: ") & title
                                      else: t("Ligação em grupo", "Group call", "Llamada en grupo")), names, now())
  else:
    let number = if call.peer.endsWith("@lid"): "" else: extrairNumeroJid(call.peer)
    details = detalheIndividual(call, title, (if number.len > 0: formatarFoneLimpo(number) else: ""), now())
  true

proc removeCall*(parent: HWND, rowId: string) =
  ## Delete on the focused call, or the menu of a call link: out of the history of
  ## LiteZapp (the phone keeps its own), after asking. The core says how it went.
  var call: RegistroLigacao
  var active: ChamadaAtiva
  if acharChamadaAtiva(rowId[CALL_ROW_PREFIX.len .. ^1], active):
    falar(t("A ligação ainda está em andamento.", "The call is still going on.", "La llamada todavía está en curso."))
    return
  if not findCall(rowId, call): return
  if MessageBoxW(parent, perguntaRemover(call), t("Remover do registro", "Remove from history", "Quitar del registro"),
                 MB_YESNO or MB_ICONQUESTION or MB_DEFBUTTON2) != IDYES: return
  falar(t("Removendo.", "Removing.", "Quitando."))
  enviarComando(CMD_LIGACAO_REMOVER, call.id)

proc clearCalls*(parent: HWND) =
  ## Ctrl+Shift+Delete on the Calls tab: every call leaves the history of LiteZapp (the phone keeps its own) and none
  ## of them comes back in the next sync.
  loadCalls()
  if savedCalls.len == 0:
    falar(t("O registro de ligações já está vazio.", "The call history is already empty.",
            "El registro de llamadas ya está vacío."))
    return
  if MessageBoxW(parent, perguntaLimpar(), ROTULO_LIMPAR_LIGACOES, MB_YESNO or MB_ICONQUESTION or MB_DEFBUTTON2) != IDYES:
    return
  falar(t("Limpando.", "Clearing.", "Vaciando."))
  enviarComando(CMD_LIGACAO_REMOVER, TODAS_LIGACOES)

proc openCall*(parent, list: HWND, rowId: string) =
  ## Enter on a call: its details, where a button joins it or calls again. A call link is joined right away as host.
  let id = rowId[CALL_ROW_PREFIX.len .. ^1]
  var call: RegistroLigacao
  if findCall(rowId, call) and ehLink(call):
    entrarNoLinkChamada(call.link, call.video, ord(call.aprovacao))
    return
  var details: DetalheLigacao
  if not readDetails(id, details):
    falar(TEXTO_LIGACAO_TERMINOU)
    return
  let action = mostrarDetalhesLigacao(parent, proc (): DetalheLigacao =
    discard readDetails(id, details)
    details)
  discard SetFocus(list)
  case action
  of alNenhuma: discard
  of alEntrar:
    var active: ChamadaAtiva
    if acharChamadaAtiva(id, active): entrarEmChamadaAtiva(id, listarNomes(shortNames(active)))
    else: falar(TEXTO_LIGACAO_TERMINOU)
  of alLigarNovamente, alVoz, alVideo:
    let target = if findCall(rowId, call): alvoParaLigarDeNovo(call) else: ""
    if target.len == 0:
      falar(t("Não foi possível identificar com quem foi esta ligação.", "Could not tell who this call was with.",
              "No fue posible identificar con quién fue esta llamada."))
    else:
      solicitarLigacao(target, callTitle(call), (if action == alLigarNovamente: call.video else: action == alVideo))

proc showLinkMenu*(parent: HWND, rowId: string): bool =
  ## Applications key on a call link: join, copy, remove. false = the row is not a link (the usual menu follows).
  var call: RegistroLigacao
  if not findCall(rowId, call) or not ehLink(call): return false
  result = true
  let menu = CreatePopupMenu()
  if menu == 0: return
  discard AppendMenuW(menu, MF_STRING, 1, t("Entrar na chamada", "Join call", "Entrar en la llamada"))
  discard AppendMenuW(menu, MF_STRING, 2, t("Copiar link", "Copy link", "Copiar enlace") & menuKeys(saCopyMessage))
  discard AppendMenuW(menu, MF_STRING, 3, t("Remover do registro", "Remove from history", "Quitar del registro") &
                                          menuKeys(saDeleteCall))
  let choice = mostrarPopup(parent, menu)
  case choice
  of 1: entrarNoLinkChamada(call.link, call.video, ord(call.aprovacao))
  of 2: copiarLink(parent, call.link)
  of 3: removeCall(parent, rowId)
  else: discard
