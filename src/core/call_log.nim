## LiteZapp — registro das ligações (guia Ligações): o que se guarda de cada uma e como a linha é lida.
##
## As ligações chegam de dois lugares, com o mesmo id: da janela da ligação (as feitas e recebidas aqui) e do
## celular (evento "calllog" da DLL). Quem junta as duas versões é o banco (gravarLigacoesBanco).
import std/[strutils, times]
import calls, whatsapp_links, i18n

type
  ResultadoLigacao* = enum
    ## Gravado como número e em ordem: ao juntar duas versões da mesma ligação vale a menor. Só acrescente no fim.
    rlAtendida, rlOutroAparelho, rlRecusada, rlCancelada, rlNaoAtendida, rlPerdida, rlFalhou,
    rlSemFim   ## em grupo, o celular não gravou como terminou

  RegistroLigacao* = object
    id*: string
    peer*: string           ## a outra pessoa (ligação de duas pessoas)
    grupoId*: string        ## grupo do WhatsApp; vazio na ligação em grupo feita só com contatos
    criador*: string        ## quem ligou, quando não foi você
    pessoas*: seq[string]   ## quem participou, sem você
    t*: int64
    duracaoSeg*: int
    feita*, video*, grupo*: bool
    resultado*: ResultadoLigacao
    daqui*: bool            ## ligação vista pela janela do LiteZapp (falso: veio do celular)
    link*: string           ## link de chamada criado aqui (https://call.whatsapp.com/...); vazio nas ligações
    aprovacao*: bool        ## link: quem entra espera na sala de espera até ser aprovado

const
  CAMPOS = 14
  CAMPOS_ANTIGOS = 12       ## antes do link de chamada
  PREFIXO_ID_LINK* = "link_" ## id do registro de um link: "link_" & token (o token é único no WhatsApp)

proc codificar*(r: RegistroLigacao): string =
  proc bit(b: bool): string = (if b: "1" else: "0")
  [r.id, r.peer, r.grupoId, r.criador, r.pessoas.join(","), $r.t, $r.duracaoSeg, bit(r.feita), bit(r.video),
   bit(r.grupo), $ord(r.resultado), bit(r.daqui), r.link, bit(r.aprovacao)].join($SEP_CH)

proc decodificar*(s: string, r: var RegistroLigacao): bool =
  let f = s.split(SEP_CH)
  if f.len notin [CAMPOS, CAMPOS_ANTIGOS] or f[0].len == 0: return false
  try:
    let res = parseInt(f[10])
    if res notin ord(low(ResultadoLigacao)) .. ord(high(ResultadoLigacao)): return false
    r = RegistroLigacao(id: f[0], peer: f[1], grupoId: f[2], criador: f[3],
                        pessoas: (if f[4].len > 0: f[4].split(',') else: @[]), t: parseBiggestInt(f[5]),
                        duracaoSeg: parseInt(f[6]), feita: f[7] == "1", video: f[8] == "1", grupo: f[9] == "1",
                        resultado: ResultadoLigacao(res), daqui: f[11] == "1")
    if f.len == CAMPOS:
      r.link = if f[12].len > 0: linkOficial(f[12]) else: ""   # o de ".../audio/" guardado antes vira o oficial
      r.aprovacao = f[13] == "1"
    result = true
  except ValueError: discard

proc registroDoCelular*(n: EventoNeonizeCh, r: var RegistroLigacao): bool =
  ## Evento "calllog": "início,duração,recebida,resultado,grupo,criador;pessoa;pessoa...".
  if n.nome != "calllog": return false
  let partes = n.detalhe.split(';')
  let f = partes[0].split(',')
  if f.len != 6: return false
  r = RegistroLigacao(id: n.id, peer: n.peer, video: n.video, feita: f[2] != "1", grupoId: f[4], criador: f[5],
                      pessoas: partes[1 .. ^1])
  try:
    r.t = parseBiggestInt(f[0])
    r.duracaoSeg = max(parseInt(f[1]), 0)
  except ValueError: return false
  r.resultado = case f[3]
    of "CONNECTED": rlAtendida
    of "ACCEPTEDELSEWHERE": rlOutroAparelho
    of "REJECTED": rlRecusada
    of "CANCELLED": (if r.feita: rlCancelada else: rlPerdida)
    of "MISSED", "UNAVAILABLE", "ABANDONED": (if r.feita: rlNaoAtendida else: rlPerdida)
    of "ONGOING", "INVALID": rlSemFim
    else: rlFalhou
  r.grupo = r.grupoId.len > 0 or r.pessoas.len > 1
  true

proc resultadoLocal*(direcao: Direcao, conectou, porMim: bool, motivo: string): ResultadoLigacao =
  ## Fim visto pela janela. `motivo`: resultado do evento de fim (ver resultadoDoMotivo), vazio se não informado.
  if conectou: rlAtendida
  elif motivo == "accepted_elsewhere": rlOutroAparelho
  elif motivo == "failed": rlFalhou
  elif motivo == "rejected": rlRecusada
  elif porMim: (if direcao == dirSaida: rlCancelada else: rlRecusada)
  elif direcao == dirSaida: rlNaoAtendida
  else: rlPerdida

