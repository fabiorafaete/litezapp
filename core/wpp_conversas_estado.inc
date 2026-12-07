# LiteZapp — Conversas arquivadas, fixadas e silenciadas: estado guardado no banco e campos extras da lista.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.
#
# Regra: o que o usuário escolheu AQUI vale sempre (convArq / convFix / convSil, gravados no banco). Só quando a
# conversa nunca foi mexida aqui vale o que o servidor informou (srvArquivadas / srvFixadas / srvSilencio).
# Exceção: o silêncio (convSil) e a fixada (convFix) valem só até o servidor confirmar o mesmo estado; depois vale o
# servidor (conciliarSilencio / conciliarFixadas).

const LIMITE_CONV_FIXADAS = 3     ## como no WhatsApp: até 3 conversas fixadas

proc agoraConv(): int64 = int64(epochTime())

proc garantirEstadoConv(e: var Estado) =
  if e.convCarregado: return
  e.convCarregado = true
  try:
    for linha in metaLer("conv_estado").splitLines():
      let p = linha.split('\t')
      if p.len < 3: continue
      if p[0] == "a":
        e.convArq[p[1]] = p[2] == "1"
      elif p[0] == "f":
        e.convFix[p[1]] = p[2] == "1"
      elif p[0] == "s":
        try: e.convSil[p[1]] = parseBiggestInt(p[2])
        except ValueError: discard
  except Exception:
    registrarExcecao("Erro ao ler arquivadas, fixadas e silenciadas")

proc salvarEstadoConv(e: var Estado) =
  var linhas: seq[string]
  let agora = agoraConv()
  for id, v in e.convArq:
    if not v and id notin e.srvArquivadas: continue          # desarquivada e o servidor concorda: nada a lembrar
    linhas.add "a\t" & id & "\t" & (if v: "1" else: "0")
  for id, v in e.convFix:
    if not v and id notin e.srvFixadas: continue
    linhas.add "f\t" & id & "\t" & (if v: "1" else: "0")
  for id, v in e.convSil:
    if v > 0 and v <= agora: continue                        # silêncio já venceu
    linhas.add "s\t" & id & "\t" & $v
  try: metaGravar("conv_estado", linhas.join("\n"))
  except Exception: registrarExcecao("Erro ao gravar arquivadas, fixadas e silenciadas")

proc arquivadaEf(e: var Estado, id: string): bool =
  garantirEstadoConv(e)
  if e.convArq.hasKey(id): e.convArq[id] else: id in e.srvArquivadas

proc fixadaEf(e: var Estado, id: string): bool =
  ## Conversa arquivada não fica fixada (como no WhatsApp).
  if arquivadaEf(e, id): return false
  if e.convFix.hasKey(id): e.convFix[id] else: id in e.srvFixadas

proc silencioEf(e: var Estado, id: string): int64 =
  ## 0 = não silenciada; -1 = para sempre; senão, até quando (segundos Unix).
  garantirEstadoConv(e)
  result = if e.convSil.hasKey(id): e.convSil[id] else: e.srvSilencio.getOrDefault(id, 0)
  if result > 0 and result <= agoraConv(): result = 0

proc contatoBloqueado(e: var Estado, id: string): bool =
  ## Confere pelo número e, em conversa por @lid, também pelo LID (a lista do WhatsApp pode ter qualquer um).
  var numero = parteUsuario(id)
  if numero in e.contatosBloqueados: return true
  if id.endsWith("@lid"):
    let reg = buscarRegistroAgenda(e.contatosAgenda, id, "", e.lidFone)
    if reg.numero.len >= 8: numero = reg.numero
  numero in e.contatosBloqueados

proc numeroContatoParaGrupo(e: var Estado, id: string): string =
  if ehGrupo(id) or id == "status@broadcast": return
  result = if id.endsWith("@lid"): "" else: parteUsuario(id)
  let reg = buscarRegistroAgenda(e.contatosAgenda, id, result, e.lidFone)
  if reg.numero.len >= 8: result = reg.numero
  if result.len < 8 and e.lidFone.hasKey(id): result = parteUsuario(e.lidFone[id])
  if result.len < 8 or not result.allCharsInSet(Digits) or result == e.meuUser:
    result = ""

