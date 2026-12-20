## Grupos: modelos de apresentação (ViewModels) da tela "Dados do grupo", do menu de cada membro, da janela
## "Permissões do grupo" e do campo de envio quando só admins enviam.
## Aqui fica só o QUE aparece (e em que ordem) conforme as flags de permissão; nada de Win32 nem de rede.
## A tela (uma lista só, de cima para baixo) está em ui/group_details.nim; quem executa cada ação no servidor é
## group_actions.nim (comandos do thread do WPP) e, para o que já existe no programa, o chatview.
import std/[strutils, algorithm, unicode]
from accessibility import falar
from mentions import ehNumeroOculto
from contact_display import nomeParaMostrar, identidade
import i18n

const
  LIMITE_ETIQUETA_MEMBRO* = 30     ## etiqueta de membro do WhatsApp
  LIMITE_NOME_GRUPO* = 100         ## nome (assunto) do grupo
  LIMITE_DESCRICAO_GRUPO* = 2048   ## descrição do grupo
  LIMITE_SUBTITULO_CABECALHO* = 70 ## caracteres de nomes no subtítulo do cabeçalho antes das reticências
  LIMITE_NOMES_CABECALHO* = 10     ## nomes no subtítulo do cabeçalho (prévia leve, sem abrir os dados)

template TEXTO_SO_ADMINS_ENVIAM*: string =
  t("Somente admins podem enviar mensagens neste grupo.",
    "Only admins can send messages in this group.",
    "Solo los admins pueden enviar mensajes en este grupo.")

template TEXTO_CARREGANDO_PERMISSAO*: string =
  t("Carregando as permissões do grupo...",
    "Loading group permissions...",
    "Cargando los permisos del grupo...")

type
  ParticipanteGrupoUI* = object
    jid*, numero*: string
    nomeSalvo*: string           ## nome na agenda (vazio = não salvo)
    nomePush*: string            ## nome público do perfil
    numeroFormatado*: string
    etiqueta*: string            ## etiqueta de membro (vazio = sem etiqueta)
    ehAdmin*, ehVoce*: bool

  PermissoesGrupoUI* = object    ## janela "Permissões do grupo" (como no WhatsApp): configuração DO GRUPO
    membrosEditamConfig*: bool   ## Membros podem: editar configurações do grupo
    membrosEnviamMensagens*: bool ## Membros podem: enviar mensagens
    membrosAdicionam*: bool      ## Membros podem: adicionar outros membros
    aprovarNovos*: bool          ## Admins: aprovar novos membros
    conhecidas*: bool            ## false = o servidor ainda não informou: a tela avisa que é só o padrão
    extrasConhecidas*: bool      ## "adicionar membros" e "aprovar novos" vieram do servidor (uma DLL antiga não informa)

  AjustePermissao* = enum        ## mesma ordem de neonize_ffi.ConfigGrupo (conferida em group_actions.nim)
    apSoAdminsEnviam, apSoAdminsEditam, apAprovarNovos, apSoAdminsAdicionam

  MetaGrupoUI* = object          ## o que o servidor diz do grupo (4ª parte do EV_PARTICIPANTES_GRUPO)
    conhecida*: bool             ## false = grupo ainda não consultado
    descricao*, descricaoId*: string
    descricaoConhecida*: bool
    soAdminsEditam*: bool        ## "isLocked": só admins editam nome, descrição, foto e temporárias
    soAdminsEnviam*: bool        ## "isAnnounce"
    temporariaSeg*: int64        ## 0 = desativadas
    memberRulesKnown*: bool      ## the two below came from the server
    onlyAdminsAdd*, joinNeedsApproval*: bool

  GrupoPerfilUI* = object
    id*, nome*, descricao*: string
    descricaoCarregada*: bool    ## false = a descrição real ainda não veio do servidor (não editar por cima)
    participantes*: seq[ParticipanteGrupoUI]
    permissoes*: PermissoesGrupoUI
    # flags de estado (vêm do servidor; a tela só as lê)
    usuarioAtualEhAdmin*: bool
    podeEditarDadosGrupo*: bool
    podeAdicionarMembros*: bool
    podeEnviarMensagens*: bool
    participa*: bool             ## ainda faz parte do grupo (senão não há "Sair do grupo")
    temporaria*: DuracaoTemporaria ## valor atual de "Mensagens temporárias" (dtNenhuma = desconhecido)
    # visibilidade calculada por atualizarVisibilidadePorPermissao (nunca escrever direto)
    mostrarEditarNome*, mostrarDescricao*, mostrarEditarDescricao*: bool
    mostrarCompartilhar*, mostrarAdicionarMembros*, mostrarSairGrupo*: bool
    mostrarPermissoes*: bool

  ItemTopoGrupo* = enum          ## topo da tela "Dados do grupo", na ordem da tela
    itgNome, itgEditarNome, itgSubtitulo, itgDescricao, itgEditarDescricao, itgStatus, itgCompartilhar,
    itgTemporarias, itgPermissoes, itgJoinRequests

  TipoLinhaMembro* = enum        ## lista "X membros"
    tlmAdicionarMembros, tlmMembro, tlmEtiquetaVoce

  LinhaMembro* = object
    tipo*: TipoLinhaMembro
    indice*: int                 ## posição em participantes (tlmMembro / tlmEtiquetaVoce); -1 nos demais

  ItemRodapeGrupo* = enum
    irgSairGrupo

  TipoLinhaDadosGrupo* = enum    ## partes da lista única de "Dados do grupo"
    ldgTopo, ldgTituloMembros, ldgMembro, ldgRodape

  LinhaDadosGrupo* = object      ## uma linha da tela, na ordem de cima para baixo (setas)
    case tipo*: TipoLinhaDadosGrupo
    of ldgTopo: topo*: ItemTopoGrupo
    of ldgTituloMembros: discard
    of ldgMembro: membro*: LinhaMembro
    of ldgRodape: rodape*: ItemRodapeGrupo

  AcaoMembro* = enum             ## menu de Enter sobre um membro (ordem do WhatsApp)
    ambNenhuma
    ambConversar, ambLigar, ambVideo, ambDados, ambAdicionarContato
    ambTornarAdmin, ambRemoverAdmin, ambRemoverDoGrupo

  DuracaoTemporaria* = enum      ## Mensagens temporárias
    dtNenhuma, dtDesativadas, dt24Horas, dt7Dias, dt90Dias

