# Contact details: about, picture and groups in common.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc gruposEmComum(e: var Estado, jid: string): seq[tuple[id, nome: string]] =
  ## Grupos (não comunidades) em que a pessoa está, pelo cache local dos participantes: sem rede.
  var chaves: HashSet[string]
  for j in jidsDaPessoa(jid):
    let u = parteUsuario(j)
    if u.len > 0: chaves.incl u
  if e.lidFone.hasKey(normalizarJid(jid)): chaves.incl parteUsuario(e.lidFone[normalizarJid(jid)])
  if chaves.len == 0: return
  for gid, parts in e.grupoParticipantes:
    if e.gruposMeta.hasKey(gid) and e.gruposMeta[gid].isParent: continue
    if e.srvGrupo.getOrDefault(gid, "") == "0": continue
    for p in parts:
      if parteUsuario(p.jid) in chaves or (p.numero.len > 0 and p.numero in chaves):
        result.add (id: gid, nome: nomeDoGrupoEstado(e, gid))
        break
  result.sort(proc (a, b: tuple[id, nome: string]): int = cmpIgnoreCase(a.nome, b.nome))

# O recado vem do servidor (GetUserInfo, uma consulta que pode demorar): roda num thread só dele, para nunca
# segurar o thread do WPP (presença, membros, mensagens). Um pedido por vez, na ordem.
var canalRecado: Channel[tuple[pedido: string, cands: seq[string]]]
var threadRecado: Thread[void]
var recadoIniciado = false

proc trabalhadorRecado() {.thread.} =
  while true:
    let (pedido, cands) = canalRecado.recv()
    if pedido.len == 0: break
    var recado = ""
    {.cast(gcsafe).}:
      try:
        for (_, r) in neonizeRecados(cands):
          if r.len > 0:
            recado = r
            break
      except CatchableError: discard
      enviarEvento(EV_INFO_CONTATO, limpar(pedido) & SEP_GRUPO & limparTextoLongo(recado) & SEP_GRUPO & "" &
                   SEP_GRUPO & "r")

proc pedirRecadoEmSegundoPlano(pedido: string, cands: seq[string]) =
  if not recadoIniciado:
    recadoIniciado = true
    canalRecado.open()
    createThread(threadRecado, trabalhadorRecado)
  canalRecado.send((pedido: pedido, cands: cands))

proc cmdInfoContato(e: var Estado, payload: string) {.gcsafe.} =
  ## jid. Grupos em comum (cache local, sem rede) vão na hora; o recado vem depois, do thread do recado.
  ## Cada resposta diz o que traz (4ª parte: "g" grupos, "r" recado).
  let jid = normalizarJid(payload)
  if jid.len == 0 or ehGrupo(jid): return
  let pedido = payload.strip()      # volta com o id exatamente como a tela pediu (é a chave do cache dela)
  {.cast(gcsafe).}:
    var regs: seq[string]
    for g in gruposEmComum(e, jid): regs.add limpar(g.id) & SEP_CAMPO & limpar(g.nome)
    # Temporárias vão junto ("t"): -1 = nunca informado (a tela mostra o padrão, desativadas)
    enviarEvento(EV_INFO_CONTATO, limpar(pedido) & SEP_GRUPO & "" & SEP_GRUPO & regs.join($SEP_REG) & SEP_GRUPO &
                 "gt" & SEP_GRUPO & $temporariasDaConversa(e, jid))
    if e.modo == mConectado:
      # Telefone primeiro: o servidor responde pelo número; o @lid fica como segunda tentativa.
      var cands: seq[string]
      for j in jidsDaPessoa(jid):
        if not j.endsWith("@lid"): cands.insert(j, 0) else: cands.add j
      if cands.len > 0: pedirRecadoEmSegundoPlano(pedido, cands)

proc cmdFotoPerfil(e: var Estado, payload: string) =
  ## jid do contato ou do grupo: endereço da foto em tamanho real (a tela abre no navegador).
  let jid = normalizarJid(payload)
  if jid.len == 0: return
  if e.modo != mConectado:
    discard semConexao(t("abrir a foto do perfil", "open the profile photo", "abrir la foto de perfil"))
    return
  let alvo = if ehGrupo(jid) or not jid.endsWith("@lid"): jid
             else: primeiroNaoVazio(foneDoLid(e, jid), jid)
  let r = neonizeFotoDoPerfil(alvo)
  if r.erro.len > 0: escreverLog("FOTO_PERFIL (" & alvo & "): " & r.erro)
  enviarEvento(EV_FOTO_PERFIL, payload & SEP_CAMPO & limpar(r.url) & SEP_CAMPO & (if r.erro.len > 0: "1" else: "0"))
