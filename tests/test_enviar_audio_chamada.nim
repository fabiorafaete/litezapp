# Prova de viabilidade: envia o áudio de um aplicativo para a ligação em andamento (call-share-audio).
# Use com o LiteZapp aberto e uma ligação JÁ INICIADA por esta versão (a mistura é preparada ao ligar/atender).
#   nim c --app:console -r tests/test_enviar_audio_chamada.nim <pid|nome.exe> [segundos] [nvda] [volume%]
# Ex.: tests\test_enviar_audio_chamada.exe Spotify.exe 30
# A saída é só texto, uma linha por mudança de estado (boa para o leitor de tela).
import std/[os, strutils, times, httpclient, json]
import winim/lean, winim/inc/tlhelp32
import sessao, chamadas, capturaprocesso

proc pidPorNome(nome: string): uint32 =
  let snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0)
  if snap == INVALID_HANDLE_VALUE: return 0
  defer: CloseHandle(snap)
  var pe: PROCESSENTRY32W
  pe.dwSize = DWORD(sizeof(pe))
  if Process32FirstW(snap, addr pe) == 0: return 0
  while true:
    if cmpIgnoreCase($cast[WideCString](addr pe.szExeFile[0]), nome) == 0:
      return uint32(pe.th32ProcessID)
    if Process32NextW(snap, addr pe) == 0: break

proc gerarToken(cliente: HttpClient, cfg: Config): string =
  let r = cliente.request(cfg.servidor & "/api/" & cfg.sessao & "/" & cfg.segredo & "/generate-token",
                          httpMethod = HttpPost, body = "{}")
  try: parseJson(r.body){"token"}.getStr() except CatchableError: ""

proc principal() =
  if paramCount() < 1:
    quit "uso: test_enviar_audio_chamada <pid|nome.exe> [segundos] [nvda] [volume%]"
  if not suportaCompartilharAudio():
    quit "este Windows (build " & $buildWindows() & ") não captura áudio por aplicativo; precisa do build " &
         $BUILD_MINIMO_CAPTURA_PROCESSO & " ou posterior (Windows 11)"
  let alvo = paramStr(1)
  let pid = if alvo.allCharsInSet(Digits): uint32(parseInt(alvo)) else: pidPorNome(alvo)
  if pid == 0: quit "processo não encontrado: " & alvo
  let segundos = if paramCount() >= 2: parseInt(paramStr(2)) else: 20
  var comNvda = false
  var volume = 1.0
  for i in 3 .. paramCount():
    let p = paramStr(i).toLowerAscii
    if p == "nvda": comNvda = true
    elif p.strip(chars = {'%'}).allCharsInSet(Digits): volume = parseInt(p.strip(chars = {'%'})) / 100

  let cfg = carregarConfig()
  if cfg.pastaServidor.len == 0: quit "não achei a pasta do wppconnect-server"
  let cliente = newHttpClient(timeout = 3000)
  defer: cliente.close()
  let token = gerarToken(cliente, cfg)
  if token.len == 0: quit "o servidor não gerou o token (o LiteZapp está aberto e conectado?)"
  cliente.headers = newHttpHeaders({"Content-Type": "application/json", "Authorization": "Bearer " & token})
  let url = cfg.servidor & "/api/" & cfg.sessao & "/call-share-audio"

  let codigo = iniciarCapturaCompartilhadaCodigo(pid)
  if codigo != 0: quit "falha ao capturar o PID " & $pid & ": código 0x" & toHex(uint32(cast[int32](codigo)))
  if comNvda:
    let pidNvda = pidPorNome("nvda.exe")
    if pidNvda == 0 or not iniciarCapturaCompartilhada(pidNvda, leitorTela = true):
      echo "aviso: não foi possível incluir o áudio do NVDA"
  echo "compartilhando o PID ", pid, (if comNvda: " com o NVDA" else: ""), " por ", segundos, " s, volume ",
       int(volume * 100), "%"

  var ultimoEstado = ""
  var enviados = 0
  let fim = epochTime() + float(segundos)
  while epochTime() < fim:
    sleep(50)
    if fonteCompartilhadaFechou():
      echo "o aplicativo compartilhado foi fechado"
      break
    let bloco = lerBlocoMisturado(volume, volume)
    if bloco.len == 0: continue
    var estado = ""
    try:
      let r = cliente.request(url, httpMethod = HttpPost, body = $dadosCompartilharAudio(bloco))
      let resp = parseJson(r.body){"response"}
      if r.code.int >= 400: estado = "o servidor recusou: código " & $r.code.int
      elif resp.isNil or not resp{"ok"}.getBool: estado = "o servidor não preparou a ponte de áudio (" &
                                                         (if resp.isNil: "resposta vazia" else: resp{"codigo"}.getStr) & ")"
      elif resp{"ouvindo"}.getBool: estado = "a ligação está recebendo o áudio compartilhado"
      else: estado = "o servidor recebe, mas a ligação não está puxando o áudio (ligação iniciada antes desta versão ou sem ligação)"
      inc enviados
    except CatchableError as ex:
      estado = "falha ao falar com o servidor: " & ex.msg
    if estado != ultimoEstado:
      echo estado
      ultimoEstado = estado

  try: discard cliente.request(url, httpMethod = HttpPost, body = $dadosPararCompartilhamento())
  except CatchableError: discard
  pararTodasCapturasCompartilhadas()
  echo "compartilhamento encerrado; blocos enviados: ", enviados

when isMainModule:
  principal()