# ---------------------------------------------------------------------------------------------
# Contrato de visibilidade: único ponto que decide o que aparece a partir das flags
# ---------------------------------------------------------------------------------------------

proc atualizarVisibilidadePorPermissao*(ui: var GrupoPerfilUI) =
  ## Calcula o que aparece. Item oculto não é criado na tela: não ocupa espaço nem entra no Tab.
  ui.mostrarEditarNome = ui.podeEditarDadosGrupo
  ui.mostrarEditarDescricao = ui.podeEditarDadosGrupo
  ui.mostrarDescricao = ui.descricao.strip().len > 0
  ui.mostrarCompartilhar = ui.usuarioAtualEhAdmin and ui.participa   # link de convite: só admin (como no WhatsApp)
  ui.mostrarAdicionarMembros = ui.podeAdicionarMembros
  ui.mostrarSairGrupo = ui.participa
  ui.mostrarPermissoes = ui.usuarioAtualEhAdmin and ui.participa

proc ordenarParticipantes*(ps: var seq[ParticipanteGrupoUI], adminsPrimeiro = true) =
  ## Como no WhatsApp: você primeiro, depois os admins, depois os salvos na agenda e por fim os não salvos.
  ## Dentro de cada faixa: salvos por nome (A-Z) antes dos não salvos, que vão por número (sem número, no fim,
  ## pelo nome público). Admins seguem a mesma regra entre si. `adminsPrimeiro = false` (subtítulo do cabeçalho):
  ## admins entram junto com os demais.
  proc faixa(p: ParticipanteGrupoUI): int =
    if p.ehVoce: 0
    elif p.ehAdmin and adminsPrimeiro: 1
    elif p.nomeSalvo.len > 0: 2
    else: 3
  ps.sort(proc (a, b: ParticipanteGrupoUI): int =
    result = cmp(faixa(a), faixa(b))
    if result != 0: return
    let sa = a.nomeSalvo.len > 0
    let sb = b.nomeSalvo.len > 0
    if sa != sb: return (if sa: -1 else: 1)
    if sa: return cmpIgnoreCase(a.nomeSalvo, b.nomeSalvo)
    let na = a.numero.len > 0
    let nb = b.numero.len > 0
    if na != nb: return (if na: -1 else: 1)
    result = if na: cmp(a.numero, b.numero) else: cmpIgnoreCase(a.nomePush, b.nomePush))

