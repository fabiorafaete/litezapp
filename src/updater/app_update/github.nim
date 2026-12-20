## Consulta a API do GitHub Releases. Falha de rede nunca lança: registra no log e devolve "sem release".
import std/[httpclient, json, options]
import app_log
import semver

type
  AtivoRelease* = object
    nome*: string
    urlDownload*: string

  ReleaseInfo* = object
    versao*: string          ## tag sem o "v" inicial, ex. "1.2.0"
    tag*: string              ## tag original, ex. "v1.2.0"
    notas*: string
    preLancamento*: bool
    rascunho*: bool
    ativos*: seq[AtivoRelease]

proc releaseDeJson(j: JsonNode): ReleaseInfo =
  let tag = j{"tag_name"}.getStr("")
  result.tag = tag
  result.versao = if tag.len > 0 and (tag[0] == 'v' or tag[0] == 'V'): tag[1 .. ^1] else: tag
  result.notas = j{"body"}.getStr("")
  result.preLancamento = j{"prerelease"}.getBool(false)
  result.rascunho = j{"draft"}.getBool(false)
  for a in j{"assets"}.getElems():
    result.ativos.add AtivoRelease(
      nome: a{"name"}.getStr(""),
      urlDownload: a{"browser_download_url"}.getStr(""))

proc buscarUltimoRelease*(dono, repo: string, incluirPreLancamento: bool = false,
                           timeoutMs = 10_000, baseUrl = "https://api.github.com"): Option[ReleaseInfo] =
  ## Nunca lança. Qualquer erro (rede, parsing) é logado e devolve `none` — a próxima tentativa
  ## é a próxima verificação (início do app ou manual), sem incomodar o usuário agora.
  ## `baseUrl` só existe para os testes apontarem a um host inalcançável (tests/test_network.nim).
  try:
    var cliente = newHttpClient(timeout = timeoutMs, userAgent = "LiteZapp-Updater")
    defer: cliente.close()
    if not incluirPreLancamento:
      ## /releases/latest já ignora rascunhos e pré-lançamentos.
      let resp = cliente.getContent(baseUrl & "/repos/" & dono & "/" & repo & "/releases/latest")
      return some releaseDeJson(parseJson(resp))
    else:
      let resp = cliente.getContent(baseUrl & "/repos/" & dono & "/" & repo & "/releases?per_page=10")
      for item in parseJson(resp).getElems():
        let r = releaseDeJson(item)
        if not r.rascunho: return some r
      return none(ReleaseInfo)
  except Exception as e:
    registrarExcecao("Verificação de atualização (GitHub): falha ao consultar releases")
    escreverLog("Verificação de atualização: " & e.msg)
    return none(ReleaseInfo)

proc haNovaVersao*(versaoAtual: string, release: ReleaseInfo): bool =
  versaoMaisNova(versaoAtual, release.versao)
