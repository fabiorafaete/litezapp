## Regras das ações sobre mensagens: seleção múltipla, apagar, encaminhar, responder, reagir,
## editar, fixar, favoritar, copiar, salvar mídia e denunciar.
## Sem controles de tela: recebe janela, conversa e mensagens por parâmetro e só dispara
## comandos ao thread do Neonize (a escolha do menu fica em msgmenu.nim).
import winim/lean
import std/[strutils, times, os, tables, sets]
import acessibilidade, winutil, wppapi, encaminhar, msgstatus, mencoes, i18n

type
  MsgUi* = object
    id*, remetente*, texto*, hora*: string
    euMesmo*: bool
    ehAudio*: bool
    ack*: int
    duracao*: int
    horaAck*: string
    chave*: string                     ## só nas mensagens locais ainda em envio
    mencionados*: seq[string]          ## JIDs mencionados
    mencoesNomes*: string              ## pares `jid=Nome` serializados
    citAutor*, citTexto*, citTipo*: string
    citEu*: bool
    transcricao*: string
    transcrevendo*: bool
    reacoes*: string                   ## pares `emoji:contagem:porMim(0|1)` separados por `|`
    tipo*, mime*: string               ## tipo do protocolo (ptt, audio, video, document...) e MIME do documento
    remJid*: string                    ## jid de quem enviou (em grupo, a pessoa; vazio nas suas)
    citId*: string                     ## id da mensagem citada (vazio nas gravadas antes de existir esta coluna)

  ModoEnvio* = enum
    meNormal, meResponder, meEditar   ## o que o Enter do campo de texto faz

  DuracaoFixar* = enum
    dfNenhuma, df24h, df7d, dfSempre   ## dfNenhuma = cancelou

  MsgFixada* = object
    id*, remetente*, previa*: string
    fixadoEm*, expiraEm*: int64        ## segundos (epoch); expiraEm 0 = sem prazo

const
  LIMITE_FIXADAS* = 4   ## máximo de mensagens fixadas por conversa (particular ou grupo)

var
  modoSel* = false          ## modo de seleção múltipla ativo
  selIds*: seq[string]      ## ids marcados
  modoEnvio* = meNormal
  alvoEnvioId* = ""         ## mensagem que está sendo respondida/editada
  favoritas*: seq[string]   ## ids favoritados nesta sessão (para alternar o rótulo)
  fixadasChat*: seq[MsgFixada]   ## fixadas da conversa aberta, da mais recente para a mais antiga

proc ehGrupo(id: string): bool = id.endsWith("@g.us")

# ---------------------------------------------------------------------------------------------
# Classificação das mensagens (regras puras)
# ---------------------------------------------------------------------------------------------

proc ehTexto*(m: MsgUi): bool =
  ## Texto puro (pode ser reenviado com o nome na frente). Mídia vai pelo encaminhamento nativo.
  if m.ehAudio or m.tipo == "contact": return false
  for p in ["Imagem", "Documento", "Figurinha", "Localização", "Contato compartilhado", "Mensagem"]:
    if m.texto.startsWith(p): return false
  true

proc ehApagada*(m: MsgUi): bool = m.texto == "Mensagem apagada"

proc textoCopiavel*(m: MsgUi): string =
  ## Texto copiável da mensagem: texto comum ou transcrição salva de mensagem de voz.
  if ehApagada(m): return ""
  if ehTexto(m): return m.texto
  if m.texto.startsWith("Mensagem de voz"):
    return m.transcricao.strip()
  ""

proc podeCopiar*(m: MsgUi): bool =
  textoCopiavel(m).len > 0

proc ehMidia*(m: MsgUi): bool =
  ## Mídia que o servidor consegue baixar (para "Salvar").
  if m.ehAudio: return true
  for p in ["Imagem", "Documento", "Figurinha", "Vídeo", "Áudio", "Mensagem de voz"]:
    if m.texto.startsWith(p): return true
  false

proc autorDoId*(id: string): string =
  ## Em grupo, o id de mensagem recebida é "false_<grupo>_<ID>_<autor>": devolve o autor
  ## (ex.: 5511999999999@c.us) ou "" se o id não traz autor.
  let p = id.split('_')
  if p.len >= 4 and p[^1].contains('@'): p[^1] else: ""

proc autorDaMsg*(m: MsgUi): string =
  ## Quem enviou a mensagem: o jid que vem do núcleo; ids no formato antigo continuam valendo.
  if m.remJid.len > 0 and not m.remJid.endsWith("@g.us") and not m.remJid.endsWith("@newsletter"): m.remJid
  else: autorDoId(m.id)

