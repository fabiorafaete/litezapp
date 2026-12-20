## LiteZapp — regras dos sons: qual arquivo toca em cada situação, liga/desliga e volume.
## Aqui só ficam as REGRAS. A tela para trocar/gerenciar os sons virá em outro arquivo e usa as
## procs exportadas daqui (definirSom, definirAtivo, definirVolume, listarArquivosSons...).
##
## Os arquivos de som ficam na pasta "sounds", ao lado do programa. A escolha de cada som fica em
## sons.cfg, na pasta de dados do usuário (criado com os padrões se não existir). Sons marcados como não trocáveis na tabela
## `regras` são nativos do aplicativo: o sons.cfg não consegue mudá-los.
## Sons NATIVOS (k70, k69, k67, new-message-1, ringback_tone, k4q) vão embutidos no executável (staticRead) e são
## gravados numa pasta interna de sistema na primeira vez que tocam; o usuário não os vê nem os apaga. Cada um tem
## só o liga/desliga (sons.cfg, chave "<nome>.ativo"). Os arquivos ficam em sons_sistema/, ao lado deste .nim.
## O toque da ligação RECEBIDA (k5b.ogg) é externo: fica em sounds/, ao lado do programa, e pode ser trocado.
##
## Sons da ligação (somChamada*): uma máquina de estados só, para nunca haver dois sons de ligação juntos nem um
## toque preso: chamando (ringback_tone em loop, começa no instante do pedido), recebendo (k5b em loop) e fim
## (k4q uma vez por ligação, depois de parar qualquer loop; dois avisos de fim seguidos não repetem).
## Só a thread da interface usa este módulo.
import winim/lean
import std/[os, strutils, times]
import app_data, app_log

type
  Som* = enum
    sMensagem   ## mensagem de conversa individual
    sGrupo      ## mensagem de grupo
    sAway       ## message_background (sounds/): any message that arrives while the window is not in use
    sLigacao    ## k5b (sounds/, trocável): toque da ligação recebida, em loop (somChamadaIniciar)
    sEnviada         ## nativo k70: mensagem enviada com sucesso (pendente por falta de internet não toca)
    sGravacaoInicio  ## nativo k69: começou a gravar mensagem de voz
    sGravacaoEnvio   ## nativo k67: terminou a gravação e o áudio segue para envio
    sNovaNaConversa  ## nativo new-message-1: mensagem nova na conversa aberta
    sChamando        ## nativo ringback_tone: ligação feita, esperando atender (loop)
    sChamadaFim      ## nativo k4q: ligação encerrada por qualquer motivo (uma vez)
    sCarregando      ## nativo loading: uma vez, ao começar a sincronizar as conversas
    sConversasProntas ## nativo loaded_conversations: uma vez, quando o download das conversas termina
    sProximoAudio    ## nativo ptt_middle_fast (WhatsApp): o próximo áudio começou a tocar sozinho
    sFimAudios       ## nativo ptt_end_fast (WhatsApp): acabou a sequência de áudios
    sMudo            ## nativo wa_call_mute (WhatsApp): você desligou o microfone na ligação
    sDesmudo         ## nativo wa_call_unmute (WhatsApp): você ligou o microfone na ligação
    sConectou        ## nativo wa_call_connect (WhatsApp): a ligação foi atendida
    sSemResposta     ## nativo wa_call_timeout (WhatsApp): ligação feita que ninguém atendeu (no lugar do k4q)
    sRedeFraca       ## nativo poor_network (WhatsApp): a conexão da ligação caiu e está reconectando
    sEntrouChamada   ## nativo wa_call_join (WhatsApp): alguém entrou na ligação
    sSaiuChamada     ## nativo wa_call_leave (WhatsApp): alguém saiu da ligação
    sLigacaoGrupo    ## nativo incoming_group_call_ringtone (WhatsApp): toque da ligação de grupo recebida (loop)
    sCancelarGravacao ## nativo wa_ptt_quick_cancel (WhatsApp): gravação de voz descartada
    sPararGravacao   ## nativo wa_ptt_stop_record (WhatsApp): gravação parada para ouvir antes de enviar

  RegraSom = object
    chave: string      ## nome da linha no sons.cfg
    padrao: string     ## arquivo (com ou sem extensão) usado quando o sons.cfg não escolhe outro
    trocavel: bool     ## false = som nativo do aplicativo, o usuário não troca
    cooldown: float    ## segundos mínimos entre dois toques do mesmo som (rajada de mensagens)
    nativo: bool       ## true = arquivo embutido no executável (padrão = nome do arquivo embutido)

  EscolhaSom = object
    arquivo: string    ## "" = usar o padrão
    ativo: bool

