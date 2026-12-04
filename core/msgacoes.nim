## Regras das ações sobre mensagens: seleção múltipla, apagar, encaminhar, responder, reagir,
## editar, fixar, favoritar, copiar, salvar mídia e denunciar.
## Sem controles de tela: recebe janela, conversa e mensagens por parâmetro e só dispara
## comandos ao thread do WPPConnect (a escolha do menu fica em msgmenu.nim).
import winim/lean
import std/[strutils, times, os, tables, sets]
import acessibilidade, winutil, wppapi, encaminhar, msgstatus, mencoes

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
  if m.ehAudio: return false
  for p in ["Imagem", "Documento", "Figurinha", "Localização", "Contato compartilhado", "Mensagem"]:
    if m.texto.startsWith(p): return false
  true

proc ehApagada*(m: MsgUi): bool = m.texto == "Mensagem apagada"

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
  if aud > 0: partes.add $aud & (if aud == 1: " áudio" else: " áudios")
  if txt > 0: partes.add $txt & (if txt == 1: " texto" else: " textos")
  $ms.len & (if ms.len == 1: " item" else: " itens") & " (" & partes.join(", ") & ")"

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
  falar(if paraTodos: "Apagando para todos." else: "Apagando para você.")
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
    falar("Cancelado.")
    return false

  enviarComando(CMD_ENCAMINHAR, chatId & SEP_CAMPO & itens.join($SEP_REG) & SEP_CAMPO & dest.join(","))
  var nomesDest: seq[string]
  for d in dest:
    let i = chatIds.find(d)
    if i >= 0 and i < chatNomes.len: nomesDest.add chatNomes[i]
  falar("Enviando " & $total & (if total == 1: " mensagem" else: " mensagens") &
        " para " & nomesDest.join(", ") & ".")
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
      result.add "Falha no envio"
    elif atual == ACK_RELOGIO:
      result.add "Enviando"
    else:
      var a = if atual == ACK_DESCONHECIDO: ACK_ENVIADA else: atual
      if grupo and a > ACK_ENTREGUE: a = ACK_ENTREGUE
      let hAtual = if m.horaAck.len > 0: m.horaAck else: m.hora
      proc linha(rot: string, etapa: int, horaEnvio: bool = false): string =
        let h = if horaEnvio: m.hora elif etapa == a: hAtual else: ""
        if h.len > 0: rot & " às " & h else: rot
      result.add linha("Enviada", ACK_ENVIADA, true)
      if a >= ACK_ENTREGUE: result.add linha("Entregue", ACK_ENTREGUE)
      if a == ACK_LIDA or (a >= ACK_LIDA and not m.ehAudio): result.add linha("Lida", ACK_LIDA)
      if a >= ACK_REPRODUZIDA and m.ehAudio: result.add linha("Reproduzida", ACK_REPRODUZIDA)
      if m.duracao > 0: result.add "Duração: " & textoDuracao(m.duracao)

  if m.mencionados.len > 0:
    var mapa = mapaExtra
    preencherMapaNomesSerializado(mapa, m.mencoesNomes, apenasAusentes = true)
    let res = resumoMencionados(m.mencionados, mapa, meusIds, completo = true)
    if res.nomes.len > 0:
      result.add "Mencionados (" & $res.nomes.len & "): " & res.nomes.join(", ")
      if res.nomes.len > 1:
        for nome in res.nomes:
          result.add "  " & nome

proc textoParaCopiar*(ms: seq[MsgUi]): string =
  var linhas: seq[string]
  for m in ms:
    if not ehTexto(m) or ehApagada(m): continue
    if ms.len == 1: linhas.add m.texto
    else: linhas.add "[" & m.hora & "] " & (if m.euMesmo: "Você" else: m.remetente) & ": " & m.texto
  linhas.join("\n")

proc paraAreaDeTransferencia(pai: HWND, texto: string): bool =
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
    falar("Não há texto para copiar.")
    return false
  if paraAreaDeTransferencia(pai, t):
    falar("Copiado.")
    return true
  falar("Não foi possível copiar.")
  false

# ---------------------------------------------------------------------------------------------
# Responder, editar, reagir, fixar, favoritar, salvar, denunciar
# ---------------------------------------------------------------------------------------------

proc cancelarModoEnvio*() =
  modoEnvio = meNormal
  alvoEnvioId = ""

proc enviarResposta*(chatId, msgId, texto: string, mencoesCsv: string = "") =
  var payload = chatId & SEP_CAMPO & (if ehGrupo(chatId): "1" else: "0") &
    SEP_CAMPO & msgId & SEP_CAMPO & texto
  if mencoesCsv.len > 0:
    payload &= SEP_CAMPO & mencoesCsv
  enviarComando(CMD_RESPONDER, payload)

