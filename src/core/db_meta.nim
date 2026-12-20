## Small text values kept in the database, such as the chat list and the pinned messages.

import db_sqlcipher

proc lerMeta*(k: string): string =
  let st = preparar("SELECT v FROM meta WHERE k = ?")
  try:
    liga(st, 1, k)
    if passo(st) == SQLITE_ROW: result = col(st, 0)
  finally:
    fim(st)

proc gravarMeta*(k, v: string) =
  let st = preparar("INSERT OR REPLACE INTO meta (k, v) VALUES (?, ?)")
  try:
    liga(st, 1, k)
    liga(st, 2, v)
    executar(st)
  finally:
    fim(st)

proc bancoPrecisaBootstrap*(): bool = lerMeta("bootstrap_ok") != "1"

# Pequenos valores de texto guardados pelo restante do programa (ex.: conversas arquivadas e silenciadas).
proc metaLer*(k: string): string = lerMeta(k)

proc metaGravar*(k, v: string) = gravarMeta(k, v)

# Mensagens fixadas da conversa, como o wppapi gravou (sobrevivem a fechar a conversa e o programa).
proc fixadasLerLocal*(chatId: string): string = lerMeta("fixadas:" & chatId)

proc fixadasGravarLocal*(chatId, dados: string) = gravarMeta("fixadas:" & chatId, dados)

proc marcarBootstrapConcluido*() =
  emTransacao:
    gravarMeta("bootstrap_ok", "1")

proc listaChatsSalva*(): string = lerMeta("lista_chats")

proc guardarListaChats*(payload: string) =
  emTransacao:
    gravarMeta("lista_chats", payload)