proc textoQuando*(t: int64, agora: DateTime): string =
  ## "hoje às 14:30", "ontem às 14:30", "há 3 dias às 14:30" e, de uma semana em diante, "08/12/2026 às 14:30".
  proc dia(d: DateTime): DateTime = dateTime(d.year, d.month, d.monthday, zone = utc())
  let d = t.fromUnix.local
  let dias = (dia(agora) - dia(d)).inDays
  (case dias
   of 0: i18n.t("hoje", "today", "hoy")
   of 1: i18n.t("ontem", "yesterday", "ayer")
   of 2 .. 6: i18n.t("há " & $dias & " dias", $dias & " days ago", "hace " & $dias & " días")
   else: shortDate(d)) & i18n.t(" às ", " at ", " a las ") & d.format("HH:mm")

proc textoTipo(video: bool): string = (if video: t("Vídeo", "Video", "Video") else: t("Voz", "Voice", "Voz"))

proc textoStatus*(r: RegistroLigacao): string =
  if r.feita: t("Efetuada", "Outgoing", "Realizada")
  elif r.resultado == rlPerdida: t("Perdida", "Missed", "Perdida")
  else: t("Recebida", "Incoming", "Recibida")

proc textoLinhaAtiva*(nomes: openArray[string], video: bool): string =
  ## Linha da ligação em grupo em andamento. `nomes`: quem está conectado.
  result = t("[Ativa • ", "[Active • ", "[Activa • ") & $nomes.len & t(" na chamada]", " in the call]", " en la llamada]")
  if nomes.len > 0: result.add " " & resumirNomes(nomes)
  result.add " — " & textoTipo(video)

proc textoRegistro*(r: RegistroLigacao, nome: string, agora: DateTime): string =
  ## "João, Paulo e +2 — Voz • Recebida • 17:30"; em outro dia, "ontem às 17:30", "há 3 dias às 17:30"...
  let quando = textoQuando(r.t, agora)
  let hoje = t("hoje às ", "today at ", "hoy a las ")
  nome & " — " & textoTipo(r.video) & " • " & textoStatus(r) & " • " &
    (if quando.startsWith(hoje): quando[hoje.len .. ^1] else: quando)

# ---------------------------------------------------------------------------------------------
# Link de chamada (aba Ligações: "Criar link de chamada")
# ---------------------------------------------------------------------------------------------
proc ehLink*(r: RegistroLigacao): bool = r.link.len > 0

proc registroDoLink*(url: string, video, aprovacao: bool, t: int64): RegistroLigacao =
  ## O registro guardado assim que o link é criado, com a URL oficial. "" no id se não for link de chamada.
  let wa = lerLinkWhatsApp(url)
  if wa.tipo != lwChamada: return
  RegistroLigacao(id: PREFIXO_ID_LINK & wa.codigo, t: t, feita: true, video: video, grupo: true,
                  resultado: rlAtendida, daqui: true, link: wa.url, aprovacao: aprovacao)

proc textoLinhaLink*(r: RegistroLigacao, agora: DateTime): string =
  ## "Link de chamada (Voz) — hoje às 14:30".
  t("Link de chamada (", "Call link (", "Enlace de llamada (") & textoTipo(r.video) & ") — " & textoQuando(r.t, agora)

proc alvoParaLigarDeNovo*(r: RegistroLigacao): string =
  ## O grupo do WhatsApp ou, na ligação em grupo feita só com contatos, as mesmas pessoas ("a,b,c").
  if r.grupoId.len > 0: r.grupoId
  elif r.grupo and r.pessoas.len > 1: r.pessoas.join(",")
  elif r.peer.len > 0: r.peer
  elif r.pessoas.len > 0: r.pessoas[0]
  else: ""

# ---------------------------------------------------------------------------------------------
# Detalhes da ligação (call_details.nim): o que a tela mostra, sem depender dela
# ---------------------------------------------------------------------------------------------
type
  AcaoLigacao* = enum alNenhuma, alEntrar, alLigarNovamente, alVoz, alVideo

  DetalheLigacao* = object
    titulo*: string
    acoes*: seq[AcaoLigacao]   ## botões do topo; o primeiro recebe o foco
    resumo*: string            ## situação da ligação em grupo (vazio na de duas pessoas)
    nomeLista*: string         ## rótulo da lista, lido pelo leitor de tela ao entrar nela
    linhas*: seq[string]
    informacoes*: bool         ## as linhas são informações da ligação (campo só de leitura), não pessoas (lista)

proc rotulo*(a: AcaoLigacao): string =
  case a
  of alNenhuma: ""
  of alEntrar: t("Entrar na chamada", "Join call", "Entrar en la llamada")
  of alLigarNovamente: t("Ligar novamente", "Call again", "Llamar de nuevo")
  of alVoz: t("Ligar (Voz)", "Call (Voice)", "Llamar (Voz)")
  of alVideo: t("Chamada de Vídeo", "Video call", "Videollamada")