proc duracaoDeSegundos*(seg: int64): DuracaoTemporaria =
  case seg
  of 0: dtDesativadas
  of 86400: dt24Horas
  of 604800: dt7Dias
  of 7776000: dt90Dias
  else: dtNenhuma

proc segundosDaDuracao*(d: DuracaoTemporaria): int64 =
  ## Tempos do WhatsApp; dtNenhuma = -1 (nada escolhido).
  case d
  of dtDesativadas: 0
  of dt24Horas: 86400
  of dt7Dias: 604800
  of dt90Dias: 7776000
  of dtNenhuma: -1

proc parsearMetaGrupo*(s: string): MetaGrupoUI =
  ## conhecido(1/0) SEP descrição SEP id SEP só admins editam SEP só admins enviam SEP temporárias SEP desc. conhecida.
  ## `sep` é o SEP_CAMPO do wppapi ('\x1f'), repetido aqui para o módulo não depender da rede.
  let f = s.split('\x1f')
  if f.len < 7 or f[0] != "1": return
  result.conhecida = true
  result.descricao = f[1]
  result.descricaoId = f[2]
  result.soAdminsEditam = f[3] == "1"
  result.soAdminsEnviam = f[4] == "1"
  try: result.temporariaSeg = parseBiggestInt(f[5])
  except ValueError: discard
  result.descricaoConhecida = f[6] == "1"
  if f.len >= 10 and f[7] == "1":
    result.memberRulesKnown = true
    result.onlyAdminsAdd = f[8] == "1"
    result.joinNeedsApproval = f[9] == "1"

proc permissoesDaMeta*(m: MetaGrupoUI): PermissoesGrupoUI =
  ## O que o servidor informa. Sem "adicionar membros" e "aprovar novos", vale o padrão do WhatsApp (todos
  ## adicionam, sem aprovação), marcado como não conhecido.
  PermissoesGrupoUI(membrosEditamConfig: not m.soAdminsEditam, membrosEnviamMensagens: not m.soAdminsEnviam,
                    membrosAdicionam: not m.onlyAdminsAdd, aprovarNovos: m.joinNeedsApproval,
                    conhecidas: m.conhecida, extrasConhecidas: m.memberRulesKnown)

proc mudancasPermissoes*(antes, depois: PermissoesGrupoUI): seq[tuple[ajuste: AjustePermissao, ligar: bool]] =
  ## Só o que o usuário mudou na janela (nada é reenviado por cima do que não se conhece).
  if antes.membrosEnviamMensagens != depois.membrosEnviamMensagens:
    result.add (apSoAdminsEnviam, not depois.membrosEnviamMensagens)
  if antes.membrosEditamConfig != depois.membrosEditamConfig:
    result.add (apSoAdminsEditam, not depois.membrosEditamConfig)
  if antes.membrosAdicionam != depois.membrosAdicionam:
    result.add (apSoAdminsAdicionam, not depois.membrosAdicionam)
  if antes.aprovarNovos != depois.aprovarNovos:
    result.add (apAprovarNovos, depois.aprovarNovos)