proc enviarEdicao*(chatId, msgId, texto: string) =
  enviarComando(CMD_EDITAR, chatId & SEP_CAMPO & msgId & SEP_CAMPO & texto)

proc reagirMsg*(chatId, msgId, emoji: string) =
  ## emoji vazio = remover a reação.
  enviarComando(CMD_REAGIR, chatId & SEP_CAMPO & msgId & SEP_CAMPO & emoji)
  falar(if emoji.len > 0: "Reagindo." else: "Removendo reação.")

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
  if n == 1: "1 mensagem fixada" else: $n & " mensagens fixadas"

proc linhaFixada*(f: MsgFixada): string =
  (if f.remetente.len > 0: f.remetente else: "Contato") & ": " & f.previa

proc previaCurta(t: string): string =
  result = t.replace("\n", " ").strip()
  if result.len > 80:
    var n = 80
    while n > 0 and (ord(result[n]) and 0xC0) == 0x80: dec n   # não corta no meio de um caractere UTF-8
    result = result[0 ..< n] & "..."
  if result.len == 0: result = "Mensagem"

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
  ## Diálogo acessível: texto, três opções marcáveis (setas), "Fixar" (Enter) e "Cancelar" (Esc).
  ## Abre com "7 dias" marcado, como no WhatsApp.
  const rotulos = ["24 horas", "7 dias", "Sempre"]
  const pergunta = "Escolha por quanto tempo a mensagem vai ficar fixada"
  var rp: RECT
  discard GetWindowRect(pai, rp.addr)
  let larg = 440
  let alt = 280
  let x = rp.left + ((rp.right - rp.left) - larg) div 2
  let y = rp.top + ((rp.bottom - rp.top) - alt) div 2
  let dlg = CreateWindowExW(WS_EX_DLGMODALFRAME or WS_EX_TOPMOST, "#32770", "Fixar mensagem",
    WS_POPUP or WS_CAPTION or WS_SYSMENU or WS_VISIBLE, x.int32, y.int32, larg.int32, alt.int32, pai, 0, 0, nil)
  if dlg == 0:
    falar("Não foi possível abrir a escolha de duração.")
    return dfNenhuma
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int

  template criar(classe: string, texto: string, estilo: untyped, px, py, pw, ph: int): HWND =
    CreateWindowExW(0, classe, texto, estilo, px.int32, py.int32, pw.int32, ph.int32, dlg, 0, 0, nil)

  let lbl = criar("STATIC", pergunta, WS_CHILD or WS_VISIBLE or SS_LEFT, 16, 14, cw - 32, 44)
  let r24 = criar("BUTTON", rotulos[0], WS_CHILD or WS_VISIBLE or WS_TABSTOP or WS_GROUP or BS_AUTORADIOBUTTON, 28, 66, cw - 56, 26)
  let r7  = criar("BUTTON", rotulos[1], WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_AUTORADIOBUTTON, 28, 96, cw - 56, 26)
  let rSe = criar("BUTTON", rotulos[2], WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_AUTORADIOBUTTON, 28, 126, cw - 56, 26)
  let bw = 120
  let btnOk = criar("BUTTON", "Fixar", WS_CHILD or WS_VISIBLE or WS_TABSTOP or WS_GROUP or BS_DEFPUSHBUTTON, cw - 16 - bw * 2 - 10, ch - 52, bw, 34)
  let btnCancel = criar("BUTTON", "Cancelar", WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_PUSHBUTTON, cw - 16 - bw, ch - 52, bw, 34)
  let radios = [r24, r7, rSe]
  for h in [lbl, r24, r7, rSe, btnOk, btnCancel]:
    if h != 0: discard SendMessageW(h, WM_SETFONT, cast[WPARAM](GetStockObject(DEFAULT_GUI_FONT)), TRUE)
  discard SendMessageW(r7, BM_SETCHECK, 1, 0)

  proc escolhido(): DuracaoFixar =
    if SendMessageW(r24, BM_GETCHECK, 0, 0) == 1: df24h
    elif SendMessageW(rSe, BM_GETCHECK, 0, 0) == 1: dfSempre
    else: df7d

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(r7)
  falar(pergunta & ". 7 dias, marcado. Use as setas para escolher, Enter para fixar, Esc para cancelar.")

  var res = dfNenhuma
  var ultimaFala = "7 dias, marcado"   # já dito na abertura
  var msg: MSG
  while IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      let foco = GetFocus()
      if msg.wParam == VK_ESCAPE or (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4): break
      if msg.wParam == VK_RETURN or (msg.wParam == VK_SPACE and (foco == btnOk or foco == btnCancel)):
        if foco != btnCancel: res = escolhido()
        break
    if msg.message == WM_LBUTTONUP and msg.hwnd == btnOk:
      res = escolhido()
      break
    if msg.message == WM_LBUTTONUP and msg.hwnd == btnCancel: break
    if IsDialogMessage(dlg, msg.addr) != 0:
      # Tab, setas e Espaço: o Windows move o foco (e marca a opção). Sempre fala o novo foco com o estado
      # ("24 horas, marcado" / "desmarcado"), como "Selecionada"/"Desmarcada" no Ctrl+Espaço da lista.
      if msg.message == WM_KEYDOWN and msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM, VK_LEFT.WPARAM,
                                                      VK_RIGHT.WPARAM, VK_TAB.WPARAM, VK_SPACE.WPARAM]:
        let nf = GetFocus()
        var fala = ""
        for i, h in radios:
          if nf == h: fala = rotulos[i] & (if SendMessageW(h, BM_GETCHECK, 0, 0) == 1: ", marcado" else: ", desmarcado")
        if nf == btnOk: fala = "Fixar"
        elif nf == btnCancel: fala = "Cancelar"
        if fala.len > 0 and (fala != ultimaFala or msg.wParam == VK_SPACE.WPARAM):
          falar(fala)
          ultimaFala = fala
    else:
      discard TranslateMessage(msg.addr)
      discard DispatchMessage(msg.addr)

  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)
  res