proc dentroDoPrazoEdicao*(hora: string): bool =
  ## O WhatsApp só deixa editar até 15 minutos depois do envio (comparação por HH:mm).
  let p = hora.split(':')
  if p.len != 2: return false
  try:
    let agora = now()
    var dif = (agora.hour * 60 + agora.minute) - (parseInt(p[0]) * 60 + parseInt(p[1]))
    if dif < 0: dif += 24 * 60
    dif <= 15
  except ValueError:
    false

proc podeEditar*(m: MsgUi): bool =
  m.id.len > 0 and m.euMesmo and ehTexto(m) and not ehApagada(m) and dentroDoPrazoEdicao(m.hora)

# ---------------------------------------------------------------------------------------------
# Seleção múltipla
# ---------------------------------------------------------------------------------------------

proc marcada*(id: string): bool = id in selIds

proc alternarMarca*(id: string): bool =
  ## Marca/desmarca; devolve true se ficou marcada.
  let i = selIds.find(id)
  if i >= 0:
    selIds.del(i)
    return false
  selIds.add id
  true

proc limparSel*() =
  modoSel = false
  selIds.setLen(0)

proc resumoItens(ms: seq[MsgUi]): string =
  var aud = 0
  for m in ms:
    if m.ehAudio: inc aud
  let txt = ms.len - aud
  var partes: seq[string]
  if aud > 0: partes.add $aud & (if aud == 1: t(" áudio", " audio", " audio") else: t(" áudios", " audios", " audios"))
  if txt > 0: partes.add $txt & (if txt == 1: t(" texto", " text", " texto") else: t(" textos", " texts", " textos"))
  $ms.len & (if ms.len == 1: t(" item", " item", " elemento") else: t(" itens", " items", " elementos")) & " (" & partes.join(", ") & ")"

proc chaveMsg*(id: string): string =
  ## Chave estável da mensagem. O mesmo id chega como "true_<chat>_<HASH>_out" (tela), sem o sufixo (servidor) e com
  ## o chat em @lid ou @c.us: só o HASH do meio identifica a mensagem de verdade.
  idBaseMsg(id)

proc indiceFixada(id: string): int =
  ## Posição da mensagem em fixadasChat (-1 = não está fixada).
  let k = chaveMsg(id)
  for i, f in fixadasChat:
    if chaveMsg(f.id) == k: return i
  -1

proc removerFixada(id: string) =
  let i = indiceFixada(id)
  if i >= 0: fixadasChat.delete(i)

# ---------------------------------------------------------------------------------------------
# Apagar
# ---------------------------------------------------------------------------------------------

proc apagarMsgs*(pai: HWND, chatId: string, ms: seq[MsgUi], paraTodos: bool): bool =
  ## Pede o apagamento já escolhido no menu (Delete -> "para mim" / "para todos"): sem segunda
  ## confirmação, como no WhatsApp. "Para mim" remove da conta no servidor do WhatsApp (sincroniza
  ## com o celular). Em "para todos", só as suas saem para todos; as de outras pessoas, se houver,
  ## são apagadas só para você.
  var itens: seq[string]   # "1" + id = apagar para todos | "0" + id = só para mim
  for m in ms:
    if m.id.len == 0: continue
    itens.add (if paraTodos and m.euMesmo: "1" else: "0") & m.id
  if itens.len == 0: return false

  enviarComando(CMD_APAGAR_MENSAGEM, chatId & SEP_CAMPO & (if ehGrupo(chatId): "1" else: "0") &
    SEP_CAMPO & itens.join(","))
  # Como no WhatsApp: apagar a mensagem tira a fixação dela (para mim ou para todos). Na hora, sem esperar o servidor.
  for m in ms: removerFixada(m.id)
  falar(if paraTodos: t("Apagando para todos.", "Deleting for everyone.", "Borrando para todos.")
        else: t("Apagando para você.", "Deleting for you.", "Borrando para ti."))
  true

# ---------------------------------------------------------------------------------------------
# Encaminhar
# ---------------------------------------------------------------------------------------------

const MEU_NOME = "\x02"   ## marcador: o worker troca pelo seu nome no WhatsApp

