## Captura do áudio de um aplicativo (loopback WASAPI por processo) para compartilhar nas ligações.
## Sem dependência de tela: usado por audio.nim (encerrar o motor) e pela thread do servidor (wppapi).
## O C fica em loopback_processo.c; o áudio fica só em memória, nunca em arquivo.
import winim/lean

{.compile: "loopback_processo.c".}
{.passL: "-lole32".}

proc lz_audio_compartilhar_iniciar(slot: cint, processoId: cuint): cint {.importc, cdecl.}
proc lz_audio_compartilhar_ler(slot: cint, destino: pointer, maxBytes: csize_t): csize_t {.importc, cdecl.}
proc lz_audio_compartilhar_parar(slot: cint): cint {.importc, cdecl.}
proc lz_audio_compartilhar_ativo(slot: cint): cint {.importc, cdecl.}

const
  BUILD_MINIMO_CAPTURA_PROCESSO* = 20348   ## loopback por processo existe a partir deste build (Windows 11)
  TAXA_COMPARTILHADA* = 48000              ## Hz, igual à da ligação

proc slotCapturaCompartilhada(leitorTela: bool): cint =
  if leitorTela: 1 else: 0

proc buildWindows*(): int =
  ## Build real do Windows (RtlGetVersion não sofre o "manifesto de compatibilidade" do GetVersionEx).
  type RtlGetVersionProc = proc (info: ptr OSVERSIONINFOW): LONG {.stdcall, gcsafe.}
  let ntdll = GetModuleHandleW("ntdll.dll")
  if ntdll == 0: return 0
  let f = cast[RtlGetVersionProc](GetProcAddress(ntdll, "RtlGetVersion"))
  if f.isNil: return 0
  var info: OSVERSIONINFOW
  info.dwOSVersionInfoSize = DWORD(sizeof(info))
  if f(addr info) != 0: return 0
  int(info.dwBuildNumber)

proc suportaCompartilharAudio*(): bool =
  ## false no Windows 10 e anteriores: a opção deve ficar indisponível, com a explicação falada.
  buildWindows() >= BUILD_MINIMO_CAPTURA_PROCESSO

proc iniciarCapturaCompartilhadaCodigo*(processoId: uint32, leitorTela = false): int =
  ## 0 ou o código de falha (HRESULT da ativação WASAPI, ou negativo para erro de parâmetro/recurso).
  int(lz_audio_compartilhar_iniciar(slotCapturaCompartilhada(leitorTela), processoId.cuint))

proc iniciarCapturaCompartilhada*(processoId: uint32, leitorTela = false): bool =
  ## Captura o processo e a sua árvore (aplicativo ou leitor de tela); o áudio fica em memória até ser lido.
  iniciarCapturaCompartilhadaCodigo(processoId, leitorTela) == 0

proc lerCapturaCompartilhada*(destino: pointer, maxBytes: csize_t, leitorTela = false): csize_t =
  ## Lê PCM s16 estéreo a 48 kHz da fila circular. Retorna 0 quando ainda não há quadros.
  lz_audio_compartilhar_ler(slotCapturaCompartilhada(leitorTela), destino, maxBytes)

proc pararCapturaCompartilhada*(leitorTela = false) =
  discard lz_audio_compartilhar_parar(slotCapturaCompartilhada(leitorTela))

proc capturaCompartilhadaAtiva*(leitorTela = false): bool =
  lz_audio_compartilhar_ativo(slotCapturaCompartilhada(leitorTela)) == 1

proc fonteCompartilhadaFechou*(leitorTela = false): bool =
  ## O processo compartilhado terminou e a captura parou sozinha (avisar o usuário, manter a chamada).
  lz_audio_compartilhar_ativo(slotCapturaCompartilhada(leitorTela)) == 2

proc pararTodasCapturasCompartilhadas*() =
  pararCapturaCompartilhada()
  pararCapturaCompartilhada(true)

proc lerBlocoMisturado*(volumeApp, volumeLeitor: float): string =
  ## Junta o que já chegou do aplicativo e do leitor de tela em PCM s16 MONO 48 kHz (bytes little-endian),
  ## pronto para o POST call-share-audio. Volumes 0..2 (1 = original). "" quando não há áudio novo.
  ## O tamanho segue a fonte com mais quadros; a outra entra com silêncio no que faltar.
  const maxQuadros = TAXA_COMPARTILHADA div 2   # até 0,5 s por leitura
  var app = newSeq[int16](maxQuadros * 2)
  var leitor = newSeq[int16](maxQuadros * 2)
  let qApp = int(lerCapturaCompartilhada(addr app[0], csize_t(app.len * 2))) div 4
  let qLeitor = if capturaCompartilhadaAtiva(true):
                  int(lerCapturaCompartilhada(addr leitor[0], csize_t(leitor.len * 2), true)) div 4
                else: 0
  let n = max(qApp, qLeitor)
  if n == 0: return ""
  result = newString(n * 2)
  for i in 0 ..< n:
    var soma = 0.0
    if i < qApp: soma += (float(app[2*i]) + float(app[2*i+1])) * 0.5 * volumeApp
    if i < qLeitor: soma += (float(leitor[2*i]) + float(leitor[2*i+1])) * 0.5 * volumeLeitor
    let v = int16(clamp(soma, -32768.0, 32767.0))
    result[2*i] = char(uint16(v) and 0xFF)
    result[2*i+1] = char(uint16(v) shr 8)