proc contarPessoas(n: int): string = $n & (if n == 1: t(" pessoa", " person", " persona") else: t(" pessoas", " people", " personas"))

proc detalheAtiva*(nomes: seq[string]): DetalheLigacao =
  ## `nomes`: quem está conectado agora.
  DetalheLigacao(titulo: t("Ligação em grupo", "Group call", "Llamada en grupo"), acoes: @[alEntrar],
                 resumo: t("Ligação em andamento • ", "Call in progress • ", "Llamada en curso • ") &
                         contarPessoas(nomes.len) & t(" na chamada", " in the call", " en la llamada"),
                 nomeLista: t("Pessoas na chamada", "People in the call", "Personas en la llamada"),
                 linhas: (if nomes.len > 0: nomes else: @[t("Aguardando a lista de participantes.", "Waiting for the list of participants.", "Esperando la lista de participantes.")]))

proc detalheEncerrada*(r: RegistroLigacao, titulo: string, nomes: seq[string], agora: DateTime): DetalheLigacao =
  ## `nomes`: quem participou ou foi convidado.
  result = DetalheLigacao(titulo: titulo, acoes: @[alLigarNovamente], linhas: nomes,
                          nomeLista: t("Pessoas convidadas", "People invited", "Personas invitadas"),
                          resumo: t("Chamada encerrada • ", "Call ended • ", "Llamada finalizada • ") & textoQuando(r.t, agora))
  if nomes.len > 0:
    result.resumo.add " • " & contarPessoas(nomes.len) & (if nomes.len == 1: t(" convidada", " invited", " invitada")
                                                               else: t(" convidadas", " invited", " invitadas"))
  else: result.linhas = @[t("O WhatsApp não informou os participantes.", "WhatsApp did not provide the participants.", "WhatsApp no informó los participantes.")]

proc detalheIndividual*(r: RegistroLigacao, nome, numero: string, agora: DateTime): DetalheLigacao =
  result = DetalheLigacao(titulo: t("Ligação com ", "Call with ", "Llamada con ") & nome, acoes: @[alVoz, alVideo],
                          nomeLista: t("Informações da ligação", "Call information", "Información de la llamada"),
                          informacoes: true, linhas: @[t("Contato: ", "Contact: ", "Contacto: ") & nome])
  if numero.len > 0 and numero != nome: result.linhas.add t("Número: ", "Number: ", "Número: ") & numero
  result.linhas.add t("Tipo: ", "Type: ", "Tipo: ") & textoTipo(r.video)
  let situacao = case r.resultado
    of rlOutroAparelho: t("Atendida em outro aparelho", "Answered on another device", "Contestada en otro dispositivo")
    of rlRecusada: (if r.feita: t("Recusada por ", "Declined by ", "Rechazada por ") & nome else: t("Recusada por você", "Declined by you", "Rechazada por ti"))
    of rlCancelada: t("Cancelada por você", "Cancelled by you", "Cancelada por ti")
    of rlNaoAtendida: t("Não atendida", "Not answered", "No contestada")
    of rlFalhou: t("Não completada", "Not completed", "No completada")
    of rlAtendida, rlPerdida, rlSemFim: textoStatus(r)
  result.linhas.add situacao & " " & textoQuando(r.t, agora)
  if r.duracaoSeg > 0: result.linhas.add t("Duração: ", "Duration: ", "Duración: ") & duracaoPorExtenso(r.duracaoSeg)

# ---------------------------------------------------------------------------------------------
# Remover do registro (aba Ligações): só neste computador. O WhatsApp não deixa um aparelho conectado apagar o
# registro do celular; a ligação apagada fica anotada e não volta na sincronização.
# ---------------------------------------------------------------------------------------------
const TODAS_LIGACOES* = "*"   ## no lugar dos ids: "Limpar registro de ligações"

proc perguntaRemover*(r: RegistroLigacao): string =
  if ehLink(r): t("Remover este link?", "Remove this link?", "¿Quitar este enlace?")
  else:
    t("Remover esta ligação do LiteZapp? No celular ela continua.", "Remove this call from LiteZapp? It stays on the phone.",
      "¿Quitar esta llamada de LiteZapp? En el teléfono sigue.")

proc perguntaLimpar*(): string =
  t("Limpar todo o registro de ligações do LiteZapp? No celular ele continua.",
    "Clear the whole call history in LiteZapp? It stays on the phone.",
    "¿Vaciar todo el registro de llamadas de LiteZapp? En el teléfono sigue.")

proc textoRemovida*(ids: openArray[string]): string =
  if ids.len == 1 and ids[0] == TODAS_LIGACOES:
    t("Registro de ligações limpo.", "Call history cleared.", "Registro de llamadas vaciado.")
  elif ids.len == 1 and ids[0].startsWith(PREFIXO_ID_LINK): t("Link removido.", "Link removed.", "Enlace quitado.")
  else: t("Ligação removida.", "Call removed.", "Llamada quitada.")