proc novoGrupoPerfilUI*(id, nome, descricao: string, participantes: seq[ParticipanteGrupoUI],
                        souAdmin, podeAdicionar, podeEnviar, participa: bool,
                        descricaoCarregada = false, permissoes = PermissoesGrupoUI(),
                        soAdminsEditam = true, temporaria = dtNenhuma): GrupoPerfilUI =
  ## Monta o ViewModel já ordenado e com a visibilidade calculada. Editar dados do grupo: admin sempre; membro
  ## só quando o grupo não está restrito (isLocked = false). Sem a informação do servidor, `soAdminsEditam`
  ## fica true (o caso mais restritivo). `permissoes` é a configuração do grupo (não o que você pode fazer).
  result = GrupoPerfilUI(id: id, nome: nome, descricao: descricao, descricaoCarregada: descricaoCarregada,
                         participantes: participantes,
                         usuarioAtualEhAdmin: souAdmin,
                         podeEditarDadosGrupo: participa and (souAdmin or not soAdminsEditam),
                         podeAdicionarMembros: podeAdicionar, podeEnviarMensagens: podeEnviar,
                         participa: participa, permissoes: permissoes, temporaria: temporaria)
  ordenarParticipantes(result.participantes)
  atualizarVisibilidadePorPermissao(result)

proc grupoPerfilDaMeta*(id, nome: string, participantes: seq[ParticipanteGrupoUI], meta: MetaGrupoUI,
                        souAdmin, podeAdicionar, podeEnviar, participa: bool,
                        soAdminsEnviamConhecido = false): GrupoPerfilUI =
  ## ViewModel a partir do que o servidor informou (meta). Sem meta, o mais restritivo e sem descrição.
  ## `soAdminsEnviamConhecido`: a tela já sabe (por outro caminho, ex. comunidade) que só admins enviam.
  var perm = permissoesDaMeta(meta)
  if not meta.conhecida and soAdminsEnviamConhecido:
    perm.membrosEnviamMensagens = false
    perm.conhecidas = true
  novoGrupoPerfilUI(id, nome, meta.descricao, participantes, souAdmin, podeAdicionar, podeEnviar, participa,
                    descricaoCarregada = meta.descricaoConhecida, permissoes = perm,
                    soAdminsEditam = not meta.conhecida or meta.soAdminsEditam,
                    temporaria = (if meta.conhecida: duracaoDeSegundos(meta.temporariaSeg) else: dtNenhuma))

# ---------------------------------------------------------------------------------------------
# Itens de cada parte da tela
# ---------------------------------------------------------------------------------------------

proc itensTopoGrupo*(ui: GrupoPerfilUI): seq[ItemTopoGrupo] =
  result.add itgNome
  if ui.mostrarEditarNome: result.add itgEditarNome
  result.add itgSubtitulo
  if ui.mostrarDescricao: result.add itgDescricao
  if ui.mostrarEditarDescricao: result.add itgEditarDescricao
  result.add itgStatus
  if ui.mostrarCompartilhar: result.add itgCompartilhar
  if ui.participa: result.add itgTemporarias
  if ui.mostrarPermissoes: result.add [itgPermissoes, itgJoinRequests]

proc linhasMembros*(ui: GrupoPerfilUI): seq[LinhaMembro] =
  ## "Adicionar membros" (se pode), depois "Você" e a linha da etiqueta logo abaixo, depois os demais.
  if ui.mostrarAdicionarMembros: result.add LinhaMembro(tipo: tlmAdicionarMembros, indice: -1)
  for i, p in ui.participantes:
    result.add LinhaMembro(tipo: tlmMembro, indice: i)
    if p.ehVoce: result.add LinhaMembro(tipo: tlmEtiquetaVoce, indice: i)

proc itensRodapeGrupo*(ui: GrupoPerfilUI): seq[ItemRodapeGrupo] =
  if ui.mostrarSairGrupo: result.add irgSairGrupo

proc linhasDadosGrupo*(ui: GrupoPerfilUI): seq[LinhaDadosGrupo] =
  ## A tela inteira numa lista só, percorrida com as setas: topo, título "X membros", membros e rodapé.
  for it in itensTopoGrupo(ui): result.add LinhaDadosGrupo(tipo: ldgTopo, topo: it)
  result.add LinhaDadosGrupo(tipo: ldgTituloMembros)
  for l in linhasMembros(ui): result.add LinhaDadosGrupo(tipo: ldgMembro, membro: l)
  for it in itensRodapeGrupo(ui): result.add LinhaDadosGrupo(tipo: ldgRodape, rodape: it)

