## LiteZapp — tela "Comunidade" (Dados da comunidade, no menu dela ou no nome em cima das mensagens), como no WhatsApp.
##
## Com Tab: nome e descrição num campo só de leitura, Grupos de que você participa, Grupos para participar e os
## membros e os botões de Opções (avisos, sair e, para admin, editar, convidar e adicionar grupos). Enter num grupo de que participa abre a conversa; num grupo
## para participar, pede para entrar (grupo aberto: entra; com aprovação: o pedido vai aos admins).
## A tela acompanha o servidor: o grupo em que você entrou passa de parte sozinho, sem fechar.
## Só monta e mostra: o que cada ação faz fica em AcoesComunidade (group_creation.nim).
import winim/lean
import accessibility, community_rules, group_rules, contact_details, group_details, i18n

type
  AcoesComunidade* = object
    ## Cada proc devolve true para fechar a tela antes de seguir (ex.: abrir uma conversa).
    abrirConversa*: proc (id, nome: string): bool
    entrar*: proc (g: GrupoCom)
    salvarNome*: proc (nome: string)
    salvarDescricao*: proc (descricao: string)
    convidar*: proc ()
    adicionarGrupos*: proc (dlg: HWND)
    sair*: proc (dlg: HWND): bool
    membro*: proc (dlg: HWND, acao: AcaoMembro, p: ParticipanteGrupoUI): bool

  AtualizacaoComunidade* = proc (): tuple[mudou: bool, c: ComunidadeUI, membros: GrupoPerfilUI]
    ## Relida enquanto a tela está aberta: mudou = true quando o servidor mandou a comunidade de novo.

proc mostrarComunidade*(pai: HWND, inicial: ComunidadeUI, membrosIniciais: GrupoPerfilUI, acoes: AcoesComunidade,
                        atualizado: AtualizacaoComunidade = nil) =
  ## `membrosIniciais`: the announcements group, where everyone in the community is.
  var c = inicial
  var membros = membrosIniciais
  var opcoes: seq[ItemComunidade]
  var participo, paraEntrar: seq[GrupoCom]

  proc montar(): seq[SecaoLista] =
    opcoes.setLen(0)
    for it in itensComunidade(c) & itensOpcoesComunidade(c):
      if it notin {icNome, icDescricao}: opcoes.add it
    participo = gruposQueParticipo(c)
    paraEntrar = gruposParaParticipar(c)
    var s0 = SecaoLista(nome: t("Informações", "Information", "Información"))
    # A descrição aparece sempre, mesmo vazia: pode chegar depois.
    s0.informacoes = @[(rotulo: t("Nome da comunidade", "Community name", "Nombre de la comunidad"), texto: textoItemComunidade(c, icNome)),
                  (rotulo: t("Descrição da comunidade", "Community description", "Descripción de la comunidad"),
                               texto: textoItemComunidade(c, icDescricao))]
    var s1 = SecaoLista(nome: tituloGruposQueParticipo(participo.len))
    for g in participo: s1.textos.add textoGrupoCom(g)
    if participo.len == 0: s1.textos.add textoSemGrupos(c, participo = true)
    var s2 = SecaoLista(nome: tituloGruposParaParticipar(paraEntrar.len))
    for g in paraEntrar: s2.textos.add textoGrupoCom(g)
    if paraEntrar.len == 0: s2.textos.add textoSemGrupos(c, participo = false)
    var sm = SecaoLista(nome: if membros.participantes.len > 0: textoContagemMembros(membros.participantes.len)
                              else: t("Membros: carregando...", "Members: loading...", "Miembros: cargando..."))
    for p in membros.participantes: sm.textos.add textoMembro(p, comunidade = true)
    if sm.textos.len == 0: sm.textos.add t("Carregando...", "Loading...", "Cargando...")
    var s3 = SecaoLista(nome: t("Opções", "Options", "Opciones"), botoes: true)
    for it in opcoes: s3.textos.add textoItemComunidade(c, it)
    @[s0, s1, s2, sm, s3]

  proc acionarItem(dlg: HWND, it: ItemComunidade): bool =
    var novo = ""
    case it
    of icNome, icDescricao: discard                             # ficam no campo só de leitura
    of icAvisos: return acoes.abrirConversa(c.avisos, c.nome)
    of icEditarNome:
      if pedirTextoCurto(dlg, t("Editar nome", "Edit name", "Editar nombre"),
                         t("Nome da comunidade", "Community name", "Nombre de la comunidad"), c.nome, LIMITE_NOME_COMUNIDADE, novo):
        acoes.salvarNome(novo)
    of icEditarDescricao:
      if pedirTextoCurto(dlg, textoItemComunidade(c, it), t("Descrição da comunidade", "Community description", "Descripción de la comunidad"), c.descricao,
                         LIMITE_DESCRICAO_COMUNIDADE, novo, multilinha = true):
        acoes.salvarDescricao(novo)
    of icConvidar: acoes.convidar()
    of icAdicionarGrupos: acoes.adicionarGrupos(dlg)
    of icSair: return acoes.sair(dlg)

  var recarregar: proc (): seq[SecaoLista] = nil
  if atualizado != nil:
    recarregar = proc (): seq[SecaoLista] =
      let a = atualizado()
      if not a.mudou: return
      c = a.c
      membros = a.membros
      montar()

  mostrarSecoesAcionaveis(pai, t("Comunidade ", "Community ", "Comunidad ") & c.nome, montar(),
    proc (dlg: HWND, secao, i: int): tuple[fechar: bool, novoTexto: string] =
      case secao
      of 0: discard
      of 1:
        if i < participo.len: result.fechar = acoes.abrirConversa(participo[i].id, participo[i].nome)
        else: falar(textoSemGrupos(c, participo = true))
      of 2:
        if i >= paraEntrar.len: falar(textoSemGrupos(c, participo = false))
        elif paraEntrar[i].estado == egcPedido: falar(t("Pedido enviado. Aguardando um admin aprovar.", "Request sent. Waiting for an admin to approve.", "Solicitud enviada. Esperando a que un admin la apruebe."))
        else: acoes.entrar(paraEntrar[i])
      of 3:
        if i >= membros.participantes.len: return
        let p = membros.participantes[i]
        if p.ehVoce: falar(textoMembro(p, comunidade = true))
        else:
          let acao = escolherAcaoMembro(dlg, GetFocus(), membros, p)
          if acao != ambNenhuma: result.fechar = acoes.membro(dlg, acao, p)
      else:
        if i < opcoes.len: result.fechar = acionarItem(dlg, opcoes[i]),
    recarregar)