const
  regras: array[Som, RegraSom] = [
    sMensagem: RegraSom(chave: "mensagem", padrao: "new-message-3", trocavel: true, cooldown: 0.8),   # i18n-ok: chave do sons.cfg
    sGrupo:    RegraSom(chave: "grupo",    padrao: "new-message-3", trocavel: true, cooldown: 0.8),   # i18n-ok: chave do sons.cfg
    sAway:     RegraSom(chave: "fora_da_janela", padrao: "message_background.ogg", trocavel: true, cooldown: 0.8),
    sLigacao:  RegraSom(chave: "ligacao",  padrao: "k5b.ogg",       trocavel: true, cooldown: 0.0),
    sEnviada:        RegraSom(chave: "enviada",         padrao: "k70.ogg",           trocavel: false, cooldown: 0.0, nativo: true),
    sGravacaoInicio: RegraSom(chave: "gravacao_inicio", padrao: "k69.m4a",           trocavel: false, cooldown: 0.0, nativo: true),
    sGravacaoEnvio:  RegraSom(chave: "gravacao_envio",  padrao: "k67.m4a",           trocavel: false, cooldown: 0.0, nativo: true),
    sNovaNaConversa: RegraSom(chave: "nova_conversa",   padrao: "new-message-1.wav", trocavel: false, cooldown: 0.8, nativo: true),
    sChamando:       RegraSom(chave: "chamando",        padrao: "ringback_tone.ogg", trocavel: false, cooldown: 0.0, nativo: true),
    sChamadaFim:     RegraSom(chave: "chamada_fim",     padrao: "k4q.ogg",           trocavel: false, cooldown: 0.0, nativo: true),
    sCarregando:     RegraSom(chave: "carregando",      padrao: "loading.mp3",       trocavel: false, cooldown: 0.0, nativo: true),   # i18n-ok: chave do sons.cfg
    sConversasProntas: RegraSom(chave: "conversas_prontas", padrao: "loaded_conversations.mp3", trocavel: false, cooldown: 0.0, nativo: true),
    sProximoAudio:   RegraSom(chave: "proximo_audio",   padrao: "ptt_middle_fast.m4a", trocavel: false, cooldown: 0.0, nativo: true),
    sFimAudios:      RegraSom(chave: "fim_audios",      padrao: "ptt_end_fast.m4a",    trocavel: false, cooldown: 0.0, nativo: true),
    sMudo: RegraSom(chave: "mudo", padrao: "wa_call_mute.m4a", trocavel: false, cooldown: 0.0, nativo: true),
    sDesmudo: RegraSom(chave: "desmudo", padrao: "wa_call_unmute.m4a", trocavel: false, cooldown: 0.0, nativo: true),
    sConectou: RegraSom(chave: "ligacao_conectou", padrao: "wa_call_connect.m4a", trocavel: false, cooldown: 0.0, nativo: true),
    sSemResposta: RegraSom(chave: "sem_resposta", padrao: "wa_call_timeout.m4a", trocavel: false, cooldown: 0.0, nativo: true),
    sRedeFraca: RegraSom(chave: "rede_fraca", padrao: "poor_network.m4a", trocavel: false, cooldown: 0.0, nativo: true),
    sEntrouChamada: RegraSom(chave: "entrou_chamada", padrao: "wa_call_join.m4a", trocavel: false, cooldown: 0.0, nativo: true),
    sSaiuChamada: RegraSom(chave: "saiu_chamada", padrao: "wa_call_leave.m4a", trocavel: false, cooldown: 0.0, nativo: true),
    sLigacaoGrupo: RegraSom(chave: "ligacao_grupo", padrao: "incoming_group_call_ringtone.ogg", trocavel: false, cooldown: 0.0, nativo: true),
    sCancelarGravacao: RegraSom(chave: "cancelar_gravacao", padrao: "wa_ptt_quick_cancel.m4a", trocavel: false, cooldown: 0.0, nativo: true),
    sPararGravacao: RegraSom(chave: "parar_gravacao", padrao: "wa_ptt_stop_record.ogg", trocavel: false, cooldown: 0.0, nativo: true)]
  SONS_LIGACAO = {sLigacao, sChamando, sChamadaFim}   ## usam o volume da ligação
  # Arquivos embutidos no executável (caminho relativo a este .nim).
  DIR_SONS_SISTEMA = currentSourcePath().parentDir() / "system_sounds"   # sempre ao lado deste .nim, em qualquer PC
  BYTES_K70 = staticRead(DIR_SONS_SISTEMA / "k70.ogg")
  BYTES_K69 = staticRead(DIR_SONS_SISTEMA / "k69.m4a")
  BYTES_K67 = staticRead(DIR_SONS_SISTEMA / "k67.m4a")
  BYTES_NEW1 = staticRead(DIR_SONS_SISTEMA / "new-message-1.wav")
  BYTES_RINGBACK = staticRead(DIR_SONS_SISTEMA / "ringback_tone.ogg")
  BYTES_K4Q = staticRead(DIR_SONS_SISTEMA / "k4q.ogg")
  BYTES_LOADING = staticRead(DIR_SONS_SISTEMA / "loading.mp3")
  BYTES_CONVERSAS = staticRead(DIR_SONS_SISTEMA / "loaded_conversations.mp3")
  BYTES_PROXIMO = staticRead(DIR_SONS_SISTEMA / "ptt_middle_fast.m4a")
  BYTES_FIM_AUDIOS = staticRead(DIR_SONS_SISTEMA / "ptt_end_fast.m4a")
  BYTES_MUDO = staticRead(DIR_SONS_SISTEMA / "wa_call_mute.m4a")
  BYTES_DESMUDO = staticRead(DIR_SONS_SISTEMA / "wa_call_unmute.m4a")
  BYTES_CONECTOU = staticRead(DIR_SONS_SISTEMA / "wa_call_connect.m4a")
  BYTES_SEM_RESPOSTA = staticRead(DIR_SONS_SISTEMA / "wa_call_timeout.m4a")
  BYTES_REDE_FRACA = staticRead(DIR_SONS_SISTEMA / "poor_network.m4a")
  BYTES_ENTROU = staticRead(DIR_SONS_SISTEMA / "wa_call_join.m4a")
  BYTES_SAIU = staticRead(DIR_SONS_SISTEMA / "wa_call_leave.m4a")
  BYTES_LIG_GRUPO = staticRead(DIR_SONS_SISTEMA / "incoming_group_call_ringtone.ogg")
  BYTES_CANCELAR_GRAV = staticRead(DIR_SONS_SISTEMA / "wa_ptt_quick_cancel.m4a")
  BYTES_PARAR_GRAV = staticRead(DIR_SONS_SISTEMA / "wa_ptt_stop_record.ogg")
  # Also in sounds/, where the person can see and replace it. This copy is for whoever updated: an update only brings
  # the program and the DLLs.
  BYTES_AWAY = staticRead(currentSourcePath().parentDir().parentDir().parentDir() / "sounds" / "message_background.ogg")
  EXTENSOES = [".wav", ".mp3", ".wma", ".m4a", ".ogg"]   ## ordem de procura quando o nome vem sem extensão
  ALIAS_MCI = "lzsom"
  ALIAS_MCI_PREVIA = "lzprevia"   ## separado: a prévia das Configurações não corta um aviso de verdade
  LIMITE_PREVIA_SEG* = 6          ## a prévia para sozinha aqui (o tom de chamada tem 12 s; cabem dois toques)

