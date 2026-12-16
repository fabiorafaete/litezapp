## Baixa e verifica os assets de uma release: primeiro o SHA256SUMS + sua assinatura minisign,
## só depois o binário — e só o usa se o hash local bater com o valor assinado.
## Nunca executa nada baixado antes da verificação completa (ver instalador.nim).
import std/[httpclient, os, strutils, atomics]
import registro
import criptoffi
import minisign
import i18n

type
  FaseDownload* = enum fdBaixando, fdVerificandoAssinatura, fdVerificandoHash
  CallbackProgresso* = proc(fase: FaseDownload, baixado, total: int64) {.gcsafe.}

  ResultadoDownload* = object
    ok*: bool
    caminhoArquivo*: string   ## válido só se ok=true; arquivo temporário já verificado
    erro*: string             ## mensagem clara para mostrar/falar ao usuário quando ok=false

proc pastaTemp(): string =
  result = getAppDir() / "atualizacoes_tmp"
  if not dirExists(result): createDir(result)

proc apagarSeExistir(caminho: string) =
  try:
    if fileExists(caminho): removeFile(caminho)
  except Exception: discard

proc baixarTexto(cliente: HttpClient, url: string): string =
  ## Pequeno (SHA256SUMS / .minisig): cabe inteiro na memória.
  cliente.getContent(url)

proc baixarArquivoComProgresso(cliente: HttpClient, url, destino: string,
                                aoProgredir: CallbackProgresso,
                                cancelamentoPedido: ptr Atomic[bool]): bool =
  cliente.onProgressChanged =
    proc(total, baixado, velocidade: BiggestInt) {.gcsafe.} =
      {.cast(gcsafe).}:
        if cancelamentoPedido != nil and cancelamentoPedido[].load:
          try: cliente.close()
          except Exception: discard
          return
        if aoProgredir != nil:
          try: aoProgredir(fdBaixando, baixado.int64, total.int64)
          except Exception: discard
  try:
    cliente.downloadFile(url, destino)
    result = true
  except Exception:
    result = false

proc extrairHashEsperado(conteudoSums, nomeArquivo: string): string =
  ## Formato "sha256sum  nome-do-arquivo" (uma linha por asset), igual ao `sha256sum` do coreutils.
  for linha in conteudoSums.splitLines():
    let l = linha.strip()
    if l.len == 0: continue
    let partes = l.splitWhitespace()
    if partes.len >= 2 and partes[^1].strip(chars = {'*'}) == nomeArquivo:
      return partes[0].toLowerAscii()
  ""

proc baixarEVerificar*(urlSums, urlAssinatura, urlBinario, nomeBinario: string,
                        aoProgredir: CallbackProgresso = nil,
                        cancelamentoPedido: ptr Atomic[bool] = nil): ResultadoDownload =
  var cliente = newHttpClient(timeout = 30_000, userAgent = "LiteZapp-Updater")
  defer: cliente.close()

  var sums, assinatura: string
  try:
    sums = baixarTexto(cliente, urlSums)
    assinatura = baixarTexto(cliente, urlAssinatura)
  except Exception as e:
    escreverLog("Atualização: falha ao baixar SHA256SUMS/assinatura: " & e.msg)
    return ResultadoDownload(ok: false, erro: t("Não foi possível baixar as informações de verificação. Tente novamente mais tarde.",
      "Couldn't download the verification info. Try again later.",
      "No se pudo descargar la información de verificación. Inténtalo más tarde."))

  if aoProgredir != nil:
    try: aoProgredir(fdVerificandoAssinatura, 0, 0)
    except Exception: discard
  if minisign.CHAVE_PUBLICA_MINISIGN.len == 0 or not criptoDisponivel():
    escreverLog("Atualização: verificação de assinatura indisponível (sem chave pública ou sem libcrypto).")
    return ResultadoDownload(ok: false, erro: t("Não foi possível verificar a segurança da atualização. Atualização cancelada.",
      "Couldn't verify the update security. Update cancelled.",
      "No se pudo comprobar la seguridad de la actualización. Actualización cancelada."))
  if not verificarAssinaturaMinisign(sums, assinatura, minisign.CHAVE_PUBLICA_MINISIGN):
    escreverLog("Atualização: assinatura do SHA256SUMS é inválida.")
    return ResultadoDownload(ok: false, erro: t("A assinatura do arquivo de verificação é inválida. Atualização cancelada por segurança.",
      "The verification file signature is invalid. Update cancelled for safety.",
      "La firma del archivo de verificación no es válida. Actualización cancelada por seguridad."))

  let hashEsperado = extrairHashEsperado(sums, nomeBinario)
  if hashEsperado.len == 0:
    escreverLog("Atualização: " & nomeBinario & " não está listado no SHA256SUMS.")
    return ResultadoDownload(ok: false, erro: t("O arquivo da atualização não foi encontrado na lista verificada. Atualização cancelada.",
      "The update file was not in the verified list. Update cancelled.",
      "El archivo de la actualización no está en la lista verificada. Actualización cancelada."))

  let destino = pastaTemp() / (nomeBinario & ".tmp")
  apagarSeExistir(destino)
  if not baixarArquivoComProgresso(cliente, urlBinario, destino, aoProgredir, cancelamentoPedido):
    apagarSeExistir(destino)
    if cancelamentoPedido != nil and cancelamentoPedido[].load:
      return ResultadoDownload(ok: false, erro: "CANCELADO")
    escreverLog("Atualização: falha de rede ao baixar " & nomeBinario)
    return ResultadoDownload(ok: false, erro: t("A conexão caiu durante o download. Tente novamente mais tarde.",
      "The connection dropped during the download. Try again later.",
      "Se cayó la conexión durante la descarga. Inténtalo más tarde."))

  if aoProgredir != nil:
    try: aoProgredir(fdVerificandoHash, 0, 0)
    except Exception: discard
  let hashReal = sha256ArquivoHex(destino)
  if hashReal.len == 0 or hashReal != hashEsperado:
    apagarSeExistir(destino)
    escreverLog("Atualização: hash de " & nomeBinario & " não corresponde ao SHA256SUMS (esperado " &
                hashEsperado & ", obtido " & hashReal & ").")
    return ResultadoDownload(ok: false, erro: t("O arquivo baixado não corresponde ao esperado (hash diferente). Atualização cancelada por segurança.",
      "The downloaded file doesn't match (different hash). Update cancelled for safety.",
      "El archivo descargado no coincide (hash distinto). Actualización cancelada por seguridad."))

  ResultadoDownload(ok: true, caminhoArquivo: destino, erro: "")
