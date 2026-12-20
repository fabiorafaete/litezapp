## Group calls: the participant list, who joined or left, and administrator actions.

import std/[strutils, algorithm, unicode, tables]
import i18n, call_model, call_texts

# Chamada em grupo: lista "Participantes da ligação" (call_screen_window.nim; eventos group/pmute da DLL)
const
  TEMPO_MAX_CONVITE_SEG* = 60.0   ## convidado que não aparece na lista do servidor nesse tempo: "não atendeu"
  LIMITE_CHAMADA_GRUPO* = 32      ## pessoas numa chamada em grupo, contando você (connected-limit do servidor)

template ROTULO_PARTICIPANTES*: string =
  t("Participantes da ligação", "Call participants", "Participantes de la llamada")

template ROTULO_ADICIONAR_PARTICIPANTE*: string =
  t("Adicionar participante", "Add participant", "Añadir participante")

template ROTULO_ADICIONAR_A_LIGACAO*: string =
  t("Adicionar à ligação", "Add to the call", "Añadir a la llamada")

proc limiteDaChamada*(c: Chamada): int =
  ## O limite informado pelo servidor ou, antes de ele chegar, o padrão.
  if c.limite > 0: c.limite else: LIMITE_CHAMADA_GRUPO

proc vagasNaChamada*(participantes, outrosSemLista: int, limite = LIMITE_CHAMADA_GRUPO): int =
  ## Quantos ainda cabem: o limite menos você, quem já está na lista e, na 1:1 sem lista, a outra pessoa.
  max(0, limite - 1 - participantes - outrosSemLista)

type
  EstadoParticipante* = enum epLigando, epConectado,
    epReconectando   ## estava na chamada e a conexão dela caiu; o servidor ainda a mantém na lista

  ParticipanteChamada* = object
    id*, pn*: string          ## jid (lid) e telefone (pn), sem aparelho
    perfil*: string           ## nome que a pessoa definiu (perfil, ou o digitado por quem entra pelo navegador)
    convidado*: bool          ## entrou pelo navegador, sem conta do WhatsApp: sem conversa nem bloqueio
    estado*: EstadoParticipante
    mudo*: bool
    local*: bool              ## convidado por aqui e ainda não confirmado pela lista do servidor
    desde*: float             ## epochTime do convite (local)
    entrouEm*: float          ## epochTime em que conectou (ou voltou); 0 = já estava antes de haver lista
    maoLevantada*: bool       ## está com a mão levantada
    ordemMao*: int            ## ordem em que levantou (1 = primeiro); 0 = mão abaixada

  TipoMudanca* = enum
    mpEntrouLigando, mpEntrou, mpAtendeu, mpSaiu, mpRecusou, mpNaoAtendeu, mpReconectando, mpVoltou

  MudancaParticipante* = object
    tipo*: TipoMudanca
    p*: ParticipanteChamada
  ClasseEstado* = enum ceLigando, ceConectado, ceSaiu, ceRecusou, ceNaoAtendeu

proc classeEstado*(estado: string): ClasseEstado =
  ## Estados do servidor (meowcaller GroupCallParticipant.State) -> o que a lista mostra.
  let e = estado.toLowerAscii()
  if e == "connected": ceConectado
  elif "reject" in e or "declin" in e or "busy" in e: ceRecusou
  elif "timeout" in e or "miss" in e or "answer" in e: ceNaoAtendeu
  # "outgoing" -> "receipt" (tocando no aparelho) -> "invited": parou de tocar sem atender (logs de 13/12/2026).
  # Continua convidado no servidor: adicionar de novo faz tocar outra vez.
  elif e == "invited": ceNaoAtendeu
  elif "left" in e or "leave" in e or "terminat" in e or "end" in e or "removed" in e: ceSaiu
  else: ceLigando              # outgoing, ringing, invited, receipt...