var
  tocadorSistema*: proc(caminho: string, volume: int): bool = nil
    ## Quem toca os sons nativos (m4a/ogg/wav). O audio.nim registra o seu aqui; sem ele cai no MCI.
  tocadorLoop*: proc(caminho: string, volume: int): bool = nil
    ## O audio.nim registra aqui quem toca em LOOP sem emenda (um por vez; tocar outro troca o anterior).
  pararTocadorLoop*: proc() = nil
    ## ...e quem para esse loop na hora.
  tocadorPrevia*: proc(caminho: string, volume, limiteSeg: int): bool = nil
    ## O audio.nim registra aqui quem toca a prévia das Configurações (uma por vez, cortada em limiteSeg).
  pararTocadorPrevia*: proc() = nil
    ## ...e quem a para na hora.
  caminhoNativoGuardado: array[Som, string]   ## evita consultar o disco a cada toque
  escolhas: array[Som, EscolhaSom]
  volumeGeral = 100                    ## 0..100
  volLigacao = 100                     ## 0..100, só para sLigacao (toque da ligação recebida)
  configCarregada = false
  ultimoToque: array[Som, float]

proc mciSendStringW(cmd: LPCWSTR, ret: LPWSTR, tamRet: UINT, hwndCb: HWND): DWORD
  {.stdcall, dynlib: "winmm", importc: "mciSendStringW".}

