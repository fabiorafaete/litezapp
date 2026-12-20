## Who can view a new status: checked contacts, label and the recipients sent to WhatsApp.
import std/[unittest, json]
import contact_rules, i18n, status_audience

proc contact(jid, digits, name: string): ItemContatoUi =
  ItemContatoUi(jid: jid, digitos: digits, nomeCompleto: name, salvo: true)

let
  ana = contact("5511900000001@c.us", "5511900000001", "Ana")
  bia = contact("5511900000002@c.us", "5511900000002", "Bia")
  hidden = contact("777@lid", "", "Hidden")       # no phone number, only the WhatsApp internal id

proc audience(mode: ModoPrivacidadeStatus, marked: varargs[ItemContatoUi]): StatusAudience =
  result = StatusAudience(modoPriv: mode, contatosPrivTodos: @[ana, bia, hidden])
  for c in marked: result.definirContatoMarcado(c, true)

proc fill(a: StatusAudience): tuple[ok: bool, error: string, payload: JsonNode] =
  result.payload = newJObject()
  a.preencherPrivacidadePayload(result.payload, result.ok, result.error)

suite "new status audience":
  test "my contacts: everyone with a phone number, marks are ignored":
    let r = audience(mpsContatos, ana).fill()
    check r.ok
    check r.payload == %*{"privacyMode": "contacts", "contacts": [ana.jid, bia.jid]}

  test "no address book loaded: no list, the server setting is used":
    let r = StatusAudience().fill()
    check r.ok
    check r.payload == %*{"privacyMode": "contacts"}

  test "except: the checked contacts never go to the recipient list":
    let r = audience(mpsExceto, ana).fill()
    check r.ok
    check r.payload == %*{"privacyMode": "except", "excludeContacts": [ana.jid], "excludeNames": ["Ana"],
                          "contacts": [bia.jid]}

  test "except nobody is the same as my contacts":
    check audience(mpsExceto).fill().payload == %*{"privacyMode": "contacts", "contacts": [ana.jid, bia.jid]}

  test "except everybody is refused and writes nothing":
    let r = audience(mpsExceto, ana, bia).fill()
    check not r.ok
    check r.error.len > 0
    check r.payload.len == 0

  test "only: the checked contacts; one without a phone number is selected but not a recipient":
    let r = audience(mpsApenas, bia, hidden).fill()
    check r.ok
    check r.payload == %*{"privacyMode": "only", "selectedContacts": [bia.jid, hidden.jid],
                          "selectedNames": ["Bia", "Hidden"], "contacts": [bia.jid]}

  test "only with nobody checked is refused and writes nothing":
    let r = audience(mpsApenas).fill()
    check not r.ok
    check r.error.len > 0
    check r.payload.len == 0

  test "a nil payload only validates":
    var ok = false
    var error = ""
    audience(mpsApenas, ana).preencherPrivacidadePayload(nil, ok, error)
    check ok
    audience(mpsApenas).preencherPrivacidadePayload(nil, ok, error)
    check not ok

  test "checking and unchecking; the Brazilian number with and without the extra 9 is the same person":
    var a = audience(mpsApenas, ana)
    check a.contatoMarcado(ana)
    check a.contatoMarcado(contact("551100000001@c.us", "551100000001", "Ana"))
    check not a.contatoMarcado(bia)
    a.definirContatoMarcado(ana, false)
    check not a.contatoMarcado(ana)

  test "the label says the mode and how many are checked":
    check audience(mpsContatos).rotuloPrivacidade() == t("meus contatos", "my contacts", "mis contactos")
    check audience(mpsExceto, ana).rotuloPrivacidade() ==
      t("meus contatos, exceto 1 contato", "my contacts, except 1 contact", "mis contactos, excepto 1 contacto")
    check audience(mpsApenas, ana, bia).rotuloPrivacidade() ==
      t("compartilhar apenas com 2 contatos", "share only with 2 contacts", "compartir solo con 2 contactos")