proc encaminharMsgs*(pai: HWND, hFont: HFONT, chatId: string, ms: seq[MsgUi],
                     chatIds, chatNomes: seq[string]): bool =
  ## Abre a escolha de destinatários e dispara o encaminhamento. true se enviou o comando.
  ## Se houver mensagens de outra pessoa, cada texto vai como "Nome: texto" e cada mídia
  ## é precedida de "Nome:" (só quando o autor muda), para o destinatário saber quem disse o quê.
  var ident = false
  for m in ms:
    if not m.euMesmo: ident = true

  var itens: seq[string]   # 't' texto | 'h' cabeçalho | 'm' encaminhar nativo (id)
  var total = 0
  var ultimo = ""
  for m in ms:
    if m.id.len == 0: continue
    inc total
    let autor = if m.euMesmo: MEU_NOME elif m.remetente.len > 0: m.remetente else: "Contato"
    if ident and ehTexto(m):
      itens.add "t" & autor & ": " & m.texto
    else:
      if ident and autor != ultimo: itens.add "h" & autor & ":"
      itens.add "m" & m.id
    ultimo = autor
  if total == 0: return false

  let dest = escolherDestinos(pai, hFont, chatIds, chatNomes, resumoItens(ms))
  if dest.len == 0:
    falar(t("Cancelado.", "Cancelled.", "Cancelado."))
    return false

  enviarComando(CMD_ENCAMINHAR, chatId & SEP_CAMPO & itens.join($SEP_REG) & SEP_CAMPO & dest.join(","))
  var nomesDest: seq[string]
  for d in dest:
    let i = chatIds.find(d)
    if i >= 0 and i < chatNomes.len: nomesDest.add chatNomes[i]
  falar(t("Enviando ", "Sending ", "Enviando ") & $total &
        (if total == 1: t(" mensagem", " message", " mensaje") else: t(" mensagens", " messages", " mensajes")) &
        t(" para ", " to ", " a ") & nomesDest.join(", ") & ".")
  true

# ---------------------------------------------------------------------------------------------
# Dados, copiar
# ---------------------------------------------------------------------------------------------

proc linhasDados*(m: MsgUi, grupo: bool,
                  meusIds: HashSet[string] = initHashSet[string](),
                  mapaExtra: Table[string, string] = initTable[string, string]()): seq[string] =
  ## "Dados da mensagem" como no WhatsApp: uma linha por etapa alcançada + lista completa de menções.
  ## O servidor só informa o horário do envio e o da etapa mais recente; as etapas anteriores
  ## aparecem sem horário. Em grupo só existem "enviada" e "entregue".
  if m.euMesmo:
    let atual = normalizarAck(m.ack)
    if atual == ACK_FALHA:
      result.add t("Falha no envio", "Send failed", "Error al enviar")
    elif atual == ACK_RELOGIO:
      result.add t("Enviando", "Sending", "Enviando")
    else:
      var a = if atual == ACK_DESCONHECIDO: ACK_ENVIADA else: atual
      if grupo and a > ACK_ENTREGUE: a = ACK_ENTREGUE
      let hAtual = if m.horaAck.len > 0: m.horaAck else: m.hora
      proc linha(rot: string, etapa: int, horaEnvio: bool = false): string =
        let h = if horaEnvio: m.hora elif etapa == a: hAtual else: ""
        if h.len > 0: rot & t(" às ", " at ", " a las ") & h else: rot
      result.add linha(t("Enviada", "Sent", "Enviada"), ACK_ENVIADA, true)
      if a >= ACK_ENTREGUE: result.add linha(t("Entregue", "Delivered", "Entregada"), ACK_ENTREGUE)
      if a == ACK_LIDA or (a >= ACK_LIDA and not m.ehAudio): result.add linha(t("Lida", "Read", "Leída"), ACK_LIDA)
      if a >= ACK_REPRODUZIDA and m.ehAudio: result.add linha(t("Reproduzida", "Played", "Reproducida"), ACK_REPRODUZIDA)
      if m.duracao > 0: result.add t("Duração: ", "Duration: ", "Duración: ") & textoDuracao(m.duracao)

  if m.mencionados.len > 0:
    var mapa = mapaExtra
    preencherMapaNomesSerializado(mapa, m.mencoesNomes, apenasAusentes = true)
    let res = resumoMencionados(m.mencionados, mapa, meusIds, completo = true)
    if res.nomes.len > 0:
      result.add t("Mencionados (", "Mentioned (", "Mencionados (") & $res.nomes.len & "): " & res.nomes.join(", ")
      if res.nomes.len > 1:
        for nome in res.nomes:
          result.add "  " & nome

proc textoParaCopiar*(ms: seq[MsgUi]): string =
  var linhas: seq[string]
  for m in ms:
    let txt = textoCopiavel(m)
    if txt.len == 0: continue
    if ms.len == 1: linhas.add txt
    else: linhas.add "[" & m.hora & "] " & (if m.euMesmo: t("Você", "You", "Tú") else: m.remetente) & ": " & txt
  linhas.join("\n")

proc paraAreaDeTransferencia*(pai: HWND, texto: string): bool =
  if texto.len == 0: return false
  var w = utf8ToWchar(texto)
  let n = w.len
  let h = GlobalAlloc(GMEM_MOVEABLE, ((n + 1) * 2).SIZE_T)
  if h == 0: return false
  let p = GlobalLock(h)
  if p == nil:
    discard GlobalFree(h)
    return false
  copyMem(p, w[0].addr, n * 2)
  cast[ptr UncheckedArray[uint16]](p)[n] = 0
  discard GlobalUnlock(h)
  if OpenClipboard(pai) == 0:
    discard GlobalFree(h)
    return false
  discard EmptyClipboard()
  let ok = SetClipboardData(CF_UNICODETEXT, h) != 0
  discard CloseClipboard()
  if not ok: discard GlobalFree(h)
  ok

