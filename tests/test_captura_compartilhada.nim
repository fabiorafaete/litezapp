# Prova de viabilidade: captura loopback por processo em memória (sem arquivo).
# Compilar e rodar (console):
#   nim c --app:console -r tests/test_captura_compartilhada.nim <pid|nome.exe> [segundos] [nvda]
# Ex.: tocar algo no Spotify e rodar com "Spotify.exe 5". Com "nvda" no fim, captura também o nvda.exe no slot do leitor.
import std/[os, strutils, times]
import winim/lean, winim/inc/tlhelp32
import capturaprocesso

proc pidPorNome(nome: string): uint32 =
  ## Primeiro processo com esse nome de executável (sem diferenciar maiúsculas).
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

proc pico(buf: openArray[int16], n: int): int =
  for i in 0 ..< n:
    let v = abs(int(buf[i]))
    if v > result: result = v

proc medir(rotulo: string, leitorTela: bool, segundos: int) =
  var buf = newSeq[int16](48000 * 2)
  var total = 0
  var maior = 0
  let fim = epochTime() + float(segundos)
  while epochTime() < fim:
    sleep(20)
    let n = int(lerCapturaCompartilhada(addr buf[0], csize_t(buf.len * 2), leitorTela))
    if n > 0:
      total += n
      maior = max(maior, pico(buf, n div 2))
  let seg = total / (48000 * 4)
  echo rotulo, ": ", total, " bytes (", formatFloat(seg, ffDecimal, 2), " s de áudio), pico ", maior, "/32767"

when isMainModule:
  if paramCount() < 1:
    quit "uso: test_captura_compartilhada <pid|nome.exe> [segundos] [nvda]"
  let alvo = paramStr(1)
  let pid = if alvo.allCharsInSet(Digits): uint32(parseInt(alvo)) else: pidPorNome(alvo)
  let segundos = if paramCount() >= 2: parseInt(paramStr(2)) else: 5
  let comNvda = paramCount() >= 3 and paramStr(3).toLowerAscii == "nvda"
  if pid == 0: quit "processo não encontrado: " & alvo
  let codigo = iniciarCapturaCompartilhadaCodigo(pid)
  if codigo != 0:
    quit "falha ao iniciar a captura do PID " & $pid & ": código 0x" & toHex(uint32(cast[int32](codigo)))
  var pidNvda = 0'u32
  if comNvda:
    pidNvda = pidPorNome("nvda.exe")
    if pidNvda == 0 or not iniciarCapturaCompartilhada(pidNvda, leitorTela = true):
      echo "aviso: não foi possível capturar o nvda.exe"
      pidNvda = 0
  echo "capturando PID ", pid, (if pidNvda != 0: " e nvda.exe PID " & $pidNvda else: ""), " por ", segundos, " s..."
  if pidNvda != 0:
    # Lê os dois slots em paralelo de forma simples: metade do tempo para cada medição seria injusto,
    # então mede o aplicativo e depois o leitor (o anel guarda até 3 s do leitor nesse intervalo).
    medir("aplicativo", false, segundos)
    medir("leitor de tela (até 3 s retidos)", true, 1)
  else:
    medir("aplicativo", false, segundos)
  if fonteCompartilhadaFechou(): echo "a fonte fechou durante a captura"
  pararTodasCapturasCompartilhadas()
  echo "capturas paradas: ", not capturaCompartilhadaAtiva() and not capturaCompartilhadaAtiva(true)
