# LiteZapp — links do WhatsApp abertos dentro do programa (incluído por wppapi.nim).
# Prévia do convite de grupo, do link de chamada e do canal (CMD_LINK_WHATSAPP -> EV_LINK_WHATSAPP) e entrada no
# grupo pelo convite (CMD_GRUPO_ENTRAR_LINK -> EV_GRUPO_ENTRAR_LINK). Entrar na chamada é da janela da chamada;
# seguir o canal usa CMD_SEGUIR_CANAL_LINK.

proc cmdLinkWhatsApp(e: var Estado, payload: string) =
  ## Campos da prévia (SEP_CAMPO), por tipo:
  ##   grupo:   jid, nome, descrição, membros, dono, telefone do dono, aprovação, comunidade, comunidade-mãe, criado
  ##   chamada: vídeo, aprovação, host, criador, telefone do criador
  ##   canal:   id, nome, descrição, seguidores, verificado, papel (0 = não segue)
  let url = payload.strip()
  var erro, campos = ""
  let wa = lerLinkWhatsApp(url)
  if e.modo != mConectado: erro = "não está conectado"   # i18n-ok: token matched by convites.nim, which shows the translated text
  else:
    case wa.tipo
    of lwGrupo:
      let r = neonizeGroupLinkPreview(wa.codigo)
      erro = r.erro
      campos = r.texto
    of lwChamada:
      let r = neonizeCallLinkPreview(wa.url, wa.video)
      erro = r.erro
      campos = r.texto
    of lwCanal:
      let info = neonizeCanalPeloConvite(wa.codigo)
      erro = info.erro
      if erro.len == 0 and info.canal.id.len == 0: erro = "canal não encontrado"   # i18n-ok: only logged; the UI shows a generic failure text
      let c = info.canal
      campos = [c.id, limpar(c.nome), limpar(c.descricao), $c.seguidores, (if c.verificado: "1" else: "0"),
                $c.papel].join($SEP_CAMPO)
    of lwNenhum: erro = "link inválido"
  if erro.len > 0:
    escreverLog("LINK " & $wa.tipo & ": " & erro)
    campos = ""
  enviarEvento(EV_LINK_WHATSAPP, url & SEP_GRUPO & limpar(erro) & SEP_GRUPO & campos.replace(SEP_GRUPO, ' '))

proc cmdGrupoEntrarLink(e: var Estado, payload: string) =
  ## payload = código SEP_CAMPO nome SEP_CAMPO aprovação(1/0, da prévia). Com aprovação, o pedido vai aos admins.
  let f = campos(payload, 3)
  if f.len < 1 or f[0].len == 0: return
  let nome = if f.len > 1: f[1] else: ""
  let pedido = f.len > 2 and f[2] == "1"
  var jid, erro = ""
  if e.modo != mConectado: erro = "não está conectado"   # i18n-ok: token matched by convites.nim, which shows the translated text
  else:
    let r = neonizeGroupLinkJoin(f[0])
    jid = r.jid
    erro = r.erro
  if erro.len > 0: escreverLog("GRUPO entrar pelo link: " & erro)
  elif not pedido: atualizarGruposNeonize(e, forcar = true)   # o grupo novo aparece na lista
  enviarEvento(EV_GRUPO_ENTRAR_LINK, jid & SEP_CAMPO & limpar(nome) & SEP_CAMPO & limpar(erro) & SEP_CAMPO &
               (if pedido: "1" else: "0"))