proc copiarMsgs*(pai: HWND, ms: seq[MsgUi]): bool =
  let t = textoParaCopiar(ms)
  if t.len == 0:
    falar(t("Não há texto para copiar.", "There is no text to copy.", "No hay texto para copiar."))
    return false
  if paraAreaDeTransferencia(pai, t):
    falar(t("Copiado.", "Copied.", "Copiado."))
    return true
  falar(t("Não foi possível copiar.", "Couldn't copy.", "No se pudo copiar."))
  false

# ---------------------------------------------------------------------------------------------
# Responder, editar, reagir, fixar, favoritar, salvar, denunciar
# ---------------------------------------------------------------------------------------------

proc cancelarModoEnvio*() =
  modoEnvio = meNormal
  alvoEnvioId = ""

proc enviarResposta*(chatId, msgId, texto: string, mencoesCsv: string = "", origemChat: string = "") =
  ## origemChat: a conversa da mensagem citada, quando não é esta (responder em particular a um grupo).
  var payload = chatId & SEP_CAMPO & (if ehGrupo(chatId): "1" else: "0") &
    SEP_CAMPO & msgId & SEP_CAMPO & texto
  if mencoesCsv.len > 0 or origemChat.len > 0:
    payload &= SEP_CAMPO & mencoesCsv
  if origemChat.len > 0:
    payload &= SEP_CAMPO & origemChat
  enviarComando(CMD_RESPONDER, payload)

proc enviarEdicao*(chatId, msgId, texto: string) =
  enviarComando(CMD_EDITAR, chatId & SEP_CAMPO & msgId & SEP_CAMPO & texto)

var minhaReacaoCanal*: Table[string, string]   ## "canal/postagem" -> meu emoji (o servidor não diz qual é o meu)

proc reagirMsg*(chatId, msgId, emoji: string, anunciarPadrao = true) =
  ## emoji vazio = remover a reação. Num canal, msgId é o número da postagem no servidor.
  if chatId.endsWith("@newsletter"):
    if emoji.len > 0: minhaReacaoCanal[chatId & "/" & msgId] = emoji
    else: minhaReacaoCanal.del(chatId & "/" & msgId)
    enviarComando(CMD_CANAL_ACAO, chatId & SEP_CAMPO & "reagir" & SEP_CAMPO & msgId & SEP_CAMPO & emoji)
    return
  enviarComando(CMD_REAGIR, chatId & SEP_CAMPO & msgId & SEP_CAMPO & emoji)
  if anunciarPadrao:
    falar(if emoji.len > 0: t("Reagiu ", "Reacted ", "Reaccionaste ") & emoji
          else: t("Reação removida.", "Reaction removed.", "Reacción quitada."))

proc responderStatus*(chatId, statusId, texto: string) =
  enviarComando(CMD_RESPONDER_STATUS, chatId & SEP_CAMPO & statusId & SEP_CAMPO & texto)

proc responderStatusVoz*(chatId, statusId, arqOgg: string) =
  enviarComando(CMD_RESPONDER_STATUS, chatId & SEP_CAMPO & statusId & SEP_CAMPO & "\x02VOZ\x02" & arqOgg)

proc reagirStatus*(chatId, statusId, emoji, contato, previa: string, kind = "quick") =
  enviarComando(CMD_REAGIR_STATUS, chatId & SEP_CAMPO & statusId & SEP_CAMPO & emoji & SEP_CAMPO & contato & SEP_CAMPO & previa & SEP_CAMPO & kind)

proc agoraSeg(): int64 = getTime().toUnix

proc podarFixadas*() =
  ## Tira as fixadas cujo prazo (24 horas / 7 dias) já passou.
  let agora = agoraSeg()
  var vivas: seq[MsgFixada]
  for f in fixadasChat:
    if f.expiraEm == 0 or f.expiraEm > agora: vivas.add f
  if vivas.len != fixadasChat.len: fixadasChat = vivas

proc estaFixada*(id: string): bool =
  podarFixadas()
  indiceFixada(id) >= 0

proc estaFavoritada*(id: string): bool = id in favoritas

proc textoQtdFixadas*(n: int): string =
  if n == 1: t("1 mensagem fixada", "1 pinned message", "1 mensaje fijado")
  else: $n & t(" mensagens fixadas", " pinned messages", " mensajes fijados")

proc linhaFixada*(f: MsgFixada): string =
  (if f.remetente.len > 0: f.remetente else: t("Contato", "Contact", "Contacto")) & ": " & f.previa