type SecaoDadosGrupo* = enum     ## partes da tela: campos, lista de membros e botões
  sdgGrupo, sdgMembros, sdgOpcoes

proc secaoDaLinha*(l: LinhaDadosGrupo): SecaoDadosGrupo =
  ## Grupo: só o que se lê (nome, descrição), em campos. Membros: a lista. Opções: tudo o que é ação.
  case l.tipo
  of ldgTopo: (if l.topo in {itgNome, itgSubtitulo, itgDescricao}: sdgGrupo else: sdgOpcoes)
  of ldgTituloMembros: sdgMembros
  of ldgMembro: (if l.membro.tipo == tlmAdicionarMembros: sdgOpcoes else: sdgMembros)
  of ldgRodape: sdgOpcoes

proc linhaNaTela*(l: LinhaDadosGrupo): bool =
  ## Falso para o que repete o título da lista de membros ("23 membros") e para o que ainda não faz nada: Status
  ## e etiqueta de membro. Ao implementar um deles, tirar daqui.
  case l.tipo
  of ldgTopo: l.topo notin {itgSubtitulo, itgStatus}
  of ldgTituloMembros: false
  of ldgMembro: l.membro.tipo != tlmEtiquetaVoce
  of ldgRodape: true

proc acoesMembro*(ui: GrupoPerfilUI, p: ParticipanteGrupoUI): seq[AcaoMembro] =
  ## Menu do membro (nunca para "Você"). Ações de admin só para quem é admin.
  if p.ehVoce: return
  result = @[ambConversar, ambLigar, ambVideo, ambDados]
  if p.nomeSalvo.len == 0: result.add ambAdicionarContato
  if ui.usuarioAtualEhAdmin:
    result.add (if p.ehAdmin: ambRemoverAdmin else: ambTornarAdmin)
    result.add ambRemoverDoGrupo

# ---------------------------------------------------------------------------------------------
# Textos (o leitor de tela lê exatamente isto)
# ---------------------------------------------------------------------------------------------

proc nomeDoMembro*(p: ParticipanteGrupoUI): string =
  ## "Você"; nome salvo; ou, para quem não está salvo, como o remetente no grupo: "~NomePúblico", ou só
  ## o número quando não há perfil (contact_display.nim). Os dígitos de um @lid não são telefone: nunca aparecem.
  if p.ehVoce: return t("Você", "You", "Tú")
  let ehLid = p.jid.endsWith("@lid")
  let push = if ehNumeroOculto(p.nomePush): "" else: p.nomePush
  let fone = if p.numeroFormatado.len > 0: p.numeroFormatado elif ehLid: "" else: p.numero
  result = nomeParaMostrar(identidade(p.nomeSalvo, push, fone))
  if result.len == 0: result = if ehLid: t("Contato", "Contact", "Contacto") else: p.numero

proc textoMembro*(p: ParticipanteGrupoUI, comunidade = false): string =
  result = nomeDoMembro(p)
  if p.etiqueta.len > 0: result.add ", " & p.etiqueta
  if p.ehAdmin and comunidade: result.add t(", Admin da comunidade", ", Community admin", ", Admin de la comunidad")
  elif p.ehAdmin: result.add t(", Admin do grupo", ", Group admin", ", Admin del grupo")

proc textoEtiquetaVoce*(p: ParticipanteGrupoUI): string =
  if p.etiqueta.len > 0: t("Etiqueta de membro: ", "Member label: ", "Etiqueta de miembro: ") & p.etiqueta &
    t(". Editar ou remover", ". Edit or remove", ". Editar o quitar")
  else: t("Adicionar etiqueta de membro", "Add member label", "Añadir etiqueta de miembro")

proc textoContagemMembros*(n: int): string =
  if n == 1: t("1 membro", "1 member", "1 miembro") else: $n & t(" membros", " members", " miembros")