proc desafixarMsg*(chatId, id: string) =
  if chatId.len == 0 or id.len == 0:
    falar("Não foi possível desafixar esta mensagem.")
    return
  enviarComando(CMD_FIXAR, chatId & SEP_CAMPO & id & SEP_CAMPO & "0" & SEP_CAMPO & "" & SEP_CAMPO & "")
  removerFixada(id)   # estado local na hora; se o servidor recusar, EV_FIXADAS devolve o real
  falar("Desafixando.")

proc fixarMsg*(pai: HWND, chatId: string, m: MsgUi) =
  ## Opção "Fixar"/"Desafixar" do menu. Já fixada: desafixa. Senão: no limite de 4 pergunta se
  ## substitui a mais antiga; depois pergunta a duração (24 horas, 7 dias ou Sempre) e envia.
  if chatId.len == 0 or m.id.len == 0:
    falar("Não foi possível fixar esta mensagem.")
    return
  if estaFixada(m.id):
    desafixarMsg(chatId, m.id)
    return
  if ehApagada(m):
    falar("Não é possível fixar uma mensagem apagada.")
    return
  var substituir = ""
  if fixadasChat.len >= LIMITE_FIXADAS:
    let velha = fixadasChat[^1]
    let quem = if velha.remetente.len > 0: velha.remetente else: "contato"
    let pergunta = "Você já tem " & $LIMITE_FIXADAS & " mensagens fixadas. Substituir a mais antiga, de " &
                   quem & ", pela nova?"
    falar(pergunta)
    if MessageBoxW(pai, pergunta, "Fixar mensagem", MB_YESNO or MB_ICONQUESTION) != IDYES:
      falar("Cancelado.")
      return
    substituir = velha.id
  let dur = escolherDuracaoFixar(pai)
  if dur == dfNenhuma:
    falar("Cancelado.")
    return
  let (cod, seg) = case dur
    of df24h: ("24h", 86400'i64)
    of dfSempre: ("sempre", 0'i64)
    else: ("7d", 604800'i64)
  enviarComando(CMD_FIXAR, chatId & SEP_CAMPO & m.id & SEP_CAMPO & "1" & SEP_CAMPO & cod & SEP_CAMPO & substituir)
  # Estado local imediato (o rótulo do menu já vira "Desafixar"); EV_FIXADAS confirma ou corrige.
  if substituir.len > 0: removerFixada(substituir)
  let agora = agoraSeg()
  fixadasChat.insert(MsgFixada(id: m.id, remetente: (if m.euMesmo: "Você" elif m.remetente.len > 0: m.remetente else: "Contato"),
                               previa: previaCurta(m.texto), fixadoEm: agora, expiraEm: (if seg > 0: agora + seg else: 0'i64)), 0)
  falar("Fixando.")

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
  falar(if favoritar: "Favoritando." else: "Removendo dos favoritos.")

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
# Salvar mídia: a pessoa escolhe a pasta na janela do Windows (como no WhatsApp oficial). Se fechar
# sem escolher, o arquivo vai para Downloads, o padrão. A janela abre aqui, no thread da interface;
# o thread do WPPConnect só recebe o caminho já escolhido.
# ---------------------------------------------------------------------------------------------
type
  InfoPasta = object                    ## BROWSEINFOW (mesmo layout do Windows)
    hwndOwner: HWND
    pidlRoot: pointer
    pszDisplayName: pointer
    lpszTitle: pointer
    ulFlags: UINT
    lpfn: pointer
    lParam: LPARAM
    iImage: int32

const
  BIF_SO_PASTAS_FS = 0x00000001         ## BIF_RETURNONLYFSDIRS
  BIF_CAIXA_TEXTO  = 0x00000010         ## BIF_EDITBOX: dá para digitar o caminho
  BIF_ESTILO_NOVO  = 0x00000040         ## BIF_NEWDIALOGSTYLE: com "Nova pasta" e redimensionável
  BFFM_INICIADO    = 1                  ## BFFM_INITIALIZED
  BFFM_DEFINIR_SEL = 0x0467             ## BFFM_SETSELECTIONW (WM_USER + 103)

proc shEscolherPasta(bi: ptr InfoPasta): pointer
  {.stdcall, dynlib: "shell32", importc: "SHBrowseForFolderW".}
proc shCaminhoDaLista(pidl: pointer, caminho: pointer): WINBOOL
  {.stdcall, dynlib: "shell32", importc: "SHGetPathFromIDListW".}
proc liberarTarefaCom(p: pointer) {.stdcall, dynlib: "ole32", importc: "CoTaskMemFree".}
proc iniciarCom(reservado: pointer, modelo: uint32): int32
  {.stdcall, dynlib: "ole32", importc: "CoInitializeEx".}
proc encerrarCom() {.stdcall, dynlib: "ole32", importc: "CoUninitialize".}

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

proc aoIniciarEscolhaPasta(hwnd: HWND, msg: UINT, lp: LPARAM, inicial: LPARAM): int32 {.stdcall.} =
  ## Abre a janela já posicionada na pasta Downloads.
  if msg.int == BFFM_INICIADO and inicial.int != 0:
    discard SendMessageW(hwnd, BFFM_DEFINIR_SEL.UINT, 1.WPARAM, inicial)
  0

proc escolherPastaSalvar(pai: HWND): string =
  ## Caminho da pasta escolhida; "" se a pessoa fechou ou cancelou sem escolher (vale Downloads).
  var inicial: array[MAX_PATH + 1, uint16]
  var exibicao: array[MAX_PATH + 1, uint16]
  var titulo: array[64, uint16]
  var caminho: array[MAX_PATH + 1, uint16]
  paraWide(getHomeDir() / "Downloads", addr inicial[0], inicial.len)
  paraWide("Salvar", addr titulo[0], titulo.len)
  var bi: InfoPasta
  bi.hwndOwner = pai
  bi.pszDisplayName = addr exibicao[0]
  bi.lpszTitle = addr titulo[0]
  bi.ulFlags = (BIF_SO_PASTAS_FS or BIF_CAIXA_TEXTO or BIF_ESTILO_NOVO).UINT
  bi.lpfn = cast[pointer](aoIniciarEscolhaPasta)
  bi.lParam = cast[LPARAM](addr inicial[0])
  let hrCom = iniciarCom(nil, 2'u32)      # 2 = COINIT_APARTMENTTHREADED   # a janela de pastas pede COM no thread
  try:
    let pidl = shEscolherPasta(addr bi)
    if pidl == nil: return ""
    try:
      if shCaminhoDaLista(pidl, addr caminho[0]) != 0: result = deWide(addr caminho[0])
    finally:
      liberarTarefaCom(pidl)
  finally:
    if hrCom >= 0: encerrarCom()

proc nomeDaPasta(p: string): string =
  result = extractFilename(p)
  if result.len == 0: result = p        # raiz de unidade (ex.: D:\)

proc salvarMidia*(m: MsgUi, pai: HWND = 0) =
  if m.id.len == 0: return
  let dono = if pai != 0: pai else: GetForegroundWindow()
  let pasta = escolherPastaSalvar(dono)
  enviarComando(CMD_SALVAR_MIDIA, m.id & SEP_CAMPO & pasta)
  falar("Salvando na pasta " & (if pasta.len > 0: nomeDaPasta(pasta) else: "Downloads") & ".")

proc denunciarMsg*(pai: HWND, chatId: string, m: MsgUi): bool =
  let quem = if m.remetente.len > 0: m.remetente else: "este contato"
  let pergunta = "Denunciar esta mensagem de " & quem & " ao WhatsApp?"
  falar(pergunta)
  if MessageBoxW(pai, pergunta, "Denunciar", MB_YESNO or MB_ICONQUESTION) != IDYES:
    falar("Cancelado.")
    return false
  enviarComando(CMD_DENUNCIAR, chatId & SEP_CAMPO & m.id)
  falar("Denunciando.")
  true
