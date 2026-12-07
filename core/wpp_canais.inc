# LiteZapp — Canais (newsletters) que o usuário segue: lido, informações, reações, reagir, silenciar,
# seguir / deixar de seguir e procurar canais.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.
#
# As rotas canal-* vêm do patch updater/patchcanais.nim (módulos do próprio WhatsApp Web). A lista dos
# canais e as atualizações antigas ficam em wpp_mensagens.inc (listarCanais, sincronizarMensagensDoChat).

proc respostaCanal(r: Resp): JsonNode =
  if falhou(r): return nil
  try: parseJson(r.corpo){"response"}
  except CatchableError: nil

proc chamarCanal(e: var Estado, rota: string, corpo: JsonNode, timeout = 20000): JsonNode =
  ## nil = falhou (já registrado no log). Quem chama decide o que falar.
  let r = api(e, HttpPost, rotaBase(e) & rota, $corpo, timeout)
  result = respostaCanal(r)
  if result.isNil or not result{"ok"}.getBool:
    logarFalhaServidor("CANAL", rota, corpo, r)
    result = nil

proc marcarCanalLido(e: var Estado, id: string) =
  ## Abrir o canal zera as não lidas também no celular (como abrir no WhatsApp). Falha não é falada.
  discard chamarCanal(e, "/canal-lido", %* {"id": id}, 10000)

proc cmdCanalInfo(e: var Estado, id: string) =
  let canal = id.strip()
  if canal.len == 0 or offlineAgora(e): return
  let resp = chamarCanal(e, "/canal-info", %* {"id": canal})
  if resp.isNil or not resp{"ok"}.getBool:
    enviarEvento(EV_ERRO, "Não foi possível abrir as informações do canal.")
    return
  enviarEvento(EV_CANAL_INFO, $resp)

proc textoMilhares(n: int): string =
  ## 1234567 -> "1.234.567" (como o leitor de tela lê bem em português).
  let s = $n
  for i, c in s:
    if i > 0 and (s.len - i) mod 3 == 0: result.add '.'
    result.add c

proc cmdCanalReacoes(e: var Estado, msgId: string) =
  let id = msgId.strip()
  if id.len == 0 or offlineAgora(e): return
  let resp = chamarCanal(e, "/canal-reacoes", %* {"msgId": id})
  if resp.isNil or not resp{"ok"}.getBool:
    enviarEvento(EV_ERRO, "Não foi possível ver as reações desta atualização.")
    return
  var partes: seq[string]
  var total = 0
  for r in resp{"reacoes"}.getElems:
    let n = r{"n"}.getInt(0)
    if n <= 0: continue
    total += n
    partes.add r{"emoji"}.getStr & " " & textoMilhares(n)
  var fala = if partes.len == 0: "Sem reações."
             else: (if total == 1: "1 reação: " else: textoMilhares(total) & " reações: ") & partes.join(", ") & "."
  let minha = resp{"minha"}.getStr
  if minha.len > 0: fala &= " Sua reação: " & minha & "."
  let vis = resp{"visualizacoes"}.getInt(0)
  if vis > 0: fala &= " " & (if vis == 1: "1 visualização." else: textoMilhares(vis) & " visualizações.")
  let enc = resp{"encaminhamentos"}.getInt(0)
  if enc > 0: fala &= " " & (if enc == 1: "Encaminhada 1 vez." else: "Encaminhada " & textoMilhares(enc) & " vezes.")
  enviarEvento(EV_ACAO_OK, fala)

proc reagirNoCanal(e: var Estado, msgId, emoji: string) =
  if msgId.len == 0 or offlineAgora(e): return
  let r = api(e, HttpPost, rotaBase(e) & "/canal-reagir", $(%* {"msgId": msgId, "emoji": emoji}), 20000)
  let resp = respostaCanal(r)
  if resp.isNil or not resp{"ok"}.getBool:
    logarFalhaServidor("CANAL", "/canal-reagir", %* {"msgId": msgId, "emoji": emoji}, r)
    let codigo = if resp.isNil: "" else: resp{"codigo"}.getStr
    enviarEvento(EV_ERRO, case codigo
      of "nao_permitido": "Este canal não aceita essa reação."
      of "sem_mensagem": "A atualização ainda não carregou no WhatsApp. Tente de novo em instantes."
      else: erroFalado(r, "Falha ao reagir."))
    return
  enviarEvento(EV_ACAO_OK, if emoji.len > 0: "Reação enviada." else: "Reação removida.")
  e.ultimoMsgs = 0

proc silenciarCanal(e: var Estado, id: string, silenciar: bool) =
  if offlineAgora(e): return
  let resp = chamarCanal(e, "/canal-silenciar", %* {"id": id, "silenciar": silenciar})
  if resp.isNil:
    enviarEvento(EV_ERRO, "Não foi possível mudar as notificações do canal.")
    return
  if silenciar: e.srvSilencio[id] = -1 else: e.srvSilencio.del(id)
  enviarEvento(EV_ACAO_OK, if silenciar: "Canal silenciado." else: "Notificações do canal ativadas.")
  e.ultimoChats = 0                   # a lista confirma logo

proc cmdCanalSeguir(e: var Estado, payload: string) =
  let f = campos(payload, 2)
  if f.len < 2 or f[0].len == 0 or offlineAgora(e): return
  let seguir = f[1] == "1"
  let resp = chamarCanal(e, "/canal-seguir", %* {"id": f[0], "seguir": seguir}, 30000)
  if resp.isNil:
    enviarEvento(EV_ERRO, if seguir: "Não foi possível seguir o canal." else: "Não foi possível deixar de seguir o canal.")
    return
  enviarEvento(EV_ACAO_OK, if seguir: "Agora você segue o canal. Ele aparece na aba Canais."
                           else: "Você deixou de seguir o canal.")
  e.ultimoChats = 0
  atualizarChats(e)

proc cmdCanalProcurar(e: var Estado, texto: string) =
  let t = texto.strip()
  if t.len == 0 or offlineAgora(e): return
  let resp = chamarCanal(e, "/canal-procurar", %* {"texto": t}, 30000)
  if resp.isNil:
    enviarEvento(EV_ERRO, "Não foi possível procurar canais agora.")
    return
  enviarEvento(EV_CANAIS_BUSCA, $resp{"canais"})