proc previaCurta(t: string): string =
  result = t.replace("\n", " ").strip()
  if result.len > 80:
    var n = 80
    while n > 0 and (ord(result[n]) and 0xC0) == 0x80: dec n   # não corta no meio de um caractere UTF-8
    result = result[0 ..< n] & "..."
  if result.len == 0: result = t("Mensagem", "Message", "Mensaje")

proc lerFixadas*(payload: string, chatId: var string): seq[MsgFixada] =
  ## EV_FIXADAS: "chatId" SEP_GRUPO regs; reg = id, remetente, prévia, fixadoEm, expiraEm.
  chatId = ""
  let p = payload.split(SEP_GRUPO, 1)
  if p.len < 1: return
  chatId = p[0]
  if p.len < 2: return
  for reg in p[1].split(SEP_REG):
    if reg.len == 0: continue
    let f = reg.split(SEP_CAMPO)
    if f.len < 3 or f[0].len == 0: continue
    var fx = MsgFixada(id: f[0], remetente: f[1], previa: f[2])
    try:
      if f.len > 3: fx.fixadoEm = parseBiggestInt(f[3])
      if f.len > 4: fx.expiraEm = parseBiggestInt(f[4])
    except ValueError:
      discard
    result.add fx

proc todasFavoritadas*(ms: seq[MsgUi]): bool =
  if ms.len == 0: return false
  for m in ms:
    if not estaFavoritada(m.id): return false
  true

proc escolherDuracaoFixar*(pai: HWND): DuracaoFixar =
  ## Diálogo acessível: quadro com a pergunta, três caixas exclusivas (mkCheck com ID único), "Fixar" e "Cancelar".
  ## Abre com "7 dias" marcado, como no WhatsApp. Tab e setas percorrem; Espaço marca/desmarca.
  const
    ID_FIXAR_LBL    = 8101
    ID_FIXAR_24H    = 8102
    ID_FIXAR_7D     = 8103
    ID_FIXAR_SEMPRE = 8104
    ID_FIXAR_OK     = 8105
    ID_FIXAR_CANCEL = 8106
  let rotulos = [t("24 horas", "24 hours", "24 horas"), t("7 dias", "7 days", "7 días"), t("Sempre", "Always", "Siempre")]
  let pergunta = t("Escolha por quanto tempo a mensagem vai ficar fixada",
    "Choose how long the message stays pinned",
    "Elige cuánto tiempo queda fijado el mensaje")
  let dlg = criarDialogoModal(pai, t("Fixar mensagem", "Pin message", "Fijar mensaje"), 440, 280)
  if dlg == 0:
    falar(t("Não foi possível abrir a escolha de duração.",
      "Couldn't open the duration choice.",
      "No se pudo abrir la elección de duración."))
    return dfNenhuma
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  let font = fontePadraoDialogo()

  let lbl = criarControleDlg(dlg, "BUTTON", pergunta, BS_GROUPBOX, 16, 14, cw - 32, 148, ID_FIXAR_LBL, font)
  let c24 = mkCheck(dlg, rotulos[0], 28, 66, cw - 56, 26, ID_FIXAR_24H, false, font)
  let c7  = mkCheck(dlg, rotulos[1], 28, 96, cw - 56, 26, ID_FIXAR_7D, true, font)
  let cSe = mkCheck(dlg, rotulos[2], 28, 126, cw - 56, 26, ID_FIXAR_SEMPRE, false, font)
  let bw = 120
  let btnOk = criarControleDlg(dlg, "BUTTON", t("Fixar", "Pin", "Fijar"),
    WS_TABSTOP or BS_DEFPUSHBUTTON, cw - 16 - bw * 2 - 10, ch - 52, bw, 34, ID_FIXAR_OK, font)
  let btnCancel = criarControleDlg(dlg, "BUTTON", t("Cancelar", "Cancel", "Cancelar"),
    WS_TABSTOP or BS_PUSHBUTTON, cw - 16 - bw, ch - 52, bw, 34, ID_FIXAR_CANCEL, font)
  discard lbl
  let checks = [c24, c7, cSe]

  proc escolhido(): DuracaoFixar =
    if isChecked(c24): df24h
    elif isChecked(c7): df7d
    elif isChecked(cSe): dfSempre
    else: dfNenhuma

  proc anunciarControle(h: HWND) =
    if leitorDeTelaAtivo(): return
    for i, c in checks:
      if h == c:
        falar(rotulos[i] & (if isChecked(c): t(", marcado", ", checked", ", marcado")
                            else: t(", desmarcado", ", unchecked", ", desmarcado")))
        return
    if h == btnOk: falar(t("Fixar", "Pin", "Fijar"))
    elif h == btnCancel: falar(t("Cancelar", "Cancel", "Cancelar"))

  proc aplicarExclusividade(alvo: HWND, falarAlteracao: bool) =
    if alvo notin checks: return
    if isChecked(alvo):
      for c in checks:
        if c != alvo: setChecked(c, false)
    if falarAlteracao: anunciarControle(alvo)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(c7)
  if not leitorDeTelaAtivo():
    falar(pergunta & t(". 7 dias, marcado.", ". 7 days, checked.", ". 7 días, marcado."))

  var res = dfNenhuma
  var msg: MSG
  darTeclas(dlg)
  while IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    traduzirTeclaAcesso(dlg, msg)
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      if (msg.wParam == VK_ESCAPE and (msg.lParam and (1 shl 30)) == 0) or
         (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if msg.wParam == VK_DOWN or msg.wParam == VK_UP:
        var pos = -1
        for i, c in checks:
          if foco == c: pos = i
        if pos >= 0:
          let prox = if msg.wParam == VK_DOWN: (pos + 1) mod checks.len
                     else: (pos + checks.len - 1) mod checks.len
          discard SetFocus(checks[prox])
          anunciarControle(checks[prox])
          continue
      if msg.wParam == VK_RETURN or (msg.wParam == VK_SPACE and (foco == btnOk or foco == btnCancel)):
        if (msg.lParam and (1 shl 30)) != 0: continue
        if foco == btnCancel:
          break
        let sel = escolhido()
        if sel != dfNenhuma:
          res = sel
          break
        falar(t("Marque uma duração com a barra de espaço.",
          "Check a duration with the space bar.",
          "Marca una duración con la barra espaciadora."))
        continue
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnCancel: break
      if msg.hwnd == btnOk:
        let sel = escolhido()
        if sel != dfNenhuma:
          res = sel
          break
        falar(t("Marque uma duração com a barra de espaço.",
          "Check a duration with the space bar.",
          "Marca una duración con la barra espaciadora."))
        continue
    if IsDialogMessage(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and msg.wParam == VK_TAB:
        anunciarControle(GetFocus())
      elif msg.message == WM_KEYUP and msg.wParam == VK_SPACE and foco in checks:
        aplicarExclusividade(foco, true)
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)
    if (msg.message == WM_KEYUP and msg.wParam == VK_SPACE and foco in checks) or
       (msg.message == WM_LBUTTONUP and msg.hwnd in checks):
      aplicarExclusividade(if msg.message == WM_LBUTTONUP: msg.hwnd else: foco, true)

  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)
  res