proc silencioAtivo(v: int64, agora: int64): bool = v == -1 or v > agora

proc conciliarSilencio(e: var Estado) =
  ## O que escolhemos aqui (convSil) vale só até o servidor confirmar o mesmo estado (silenciada ou não).
  ## Depois disso o servidor passa a valer, e o que for mudado no celular ou em outro aparelho aparece aqui.
  ## Se o envio ao WhatsApp falhou, o servidor continua discordando e a escolha local segue valendo.
  garantirEstadoConv(e)
  let agora = agoraConv()
  var confirmadas: seq[string]
  for id, v in e.convSil:
    if silencioAtivo(v, agora) == silencioAtivo(e.srvSilencio.getOrDefault(id, 0), agora):
      confirmadas.add id
  if confirmadas.len > 0:
    for id in confirmadas: e.convSil.del id
    salvarEstadoConv(e)

proc conciliarFixadas(e: var Estado) =
  ## Igual ao silêncio: a conversa fixada ou desafixada aqui (convFix) vale até o servidor confirmar.
  ## Depois vale o servidor, e o que for fixado ou desafixado no celular aparece aqui.
  garantirEstadoConv(e)
  var confirmadas: seq[string]
  for id, v in e.convFix:
    if v == (id in e.srvFixadas): confirmadas.add id
  if confirmadas.len > 0:
    for id in confirmadas: e.convFix.del id
    salvarEstadoConv(e)

proc montarPayloadChats(e: var Estado, chats: seq[ChatInfo]): string =
  ## Um registro por conversa: id, nome, não lidas, arquivada (1/0), silenciada até (0, -1 ou segundos Unix),
  ## fixada (1/0) e, só em grupo, a situação no grupo (0 = não participa, 1 = pode adicionar membros,
  ## 2 = participa sem poder adicionar), tipo de comunidade (C = avisos, S = subgrupo, vazio = comum), id e nome da
  ## comunidade. O grupo-pai da comunidade não vai (ver comOculta). As fixadas vão para o topo da lista.
  ## Por último: prévia da última mensagem e se foi enviada por mim (1/0), como no WhatsApp.
  var fixas, demais: seq[string]
  for c in chats:
    if c.id in e.comOculta: continue
    let fx = fixadaEf(e, c.id)
    let com = e.srvCom.getOrDefault(c.id, "")
    let paiCom = if com.len > 2: com[2 .. ^1] else: ""
    let reg = limpar(c.id) & SEP_CAMPO & limpar(c.nome) & SEP_CAMPO & $c.naoLidas & SEP_CAMPO &
              (if arquivadaEf(e, c.id): "1" else: "0") & SEP_CAMPO & $silencioEf(e, c.id) & SEP_CAMPO &
              (if fx: "1" else: "0") & SEP_CAMPO &
              (if ehGrupo(c.id): e.srvGrupo.getOrDefault(c.id, "") else: "") & SEP_CAMPO &
              (if com.len > 0: com[0 .. 0] else: "") & SEP_CAMPO & limpar(paiCom) & SEP_CAMPO &
              limpar(e.comNomePai.getOrDefault(paiCom, "")) & SEP_CAMPO &
              (if c.id in e.comAnuncio: "1" else: "") & SEP_CAMPO &
              (if ehMeuContato(e, c.id): "1" else: "") & SEP_CAMPO &
              limpar(c.ultimaMsg) & SEP_CAMPO & (if c.ultimaDeMim: "1" else: "0") & SEP_CAMPO &
              $c.ultimoAck & SEP_CAMPO & limpar(c.ultimoAutor) & SEP_CAMPO &
              (if contatoBloqueado(e, c.id): "1" else: "0") & SEP_CAMPO &
              limpar(numeroContatoParaGrupo(e, c.id))
    if fx: fixas.add reg else: demais.add reg
  (fixas & demais).join($SEP_REG)

proc reenviarListaChats(e: var Estado) =
  ## Depois de arquivar/fixar/silenciar: manda a lista de novo na hora, sem esperar a próxima atualização.
  if e.chatsSync.len == 0: return
  let p = montarPayloadChats(e, e.chatsSync)
  if p != e.listaSalva:
    e.listaSalva = p
    salvarListaChats(p)
  enviarEvento(EV_CHATS, p)
