## Polls: create, vote and open a vote.

import protobuf_mini, i18n, neonize_dll

proc neonizeMontarEnquete*(pergunta: string, opcoes: seq[string], umaResposta: bool): PbBuildMessageRet =
  ## Monta a mensagem de enquete (com o segredo que cifra os votos); quem chama envia.
  if dllHandle == nil or fnCriarEnquete == nil:
    return PbBuildMessageRet(erro: "BuildPollVoteCreation" & SEM_FUNCAO)
  let ops = codificarArrayString(opcoes)
  let p = if ops.len > 0: unsafeAddr ops[0] else: nil
  let raw = lerBytesRet(fnCriarEnquete(cstring(GO_UUID), cstring(pergunta), p, cint(ops.len),
                                       cint(if umaResposta: 1 else: 0)))
  if raw.len == 0: return PbBuildMessageRet(erro: t("Resposta vazia em BuildPollVoteCreation.", "Empty response from BuildPollVoteCreation.", "Respuesta vacía de BuildPollVoteCreation."))
  decodificarBuildMessageRet(raw)

proc neonizeMontarVoto*(infoEnquete: string, opcoes: seq[string]): PbBuildMessageRet =
  ## Monta o voto (cifrado) nas opções dadas pelo nome; lista vazia tira o voto. Quem chama envia.
  if dllHandle == nil or fnVotarEnquete == nil:
    return PbBuildMessageRet(erro: "BuildPollVote" & SEM_FUNCAO)
  let info = infoEnquete
  let ops = codificarArrayString(opcoes)
  let pInfo = if info.len > 0: unsafeAddr info[0] else: nil
  let pOps = if ops.len > 0: unsafeAddr ops[0] else: nil
  let raw = lerBytesRet(fnVotarEnquete(cstring(GO_UUID), pInfo, cint(info.len), pOps, cint(ops.len)))
  if raw.len == 0: return PbBuildMessageRet(erro: t("Resposta vazia em BuildPollVote.", "Empty response from BuildPollVote.", "Respuesta vacía de BuildPollVote."))
  decodificarVotoMontadoRet(raw)

proc neonizeAbrirVoto*(mensagemNeonize: string): tuple[erro: string, opcoes: seq[string]] =
  ## Decifra um voto recebido (a mensagem do evento, como veio). Devolve o SHA-256 de cada opção escolhida.
  if dllHandle == nil or fnAbrirVoto == nil: return ("DecryptPollVote" & SEM_FUNCAO, @[])
  let m = mensagemNeonize
  if m.len == 0: return (t("Mensagem vazia.", "Empty message.", "Mensaje vacío."), @[])
  let raw = lerBytesRet(fnAbrirVoto(cstring(GO_UUID), unsafeAddr m[0], cint(m.len)))
  if raw.len == 0: return (t("Resposta vazia em DecryptPollVote.", "Empty response from DecryptPollVote.", "Respuesta vacía de DecryptPollVote."), @[])
  decodificarVotoAbertoRet(raw)
