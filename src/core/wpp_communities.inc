# Communities: groups, joining, linking and leaving.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

# ---------------------------------------------------------------------------------------------
# Comunidade: grupos (participo / posso entrar), entrar ou pedir para entrar, adicionar grupos, sair
# ---------------------------------------------------------------------------------------------
proc enviarComunidade(e: var Estado, avisos, com, admin: string, regs: seq[string]) =
  ## Vai pelo EV_FIXADAS com o prefixo "COM": COM ␝ idAvisos ␝ admin(1/0/?) ␝ regs ␝ idComunidade ␝ nome ␝
  ## descrição (␝ = SEP_GRUPO). reg = id SEP_CAMPO nome SEP_CAMPO p participa / d disponível / s pedido enviado,
  ## regs separados por SEP_REG. Sem o grupo de avisos (a tela já o conhece).
  let g = e.gruposMeta.getOrDefault(com)
  enviarEvento(EV_FIXADAS, "COM" & SEP_GRUPO & avisos & SEP_GRUPO & admin & SEP_GRUPO & regs.join($SEP_REG) &
               SEP_GRUPO & com & SEP_GRUPO & limpar(g.name) & SEP_GRUPO & limpar(g.topic))

proc souAdminDaComunidade(e: var Estado, avisos, com: string): string =
  ## "1"/"0" pelo que se sabe dos grupos (admins da comunidade são admins dos avisos); "?" se nada se sabe.
  for g in [avisos, com]:
    if e.grupoSouAdmin.hasKey(g): return (if e.grupoSouAdmin[g]: "1" else: "0")
  "?"

proc cmdComunidade(e: var Estado, payload: string) =
  ## idAvisos, idComunidade. Grupo comum (só para saber se sou admin): sem grupos.
  let f = campos(payload, 2)
  if f.len < 2 or f[0].len == 0 or f[1].len == 0: return
  let avisos = normalizarJid(f[0])
  let com = normalizarJid(f[1])
  let admin = souAdminDaComunidade(e, avisos, com)
  e.comAdmin[f[0]] = admin
  var regs: seq[string]
  if com != avisos:
    let r = if e.modo == mConectado: neonizeGruposDaComunidade(com) else: default(typeof(neonizeGruposDaComunidade(com)))
    var vistos: HashSet[string]
    if r.erro.len > 0: escreverLog("COMUNIDADE grupos (" & com & "): " & r.erro)
    for g in r.grupos:
      let gid = normalizarJid(g.jid)
      if g.avisos or gid == avisos or gid.len == 0: continue
      vistos.incl gid
      let participa = e.gruposMeta.hasKey(gid) and not e.gruposMeta[gid].isParent
      if participa: e.comPedidos.excl gid
      let estado = if participa: "p" elif gid in e.comPedidos: "s" else: "d"
      regs.add gid & SEP_CAMPO & limpar(primeiroNaoVazio(g.nome, nomeDoGrupoEstado(e, gid))) & SEP_CAMPO & estado
    # Sem resposta do servidor (ou incompleta): os grupos dela que já conheço (participo).
    for gid, g in e.gruposMeta:
      if gid in vistos or gid == avisos or g.isParent or g.isDefaultSubGroup: continue
      if normalizarJid(jidParaString(g.linkedParentJid)) != com: continue
      regs.add gid & SEP_CAMPO & limpar(nomeDoGrupoEstado(e, gid)) & SEP_CAMPO & "p"
  enviarComunidade(e, f[0], com, admin, regs)

proc cmdEntrarSubgrupo(e: var Estado, payload: string) =
  ## idSubgrupo, idComunidade, idAvisos. Como no app oficial: grupo aberto entra na hora; grupo com aprovação
  ## manda o pedido e um admin decide.
  let f = campos(payload, 3)
  if f.len < 3 or f[0].len == 0 or not ehGrupo(f[0]): return
  if e.modo != mConectado:
    discard semConexao(t("pedir para entrar no grupo", "request to join the group", "solicitar unirte al grupo"))
    return
  let gid = normalizarJid(f[0])
  let r = neonizeEntrarGrupoComunidade(normalizarJid(f[1]), gid)
  escreverLog("ENTRAR_SUBGRUPO (" & gid & "): " & r.resultado & " " & r.detalhe)
  case r.resultado
  of "entrou":
    e.comPedidos.excl gid
    atualizarGruposNeonize(e, forcar = true)   # o grupo entra na lista de conversas
    marcarChatsDirty(e, imediato = true)
    enviarEvento(EV_ACAO_OK, t("Você entrou no grupo ", "You joined the group ", "Te uniste al grupo ") & nomeDoGrupoEstado(e, gid) & ".")
  of "pedido":
    e.comPedidos.incl gid
    enviarEvento(EV_ACAO_OK, t("Pedido enviado. Um admin precisa aprovar.", "Request sent. An admin needs to approve it.", "Solicitud enviada. Un administrador debe aprobarla."))
  else:
    enviarEvento(EV_ERRO, t("Não foi possível pedir para entrar no grupo.", "Couldn't request to join the group.", "No se pudo solicitar unirte al grupo."))
  cmdComunidade(e, f[2] & SEP_CAMPO & f[1])         # a tela troca "disponível" por participa / pedido enviado

proc cmdVincularGrupos(e: var Estado, payload: string) =
  ## idComunidade, idAvisos, grupos: "Adicionar grupos existentes" (admin da comunidade).
  let f = campos(payload, 3)
  if f.len < 3 or not grupoConectado(e, normalizarJid(f[0]), t("adicionar os grupos", "add the groups", "añadir los grupos")): return
  let falhas = vincularGrupos(normalizarJid(f[0]), f[2])
  atualizarGruposNeonize(e, forcar = true)
  marcarChatsDirty(e, imediato = true)
  if falhas > 0: enviarEvento(EV_ERRO, textoGruposNaoIncluidos(falhas).capitalizeAscii & ".")
  else: enviarEvento(EV_ACAO_OK, t("Grupos adicionados à comunidade.", "Groups added to the community.", "Grupos añadidos a la comunidad."))
  cmdComunidade(e, f[1] & SEP_CAMPO & f[0])

proc cmdSairComunidade(e: var Estado, payload: string) =
  ## idComunidade. Sai da comunidade e dos grupos dela (as conversas ficam, como ao sair de um grupo).
  let com = normalizarJid(payload)
  if not grupoConectado(e, com, t("sair da comunidade", "leave the community", "salir de la comunidad")): return
  var err = neonizeSairComunidade(com)
  if err.len > 0:
    # Sem o pedido de comunidade: sai de cada grupo dela e do grupo-pai, um por um.
    escreverLog("SAIR_COMUNIDADE (" & com & "): " & err)
    err = ""
    for gid, g in e.gruposMeta:
      if normalizarJid(jidParaString(g.linkedParentJid)) == com:
        let errG = neonizeSairDoGrupo(gid)
        if errG.len > 0: err = errG
    let errPai = neonizeSairDoGrupo(com)
    if errPai.len > 0: err = errPai
  if err.len > 0:
    escreverLog("SAIR_COMUNIDADE (individual): " & err)
    enviarEvento(EV_ERRO, t("Não foi possível sair da comunidade.", "Couldn't leave the community.", "No se pudo salir de la comunidad."))
    return
  atualizarGruposNeonize(e, forcar = true)
  marcarChatsDirty(e, imediato = true)
  enviarEvento(EV_ACAO_OK, t("Você saiu da comunidade.", "You left the community.", "Saliste de la comunidad."))
