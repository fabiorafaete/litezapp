## Testa que uma falha de rede nunca derruba o programa: buscarUltimoRelease deve devolver `none`
## (nunca lançar) quando o host é inalcançável, e não travar além do timeout configurado.
## Usa `baseUrl` (só para teste) para não depender de acesso real à internet.
import std/[unittest, options, times]
import github

suite "buscarUltimoRelease com rede indisponível":
  test "host inalcançável devolve none sem lançar excessão":
    let inicio = epochTime()
    let r = github.buscarUltimoRelease("qualquer", "repo", timeoutMs = 2000,
                                        baseUrl = "http://10.255.255.1:1")
    let duracao = epochTime() - inicio
    check r.isNone
    check duracao < 40.0   # não deve travar indefinidamente (o timeout de conexão TCP pode exceder timeoutMs)

  test "host que não resolve (DNS) devolve none sem lançar excessão":
    let r = github.buscarUltimoRelease("qualquer", "repo", timeoutMs = 2000,
                                        baseUrl = "http://host-que-nao-existe.invalido")
    check r.isNone