proc desafixarMsg*(chatId, id: string) =
  if chatId.len == 0 or id.len == 0:
    falar(t("Não foi possível desafixar esta mensagem.",
      "Couldn't unpin this message.", "No se pudo desfijar este mensaje."))
    return
  enviarComando(CMD_FIXAR, chatId & SEP_CAMPO & id & SEP_CAMPO & "0" & SEP_CAMPO & "" & SEP_CAMPO & "")
  removerFixada(id)   # estado local na hora; se o servidor recusar, EV_FIXADAS devolve o real
  falar(t("Desafixando.", "Unpinning.", "Desfijando."))

proc fixarMsg*(pai: HWND, chatId: string, m: MsgUi) =
  ## Opção "Fixar"/"Desafixar" do menu. Já fixada: desafixa. Senão: no limite de 4 pergunta se
  ## substitui a mais antiga; depois pergunta a duração (24 horas, 7 dias ou Sempre) e envia.
  if chatId.len == 0 or m.id.len == 0:
    falar(t("Não foi possível fixar esta mensagem.",
      "Couldn't pin this message.", "No se pudo fijar este mensaje."))
    return
  if estaFixada(m.id):
    desafixarMsg(chatId, m.id)
    return
  if ehApagada(m):
    falar(t("Não é possível fixar uma mensagem apagada.",
      "You can't pin a deleted message.", "No puedes fijar un mensaje borrado."))
    return
  var substituir = ""
  if fixadasChat.len >= LIMITE_FIXADAS:
    let velha = fixadasChat[^1]
    let quem = if velha.remetente.len > 0: velha.remetente else: t("contato", "contact", "contacto")
    let pergunta = t("Você já tem ", "You already have ", "Ya tienes ") & $LIMITE_FIXADAS &
                   t(" mensagens fixadas. Substituir a mais antiga, de ",
                     " pinned messages. Replace the oldest one, from ",
                     " mensajes fijados. ¿Reemplazar el más antiguo, de ") &
                   quem & t(", pela nova?", ", with the new one?", ", por el nuevo?")
    falar(pergunta)
    if MessageBoxW(pai, pergunta, t("Fixar mensagem", "Pin message", "Fijar mensaje"), MB_YESNO or MB_ICONQUESTION) != IDYES:
      falar(t("Cancelado.", "Cancelled.", "Cancelado."))
      return
    substituir = velha.id
  let dur = escolherDuracaoFixar(pai)
  if dur == dfNenhuma:
    falar(t("Cancelado.", "Cancelled.", "Cancelado."))
    return
  let (cod, seg) = case dur
    of df24h: ("24h", 86400'i64)
    of dfSempre: ("sempre", 0'i64)
    else: ("7d", 604800'i64)
  enviarComando(CMD_FIXAR, chatId & SEP_CAMPO & m.id & SEP_CAMPO & "1" & SEP_CAMPO & cod & SEP_CAMPO & substituir)
  # Estado local imediato (o rótulo do menu já vira "Desafixar"); EV_FIXADAS confirma ou corrige.
  if substituir.len > 0: removerFixada(substituir)
  let agora = agoraSeg()
  fixadasChat.insert(MsgFixada(id: m.id, remetente: (if m.euMesmo: t("Você", "You", "Tú") elif m.remetente.len > 0: m.remetente else: t("Contato", "Contact", "Contacto")),
                               previa: previaCurta(m.texto), fixadoEm: agora, expiraEm: (if seg > 0: agora + seg else: 0'i64)), 0)
  falar(t("Fixando.", "Pinning.", "Fijando."))

proc favoritarMsgs*(chatId: string, ms: seq[MsgUi]) =
  ## Favoritar/Desfavoritar (POST star-message). O estado local muda na hora; se o servidor falhar,
  ## EV_FAVORITAS traz os ids que falharam e aplicarResultadoFavoritar desfaz.
  if chatId.len == 0: return
  let favoritar = not todasFavoritadas(ms)
  var ids: seq[string]
  for m in ms:
    if m.id.len == 0 or ehApagada(m): continue
    ids.add m.id
    let i = favoritas.find(m.id)
    if favoritar and i < 0: favoritas.add m.id
    elif not favoritar and i >= 0: favoritas.delete(i)
  if ids.len == 0: return
  enviarComando(CMD_FAVORITAR, chatId & SEP_CAMPO & (if favoritar: "1" else: "0") & SEP_CAMPO & ids.join(","))
  falar(if favoritar: t("Favoritando.", "Adding to favorites.", "Añadiendo a favoritos.")
        else: t("Removendo dos favoritos.", "Removing from favorites.", "Quitando de favoritos."))

proc aplicarResultadoFavoritar*(payload: string) =
  ## EV_FAVORITAS: "marcar(1/0)" SEP_CAMPO "ids que falharam": devolve o estado anterior.
  let f = payload.split(SEP_CAMPO, 1)
  if f.len < 2: return
  let marcou = f[0] == "1"
  for id in f[1].split(','):
    if id.len == 0: continue
    let i = favoritas.find(id)
    if marcou and i >= 0: favoritas.delete(i)
    elif not marcou and i < 0: favoritas.add id

# ---------------------------------------------------------------------------------------------
# Salvar mídia: janela "Salvar como" do Windows, já com o nome original do arquivo (ou um nome como
# Imagem_2026-12-08_1530.jpg) e aberta em Downloads. Abre aqui, no thread da interface; o thread do
# WhatsApp só recebe o caminho escolhido e grava direto nele.
# ---------------------------------------------------------------------------------------------
proc paraWide(s: string, destino: pointer, capacidade: int) =
  ## UTF-8 -> WCHAR terminado em zero, sem escrever fora do array.
  let dst = cast[ptr UncheckedArray[uint16]](destino)
  dst[0] = 0
  if s.len == 0 or capacidade < 2: return
  let r = MultiByteToWideChar(CP_UTF8, 0, s.cstring, s.len.int32, cast[LPWSTR](destino), (capacidade - 1).int32).int
  dst[if r > 0 and r < capacidade: r else: 0] = 0

proc deWide(p: pointer): string =
  let n = WideCharToMultiByte(CP_UTF8, 0, cast[LPCWSTR](p), -1, nil, 0, nil, nil).int
  if n <= 1: return ""
  result = newString(n - 1)
  discard WideCharToMultiByte(CP_UTF8, 0, cast[LPCWSTR](p), -1, cast[LPSTR](addr result[0]), n.int32, nil, nil)

type
  NomeArqSalvar = object                ## OPENFILENAMEW (mesmo layout do Windows)
    lStructSize: DWORD
    hwndOwner: HWND
    hInstance: HINSTANCE
    lpstrFilter, lpstrCustomFilter: pointer
    nMaxCustFilter, nFilterIndex: DWORD
    lpstrFile: pointer
    nMaxFile: DWORD
    lpstrFileTitle: pointer
    nMaxFileTitle: DWORD
    lpstrInitialDir, lpstrTitle: pointer
    Flags: DWORD
    nFileOffset, nFileExtension: uint16
    lpstrDefExt: pointer
    lCustData: LPARAM
    lpfnHook, lpTemplateName, pvReserved: pointer
    dwReserved, FlagsEx: DWORD

const
  OFN_SOBRESCREVER = 0x00000002         ## OFN_OVERWRITEPROMPT
  OFN_SEM_MUDAR_DIR = 0x00000008        ## OFN_NOCHANGEDIR
  OFN_CAMINHO_EXISTE = 0x00000800       ## OFN_PATHMUSTEXIST
  OFN_EXPLORADOR = 0x00080000           ## OFN_EXPLORER

proc dlgSalvarComo(ofn: ptr NomeArqSalvar): WINBOOL {.stdcall, dynlib: "comdlg32", importc: "GetSaveFileNameW".}

proc escolherArquivoSalvar(pai: HWND, sugerido: string): string =
  ## Caminho completo escolhido; "" se a pessoa cancelou.
  var arquivo: array[1024, uint16]
  var inicial: array[MAX_PATH + 1, uint16]
  var titulo: array[64, uint16]
  var extPadrao: array[16, uint16]
  var filtro: array[64, uint16]
  paraWide(sugerido, addr arquivo[0], arquivo.len)
  paraWide(getHomeDir() / "Downloads", addr inicial[0], inicial.len)
  paraWide(t("Salvar como", "Save as", "Guardar como"), addr titulo[0], titulo.len)
  paraWide(splitFile(sugerido).ext.strip(chars = {'.'}, trailing = false), addr extPadrao[0], extPadrao.len)
  paraWide(t("Todos os arquivos|*.*|", "All files|*.*|", "Todos los archivos|*.*|"), addr filtro[0], filtro.len)
  for i in 0 ..< filtro.len:
    if filtro[i] == uint16('|'): filtro[i] = 0
  var ofn: NomeArqSalvar
  ofn.lStructSize = DWORD(sizeof(ofn))
  ofn.hwndOwner = pai
  ofn.lpstrFilter = addr filtro[0]
  ofn.nFilterIndex = 1
  ofn.lpstrFile = addr arquivo[0]
  ofn.nMaxFile = DWORD(arquivo.len)
  ofn.lpstrInitialDir = addr inicial[0]
  ofn.lpstrTitle = addr titulo[0]
  if extPadrao[0] != 0: ofn.lpstrDefExt = addr extPadrao[0]
  ofn.Flags = DWORD(OFN_SOBRESCREVER or OFN_SEM_MUDAR_DIR or OFN_CAMINHO_EXISTE or OFN_EXPLORADOR)
  if dlgSalvarComo(addr ofn) == 0: return ""
  deWide(addr arquivo[0])

proc salvarMidia*(m: MsgUi, pai: HWND = 0) =
  if m.id.len == 0: return
  let dono = if pai != 0: pai else: GetForegroundWindow()
  let caminho = escolherArquivoSalvar(dono, nomeSugeridoMidia(m.id))
  if caminho.len == 0:
    falar(t("Cancelado.", "Cancelled.", "Cancelado."))
    return
  enviarComando(CMD_SALVAR_MIDIA, m.id & SEP_CAMPO & caminho)
  falar(t("Salvando ", "Saving ", "Guardando ") & extractFilename(caminho) & ".")

proc denunciarMsg*(pai: HWND, chatId: string, m: MsgUi): bool =
  let quem = if m.remetente.len > 0: m.remetente else: t("este contato", "this contact", "este contacto")
  let pergunta = t("Denunciar esta mensagem de ", "Report this message from ", "¿Denunciar este mensaje de ") &
                 quem & t(" ao WhatsApp?", " to WhatsApp?", " a WhatsApp?")
  falar(pergunta)
  if MessageBoxW(pai, pergunta, t("Denunciar", "Report", "Denunciar"), MB_YESNO or MB_ICONQUESTION) != IDYES:
    falar(t("Cancelado.", "Cancelled.", "Cancelado."))
    return false
  enviarComando(CMD_DENUNCIAR, chatId & SEP_CAMPO & m.id)
  falar(t("Denunciando.", "Reporting.", "Denunciando."))
  true

proc msgEhEnquete*(m: MsgUi): bool =
  ## Mensagem de enquete: o núcleo grava "Enquete" ou "Enquete: pergunta. Opções: ...".
  ## Envio local ainda sem id real (chave) não abre: o núcleo ainda não guardou a enquete.
  m.chave.len == 0 and (m.texto == "Enquete" or m.texto.startsWith("Enquete: "))

proc msgEhContato*(m: MsgUi): bool =
  ## Mensagem com um ou mais contatos. Envio local ainda sem id real (chave) não abre.
  m.chave.len == 0 and m.id.len > 0 and m.tipo == "contact" and not ehApagada(m)