proc chaveJid*(j: string): string =
  ## Forma única de um jid para comparar: sem aparelho (":n"), minúsculo e com "@c.us" como "@s.whatsapp.net".
  ## O convite sai com o número da agenda ("...@c.us") e a lista do servidor traz "...@s.whatsapp.net" ou o lid.
  let t = j.strip().toLowerAscii()
  if t.len == 0: return ""
  let arroba = t.rfind('@')
  var usuario = if arroba >= 0: t[0 ..< arroba] else: t
  var dominio = if arroba >= 0: t[arroba + 1 .. ^1] else: "s.whatsapp.net"
  let dois = usuario.find(':')
  if dois >= 0: usuario = usuario[0 ..< dois]
  if dominio == "c.us": dominio = "s.whatsapp.net"
  usuario & "@" & dominio

proc mesmoParticipante*(p: ParticipanteChamada, id, pn: string): bool =
  ## O convite local usa o telefone; a lista do servidor, o lid com o telefone ao lado.
  let (a, b) = (chaveJid(id), chaveJid(pn))
  let (pi, pp) = (chaveJid(p.id), chaveJid(p.pn))
  (a.len > 0 and (pi == a or pp == a)) or (b.len > 0 and (pi == b or pp == b))

proc acharParticipante*(v: seq[ParticipanteChamada], id: string; pn = ""): int =
  for i, p in v:
    if mesmoParticipante(p, id, pn): return i
  -1

proc marcarMao*(v: var seq[ParticipanteChamada], i: int, levantada: bool): bool =
  ## Levanta ou abaixa a mão de v[i]. Quem levanta vai para o fim da fila das mãos (ordem de chegada); quem
  ## abaixa sai dela e volta ao lugar de antes na lista. true = mudou.
  if i < 0 or i >= v.len or v[i].maoLevantada == levantada: return false
  v[i].maoLevantada = levantada
  if levantada:
    var maior = 0
    for p in v: maior = max(maior, p.ordemMao)
    v[i].ordemMao = maior + 1
  else: v[i].ordemMao = 0
  true

var
  perfisNaChamada: Table[string, string]   ## chaveJid -> nome que a pessoa definiu (informado pela DLL)
  aoNovoPerfil*: proc(chave, nome: string) {.nimcall.}   ## nome novo ou mudado: guardar no banco (call_screen_window)

proc lembrarPerfil*(id, pn, perfil: string) =
  ## Guarda o nome que a pessoa definiu (perfil, ou o digitado por quem entra pelo navegador): a aba Ligações e
  ## o registro mostram o nome depois que a chamada acaba, e também depois de reabrir o programa.
  let p = perfil.strip()
  if p.len == 0: return
  for j in [id, pn]:
    let k = chaveJid(j)
    if k.len == 0 or perfisNaChamada.getOrDefault(k) == p: continue
    perfisNaChamada[k] = p
    if aoNovoPerfil != nil: aoNovoPerfil(k, p)

proc carregarPerfis*(pares: openArray[(string, string)]) =
  ## Os nomes guardados no banco (abertura da aba Ligações); não volta a gravá-los.
  for (k, nome) in pares:
    if k.len > 0 and nome.len > 0 and not perfisNaChamada.hasKey(k): perfisNaChamada[k] = nome

proc perfilConhecido*(id, pn: string): string =
  for j in [id, pn]:
    if j.len > 0: result = perfisNaChamada.getOrDefault(chaveJid(j))
    if result.len > 0: return

proc ordemExibicao*(v: openArray[ParticipanteChamada]): seq[int] =
  ## Índices de `v` na ordem da lista: mãos levantadas no topo, por ordem de chegada; depois os demais, na
  ## ordem de sempre da chamada.
  var maos: seq[tuple[ordem, i: int]]
  for i, p in v:
    if p.maoLevantada: maos.add (p.ordemMao, i)
  maos.sort()
  for m in maos: result.add m.i
  for i, p in v:
    if not p.maoLevantada: result.add i