proc textoTemporaria*(d: DuracaoTemporaria): string =
  case d
  of dtDesativadas: t("desativadas", "off", "desactivados")
  of dt24Horas: t("24 horas", "24 hours", "24 horas")
  of dt7Dias: t("7 dias", "7 days", "7 días")
  of dt90Dias: t("90 dias", "90 days", "90 días")
  of dtNenhuma: ""

proc textoBotaoDados*(titulo: string, membros: int, status: string): string =
  ## Botão com o nome, no alto da conversa: "Família, 23 membros (3 online)" ou "Ana (online)".
  ## `membros` 0 = conversa particular, ou grupo cujos membros ainda não chegaram.
  result = titulo
  if membros > 0: result.add ", " & textoContagemMembros(membros)
  if status.len > 0: result.add " (" & status & ")"

proc subtituloCabecalhoGrupo*(nomes: seq[string], limite = LIMITE_SUBTITULO_CABECALHO,
                              maxNomes = LIMITE_NOMES_CABECALHO): string =
  ## "João, Maria, +55 93 99123-4567, Você" — no máximo `maxNomes` nomes, cortado com reticências quando passa
  ## do limite (em caracteres, não em bytes: acento e emoji nunca ficam partidos).
  var usados = 0
  for n in nomes:
    if n.len == 0: continue
    if usados >= maxNomes: return result & "..."
    inc usados
    let prox = if result.len == 0: n else: result & ", " & n
    if prox.runeLen > limite:
      return (if result.len == 0: n.runeSubStr(0, limite) else: result) & "..."
    result = prox

# ---------------------------------------------------------------------------------------------
# Regras de uso (a execução está em group_actions.nim)
# ---------------------------------------------------------------------------------------------

proc podeEditarDescricaoAgora*(ui: GrupoPerfilUI): bool =
  ## Só edita sobre a descrição real: sem ela carregada, salvar apagaria a que já existe no grupo.
  if not ui.descricaoCarregada:
    falar(t("A descrição do grupo ainda não foi carregada. Tente de novo em instantes.",
      "The group description hasn't loaded yet. Try again in a moment.",
      "La descripción del grupo aún no se cargó. Inténtalo de nuevo en un momento."))
  ui.descricaoCarregada

# ---------------------------------------------------------------------------------------------
# Novo grupo e nova comunidade (a tela está em ui/new_group.nim; o envio, em group_actions.nim)
# ---------------------------------------------------------------------------------------------

const
  LIMITE_MEMBROS_NOVO_GRUPO* = 1023  ## WhatsApp: até 1024 pessoas no grupo, contando você
  LIMITE_NOME_COMUNIDADE* = 100
  LIMITE_DESCRICAO_COMUNIDADE* = 2048

proc textoSelecionados*(n: int): string =
  if n == 0: t("Nenhum selecionado", "None selected", "Ninguno seleccionado")
  elif n == 1: t("1 selecionado", "1 selected", "1 seleccionado")
  else: $n & t(" selecionados", " selected", " seleccionados")

proc erroMembrosNovoGrupo*(n: int): string =
  ## "" = pode seguir. Como no WhatsApp: pelo menos 1 contato e no máximo o limite do grupo.
  if n <= 0: t("Selecione pelo menos 1 contato.", "Select at least 1 contact.", "Selecciona al menos 1 contacto.")
  elif n > LIMITE_MEMBROS_NOVO_GRUPO:
    t("Um grupo pode ter até ", "A group can have up to ", "Un grupo puede tener hasta ") &
      $LIMITE_MEMBROS_NOVO_GRUPO &
      t(" membros além de você.", " members besides you.", " miembros además de ti.")
  else: ""

proc erroNomeNovo*(nome, aviso: string): string =
  ## Nome obrigatório. `aviso` já vem na frase inteira, no idioma da interface.
  if nome.strip().len == 0: aviso else: ""

proc podeEntrarNaComunidade*(grupoFlags, comTipo: string): bool =
  ## Grupos que podem ser incluídos numa comunidade nova: sou admin ("1") e o grupo ainda não está em
  ## nenhuma comunidade (nem é o grupo de avisos de uma).
  grupoFlags == "1" and comTipo.len == 0
