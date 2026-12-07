# LiteZapp — Comandos da conversa: arquivar, silenciar e limpar.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

const
  ROTA_ARQUIVAR  = "/archive-chat"   # {phone, isGroup, value}
  ROTA_SILENCIAR = "/send-mute"      # {phone, isGroup, time, type}  (type: hours | minutes | year)
  ROTA_SILENCIAR_WPP = "/mute-chat"  # {phone, isGroup, duration(segundos)}  rota própria (WPP.chat.mute); se não existir (404), cai no send-mute
  ROTA_COMUNIDADE_INFO = "/community-info"   # {phone: avisos, parent: comunidade}
  ROTA_COMUNIDADE_JOIN = "/community-join"   # {phone: subgrupo}
  ROTA_DESSILENCIAR = "/unmute-chat" # {phone, isGroup}  rota própria (WPP.chat.unmute); se não existir (404), cai no send-mute sem "time"
  ROTA_LIMPAR    = "/clear-chat"     # {phone, isGroup}

proc respostaOk(r: Resp): bool =
  (not falhou(r)) and statusDe(r).toLowerAscii() != "error"

proc cmdArquivar(e: var Estado, payload: string) =
  ## chatId, grupo (1/0), arquivar (1/0). Vale aqui na hora e é repassado ao WhatsApp se houver conexão.
  let f = campos(payload, 3)
  if f.len < 3 or f[0].len == 0: return
  let arq = f[2] == "1"
  garantirEstadoConv(e)
  e.convArq[f[0]] = arq
  if arq: e.convFix[f[0]] = false      # como no WhatsApp: arquivar desafixa
  salvarEstadoConv(e)
  reenviarListaChats(e)
  var noWhatsapp = false
  if e.modo == mConectado:
    let corpo = %* {"phone": f[0], "isGroup": f[1] == "1", "value": arq}
    let r = api(e, HttpPost, rotaBase(e) & ROTA_ARQUIVAR, $corpo, 20000)
    noWhatsapp = respostaOk(r)
    if not noWhatsapp: logarFalhaServidor("ARQUIVAR", ROTA_ARQUIVAR, corpo, r)
  let acao = if arq: "arquivada" else: "desarquivada"
  enviarEvento(EV_ACAO_OK, "Conversa " & acao & (if noWhatsapp: "." else: " neste computador."))

proc muteAceito(r: Resp): bool =
  ## O send-mute responde HTTP 200 / status "success" mesmo quando o WhatsApp Web recusou o comando:
  ## nesse caso o motivo vem em response.erro (ex.: "This chat is already mute"). Por isso olhamos também lá.
  if not respostaOk(r): return false
  try:
    let resp = parseJson(r.corpo){"response"}
    if resp != nil and resp.kind == JObject and resp{"erro"}.getBool(false): return false
  except Exception: discard
  result = true

proc logarMute(acao, rota: string, corpo: JsonNode, r: Resp) =
  ## Só falhas vão para o log: HTTP e JSON devolvido pelo servidor.
  let resumo = if r.corpo.len > 800: r.corpo[0 ..< 800] & "..." else: r.corpo
  escreverLog("MUTE FALHOU (" & acao & ") | POST " & rota & " | enviado=" & $corpo & " | HTTP=" & $r.codigo &
              (if r.erro.len > 0: " | erro=" & r.erro else: "") & " | resposta=" & resumo)

