## Troca do executável em uso, sem privilégio de administrador, com rollback automático.
## Tudo dentro da pasta do app (getAppDir()) — nunca fora da pasta do usuário, nunca pede elevação.
import std/os
import winim/lean
import registro
import i18n

const
  NOME_MARCADOR = "atualizacao_pendente.flag"
  NOME_EVENTO = "LitZapAtualizacaoOk"   # não trocar: a versão antiga espera este nome ao atualizar
  TIMEOUT_SAUDE_MS: DWORD = 8000

proc caminhoMarcador(): string = getAppDir() / NOME_MARCADOR
proc caminhoAtual(): string = getAppFilename()   # LiteZapp.exe (ou main.exe de quem atualizou de uma versão antiga)
proc caminhoAntigo(): string = getAppDir() / "main.old"   # nome fixo: a versão antiga e a nova precisam achar o mesmo arquivo

proc deveReverter*(eventoSinalizado: bool, marcadorPendente: bool): bool =
  ## Decisão pura (testável sem tocar em arquivo nenhum): só reverte se havia uma troca pendente
  ## e a nova versão não confirmou que chegou numa tela pronta.
  marcadorPendente and not eventoSinalizado

proc gravarMarcadorPendente(versaoAntiga: string) =
  try: writeFile(caminhoMarcador(), "pendente" & "\n" & versaoAntiga)
  except Exception: registrarExcecao("Atualização: falha ao gravar marcador de atualização pendente")

proc apagarMarcador() =
  try:
    if fileExists(caminhoMarcador()): removeFile(caminhoMarcador())
  except Exception: discard

proc marcadorPendente*(): bool =
  try: fileExists(caminhoMarcador())
  except Exception: false

proc apagarVersaoAntiga() =
  try:
    if fileExists(caminhoAntigo()): removeFile(caminhoAntigo())
  except Exception: discard

proc confirmarInicializacaoOk*() =
  ## Chamado pelo processo NOVO ao chegar numa tela pronta (mesmo ponto de EV_PRONTO em main.nim).
  ## Sinaliza o processo antigo (se ele ainda estiver esperando) e limpa os vestígios da troca.
  try:
    let hEvento = OpenEventW(EVENT_MODIFY_STATE, FALSE, newWideCString(NOME_EVENTO))
    if hEvento != 0:
      discard SetEvent(hEvento)
      discard CloseHandle(hEvento)
  except Exception: discard
  apagarMarcador()
  apagarVersaoAntiga()

proc restaurarVersaoAntiga(motivo: string) =
  escreverLog("Atualização: revertendo para a versão anterior (" & motivo & ").")
  try:
    if fileExists(caminhoAntigo()):
      try:
        if fileExists(caminhoAtual()): removeFile(caminhoAtual())
      except Exception: discard
      moveFile(caminhoAntigo(), caminhoAtual())
  except Exception:
    registrarExcecao("Atualização: falha ao restaurar a versão anterior")
  apagarMarcador()

proc verificarRollbackPendente*(): bool =
  ## Chamado no início do main.nim, antes de criar a janela: se uma troca ficou "pendente" de uma
  ## sessão anterior (ex.: o usuário encerrou o processo pelo Gerenciador de Tarefas antes de confirmar),
  ## desfaz a troca agora. Devolve true se restaurou (quem chamou deve avisar o usuário).
  if not marcadorPendente(): return false
  if not fileExists(caminhoAntigo()):
    apagarMarcador()
    return false
  restaurarVersaoAntiga("marcador órfão de uma sessão anterior")   # i18n-ok: motivo só vai para o log
  true

proc instalarEReiniciar*(caminhoNovoExe, versaoAntiga: string): tuple[ok: bool, erro: string] =
  ## Troca o executável em uso pelo binário já verificado (download.nim) e relança o programa.
  ## Espera (até TIMEOUT_SAUDE_MS) o novo processo confirmar que iniciou bem; se não confirmar,
  ## desfaz a troca e relança a versão antiga. Em qualquer caminho, este processo deve terminar
  ## logo depois (quem chamou faz o PostMessageW(WM_CLOSE) ou ExitProcess).
  let atual = caminhoAtual()
  let antigo = caminhoAntigo()
  try:
    if fileExists(antigo): removeFile(antigo)
    moveFile(atual, antigo)
    moveFile(caminhoNovoExe, atual)
  except Exception as e:
    registrarExcecao("Atualização: falha ao trocar o executável")
    try: moveFile(antigo, atual)   # desfaz o que já tiver sido movido
    except Exception: discard
    return (false, t("Não foi possível substituir o programa (",
      "Couldn't replace the program (", "No se pudo reemplazar el programa (") & e.msg &
      t("). Nada foi alterado.", "). Nothing was changed.", "). No se cambió nada."))

  gravarMarcadorPendente(versaoAntiga)

  var sa: SECURITY_ATTRIBUTES
  sa.nLength = sizeof(sa).DWORD
  sa.bInheritHandle = TRUE
  let hEvento = CreateEventW(sa.addr, TRUE, FALSE, newWideCString(NOME_EVENTO))

  var si: STARTUPINFOW
  si.cb = sizeof(si).DWORD
  var pi: PROCESS_INFORMATION
  var wCmd = newWideCString("\"" & atual & "\" --pos-atualizacao")
  let iniciou = CreateProcessW(nil, wCmd, nil, nil, FALSE, 0, nil, newWideCString(getAppDir()), si.addr, pi.addr)

  if iniciou == 0:
    if hEvento != 0: discard CloseHandle(hEvento)
    restaurarVersaoAntiga("o novo programa não conseguiu iniciar")   # i18n-ok: motivo só vai para o log
    return (false, t("A atualização não conseguiu iniciar; a versão anterior foi restaurada.",
      "The update couldn't start; the earlier version was restored.",
      "La actualización no pudo iniciar; se restauró la versión anterior."))

  discard CloseHandle(pi.hThread)

  # Se não deu para criar o Event, não há como confirmar a saúde da nova versão — mas isso é uma
  # falha do ambiente (ex.: cota de objetos nomeados), não da nova versão em si. Para não reverter
  # uma atualização que na verdade está bem, segue como se tivesse confirmado.
  var sinalizado = hEvento == 0
  if hEvento != 0:
    sinalizado = WaitForSingleObject(hEvento, TIMEOUT_SAUDE_MS) == WAIT_OBJECT_0
    discard CloseHandle(hEvento)
    if not sinalizado:
      escreverLog("Atualização: a nova versão não sinalizou saúde dentro do tempo esperado.")
  else:
    registrarExcecao("Atualização: não foi possível criar o objeto de sincronização para o healthcheck")

  if deveReverter(sinalizado, true):
    try: discard TerminateProcess(pi.hProcess, 1)
    except Exception: discard
    discard CloseHandle(pi.hProcess)
    restaurarVersaoAntiga("a nova versão não respondeu a tempo ao iniciar")   # i18n-ok: motivo só vai para o log
    return (false, t("A nova versão não conseguiu iniciar; a versão anterior foi restaurada.",
      "The new version couldn't start; the earlier version was restored.",
      "La versión nueva no pudo iniciar; se restauró la versión anterior."))

  discard CloseHandle(pi.hProcess)
  (true, "")