proc pastaSons*(): string =
  let appDir = getAppDir()
  for cand in [appDir / "sounds", parentDir(appDir) / "sounds"]:
    if dirExists(cand): return cand
  if extractFilename(appDir).toLowerAscii() == "bin":
    return parentDir(appDir) / "sounds"
  appDir / "sounds"
proc arquivoConfig(): string = dirDados() / "sons.cfg"

proc bringOldChoices*(old, current: string) =
  ## The choices used to live beside the program, in sounds/sons.cfg. The first time, they come to the user's folder.
  if not fileExists(current) and fileExists(old): copyFile(old, current)

proc nomeSeguro(nome: string): string =
  ## Só o nome do arquivo, nunca um caminho: o sons.cfg não pode apontar para fora da pasta sounds.
  result = extractFilename(nome.strip())
  if result == ".." or result == ".": result = ""

proc acharArquivo(nome: string): string =
  ## Caminho completo do arquivo em sounds, ou "" se não existir.
  let n = nomeSeguro(nome)
  if n.len == 0: return ""
  let pasta = pastaSons()
  if splitFile(n).ext.len > 0:
    let c = pasta / n
    return (if fileExists(c): c else: "")
  for ext in EXTENSOES:
    let c = pasta / (n & ext)
    if fileExists(c): return c
  ""

proc pastaSistemaSons(): string = getTempDir() / "LiteZapp_sons_sistema"