proc silenciarNoWhatsapp(e: var Estado, id: string, grupo: bool, ate, agora: int64): bool =
  ## ate < 0 = "para sempre" (o WPP.chat.mute não aceita -1: usamos 365 dias); senão, o que falta até "ate".
  ## 1º: rota própria /mute-chat (WPP.chat.mute, duração em segundos). Se o servidor não a tem (404), tenta o
  ## send-mute legado (no wppconnect, "year" soma `time` DIAS e "hours" soma `time` horas).
  let segundos = if ate < 0: 365'i64 * 86400 else: max(60'i64, ate - agora)
  let corpo = %* {"phone": id, "isGroup": grupo, "duration": segundos}
  var r = api(e, HttpPost, rotaBase(e) & ROTA_SILENCIAR_WPP, $corpo, 20000)
  var rota = ROTA_SILENCIAR_WPP
  var enviado = corpo
  if r.codigo == 404:
    let (tempo, unidade) = if ate < 0: (365, "year") else: (int(max(1'i64, (ate - agora + 1800) div 3600)), "hours")
    let corpo2 = %* {"phone": id, "isGroup": grupo, "time": tempo, "type": unidade}
    r = api(e, HttpPost, rotaBase(e) & ROTA_SILENCIAR, $corpo2, 20000)
    rota = ROTA_SILENCIAR
    enviado = corpo2
  result = muteAceito(r)
  if not result: logarMute("silenciar", rota, enviado, r)

proc dessilenciarNoWhatsapp(e: var Estado, id: string, grupo: bool): bool =
  ## 1º: rota própria /unmute-chat. Se o servidor não a tem (404), usa o send-mute SEM "time": no wppconnect isso
  ## cai no ramo de remover o silêncio. (time: 0 NÃO desmuta: seria tratado como "silenciar até agora".)
  let corpo = %* {"phone": id, "isGroup": grupo}
  var r = api(e, HttpPost, rotaBase(e) & ROTA_DESSILENCIAR, $corpo, 20000)
  var rota = ROTA_DESSILENCIAR
  if r.codigo == 404:
    r = api(e, HttpPost, rotaBase(e) & ROTA_SILENCIAR, $corpo, 20000)
    rota = ROTA_SILENCIAR
  result = muteAceito(r)
  if not result: logarMute("dessilenciar", rota, corpo, r)

proc cmdSilenciar(e: var Estado, payload: string) =
  ## chatId, grupo (1/0), até quando (0 = ativar notificações; -1 = para sempre; senão segundos Unix).
  let f = campos(payload, 3)
  if f.len < 3 or f[0].len == 0: return
  var ate = 0'i64
  try: ate = parseBiggestInt(f[2])
  except ValueError: return
  if ehCanal(f[0]):
    silenciarCanal(e, f[0], ate != 0)
    return
  garantirEstadoConv(e)
  e.convSil[f[0]] = ate
  salvarEstadoConv(e)
  reenviarListaChats(e)
  let agora = agoraConv()
  var noWhatsapp = false
  if e.modo == mConectado:
    # Repasse ao WhatsApp (celular e outros aparelhos). A escolha local vale até o servidor confirmar (ver conciliarSilencio).
    let grupo = f[1] == "1"
    noWhatsapp = if ate == 0: dessilenciarNoWhatsapp(e, f[0], grupo)
                 else: silenciarNoWhatsapp(e, f[0], grupo, ate, agora)
  let aviso = if noWhatsapp: "" else: " Só neste computador."
  if ate == 0:
    enviarEvento(EV_ACAO_OK, "Notificações ativadas." & aviso)
  elif ate < 0:
    enviarEvento(EV_ACAO_OK, "Notificações silenciadas para sempre." & aviso)
  elif ate - agora <= 9 * 3600:
    enviarEvento(EV_ACAO_OK, "Notificações silenciadas por 8 horas." & aviso)
  else:
    enviarEvento(EV_ACAO_OK, "Notificações silenciadas por 1 semana." & aviso)

proc cmdLimparConversa(e: var Estado, payload: string) =
  ## chatId, grupo (1/0), apagar mídias (1/0). Roda no thread do WPP: a tela já avisou "aguarde" e segue livre.
  let f = campos(payload, 3)
  if f.len < 3 or f[0].len == 0: return
  let id = f[0]
  if e.modo != mConectado:
    enviarEvento(EV_ERRO, "Sem conexão com o WhatsApp. Não foi possível limpar a conversa.")
    return
  let corpo = %* {"phone": id, "isGroup": f[1] == "1"}
  let r = api(e, HttpPost, rotaBase(e) & ROTA_LIMPAR, $corpo, 60000)
  if not respostaOk(r):
    logarFalhaServidor("LIMPAR", ROTA_LIMPAR, corpo, r)
    enviarEvento(EV_ERRO, erroFalado(r, "Não foi possível limpar a conversa."))
    return
  var midias = false
  if f[2] == "1":
    try:
      discard apagarMidiasDoChat(id)
      midias = true
    except Exception:
      registrarExcecao("Erro ao apagar as mídias da conversa")
  esvaziarConversaLocal(id)
  if id == e.chatId: emitirListaMsgsParaGui(id, @[])
  e.ultimoChats = 0
  enviarEvento(EV_ACAO_OK, if midias: "Conversa limpa e mídias apagadas." else: "Conversa limpa.")

const
  ROTA_FIXAR_CONVERSA = "/pin-chat"                 # {phone, isGroup, state: "true"/"false" (texto)}
  ROTA_SAIR_GRUPO     = "/leave-group"              # {groupId}
  ROTA_ADD_MEMBROS    = "/add-participant-group"    # {groupId, phone: [números]}
  ROTA_BLOCK_CONTACT = "/block-contact"
  ROTA_UNBLOCK_CONTACT = "/unblock-contact"
  ROTA_BLOCKLIST = "/blocklist"
  ROTA_CRIAR_GRUPO = "/create-group"

proc atualizarContatosBloqueados(e: var Estado) {.gcsafe.} =
  if e.modo != mConectado: return
  if epochTime() - e.bloqueadosAtualizadoEm < 60.0: return
  let r = api(e, HttpGet, rotaBase(e) & ROTA_BLOCKLIST, "", 15000)
  if falhou(r): return
  try:
    let arr = parseJson(r.corpo){"response"}
    if arr.isNil or arr.kind != JArray: return
    var novos = initHashSet[string]()
    for item in arr:
      let phone = if item.kind == JString: item.getStr() else: item{"phone"}.getStr()
      let num = parteUsuario(phone).strip()
      if num.len > 0: novos.incl num
      # O WhatsApp guarda muitos bloqueios pelo LID: o servidor manda também o LID (conversa aberta por @lid).
      let lid = if item.kind == JObject: parteUsuario(item{"lid"}.getStr()).strip() else: ""
      if lid.len > 0: novos.incl lid
    var mudou = novos.len != e.contatosBloqueados.len
    if not mudou:
      for numero in novos:
        if numero notin e.contatosBloqueados:
          mudou = true
          break
    e.contatosBloqueados = novos
    e.bloqueadosAtualizadoEm = epochTime()
    if mudou: reenviarListaChats(e)
  except Exception:
    registrarExcecao("Erro ao ler lista de contatos bloqueados")

proc cmdListarContatosParaGrupo(e: var Estado, nomeGrupo: string) =
  if e.modo != mConectado:
    enviarEvento(EV_ERRO, "Conecte o WhatsApp antes de criar um grupo.")
    return
  if e.chatsSync.len == 0: atualizarChats(e)
  atualizarAgendaContatos(e, true)
  var unicos = initTable[string, string]()
  for chat in e.chatsSync:
    if ehGrupo(chat.id) or chat.id == "status@broadcast": continue
    var numero = if chat.id.endsWith("@lid"): "" else: parteUsuario(chat.id)
    let reg = buscarRegistroAgenda(e.contatosAgenda, chat.id, numero, e.lidFone)
    if reg.numero.len >= 8: numero = reg.numero
    if numero.len < 8 and e.lidFone.hasKey(chat.id):
      numero = parteUsuario(e.lidFone[chat.id])
    numero = numero.strip()
    if numero.len < 8 or not numero.allCharsInSet(Digits) or numero == e.meuUser: continue
    var nome = reg.nomeSalvo.strip()
    if nome.len == 0 or pareceTelefone(nome): nome = reg.nomePerfil.strip()
    if nome.len == 0 or pareceTelefone(nome): nome = chat.nome.strip()
    if nome.len == 0 or pareceTelefone(nome): nome = formatarFoneLimpo(numero)
    if not unicos.hasKey(numero) or (pareceTelefone(unicos[numero]) and not pareceTelefone(nome)):
      unicos[numero] = nome
  var numeros: seq[string]
  for numero in unicos.keys: numeros.add numero
  numeros.sort()
  var regs: seq[string]
  for numero in numeros:
    regs.add numero & SEP_CAMPO & limpar(unicos[numero])
  enviarEvento(EV_CONTATOS, limpar(nomeGrupo) & SEP_GRUPO & regs.join($SEP_REG))

proc cmdBloquearContato(e: var Estado, payload: string) =
  let f = campos(payload, 2)
  if f.len < 2 or f[0].len == 0: return
  if e.modo != mConectado:
    enviarEvento(EV_ERRO, "Conecte o WhatsApp para bloquear ou desbloquear este contato.")
    return
  let bloquear = f[1] == "1"
  let id = f[0]
  var numero = parteUsuario(id)
  if id.endsWith("@lid"):
    let reg = buscarRegistroAgenda(e.contatosAgenda, id, "", e.lidFone)
    if reg.numero.len >= 8: numero = reg.numero
  if numero.len < 8 or not numero.allCharsInSet(Digits):
    enviarEvento(EV_ERRO, "Não consegui identificar o número deste contato.")
    return
  let rota = rotaBase(e) & (if bloquear: ROTA_BLOCK_CONTACT else: ROTA_UNBLOCK_CONTACT)
  # Preserve the chat's original ID: on current WhatsApp Web, the chat can be keyed by @lid,
  # while the blocklist endpoint still needs the corresponding phone number.
  let corpo = %* {"phone": numero, "id": id}
  let r = api(e, HttpPost, rota, $corpo, 30000)
  if not respostaOk(r):
    logarFalhaServidor("BLOQUEAR_CONTATO", rota, corpo, r)
    enviarEvento(EV_ERRO, erroFalado(r, if bloquear: "Não foi possível bloquear o contato." else: "Não foi possível desbloquear o contato."))
    return
  let lidConversa = if id.endsWith("@lid"): parteUsuario(id) else: ""
  if bloquear:
    e.contatosBloqueados.incl numero
    if lidConversa.len > 0: e.contatosBloqueados.incl lidConversa
  else:
    e.contatosBloqueados.excl numero
    if lidConversa.len > 0: e.contatosBloqueados.excl lidConversa
  e.bloqueadosAtualizadoEm = epochTime()
  reenviarListaChats(e)
  enviarEvento(EV_ACAO_OK, if bloquear: "Contato bloqueado." else: "Contato desbloqueado.")

proc cmdCriarGrupo(e: var Estado, payload: string) =
  let f = campos(payload, 2)
  if f.len < 2 or f[0].strip().len == 0:
    enviarEvento(EV_ERRO, "Informe um nome para o grupo.")
    return
  if e.modo != mConectado:
    enviarEvento(EV_ERRO, "Conecte o WhatsApp antes de criar um grupo.")
    return
  var participantes: seq[string]
  for numero in f[1].split(SEP_REG):
    let n = numero.strip()
    if n.len >= 8 and n.allCharsInSet(Digits) and n notin participantes: participantes.add n
  if participantes.len == 0:
    enviarEvento(EV_ERRO, "Escolha ao menos um contato para o grupo.")
    return
  let corpo = %* {"name": f[0].strip(), "participants": participantes}
  let r = api(e, HttpPost, rotaBase(e) & ROTA_CRIAR_GRUPO, $corpo, 60000)
  if not respostaOk(r):
    logarFalhaServidor("CRIAR_GRUPO", ROTA_CRIAR_GRUPO, corpo, r)
    enviarEvento(EV_ERRO, erroFalado(r, "Não foi possível criar o grupo."))
    return
  e.ultimoChats = 0
  enviarEvento(EV_ACAO_OK, "Grupo " & f[0].strip() & " criado com sucesso.")

proc cmdFixarConversa(e: var Estado, payload: string) =
  ## chatId, grupo (1/0), fixar (1/0). Até 3 conversas fixadas; as fixadas ficam no topo da lista.
  let f = campos(payload, 3)
  if f.len < 3 or f[0].len == 0: return
  let id = f[0]
  let fixar = f[2] == "1"
  garantirEstadoConv(e)
  if fixar:
    var total = 0
    for c in e.chatsSync:
      if c.id != id and fixadaEf(e, c.id): inc total
    if total >= LIMITE_CONV_FIXADAS:
      enviarEvento(EV_ERRO, "Você só pode fixar até 3 conversas. Desafixe uma antes.")
      return
  e.convFix[id] = fixar
  salvarEstadoConv(e)
  reenviarListaChats(e)
  var noWhatsapp = false
  if e.modo == mConectado:
    # A rota compara state === 'true' (texto): booleano true chegava como "desafixar" no WhatsApp.
    let corpo = %* {"phone": id, "isGroup": f[1] == "1", "state": (if fixar: "true" else: "false")}
    let r = api(e, HttpPost, rotaBase(e) & ROTA_FIXAR_CONVERSA, $corpo, 20000)
    noWhatsapp = respostaOk(r)
    if not noWhatsapp: logarFalhaServidor("FIXAR_CONVERSA", ROTA_FIXAR_CONVERSA, corpo, r)
  enviarEvento(EV_ACAO_OK, "Conversa " & (if fixar: "fixada" else: "desafixada") &
               (if noWhatsapp: "." else: " neste computador."))

proc cmdSairGrupo(e: var Estado, payload: string) =
  ## chatId do grupo.
  let id = payload
  if id.len == 0 or not ehGrupo(id): return
  if e.modo != mConectado:
    enviarEvento(EV_ERRO, "Sem conexão com o WhatsApp. Não foi possível sair do grupo.")
    return
  let corpo = %* {"groupId": id}
  let r = api(e, HttpPost, rotaBase(e) & ROTA_SAIR_GRUPO, $corpo, 30000)
  if not respostaOk(r):
    logarFalhaServidor("SAIR_GRUPO", ROTA_SAIR_GRUPO, corpo, r)
    enviarEvento(EV_ERRO, erroFalado(r, "Não foi possível sair do grupo."))
    return
  garantirEstadoConv(e)
  e.srvGrupo[id] = "0"
  reenviarListaChats(e)
  e.ultimoChats = 0
  enviarEvento(EV_ACAO_OK, "Você saiu do grupo.")

proc cmdAdicionarMembros(e: var Estado, payload: string) =
  ## chatId do grupo, números dos contatos separados por vírgula.
  let f = campos(payload, 2)
  if f.len < 2 or f[0].len == 0 or not ehGrupo(f[0]): return
  var nums: seq[string]
  for n in f[1].split(','):
    if n.len > 0: nums.add n
  if nums.len == 0: return
  if e.modo != mConectado:
    enviarEvento(EV_ERRO, "Sem conexão com o WhatsApp. Não foi possível adicionar os membros.")
    return
  let corpo = %* {"groupId": f[0], "phone": nums}
  let r = api(e, HttpPost, rotaBase(e) & ROTA_ADD_MEMBROS, $corpo, 60000)
  if not respostaOk(r):
    logarFalhaServidor("ADD_MEMBROS", ROTA_ADD_MEMBROS, corpo, r)
    enviarEvento(EV_ERRO, erroFalado(r, "Não foi possível adicionar os membros. Confira se você tem permissão no grupo."))
    return
  e.ultimoChats = 0
  enviarEvento(EV_ACAO_OK, $nums.len & (if nums.len == 1: " participante adicionado." else: " participantes adicionados."))

proc listaJson(n: JsonNode): seq[JsonNode] =
  if not n.isNil and n.kind == JArray:
    for x in n: result.add x

proc enviarComunidade(avisos, admin: string, regs: seq[string]) =
  ## Vai pelo EV_FIXADAS com o prefixo "COM": COM SEP_GRUPO idAvisos SEP_GRUPO admin(1/0/?) SEP_GRUPO regs
  ## (reg = id SEP_CAMPO nome SEP_CAMPO p participa / d disponível; regs separados por SEP_REG).
  enviarEvento(EV_FIXADAS, "COM" & SEP_GRUPO & avisos & SEP_GRUPO & admin & SEP_GRUPO & regs.join($SEP_REG))

proc cmdComunidade(e: var Estado, payload: string) =
  ## idAvisos, idComunidade.
  let f = campos(payload, 2)
  if f.len < 2 or f[0].len == 0 or f[1].len == 0: return
  if e.modo != mConectado: return
  let corpo = %* {"phone": f[0], "parent": f[1]}
  let r = api(e, HttpPost, rotaBase(e) & ROTA_COMUNIDADE_INFO, $corpo, 30000)
  var admin = "?"        # "?" = não deu para saber: a tela não trava o campo de escrever (o servidor recusa se não puder)
  var regs: seq[string]
  if not respostaOk(r):
    logarFalhaServidor("COMUNIDADE", ROTA_COMUNIDADE_INFO, corpo, r)
  else:
    try:
      let j = parseJson(r.corpo){"response"}
      if not j.isNil and j.kind == JObject:
        let a = j{"souAdmin"}
        if not a.isNil and a.kind == JBool: admin = if a.getBool(): "1" else: "0"
        for g in listaJson(j{"joined"}):
          regs.add limpar(g{"id"}.getStr()) & SEP_CAMPO & limpar(g{"nome"}.getStr()) & SEP_CAMPO & "p"
        for g in listaJson(j{"unjoined"}):
          regs.add limpar(g{"id"}.getStr()) & SEP_CAMPO & limpar(g{"nome"}.getStr()) & SEP_CAMPO & "d"
        let erros = listaJson(j{"erros"})
        if erros.len > 0 or admin == "?":
          escreverLog("COMUNIDADE " & f[1] & ": souAdmin=" & admin & " | avisos do servidor: " & $j{"erros"})
        if f[0] != f[1] and listaJson(j{"unjoined"}).len == 0 and f[1] notin e.comDiagLog:
          e.comDiagLog.incl f[1]     # uma vez por comunidade: o que cada tentativa do servidor devolveu
          let d = if j{"diag"}.isNil: "-" else: $j{"diag"}
          escreverLog("COMUNIDADE " & f[1] & ": nenhum grupo disponível para entrar | tentativas=" & d[0 ..< min(d.len, 3500)])
    except Exception:
      escreverLog("COMUNIDADE: resposta ilegível | " & r.corpo[0 ..< min(r.corpo.len, 500)])
  e.comAdmin[f[0]] = admin
  enviarComunidade(f[0], admin, regs)

proc cmdEntrarSubgrupo(e: var Estado, payload: string) =
  ## idSubgrupo, idComunidade, idAvisos.
  let f = campos(payload, 3)
  if f.len < 3 or f[0].len == 0 or not ehGrupo(f[0]): return
  if e.modo != mConectado:
    enviarEvento(EV_ERRO, "Sem conexão com o WhatsApp. Não foi possível pedir entrada no grupo.")
    return
  let corpo = %* {"phone": f[0]}
  let r = api(e, HttpPost, rotaBase(e) & ROTA_COMUNIDADE_JOIN, $corpo, 30000)
  if not respostaOk(r):
    logarFalhaServidor("COMUNIDADE_ENTRAR", ROTA_COMUNIDADE_JOIN, corpo, r)
    enviarEvento(EV_ERRO, erroFalado(r, "Não foi possível pedir entrada no grupo."))
    return
  var pendente = false
  try: pendente = parseJson(r.corpo){"response", "pendente"}.getBool(false)
  except Exception: discard
  enviarEvento(EV_ACAO_OK, if pendente: "Solicitação enviada. Aguarde a aprovação de um administrador do grupo."
                           else: "Você entrou no grupo.")
  e.ultimoChats = 0
  cmdComunidade(e, f[2] & SEP_CAMPO & f[1])
