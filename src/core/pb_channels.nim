## Channels (newsletters). Formats of Neonize.proto: GetSubscribedNewslettersReturnFunction (Newsletter = 1,
## Error = 2), CreateNewsLetterReturnFunction (NewsletterMetadata = 1, Error = 2) and
## GetNewsletterMessageUpdateReturnFunction (NewsletterMessage = 1, Error = 2).

import pb_jid, pb_message, pb_wire

# Canais (newsletters). Formatos de Neonize.proto: GetSubscribedNewslettersReturnFunction (Newsletter = 1,
# Error = 2), CreateNewsLetterReturnFunction (NewsletterMetadata = 1, Error = 2) e
# GetNewsletterMessageUpdateReturnFunction (NewsletterMessage = 1, Error = 2).
type
  PbCanal* = object
    id*: string            ## 123@newsletter
    nome*, descricao*, convite*: string
    seguidores*: int64
    verificado*: bool
    silenciado*: bool      ## NewsletterViewerMetadata.Mute = ON
    papel*: int            ## 1 seguidor, 2 convidado, 3 admin, 4 dono (0 = não informado)
    suspenso*: bool        ## suspended by WhatsApp, everywhere or in this country
    removido*: bool        ## deleted by its owner: the server still lists it, with no name and no posts
  PbReacaoCanal* = tuple[emoji: string, quantos: int64]

  PbAtualizacaoCanal* = object
    serverId*: int64
    visualizacoes*: int64
    reacoes*: seq[PbReacaoCanal]
    msg*: PbE2EMessage
    temMsg*: bool
    time*: int64           ## unix seconds (0 = not informed)

proc textoDoCanal(buf: string): string =
  ## NewsletterText: Text = 1.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: result = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)

proc decodificarMetaCanal(buf: string, c: var PbCanal) =
  ## NewsletterThreadMetadata: InviteCode = 2, Name = 3, Description = 4, SubscriberCount = 5, VerificationState = 6.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 2: (if wt == 2: c.convite = lerSlice(buf, pos) else: pularCampo(buf, pos, wt))
    of 3: (if wt == 2: c.nome = textoDoCanal(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt))
    of 4: (if wt == 2: c.descricao = textoDoCanal(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt))
    of 5: (if wt == 0: c.seguidores = int64(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt))
    of 6: (if wt == 0: c.verificado = lerVarint(buf, pos) == 1 else: pularCampo(buf, pos, wt))
    else: pularCampo(buf, pos, wt)

proc decodificarVisaoCanal(buf: string, c: var PbCanal) =
  ## NewsletterViewerMetadata: Mute = 1 (1 = ON), Role = 2.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1: (if wt == 0: c.silenciado = lerVarint(buf, pos) == 1 else: pularCampo(buf, pos, wt))
    of 2: (if wt == 0: c.papel = int(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt))
    else: pularCampo(buf, pos, wt)

proc decodeChannelState(buf: string, c: var PbCanal) =
  ## WrappedNewsletterState: Type = 1 (1 = ACTIVE, 2 = SUSPENDED, 3 = GEOSUSPENDED). The DLL sends 0 for the states it
  ## does not know, which are "deleted" and "non_existing".
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 0:
      let state = lerVarint(buf, pos)
      c.suspenso = state in [2'u64, 3'u64]
      c.removido = state notin [1'u64, 2'u64, 3'u64]
    else: pularCampo(buf, pos, wt)

proc decodificarCanal*(buf: string): PbCanal =
  ## NewsletterMetadata: ID = 1, State = 2, ThreadMeta = 3, ViewerMeta = 4.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1: (if wt == 2: result.id = jidParaString(decodificarJid(lerSlice(buf, pos))) else: pularCampo(buf, pos, wt))
    of 2: (if wt == 2: decodeChannelState(lerSlice(buf, pos), result) else: pularCampo(buf, pos, wt))
    of 3: (if wt == 2: decodificarMetaCanal(lerSlice(buf, pos), result) else: pularCampo(buf, pos, wt))
    of 4: (if wt == 2: decodificarVisaoCanal(lerSlice(buf, pos), result) else: pularCampo(buf, pos, wt))
    else: pularCampo(buf, pos, wt)

proc decodificarCanaisRet*(buf: string): tuple[canais: seq[PbCanal], erro: string] =
  ## GetSubscribedNewslettersReturnFunction.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1: (if wt == 2: result.canais.add decodificarCanal(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt))
    of 2: (if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt))
    else: pularCampo(buf, pos, wt)

proc decodificarCanalRet*(buf: string): tuple[canal: PbCanal, erro: string] =
  ## CreateNewsLetterReturnFunction (também a resposta de GetNewsletterInfo e GetNewsletterInfoWithInvite).
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1: (if wt == 2: result.canal = decodificarCanal(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt))
    of 2: (if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt))
    else: pularCampo(buf, pos, wt)

proc decodificarReacaoCanal(buf: string): PbReacaoCanal =
  ## Reaction: type = 1, count = 2.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1: (if wt == 2: result.emoji = lerSlice(buf, pos) else: pularCampo(buf, pos, wt))
    of 2: (if wt == 0: result.quantos = int64(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt))
    else: pularCampo(buf, pos, wt)

proc decodificarAtualizacaoCanal(buf: string): PbAtualizacaoCanal =
  ## NewsletterMessage: MessageServerID = 1, ViewsCount = 2, ReactionCounts = 3, Message = 4.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1: (if wt == 0: result.serverId = int64(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt))
    of 2: (if wt == 0: result.visualizacoes = int64(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt))
    of 3: (if wt == 2: result.reacoes.add decodificarReacaoCanal(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt))
    of 5: (if wt == 0: result.time = int64(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt))
    of 4:
      if wt == 2:
        result.msg = decodificarE2EMessage(lerSlice(buf, pos))
        result.temMsg = true
      else: pularCampo(buf, pos, wt)
    else: pularCampo(buf, pos, wt)

proc decodificarAtualizacoesCanalRet*(buf: string): tuple[itens: seq[PbAtualizacaoCanal], erro: string] =
  ## GetNewsletterMessageUpdateReturnFunction (também a resposta de GetNewsletterMessages).
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1: (if wt == 2: result.itens.add decodificarAtualizacaoCanal(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt))
    of 2: (if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt))
    else: pularCampo(buf, pos, wt)
