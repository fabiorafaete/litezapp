## Errors that would close the program go to the log (litezapp.log and errors.log), never to a message box.
##
## Nim shows a message box for a fatal signal (SIGSEGV...) or an exception that nobody caught. Here both are written
## in the log with what the thread was handling (marcarTarefa) and the Nim lines when the build has them; then the
## program ends without showing anything to the person.

import winim/lean
import app_log

proc c_signal(sig: cint, handler: proc (sig: cint) {.noconv.}): pointer {.importc: "signal", header: "<signal.h>".}
var
  SIGSEGV {.importc, header: "<signal.h>".}: cint
  SIGFPE {.importc, header: "<signal.h>".}: cint
  SIGILL {.importc, header: "<signal.h>".}: cint
  SIGABRT {.importc, header: "<signal.h>".}: cint

const COM_PILHA = compileOption("stackTrace")

var tarefaAtual {.threadvar.}: string   ## what this thread is handling, for the log of a fault

proc marcarTarefa*(texto: string) {.inline.} =
  ## The event or command that this thread starts to handle ("" when it ends). Cheap: only keeps the text.
  tarefaAtual = texto

proc pilha(): string =
  when COM_PILHA: "\n" & getStackTrace() else: ""

proc encerrarEmSilencio() =
  ## The memory may be broken: no cleanup, no message, nothing that could hang.
  discard TerminateProcess(GetCurrentProcess(), 1)

proc aoSinal(sig: cint) {.noconv.} =
  {.cast(gcsafe).}:
    try:
      let nome = if sig == SIGSEGV: "SIGSEGV (acesso inválido à memória)"
                 elif sig == SIGFPE: "SIGFPE (erro aritmético)"
                 elif sig == SIGILL: "SIGILL (instrução inválida)"
                 elif sig == SIGABRT: "SIGABRT (programa abortado)"
                 else: "sinal " & $sig
      escreverLog("FALHA FATAL: " & nome & ", thread " & $GetCurrentThreadId() & ", tratando: " &
                  (if tarefaAtual.len > 0: tarefaAtual else: "(nada marcado)") & pilha())
    except Exception: discard
  encerrarEmSilencio()

proc aoExcecaoNaoTratada(msg: string) {.nimcall, gcsafe.} =
  {.cast(gcsafe).}:
    try:
      escreverLog("EXCEÇÃO NÃO TRATADA: " & msg & ", tratando: " &
                  (if tarefaAtual.len > 0: tarefaAtual else: "(nada marcado)") & pilha())
    except Exception: discard
  encerrarEmSilencio()

proc instalarRegistroDeFalhas*() =
  ## Once, at the start of the program: replaces the message boxes of Nim with the log.
  for s in [SIGSEGV, SIGFPE, SIGILL, SIGABRT]: discard c_signal(s, aoSinal)
  onUnhandledException = aoExcecaoNaoTratada
