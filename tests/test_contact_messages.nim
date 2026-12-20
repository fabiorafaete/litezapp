## Contatos na conversa: vCard (montar e ler), a mensagem como o WhatsApp manda e as ações no menu.
import std/[unittest, strutils, os]
import contact_rules, protobuf_mini, message_tools, message_popup, database, wppapi

proc pb(nome, dig: string): PbContato = PbContato(nome: nome, vcard: montarVcard(nome, dig))

suite "vCard":
  test "montar: campos do WhatsApp":
    let v = montarVcard("Ana de Souza", "5511900000001")
    check v.startsWith("BEGIN:VCARD\nVERSION:3.0\nN:de Souza;Ana;;;\nFN:Ana de Souza\n")
    check "TEL;type=CELL;waid=5511900000001:+55 11 90000-0001\n" in v
    check v.endsWith("END:VCARD")

  test "ida e volta, com caracteres especiais e tentativa de quebrar linha":
    let v = montarVcard("Loja; Pães, \\ Cia\nTEL:1", "5511900000001")
    check v.count("\nTEL") == 1          # o "TEL:1" ficou dentro do nome, sem virar outra linha
    check v.splitLines().len == 6
    let c = lerVcard(v)
    check c.nome == "Loja; Pães, \\ CiaTEL:1"
    check c.digitos == "5511900000001"

  test "vCard do celular: grupo item1, CRLF, linha dobrada e vários telefones":
    let c = lerVcard("BEGIN:VCARD\r\nVERSION:3.0\r\nN:;Bia;;;\r\nFN:Bia Mu\r\n ito Longa\r\n" &
      "TEL;type=HOME:11 3333-4444\r\nitem1.TEL;waid=5511900000002:+55 11 90000-0002\r\nitem1.X-ABLabel:Celular\r\nEND:VCARD")
    check c.nome == "Bia Muito Longa"
    check c.digitos == "5511900000002"
    check c.telefone == "+55 11 90000-0002"

  test "sem waid: só vale como WhatsApp o telefone com código do país":
    check lerVcard("FN:X\nTEL:11 90000-0002").digitos == ""
    check lerVcard("FN:X\nTEL:11 90000-0002").telefone == "11 90000-0002"
    check lerVcard("FN:X\nTEL:+55 11 90000-0002").digitos == "5511900000002"
    check lerVcard("N:Silva;Caio;;;").nome == "Caio Silva"
    check lerVcard("").nome == ""
    check lerVcard("lixo\n:\n;;:x\nTEL").nome == ""

suite "mensagem de contato":
  test "um contato vai como ContactMessage (4)":
    let raw = codificarMensagemContatos([pb("Ana", "5511900000001")], "1 contato")
    check raw[0] == '\x22'               # campo 4, tipo 2
    let em = decodificarE2EMessage(raw)
    check em.kind == "contact"
    check em.contatos.len == 1
    check em.text == "Ana"
    check lerVcard(em.contatos[0].vcard, em.contatos[0].nome).digitos == "5511900000001"

  test "vários vão como ContactsArrayMessage (13)":
    let raw = codificarMensagemContatos([pb("Ana", "5511900000001"), pb("Bia", "5511900000002")], "2 contatos")
    check raw[0] == '\x6a'               # campo 13, tipo 2
    let em = decodificarE2EMessage(raw)
    check em.contatos.len == 2
    check em.text == "Ana, Bia"
    check em.contatos[1].nome == "Bia"
    check codificarMensagemContatos([], "").len == 0

  test "encaminhar leva os mesmos contatos e não repete o contexto":
    for lista in [@[pb("Ana", "5511900000001")], @[pb("Ana", "5511900000001"), pb("Bia", "5511900000002")]]:
      let uma = codificarEncaminhada(codificarMensagemContatos(lista, "lista"))
      check decodificarE2EMessage(uma).contatos == lista
      check codificarEncaminhada(uma) == uma

  test "dados cortados não derrubam a leitura":
    let raw = codificarMensagemContatos([pb("Ana", "5511900000001"), pb("Bia", "5511900000002")], "2")
    for n in 0 ..< raw.len: discard decodificarE2EMessage(raw[0 ..< n])

suite "menu da mensagem de contato":
  let ct = MsgUi(id: "m1", remetente: "Ana", texto: "Contato: Bia", tipo: "contact")

  test "tem Conversar e Adicionar, e não é texto copiável nem editável":
    let a = acoesDisponiveis(@[ct], false)
    check a[0] == amConversarContato and a[1] == amAdicionarContato
    check amCopiar notin a
    check not podeEditar(MsgUi(id: "m1", texto: "Contato: Bia", tipo: "contact", euMesmo: true))

  test "contato já salvo: só Conversar":
    let a = acoesDisponiveis(@[ct], false, contatoSalvo = true)
    check amConversarContato in a
    check amAdicionarContato notin a

  test "texto comum, envio local e seleção múltipla não têm":
    check amConversarContato notin acoesDisponiveis(@[MsgUi(id: "m2", texto: "Contato: Bia", tipo: "chat")], false)
    check amConversarContato notin acoesDisponiveis(@[MsgUi(chave: "l1", texto: "Contato: Bia", tipo: "contact")], false)
    check amAdicionarContato notin acoesDisponiveis(@[ct, ct], false)

suite "contatos guardados":
  test "Conversar e Adicionar leem o contato pelo id da mensagem":
    let dirTmp = getTempDir() / "litezapp_test_contatos_db"
    if dirExists(dirTmp): removeDir(dirTmp)
    createDir(dirTmp)
    let oldLocal = getEnv("LOCALAPPDATA")
    putEnv("LOCALAPPDATA", dirTmp)
    fecharBanco()
    try:
      check abrirBanco() == ""
      let raw = codificarMensagemContatos([pb("Ana", "5511900000001"), pb("Bia", "5511900000002")], "2")
      registrarMidiaProtos(@[RegMidiaProto(msgId: "M1", chatId: "c@c.us", proto: raw)])
      fecharBanco()
      let lidos = contatosDaMensagem("M1")
      check lidos.len == 2
      check lidos[1].nome == "Bia" and lidos[1].digitos == "5511900000002"
      check contatosDaMensagem("antiga").len == 0
    finally:
      fecharBanco()
      putEnv("LOCALAPPDATA", oldLocal)
      try: removeDir(dirTmp)
      except CatchableError: discard