proc bytesEmbutidos(nome: string): string =
  case nome
  of "k70.ogg": BYTES_K70
  of "message_background.ogg": BYTES_AWAY
  of "k69.m4a": BYTES_K69
  of "k67.m4a": BYTES_K67
  of "new-message-1.wav": BYTES_NEW1
  of "ringback_tone.ogg": BYTES_RINGBACK
  of "k4q.ogg": BYTES_K4Q
  of "loading.mp3": BYTES_LOADING
  of "loaded_conversations.mp3": BYTES_CONVERSAS
  of "ptt_middle_fast.m4a": BYTES_PROXIMO
  of "ptt_end_fast.m4a": BYTES_FIM_AUDIOS
  of "wa_call_mute.m4a": BYTES_MUDO
  of "wa_call_unmute.m4a": BYTES_DESMUDO
  of "wa_call_connect.m4a": BYTES_CONECTOU
  of "wa_call_timeout.m4a": BYTES_SEM_RESPOSTA
  of "poor_network.m4a": BYTES_REDE_FRACA
  of "wa_call_join.m4a": BYTES_ENTROU
  of "wa_call_leave.m4a": BYTES_SAIU
  of "incoming_group_call_ringtone.ogg": BYTES_LIG_GRUPO
  of "wa_ptt_quick_cancel.m4a": BYTES_CANCELAR_GRAV
  of "wa_ptt_stop_record.ogg": BYTES_PARAR_GRAV
  else: ""

proc caminhoNativo(nome: string): string =
  ## Caminho do som nativo: versão baixada (atualizacao remota) se existir; senão a embutida, gravada
  ## na pasta de sistema quando falta ou tem tamanho diferente. "" se não foi possível.
  try:
    let baixado = pastaSistemaSons() / "atualizados" / nome
    if fileExists(baixado): return baixado
    let dados = bytesEmbutidos(nome)
    if dados.len == 0: return ""
    let destino = pastaSistemaSons() / nome
    if not fileExists(destino) or getFileSize(destino) != dados.len.int64:
      createDir(pastaSistemaSons())
      writeFile(destino, dados)
    result = destino
  except Exception:
    registrarExcecao("Erro ao preparar som nativo " & nome)
    result = ""

proc caminhosSonsNativos*(): seq[string] =
  ## Caminhos (já gravados na pasta de sistema) de todos os sons nativos, e o do toque da ligação recebida,
  ## para o audio.nim pré-carregar: o toque e o tom de chamada saem sem atraso.
  for s in Som:
    if regras[s].nativo:
      let c = caminhoNativo(regras[s].padrao)
      if c.len > 0: result.add c
  let toque = acharArquivo(regras[sLigacao].padrao)
  if toque.len > 0: result.add toque


proc escolhasPadrao() =
  for s in Som:
    escolhas[s] = EscolhaSom(arquivo: "", ativo: true)
  volumeGeral = 100
  volLigacao = 100

proc salvarConfigSons*() =
  ## Grava o sons.cfg. Nunca levanta erro: falha só vai para o log.
  try:
    var t = "# LiteZapp - sons. Nome do arquivo na pasta sounds (a extensão é opcional).\n"   # i18n-ok: cabeçalho do arquivo sons.cfg
    t.add "volume=" & $volumeGeral & "\n"
    t.add "volume_ligacao=" & $volLigacao & "\n"
    for s in Som:
      let r = regras[s]
      if r.trocavel:
        t.add r.chave & "=" & (if escolhas[s].arquivo.len > 0: escolhas[s].arquivo else: r.padrao) & "\n"
      t.add r.chave & ".ativo=" & (if escolhas[s].ativo: "1" else: "0") & "\n"
    writeFile(arquivoConfig(), t)
  except Exception:
    registrarExcecao("Erro ao salvar sons.cfg")

