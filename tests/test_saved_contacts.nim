## Address book kept in memory: how a person is found, renamed and removed.
import std/[unittest, tables]
import saved_contacts, separators

const
  ANA = "5511988887777@c.us"
  ANA_WITHOUT_NINTH_DIGIT = "551188887777@c.us"

proc record(jid, name: string, saved = "s"): string = jid & SEP_CAMPO & name & SEP_CAMPO & saved

suite "address book":
  setup:
    loadSavedContacts("")
    knownNames.clear()
    lidPhones.clear()

  test "only people saved in the address book are listed":
    loadSavedContacts(record(ANA, "Ana Souza") & SEP_REG & record("5511977776666@c.us", "Bia", "n") & SEP_REG &
                      record("123456789-1@g.us", "Family"))
    check addressBook.len == 1
    check addressBook[0].nome == "Ana"
    check findName(savedNames, ANA) == "Ana Souza"
    check findName(savedNames, "5511977776666@c.us") == ""
    check findName(knownNames, "5511977776666@c.us") == "Bia"

  test "Brazilian phone is found with and without the ninth digit":
    loadSavedContacts(record(ANA, "Ana Souza"))
    check findName(savedNames, ANA_WITHOUT_NINTH_DIGIT) == "Ana Souza"

  test "@lid is found by the phone behind it":
    loadSavedContacts(record(ANA, "Ana Souza"))
    check findName(savedNames, "99887766554433@lid") == ""
    lidPhones["99887766554433@lid"] = "5511988887777"
    check findName(savedNames, "99887766554433@lid") == "Ana Souza"

  test "saving again renames instead of repeating":
    saveContact("", ANA, "Ana")
    saveContact("", ANA, "Ana Souza")
    check addressBook.len == 1
    check findName(savedNames, ANA) == "Ana Souza"

  test "a new number replaces the old one":
    saveContact("", ANA, "Ana")
    saveContact(ANA, "5521966665555@c.us", "Ana")
    check addressBook.len == 1
    check findName(savedNames, ANA) == ""

  test "removed contact leaves both maps":
    saveContact("", ANA, "Ana")
    removeContact(ANA)
    check addressBook.len == 0
    check findName(savedNames, ANA) == ""
    check findName(knownNames, ANA) == ""

  test "Muse is found by the search and is not a contact":
    loadSavedContacts(record(ANA, "Ana Souza") & SEP_REG & record("1807055946647697@bot", "Muse"))
    check addressBook.len == 1 and addressBook[0].jid == ANA
    check searchableContacts().len == 2 and searchableContacts()[1].nomeCompleto == "Muse"
    loadSavedContacts("")
    check searchableContacts().len == 0

  test "an empty address book clears the list":
    saveContact("", ANA, "Ana")
    loadSavedContacts("")
    check addressBook.len == 0