proc aplicarListaParticipantes*(v: var seq[ParticipanteChamada], texto: string,
                                souEu: proc(id, pn: string): bool, agora = 0.0): seq[MudancaParticipante] =
  ## Junta a lista da DLL ("jid,pn,estado,mão,nome,convidado;...") à da janela e devolve o que mudou (para falar).
  ## Mão, nome e convidado são opcionais (DLL antiga manda só os três primeiros).
  ## Convidados locais só saem pela lista depois de aparecerem nela (ou pelo tempo, na janela).
  var vistos: seq[int]
  for item in texto.split(';'):
    let f = item.split(',')
    if f.len < 3 or f[0].len == 0: continue
    let (id, pn, classe) = (f[0], f[1], classeEstado(f[2]))
    let mao = f.len >= 4 and f[3] == "1"
    let perfil = if f.len >= 5: f[4].strip() else: ""
    let convidado = f.len >= 6 and f[5] == "1"
    lembrarPerfil(id, pn, perfil)
    if souEu != nil and souEu(id, pn): continue
    let i = acharParticipante(v, id, pn)
    case classe
    of ceLigando, ceConectado:
      let est = if classe == ceConectado: epConectado else: epLigando
      if i < 0:
        let novo = ParticipanteChamada(id: id, pn: pn, perfil: perfil, convidado: convidado, estado: est,
                                       entrouEm: (if est == epConectado: agora else: 0.0))
        v.add novo
        vistos.add v.high
        if mao: discard marcarMao(v, v.high, true)
        result.add MudancaParticipante(tipo: (if est == epConectado: mpEntrou else: mpEntrouLigando), p: novo)
      else:
        vistos.add i
        discard marcarMao(v, i, mao)
        v[i].local = false
        v[i].id = id
        if pn.len > 0: v[i].pn = pn
        if perfil.len > 0: v[i].perfil = perfil
        if convidado: v[i].convidado = true
        if est == epConectado and v[i].estado == epLigando:
          v[i].estado = epConectado
          v[i].entrouEm = agora
          result.add MudancaParticipante(tipo: mpAtendeu, p: v[i])
        elif est == epConectado and v[i].estado == epReconectando:
          v[i].estado = epConectado
          v[i].entrouEm = agora
          result.add MudancaParticipante(tipo: mpVoltou, p: v[i])
        elif est == epLigando and v[i].estado == epConectado and not v[i].local:
          # Já estava na chamada e deixou de estar conectada sem sair da lista: a conexão dela caiu e o
          # aparelho dela está voltando (padrão do WhatsApp: "Reconectando...", não "Ligando...").
          v[i].estado = epReconectando
          result.add MudancaParticipante(tipo: mpReconectando, p: v[i])
    of ceSaiu, ceRecusou, ceNaoAtendeu:
      if i < 0: continue
      # Quem estava na chamada e sai volta a "invited" no servidor (log de 15/12/2026): saiu, não "não atendeu".
      let tipo = if classe == ceRecusou: mpRecusou
                 elif v[i].estado in {epConectado, epReconectando}: mpSaiu
                 else: mpNaoAtendeu
      result.add MudancaParticipante(tipo: tipo, p: v[i])
      v.delete(i)
      for k in 0 ..< vistos.len:
        if vistos[k] > i: dec vistos[k]
  # Quem sumiu da lista (e não é convite local ainda não confirmado) saiu ou não atendeu.
  var i = v.high
  while i >= 0:
    if i notin vistos and not v[i].local:
      result.add MudancaParticipante(tipo: (if v[i].estado in {epConectado, epReconectando}: mpSaiu else: mpNaoAtendeu),
                                     p: v[i])
      v.delete(i)
    dec i

type
  PresencaChamada* = object
    ## Quem já estava conectado na última lista do servidor, para só anunciar quem entrou depois.
    iniciada: bool
    presentes: seq[ParticipanteChamada]

proc comecarPresenca*(pr: var PresencaChamada, peer: string) =
  ## Ligação 1:1 que vira grupo: a outra pessoa já estava; qualquer outra entrou agora.
  if pr.iniciada: return
  pr = PresencaChamada(iniciada: true, presentes: @[ParticipanteChamada(id: peer, estado: epConectado)])