proc carregarConfigSons*() =
  ## Lê o sons.cfg; se não existe, cria com os padrões. Chamar uma vez na inicialização
  ## (tocarSom também chama, caso ninguém tenha chamado).
  configCarregada = true
  escolhasPadrao()
  try:
    createDir(pastaSons())
    bringOldChoices(pastaSons() / "sons.cfg", arquivoConfig())
    if not fileExists(arquivoConfig()):
      salvarConfigSons()
      return
    for linha in readFile(arquivoConfig()).splitLines():
      let l = linha.strip()
      if l.len == 0 or l[0] == '#': continue
      let p = l.find('=')
      if p <= 0: continue
      let chave = l[0 ..< p].strip().toLowerAscii()
      let valor = l[p + 1 .. ^1].strip()
      if chave == "volume":
        try: volumeGeral = max(0, min(100, parseInt(valor)))
        except ValueError: discard
        continue
      if chave == "volume_ligacao":
        try: volLigacao = max(0, min(100, parseInt(valor)))
        except ValueError: discard
        continue
      for s in Som:
        let r = regras[s]
        if r.trocavel and chave == r.chave:          # som nativo: o arquivo de configuração não troca o arquivo
          escolhas[s].arquivo = (if valor == r.padrao: "" else: nomeSeguro(valor))
        elif chave == r.chave & ".ativo":
          escolhas[s].ativo = valor != "0"
  except Exception:
    registrarExcecao("Erro ao ler sons.cfg")

proc garantirConfig() =
  if not configCarregada: carregarConfigSons()

# ---- Para a futura tela de gerenciar sons -------------------------------------------------------

proc listarArquivosSons*(): seq[string] =
  ## Arquivos de som disponíveis na pasta sounds (nomes, sem caminho).
  try:
    for tipo, caminho in walkDir(pastaSons()):
      if tipo == pcFile and splitFile(caminho).ext.toLowerAscii() in EXTENSOES:
        result.add extractFilename(caminho)
  except Exception:
    registrarExcecao("Erro ao listar sons")

proc somEhTrocavel*(s: Som): bool = regras[s].trocavel

proc arquivoDoSom*(s: Som): string =
  garantirConfig()
  if regras[s].trocavel and escolhas[s].arquivo.len > 0: escolhas[s].arquivo else: regras[s].padrao

proc somAtivo*(s: Som): bool =
  garantirConfig()
  escolhas[s].ativo

proc volumeSons*(): int =
  garantirConfig()
  volumeGeral

proc volumeLigacao*(): int =
  garantirConfig()
  volLigacao

proc definirSom*(s: Som, arquivo: string): bool =
  ## false se o som é nativo (não trocável) ou o nome é inválido.
  garantirConfig()
  if not regras[s].trocavel: return false
  let n = nomeSeguro(arquivo)
  if arquivo.strip().len > 0 and n.len == 0: return false
  escolhas[s].arquivo = n
  salvarConfigSons()
  true

proc definirAtivo*(s: Som, ativo: bool) =
  garantirConfig()
  escolhas[s].ativo = ativo
  salvarConfigSons()

proc definirVolume*(v: int) =
  garantirConfig()
  volumeGeral = max(0, min(100, v))
  salvarConfigSons()

proc definirVolumeLigacao*(v: int) =
  garantirConfig()
  volLigacao = max(0, min(100, v))
  salvarConfigSons()

# ---- Tocar --------------------------------------------------------------------------------------

proc pararSons*() =
  discard mciSendStringW("close " & ALIAS_MCI, nil, 0, 0)

proc pararPrevia*() =
  ## Corta a prévia das Configurações. Não mexe nos avisos nem nos sons da ligação.
  try:
    discard mciSendStringW("close " & ALIAS_MCI_PREVIA, nil, 0, 0)
    if pararTocadorPrevia != nil: pararTocadorPrevia()
  except Exception:
    registrarExcecao("Erro ao parar a prévia do som")

proc duracaoMci(alias: string): int =
  ## Duração em ms do arquivo aberto com `alias`; 0 se o Windows não informar.
  var buf: array[32, WCHAR]
  discard mciSendStringW("set " & alias & " time format milliseconds", nil, 0, 0)
  if mciSendStringW("status " & alias & " length", buf[0].addr, buf.len.UINT, 0) != 0: return 0
  try: parseInt(($cast[LPWSTR](buf[0].addr)).strip())
  except ValueError: 0

