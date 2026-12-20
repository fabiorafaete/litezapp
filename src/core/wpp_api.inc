# LiteZapp — Utilitários de texto, IDs e estado de sessão (Neonize FFI).
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc pararServidor(e: var Estado)
proc garantirServidor(e: var Estado, kind: int, payload: string): bool

proc acaoIndisponivel(acao: string) =
  ## Ação que ainda não tem export Neonize ligado no cliente: avisa sem fingir sucesso.
  enviarEvento(EV_ERRO, acao & t(": ainda não disponível nesta versão.", ": not available in this version yet.",
                          ": aún no disponible en esta versión."))

proc primeiroNaoVazio(xs: varargs[string]): string =
  for x in xs:
    if x.strip().len > 0: return x.strip()

proc limparTextoLongo(s: string): string =
  ## Como limpar(), mas mantém as quebras de linha (descrição do grupo, texto da mensagem).
  result = s.replace("\r\n", "\n")
  for c in [SEP_REG, SEP_CAMPO, SEP_GRUPO, '\r']:
    result = result.replace(c, ' ')

proc limpar(s: string): string =
  result = s
  for c in [SEP_REG, SEP_CAMPO, SEP_GRUPO, '\r', '\n']:
    result = result.replace(c, ' ')

proc parteUsuario(id: string): string =
  let i = id.find('@')
  if i > 0: id[0 ..< i] else: id

proc ehGrupo(id: string): bool = id.endsWith("@g.us")