proc entrouAgora*(pr: PresencaChamada, p: ParticipanteChamada): bool =
  ## Falso na primeira lista: quem está nela já estava na chamada quando você entrou.
  pr.iniciada and acharParticipante(pr.presentes, p.id, p.pn) < 0

proc atualizarPresenca*(pr: var PresencaChamada, v: openArray[ParticipanteChamada]) =
  pr.iniciada = true
  pr.presentes.setLen(0)
  for p in v:
    if p.estado in {epConectado, epReconectando}: pr.presentes.add p

proc deveAnunciar*(pr: PresencaChamada, m: MudancaParticipante, fase: Fase): bool =
  ## Quem já estava na chamada quando você entrou não é anunciado, nem quem entra enquanto ela só toca aqui.
  m.tipo != mpEntrou or (fase in {faseConectando, faseEmLigacao} and entrouAgora(pr, m.p))

proc rotuloParticipante*(nome: string, p: ParticipanteChamada, vendoVideo = false): string =
  if p.maoLevantada and p.estado == epConectado:
    # "João com a mão levantada, microfone ativado" / "..., silenciado".
    result = nome & t(" com a mão levantada, ", " with hand raised, ", " con la mano levantada, ") &
             (if p.mudo: t("silenciado", "muted", "silenciado") else: t("microfone ativado", "microphone on", "micrófono activado"))
    if vendoVideo: result.add t(", vendo vídeo", ", viewing video", ", viendo video")
    return
  result = nome & " — " & (case p.estado
                           of epLigando: t("Ligando...", "Calling...", "Llamando...")
                           of epReconectando: TEXTO_RECONECTANDO
                           of epConectado: (if p.mudo: t("Silenciado", "Muted", "Silenciado") else: t("Microfone ativado", "Microphone on", "Micrófono activado")))
  if vendoVideo and p.estado == epConectado:
    result.add t(", vendo vídeo", ", viewing video", ", viendo video")

proc rotuloVerVideoDe*(nome: string): string =
  t("Ver vídeo de ", "View video of ", "Ver video de ") & nome

proc textoVerVideoDe*(nome: string): string =
  t("Ver vídeo de ", "View video of ", "Ver video de ") & nome & "."

proc textoAvisoCodec*(codec: string): string =
  let c = codec.strip()
  if c.len > 0:
    t("Aviso: o servidor negociou o codec de áudio ", "Warning: the server negotiated the audio codec ", "Aviso: el servidor negoció el códec de audio ") & c &
      t(" em vez de MLow. O áudio desta ligação pode não funcionar.", " instead of MLow. Audio in this call may not work.", " en lugar de MLow. El audio de esta llamada puede no funcionar.")
  else:
    t("Aviso: o servidor negociou um codec de áudio incompatível com MLow. O áudio desta ligação pode não funcionar.", "Warning: the server negotiated an audio codec that isn't compatible with MLow. Audio in this call may not work.", "Aviso: el servidor negoció un códec de audio incompatible con MLow. El audio de esta llamada puede no funcionar.")

proc textoMudancaParticipante*(nome: string, t: TipoMudanca): string =
  ## "" = nada a falar (quem entrou ligando foi convidado agora). Para mpEntrou, ver também entrouAgora.
  case t
  of mpEntrouLigando: ""
  of mpEntrou, mpAtendeu: nome & i18n.t(" entrou na ligação.", " joined the call.", " entró en la llamada.")
  of mpSaiu: nome & i18n.t(" saiu da ligação.", " left the call.", " salió de la llamada.")
  of mpRecusou: nome & i18n.t(" recusou a ligação.", " declined the call.", " rechazó la llamada.")
  of mpNaoAtendeu: nome & i18n.t(" não atendeu.", " did not answer.", " no contestó.")
  of mpReconectando: nome & i18n.t(" está reconectando.", " is reconnecting.", " se está reconectando.")
  of mpVoltou: nome & i18n.t(" voltou à ligação.", " is back in the call.", " volvió a la llamada.")