proc tocarArquivo(caminho: string, vol: int, alias = ALIAS_MCI, limiteSeg = 0): bool =
  ## Toca pelo MCI do Windows (wav, mp3, wma). Em segundo plano: volta na hora. Troca o que estava
  ## tocando no mesmo `alias`. `limiteSeg` > 0: para nesse ponto se o arquivo for mais longo.
  discard mciSendStringW("close " & alias, nil, 0, 0)
  if mciSendStringW("open \"" & caminho & "\" alias " & alias, nil, 0, 0) != 0:
    return false
  discard mciSendStringW("setaudio " & alias & " volume to " & $(vol * 10), nil, 0, 0)
  var comando = "play " & alias
  if limiteSeg > 0 and duracaoMci(alias) > limiteSeg * 1000:
    comando.add " from 0 to " & $(limiteSeg * 1000)
  if mciSendStringW(comando, nil, 0, 0) != 0:
    discard mciSendStringW("close " & alias, nil, 0, 0)
    return false
  true

proc caminhoDoSom(s: Som): string =
  ## Arquivo que toca para `s`: o nativo embutido, ou o escolhido em sounds/ com volta ao padrão se sumiu.
  if regras[s].nativo:
    if caminhoNativoGuardado[s].len == 0: caminhoNativoGuardado[s] = caminhoNativo(regras[s].padrao)
    return caminhoNativoGuardado[s]
  if regras[s].trocavel and escolhas[s].arquivo.len > 0:
    result = acharArquivo(escolhas[s].arquivo)
  if result.len == 0:
    result = acharArquivo(regras[s].padrao)
  if result.len == 0 and s == sAway:
    result = caminhoNativo(regras[s].padrao)

proc pedeMotorProprio(s: Som, caminho: string): bool =
  ## m4a/ogg não tocam pelo MCI: vão para o motor do audio.nim (que também toca os nativos).
  regras[s].nativo or splitFile(caminho).ext.toLowerAscii() in [".ogg", ".m4a"]

proc tocarSom*(s: Som) =
  ## Toca o som da situação `s`, respeitando ativo, volume e cooldown. Se o arquivo não existe ou o
  ## formato não toca, usa um aviso sonoro de reserva nos sons de mensagem (beep do Windows). Nunca
  ## levanta erro. Para ouvir um som nas Configurações, use tocarPrevia.
  try:
    garantirConfig()
    let vol = if s in SONS_LIGACAO: volLigacao else: volumeGeral
    if not escolhas[s].ativo or vol <= 0: return
    let agora = epochTime()
    if agora - ultimoToque[s] < regras[s].cooldown: return
    ultimoToque[s] = agora
    let caminho = caminhoDoSom(s)
    if regras[s].padrao.len == 0 and caminho.len == 0: return   # som ainda não definido: silêncio
    let tocou = caminho.len > 0 and
                (if pedeMotorProprio(s, caminho) and tocadorSistema != nil: tocadorSistema(caminho, vol)
                 else: tocarArquivo(caminho, vol))
    # Arquivo ausente ou formato que não toca: beep de reserva, mas só nos sons de mensagem. Os nativos
    # ficam em silêncio, senão o aviso soaria junto do toque do próprio WhatsApp.
    if not tocou and not regras[s].nativo: discard MessageBeep(MB_OK)
  except Exception:
    registrarExcecao("Erro ao tocar som")

