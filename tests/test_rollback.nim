## Testa a decisão de reverter uma atualização (src/updater/atualizadorapp/instalador.nim), isolada da troca
## de arquivos de verdade — deveReverter é pura, então não precisa trocar .exe nenhum para testar.
import std/unittest
import instalador

suite "deveReverter":
  test "nova versão confirmou a tempo: não reverte":
    check not deveReverter(eventoSinalizado = true, marcadorPendente = true)

  test "nova versão não respondeu a tempo: reverte":
    check deveReverter(eventoSinalizado = false, marcadorPendente = true)

  test "sem marcador pendente (não é uma troca em andamento): não reverte":
    check not deveReverter(eventoSinalizado = false, marcadorPendente = false)

  test "marcador órfão de uma sessão anterior encerrada à força: reverte":
    ## Simula o caso de verificarRollbackPendente(): o app abriu normalmente e achou um marcador
    ## "pendente" de uma sessão que foi fechada antes de confirmar (ex.: Gerenciador de Tarefas).
    check deveReverter(eventoSinalizado = false, marcadorPendente = true)
