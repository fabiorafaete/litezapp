# LiteZapp — Canais (newsletters): listar os que sigo, ler as atualizações, seguir, deixar de seguir,
# silenciar e reagir. Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho.
# Tudo pela DLL Neonize (neonize_ffi.nim); a tela recebe EV_CANAIS, EV_CANAL_ATUALIZACOES e EV_CANAL_ACAO.

const
  ATUALIZACOES_POR_VEZ = 40
  CANAIS_COM_PREVIA = 30       ## a prévia pede a última atualização de cada canal: um pedido por canal

proc ultimaDoCanal(canal: string): tuple[tipo, texto, arquivo: string] =
  ## A atualização mais recente do canal, para a prévia da lista.
  let r = neonizeAtualizacoesDoCanal(canal, 1)
  var maior = -1'i64
  for it in r.itens:
    if it.temMsg and it.serverId > maior:
      maior = it.serverId
      result = (it.msg.kind, primeiroNaoVazio(it.msg.text, it.msg.caption), it.msg.filename)

proc enviarCanais(e: var Estado, buscarPrevias = false) =
  ## Manda a lista na hora, com as prévias guardadas. Com buscarPrevias (abrir a guia, F5), busca as que
  ## faltam ou estão velhas, uma por canal, e manda a lista de novo; depois de seguir ou silenciar, não busca.
  var r = neonizeCanaisSeguidos()
  if r.erro.len > 0: escreverLog("CANAIS listar: " & r.erro)
  let received = r.canais.len
  for i in countdown(r.canais.high, 0):
    if r.canais[i].removido: r.canais.delete(i)
  if r.canais.len < received: escreverLog("CHANNELS: " & $(received - r.canais.len) & " deleted by the owner, left out of the list")
  proc montar(e: Estado): string =
    var regs: seq[string]
    for c in r.canais:
      if c.id.len == 0: continue
      let u = e.previasCanais.getOrDefault(c.id, ("", "", ""))
      regs.add [c.id, limpar(c.nome), limpar(c.descricao), $c.seguidores, (if c.verificado: "1" else: "0"),
                (if c.silenciado: "1" else: "0"), $c.papel, limpar(c.convite),
                limpar(u.tipo), limpar(u.texto), limpar(u.arquivo), (if c.suspenso: "1" else: "0")].join($SEP_CAMPO)
    limpar(r.erro) & SEP_GRUPO & regs.join($SEP_REG)
  enviarEvento(EV_CANAIS, montar(e))
  if not buscarPrevias or r.erro.len > 0: return
  var n = 0
  for c in r.canais:
    if c.id.len == 0: continue
    inc n
    if n > CANAIS_COM_PREVIA: break
    e.previasCanais[c.id] = ultimaDoCanal(c.id)
  if n > 0: enviarEvento(EV_CANAIS, montar(e))

proc cmdListarCanais(e: var Estado) =
  if e.modo != mConectado:
    enviarEvento(EV_CANAIS, t("Sem conexão.", "No connection.", "Sin conexión.") & SEP_GRUPO)
    return
  enviarCanais(e, true)

proc cmdCanalAtualizacoes(e: var Estado, payload: string) =
  let canal = payload.strip()
  if canal.len == 0: return
  if e.modo != mConectado:
    enviarEvento(EV_CANAL_ATUALIZACOES, canal & SEP_GRUPO & t("Sem conexão com o WhatsApp.", "No connection to WhatsApp.", "Sin conexión con WhatsApp.") & SEP_GRUPO)
    return
  let r = neonizeAtualizacoesDoCanal(canal, ATUALIZACOES_POR_VEZ)
  if r.erro.len > 0: escreverLog("CANAL atualizações (" & canal & "): " & r.erro)
  var regs: seq[string]
  for it in r.itens:
    var reacoes: seq[string]
    for re in it.reacoes:
      if re.emoji.len > 0 and re.quantos > 0: reacoes.add limpar(re.emoji).replace(",", " ").replace(":", " ") & ":" & $re.quantos
    let tipo = if it.temMsg: it.msg.kind else: ""
    let texto = if it.temMsg: primeiroNaoVazio(it.msg.text, it.msg.caption) else: ""
    let arquivo = if it.temMsg: it.msg.filename else: ""
    regs.add [$it.serverId, limpar(tipo), limparTextoLongo(texto), limpar(arquivo), $it.visualizacoes, reacoes.join(","),
             (if it.time > 0: horaLocalCurta(it.time) else: "")].join($SEP_CAMPO)
  enviarEvento(EV_CANAL_ATUALIZACOES, canal & SEP_GRUPO & limpar(r.erro) & SEP_GRUPO & regs.join($SEP_REG))

proc codigoDoLinkDoCanal(s: string): string =
  ## "https://whatsapp.com/channel/0029Va..." ou só o código.
  result = s.strip()
  let i = result.find("/channel/")
  if i >= 0: result = result[i + "/channel/".len .. ^1]
  for sep in ['?', '/', '#', ' ']:
    let j = result.find(sep)
    if j >= 0: result = result[0 ..< j]

proc cmdCanalAcao(e: var Estado, payload: string) =
  let f = campos(payload, 4)
  if f.len < 2 or f[0].len == 0 or offlineAgora(e): return
  let canal = f[0]
  let acao = f[1]
  var erro = ""
  var detalhe = ""
  case acao
  of "seguir": erro = neonizeSeguirCanal(canal, true)
  of "deixar": erro = neonizeSeguirCanal(canal, false)
  of "silenciar": erro = neonizeSilenciarCanal(canal, true)
  of "ativar": erro = neonizeSilenciarCanal(canal, false)
  of "reagir":
    let sid = if f.len >= 3: (try: parseBiggestInt(f[2]) except ValueError: 0'i64) else: 0'i64
    detalhe = if f.len >= 4: f[3] else: ""
    erro = if sid <= 0: t("Atualização sem id do servidor.", "Update without a server id.", "Actualización sin id del servidor.") else: neonizeReagirCanal(canal, sid, detalhe)
  else: return
  if erro.len > 0:
    escreverLog("CANAL " & acao & " (" & canal & "): " & erro)
    detalhe = limpar(erro)
  enviarEvento(EV_CANAL_ACAO, canal & SEP_CAMPO & acao & SEP_CAMPO & (if erro.len == 0: "1" else: "0") & SEP_CAMPO & detalhe)
  if erro.len == 0 and acao != "reagir": enviarCanais(e)

proc cmdSeguirCanalLink(e: var Estado, payload: string) =
  if offlineAgora(e): return
  let codigo = codigoDoLinkDoCanal(payload)
  if codigo.len == 0:
    enviarEvento(EV_CANAL_ACAO, "" & SEP_CAMPO & "link" & SEP_CAMPO & "0" & SEP_CAMPO & t("link vazio", "empty link", "enlace vacío"))
    return
  let info = neonizeCanalPeloConvite(codigo)
  var erro = info.erro
  if erro.len == 0 and info.canal.id.len == 0: erro = t("canal não encontrado", "channel not found", "canal no encontrado")
  if erro.len == 0: erro = neonizeSeguirCanal(info.canal.id, true)
  if erro.len > 0: escreverLog("CANAL seguir pelo link (" & codigo & "): " & erro)
  enviarEvento(EV_CANAL_ACAO, info.canal.id & SEP_CAMPO & "link" & SEP_CAMPO & (if erro.len == 0: "1" else: "0") &
               SEP_CAMPO & limpar(if erro.len == 0: info.canal.nome else: erro))
  if erro.len == 0: enviarCanais(e)
