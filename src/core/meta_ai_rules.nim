## LiteZapp — Regras da conversa com a Meta IA (sem Win32, testáveis).
##
## O envio já funciona pelo whatsmeow (ao mandar para 13135550002 ele põe o segredo da mensagem e o
## BotMetadata sozinho). O que faltava era a volta:
## - a resposta pode chegar pelo JID de robô (`867051314767696@bot`) em vez do número da conversa;
## - a resposta vem como `richResponseMessage` (texto, código, tabela...), não como texto simples;
## - a resposta chega aos pedaços (streaming): cada pedaço traz o texto acumulado até ali.

import std/strutils

const
  META_IA_CHAT* = "13135550002@c.us"          ## conversa da Meta IA na lista (o número oficial)
  META_IA_ROBO* = "867051314767696@bot"       ## JID de robô pelo qual a Meta IA responde
  MUSE_BOT_JID* = "1807055946647697@bot"      ## JID of WhatsApp's Muse bot
  WHATSAPP_SUPPORT_JID* = "0@c.us"            ## Official WhatsApp support / PSA chat
  JANELA_PEDACOS_IA* = 180'i64                ## segundos: pedaços da mesma resposta chegam dentro disto

proc isMuseBot*(jid: string): bool =
  jid.strip().toLowerAscii() == MUSE_BOT_JID

proc isWhatsAppSupportChat*(jid: string): bool =
  let norm = jid.strip().toLowerAscii()
  norm in [WHATSAPP_SUPPORT_JID, "0@s.whatsapp.net", "16505361212@c.us", "16505361212@s.whatsapp.net"]

proc messageMentionsMuse*(text: string): bool =
  ## True when `text` contains "muse" as a standalone word (case-insensitive).
  let lower = text.toLowerAscii()
  var i = 0
  while i < lower.len:
    let found = lower.find("muse", start = i)
    if found < 0: return false
    let beforeOk = found == 0 or not (lower[found - 1] in Letters + Digits)
    let afterIdx = found + 4
    let afterOk = afterIdx >= lower.len or not (lower[afterIdx] in Letters + Digits)
    if beforeOk and afterOk: return true
    i = found + 4
  false

proc shouldShowMuseButton*(chatId, msgText: string, museEnabled: bool): bool =
  ## Shows the "Open Muse" button on the WhatsApp support message announcing Muse.
  museEnabled and isWhatsAppSupportChat(chatId) and messageMentionsMuse(msgText)

proc soDigitos(s: string): bool =
  s.len > 0 and s.allCharsInSet(Digits)

proc ehRoboWhatsApp*(jid: string): bool =
  ## Mesmo critério do whatsmeow (`JID.IsBot`): servidor `bot`, ou número 1313555xxxx / 131655500xx.
  let at = jid.find('@')
  if at <= 0: return false
  var user = jid[0 ..< at]
  let dois = user.find(':')
  if dois >= 0: user = user[0 ..< dois]
  let dom = jid[at + 1 .. ^1].toLowerAscii()
  if dom == "bot": return true
  if dom notin ["c.us", "s.whatsapp.net"] or not soDigitos(user): return false
  (user.len == 11 and user.startsWith("1313555")) or (user.len == 11 and user.startsWith("131655500"))

proc chatDaMetaIA*(chatId: string): string =
  ## A resposta pelo JID de robô da Meta IA vai para a conversa que o usuário abriu (13135550002).
  ## Outros robôs ficam na conversa deles.
  if chatId.toLowerAscii() == META_IA_ROBO: META_IA_CHAT else: chatId

proc destinoEnvioMetaIA*(chatId: string): string =
  ## Para onde enviar de fato. O número antigo da Meta IA (13135550002) não tem LID: o whatsmeow falha ao
  ## procurá-lo ("no LID found") antes de enviar. O WhatsApp atual fala com a Meta IA pelo JID de robô.
  let at = chatId.find('@')
  if at > 0 and chatId[0 ..< at] == META_IA_CHAT.split('@')[0] and
     chatId[at + 1 .. ^1].toLowerAscii() in ["c.us", "s.whatsapp.net"]:
    META_IA_ROBO
  else: chatId

proc continuaRespostaIA*(anterior, nova: string, segundosEntre: int64): bool =
  ## true quando `nova` é a mesma resposta da IA, só que com mais texto (pedaço do streaming):
  ## então substitui a anterior em vez de virar outra mensagem na conversa.
  let a = anterior.strip()
  let n = nova.strip()
  a.len > 0 and n.len >= a.len and segundosEntre >= 0 and segundosEntre <= JANELA_PEDACOS_IA and
    n.startsWith(a)
