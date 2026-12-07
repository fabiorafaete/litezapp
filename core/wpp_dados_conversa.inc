# LiteZapp — "Dados da conversa": dados gerais do contato ou grupo, favoritas e participantes (com ações de admin).
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.
#
# As rotas vêm do patch updater/patchdados.nim. Mídia, áudios, documentos e links NÃO passam por aqui: a janela
# lê direto do banco local (itensDadosConversaLocal, em wpp_mensagens.inc), então abre na hora e funciona sem rede.

proc cmdConversaDados(e: var Estado, id: string) =
  ## Sempre responde com EV_CONVERSA_DADOS: a janela já está aberta e mostra "não foi possível" se falhar.
  let chat = id.strip()
  if chat.len == 0: return
  if offlineAgora(e):
    enviarEvento(EV_CONVERSA_DADOS, $(%* {"ok": false, "id": chat, "codigo": "offline"}))
    return
  let corpo = %* {"id": chat}
  let r = api(e, HttpPost, rotaBase(e) & "/conversa-dados", $corpo, 30000)
  var resp: JsonNode = nil
  if not falhou(r):
    try: resp = parseJson(r.corpo){"response"}
    except CatchableError: resp = nil
  if resp.isNil or resp.kind != JObject or not resp{"ok"}.getBool:
    logarFalhaServidor("DADOS_CONVERSA", "/conversa-dados", corpo, r)
    enviarEvento(EV_CONVERSA_DADOS, $(%* {"ok": false, "id": chat, "codigo": "falhou"}))
    return
  enviarEvento(EV_CONVERSA_DADOS, $resp)

proc cmdParticipanteAcao(e: var Estado, payload: string) =
  ## grupo, participante, ação (remover | promover | rebaixar). Depois relê os dados para a janela atualizar.
  let f = campos(payload, 3)
  if f.len < 3 or f[0].len == 0 or f[1].len == 0 or offlineAgora(e): return
  let corpo = %* {"grupo": f[0], "participante": f[1], "acao": f[2]}
  let r = api(e, HttpPost, rotaBase(e) & "/participante-acao", $corpo, 30000)
  var ok = false
  if not falhou(r):
    try: ok = parseJson(r.corpo){"response", "ok"}.getBool
    except CatchableError: ok = false
  if not ok:
    logarFalhaServidor("DADOS_CONVERSA", "/participante-acao", corpo, r)
    enviarEvento(EV_ERRO, erroFalado(r, case f[2]
      of "remover": "Não foi possível remover o participante."
      of "promover": "Não foi possível tornar o participante admin."
      else: "Não foi possível tirar o admin do participante."))
    return
  enviarEvento(EV_ACAO_OK, case f[2]
    of "remover": "Participante removido do grupo."
    of "promover": "Participante agora é admin."
    else: "Participante deixou de ser admin.")
  cmdConversaDados(e, f[0])
