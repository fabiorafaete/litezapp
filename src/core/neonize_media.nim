## Media upload and download.

import protobuf_mini, i18n, neonize_dll

const
  NEONIZE_MIDIA_AUDIO* = 2   ## índice de whatsmeow.MediaAudio em utils.MediaType (goneonize)

proc neonizeUpload*(dados: string, tipoMidia: int): PbUploadRet =
  ## Criptografa e envia a mídia ao servidor do WhatsApp; devolve URL, chave e hashes para a mensagem.
  if dllHandle == nil or fnUpload == nil:
    return PbUploadRet(erro: t("Upload indisponível na DLL.", "Upload unavailable in the DLL.", "Subida no disponible en la DLL."))
  if dados.len == 0:
    return PbUploadRet(erro: t("Arquivo vazio.", "Empty file.", "Archivo vacío."))
  let raw = lerBytesRet(fnUpload(cstring(GO_UUID), unsafeAddr dados[0], cint(dados.len), cint(tipoMidia)))
  if raw.len == 0:
    return PbUploadRet(erro: t("Resposta vazia do Upload.", "Empty upload response.", "Respuesta vacía de la subida."))
  result = decodificarUploadRet(raw)
  if result.erro.len == 0 and (result.url.len == 0 or result.mediaKey.len == 0):
    result.erro = t("Upload sem URL ou chave da mídia.", "The upload returned no URL or media key.", "La subida no devolvió la URL ni la clave del archivo.")

const
  NEONIZE_MIDIA_IMAGEM* = 0
  NEONIZE_MIDIA_VIDEO* = 1
  NEONIZE_MIDIA_DOCUMENTO* = 3

proc neonizeTransfPorArquivo*(): bool =
  fnUploadFile != nil and fnDownloadToPath != nil and fnTransferProgress != nil and fnCancelTransfer != nil

proc neonizeUploadArquivo*(caminho: string, tipoMidia: int, tag: string): PbUploadRet =
  ## Cifra e envia lendo o arquivo do disco aos pedaços (nada do arquivo fica inteiro na memória).
  if dllHandle == nil or fnUploadFile == nil:
    return PbUploadRet(erro: t("Upload por arquivo indisponível na DLL.", "File upload unavailable in the DLL.", "Subida de archivos no disponible en la DLL."))
  let raw = lerBytesRet(fnUploadFile(cstring(GO_UUID), cstring(caminho), cint(tipoMidia), cstring(tag)))
  if raw.len == 0:
    return PbUploadRet(erro: t("Resposta vazia do Upload.", "Empty upload response.", "Respuesta vacía de la subida."))
  result = decodificarUploadRet(raw)
  if result.erro.len == 0 and (result.url.len == 0 or result.mediaKey.len == 0):
    result.erro = t("Upload sem URL ou chave da mídia.", "The upload returned no URL or media key.", "La subida no devolvió la URL ni la clave del archivo.")

proc neonizeBaixarParaArquivo*(msgBytes, caminho, tag: string): string =
  ## Baixa e decifra direto no disco. Devolve "" se deu certo, senão o erro (o arquivo parcial é apagado).
  if dllHandle == nil or fnDownloadToPath == nil: return t("Download por arquivo indisponível na DLL.", "File download unavailable in the DLL.", "Descarga de archivos no disponible en la DLL.")
  if msgBytes.len == 0: return t("Conteúdo da mensagem ausente para download.", "The message content is missing for the download.", "Falta el contenido del mensaje para la descarga.")
  lerCStrEFree(fnDownloadToPath(cstring(GO_UUID), unsafeAddr msgBytes[0], cint(msgBytes.len),
                                cstring(caminho), cstring(tag)))

proc neonizeBytesTransferidos*(tag: string): int64 =
  ## Bytes que já passaram pela rede na transferência `tag` (-1 = não está em andamento).
  if fnTransferProgress == nil: return -1
  int64(fnTransferProgress(cstring(tag)))

proc neonizeCancelarTransferencia*(tag: string) =
  if fnCancelTransfer != nil and tag.len > 0: fnCancelTransfer(cstring(tag))

proc neonizeDownloadAny*(msgBytes: string): PbDownloadRet =
  if dllHandle == nil or fnDownloadAny == nil:
    return PbDownloadRet(erro: t("DownloadAny indisponível na DLL.", "DownloadAny unavailable in the DLL.", "DownloadAny no disponible en la DLL."))
  if msgBytes.len == 0:
    return PbDownloadRet(erro: t("Conteúdo da mensagem ausente para download.", "The message content is missing for the download.", "Falta el contenido del mensaje para la descarga."))
  let raw = lerBytesRet(fnDownloadAny(cstring(GO_UUID), unsafeAddr msgBytes[0], cint(msgBytes.len)))
  if raw.len == 0:
    return PbDownloadRet(erro: t("Resposta vazia ao baixar mídia.", "Empty response when downloading the media.", "Respuesta vacía al descargar el archivo."))
  decodificarDownloadRet(raw)