proc tocarPrevia*(s: Som) =
  ## Configurações: toca `s` para o usuário ouvir. Sempre corta a prévia anterior (mesmo que `s` esteja
  ## desligado) e para sozinha em LIMITE_PREVIA_SEG. Sem cooldown: voltar ao mesmo som toca de novo.
  ## Arquivo que falta ou não toca: Beep do kernel32, que soa mesmo sem esquema de sons no Windows.
  pararPrevia()
  try:
    garantirConfig()
    let vol = if s in SONS_LIGACAO: volLigacao else: volumeGeral
    if not escolhas[s].ativo or vol <= 0: return
    let caminho = caminhoDoSom(s)
    let tocou = caminho.len > 0 and
                (if pedeMotorProprio(s, caminho) and tocadorPrevia != nil: tocadorPrevia(caminho, vol, LIMITE_PREVIA_SEG)
                 else: tocarArquivo(caminho, vol, ALIAS_MCI_PREVIA, LIMITE_PREVIA_SEG))
    if not tocou: discard Beep(750, 200)
  except Exception:
    registrarExcecao("Erro ao tocar a prévia do som")

# ---- Sons da ligação ------------------------------------------------------------------------------
type
  SomChamada* = enum
    scNenhum
    scChamando     ## ligação feita: ringback_tone em loop
    scRecebendo    ## ligação recebida: k5b em loop
    scRecebendoGrupo ## ligação de grupo recebida: toque de grupo do WhatsApp em loop

const
  LIMITE_LOOP_CHAMADA_SEG = 90.0   ## vigia: nenhum toque de ligação passa disto, mesmo que o aviso de fim se perca
  INTERVALO_BEEP_RESERVA_SEG = 2.5 ## toque sem arquivo (k5b removido de sounds/): beep do Windows repetido

var
  somChamadaAtual = scNenhum
  somChamadaDesde = 0.0
  beepReserva = false
  beepProx = 0.0
  fimJaTocado = true               ## k4q uma vez por ligação: rearmado quando um loop começa

proc somChamadaParar*() =
  ## Para o loop da ligação na hora (atender, recusar, encerrar...). Sem loop: nada (não corta outro som).
  if somChamadaAtual == scNenhum: return
  somChamadaAtual = scNenhum
  beepReserva = false
  try:
    if pararTocadorLoop != nil: pararTocadorLoop()
  except Exception:
    registrarExcecao("Erro ao parar o som da ligação")

proc somChamadaIniciar*(tipo: SomChamada) =
  ## Começa o loop de `tipo`, parando antes o que estiver tocando. Desligado nas Configurações: silêncio,
  ## mas o som de fim continua valendo para esta ligação.
  somChamadaParar()
  fimJaTocado = false
  if tipo == scNenhum: return
  try:
    garantirConfig()
    let s = case tipo
            of scChamando: sChamando
            of scRecebendoGrupo: sLigacaoGrupo
            else: sLigacao
    if not escolhas[s].ativo or volLigacao <= 0: return
    somChamadaAtual = tipo
    somChamadaDesde = epochTime()
    let caminho = caminhoDoSom(s)
    if caminho.len > 0 and tocadorLoop != nil and tocadorLoop(caminho, volLigacao): return
    beepReserva = true             # arquivo ausente ou sem motor de áudio: ainda assim avisa
    beepProx = 0.0
  except Exception:
    registrarExcecao("Erro ao tocar o som da ligação")

proc somChamadaFim*(semResposta = false) =
  ## Ligação encerrada (por qualquer motivo): para qualquer loop e toca o k4q uma única vez.
  ## `semResposta`: ligação feita que ninguém atendeu, toca o som de "não atendeu" do WhatsApp no lugar.
  somChamadaParar()
  if fimJaTocado: return
  fimJaTocado = true
  tocarSom(if semResposta: sSemResposta else: sChamadaFim)

proc somChamadaTick*() =
  ## A janela da ligação chama a cada ~250 ms: vigia do tempo máximo e beep de reserva.
  if somChamadaAtual == scNenhum: return
  let agora = epochTime()
  if agora - somChamadaDesde > LIMITE_LOOP_CHAMADA_SEG:
    somChamadaParar()
    return
  if beepReserva and agora >= beepProx:
    beepProx = agora + INTERVALO_BEEP_RESERVA_SEG
    discard MessageBeep(MB_ICONASTERISK)