proc textoFalhaAdicionar*(nome, erro: string): string =
  ## Fala da falha ao convidar. `erro` vem da DLL (CallAddParticipant); quem não atendeu antes já recebe o toque
  ## de novo na própria DLL, então sobra "já está na ligação" e as falhas de rede ou de conta.
  if "already connected" in erro: nome & t(" já está na ligação.", " is already in the call.", " ya está en la llamada.")
  elif "no lid" in erro.toLowerAscii() or "not on whatsapp" in erro.toLowerAscii() or
       "unreachable" in erro.toLowerAscii():
    nome & t(" não usa o WhatsApp ou não pôde ser alcançado.", " doesn't use WhatsApp or couldn't be reached.", " no usa WhatsApp o no se pudo contactar.")
  elif "call is full" in erro: t("A ligação já está no limite de ", "The call is already at the limit of ", "La llamada ya está en el límite de ") & $LIMITE_CHAMADA_GRUPO & t(" pessoas.", " people.", " personas.")
  else: t("Não foi possível adicionar ", "Couldn't add ", "No se pudo añadir a ") & nome & t(" à ligação.", " to the call.", " a la llamada.")

proc anuncioEspera*(c: Chamada, t: TipoMudanca): bool =
  ## Entradas e saídas antes de "em ligação" esperam a fala "Você entrou..." / "Fulano atendeu.", que interrompe
  ## o leitor de tela e as cortaria. Na ligação feita, recusa e falta de resposta são ditas na hora.
  if c.fase == faseEmLigacao: return false
  if c.direcao == dirEntrada or c.reentrada: return c.fase == faseConectando
  t in {mpEntrou, mpAtendeu, mpSaiu}

proc deveFalarMudo*(p: ParticipanteChamada, conectouEm, mudouEm, agora: float): bool =
  ## Só quem já estava na ligação e trocou o microfone. Logo depois de alguém entrar ou sair (`mudouEm`), ou de você
  ## conectar (`conectouEm`), os aparelhos mandam o estado em que já estavam: a lista mostra, mas não é troca.
  p.estado == epConectado and conectouEm > 0 and agora - max(p.entrouEm, max(conectouEm, mudouEm)) >= ESPERA_MUDO_SEG

proc rotuloSilenciar*(nome: string): string = t("Silenciar ", "Mute ", "Silenciar a ") & nome

proc rotuloRemover*(nome: string): string = t("Remover ", "Remove ", "Quitar a ") & nome

proc perguntaRemover*(nome: string): string =
  t("Remover " & nome & " da chamada?", "Remove " & nome & " from the call?", "¿Quitar a " & nome & " de la llamada?")

proc textoModeracaoEnviada*(acao, nome: string): string =
  ## Logo depois de escolher no menu; a confirmação do servidor vem depois.
  if acao == "remove": t("Removendo ", "Removing ", "Quitando a ") & nome & "."
  else: t("Pedido para silenciar ", "Asked to mute ", "Se pidió silenciar a ") & nome & "."

proc textoModeracaoFalhou*(acao, nome: string): string =
  ## Recusa do servidor (só o administrador da chamada pode) ou falha ao enviar. Sem nome: genérico.
  let quem = if nome.len > 0: " " & nome else: ""
  if acao == "remove":
    t("Não foi possível remover" & quem & ". Só o administrador da chamada pode remover.",
      "Couldn't remove" & quem & ". Only the call admin can remove people.",
      "No se pudo quitar" & (if nome.len > 0: " a " & nome else: "") & ". Solo el administrador de la llamada puede quitar.")
  else:
    t("Não foi possível silenciar" & quem & ".", "Couldn't mute" & quem & ".",
      "No se pudo silenciar" & (if nome.len > 0: " a " & nome else: "") & ".")

proc textoRemovidoDaChamada*(nome: string): string =
  nome & t(" foi removido da chamada.", " was removed from the call.", " fue quitado de la llamada.")

proc textoMudoParticipante*(nome: string, mudo: bool): string =
  if mudo: nome & t(" silenciado.", " muted.", " silenciado.") else: nome & t(" ativou o microfone.", " turned the microphone on.", " activó el micrófono.")
