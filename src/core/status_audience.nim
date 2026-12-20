## Who can view a new status: the chosen mode, the checked contacts and the recipients that go to WhatsApp.
import std/[strutils, sets, json]
import contact_rules, i18n

type
  ModoPrivacidadeStatus* = enum
    mpsContatos, mpsExceto, mpsApenas

  StatusAudience* = object
    modoPriv*: ModoPrivacidadeStatus
    contatosPrivTodos*: seq[ItemContatoUi]
    jidsMarcados, chavesMarcadas: HashSet[string]

  ## The contacts of the address book, separated by whether they are checked.
  AudienceSplit = object
    todosValidados, selecionados, excluidos, nomesSel, nomesExc: seq[string]

proc contatoMarcado*(a: StatusAudience, c: ItemContatoUi): bool =
  if c.jid in a.jidsMarcados: return true
  let ch = chaveCanonicaContato(c.jid)
  ch.len > 0 and ch in a.chavesMarcadas

proc definirContatoMarcado*(a: var StatusAudience, c: ItemContatoUi, ativo: bool) =
  let ch = chaveCanonicaContato(c.jid)
  if ativo:
    a.jidsMarcados.incl c.jid
    if ch.len > 0: a.chavesMarcadas.incl ch
  else:
    a.jidsMarcados.excl c.jid
    if ch.len > 0: a.chavesMarcadas.excl ch

proc rotuloPrivacidade*(a: StatusAudience): string =
  case a.modoPriv
  of mpsContatos: t("meus contatos", "my contacts", "mis contactos")
  of mpsExceto:
    if a.jidsMarcados.len == 0: t("meus contatos, sem exceções", "my contacts, with no exceptions", "mis contactos, sin excepciones")
    elif a.jidsMarcados.len == 1: t("meus contatos, exceto 1 contato", "my contacts, except 1 contact", "mis contactos, excepto 1 contacto")
    else: t("meus contatos, exceto ", "my contacts, except ", "mis contactos, excepto ") & $a.jidsMarcados.len & t(" contatos", " contacts", " contactos")
  of mpsApenas:
    if a.jidsMarcados.len == 0: t("compartilhar apenas com (nenhum selecionado)", "share only with (none selected)", "compartir solo con (ninguno seleccionado)")
    elif a.jidsMarcados.len == 1: t("compartilhar apenas com 1 contato", "share only with 1 contact", "compartir solo con 1 contacto")
    else: t("compartilhar apenas com ", "share only with ", "compartir solo con ") & $a.jidsMarcados.len & t(" contatos", " contacts", " contactos")

proc jidParaPrivacidade(c: ItemContatoUi): string =
  let j = c.jid.strip()
  if j.len == 0: return ""
  let jLow = j.toLowerAscii()
  if jLow.endsWith("@c.us") or jLow.endsWith("@lid"): return j
  if c.digitos.len >= 8: return c.digitos & "@c.us"
  j

proc receivesByPhone(c: ItemContatoUi, jPriv: string): bool =
  ## Only contacts with a phone number go to the recipient list.
  not jPriv.toLowerAscii().endsWith("@lid") and c.digitos.len >= 8

proc splitContacts(a: StatusAudience): AudienceSplit =
  for c in a.contatosPrivTodos:
    let jPriv = jidParaPrivacidade(c)
    if jPriv.len == 0: continue
    let marcado = a.contatoMarcado(c)
    if a.modoPriv == mpsApenas:
      if marcado:
        result.selecionados.add jPriv
        if c.nomeCompleto.len > 0: result.nomesSel.add c.nomeCompleto
        if c.receivesByPhone(jPriv):
          result.todosValidados.add jPriv
    else:
      if marcado:
        result.excluidos.add jPriv
        if c.nomeCompleto.len > 0: result.nomesExc.add c.nomeCompleto
      elif c.receivesByPhone(jPriv):
        result.todosValidados.add jPriv

proc fillAllContacts(a: StatusAudience, payload: JsonNode) =
  # "Meus contatos": todos os contatos da agenda recebem (sem lista carregada, vale a do servidor).
  if not payload.isNil:
    var todos: seq[string]
    for c in a.contatosPrivTodos:
      let jPriv = jidParaPrivacidade(c)
      if jPriv.len > 0 and c.receivesByPhone(jPriv):
        todos.add jPriv
    payload["privacyMode"] = %"contacts"
    if todos.len > 0: payload["contacts"] = %todos

proc fillOnlySelected(s: AudienceSplit, payload: JsonNode, okOut: var bool, erroOut: var string) =
  if s.selecionados.len == 0:
    okOut = false
    erroOut = t("Selecione ao menos um contato para compartilhar.", "Select at least one contact to share with.", "Selecciona al menos un contacto para compartir.")
    return
  if not payload.isNil:
    payload["privacyMode"] = %"only"
    payload["selectedContacts"] = %s.selecionados
    if s.nomesSel.len > 0:
      payload["selectedNames"] = %s.nomesSel
    if s.todosValidados.len > 0:
      payload["contacts"] = %s.todosValidados

proc fillAllExcept(s: AudienceSplit, haContatos: bool, payload: JsonNode, okOut: var bool, erroOut: var string) =
  if s.excluidos.len == 0:   # ninguém excluído = "Meus contatos"
    if not payload.isNil:
      payload["privacyMode"] = %"contacts"
      if s.todosValidados.len > 0: payload["contacts"] = %s.todosValidados
    return
  if s.todosValidados.len == 0 and haContatos:
    okOut = false
    erroOut = t("Pelo menos um contato precisa poder ver o status.", "At least one contact must be able to view the status.", "Al menos un contacto tiene que poder ver el estado.")
    return
  if not payload.isNil:
    payload["privacyMode"] = %"except"
    payload["excludeContacts"] = %s.excluidos
    if s.nomesExc.len > 0:
      payload["excludeNames"] = %s.nomesExc
    if s.todosValidados.len > 0:
      payload["contacts"] = %s.todosValidados

proc preencherPrivacidadePayload*(a: StatusAudience, payload: JsonNode, okOut: var bool, erroOut: var string) =
  ## Writes the recipients in `payload`. A nil payload only validates the choice.
  okOut = true
  erroOut = ""
  case a.modoPriv
  of mpsContatos: a.fillAllContacts(payload)
  of mpsApenas: a.splitContacts().fillOnlySelected(payload, okOut, erroOut)
  of mpsExceto: a.splitContacts().fillAllExcept(a.contatosPrivTodos.len > 0, payload, okOut, erroOut)
