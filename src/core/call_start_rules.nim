## Who can be called, when a call can start and what to say when it cannot.

import std/strutils
import i18n

# Quem pode ser chamado, e quando se pode ligar
type
  Alvo* = enum alvoIndividual, alvoGrupo, alvoInvalido

  ContextoInicio* = object
    alvo*: string          ## id da conversa
    proprio*: bool         ## conversa consigo mesmo (não pode ligar)
    conectado*: bool       ## sessão do WhatsApp conectada
    reconectando*: bool    ## sem internet / reconectando
    emChamada*: bool       ## já existe uma ligação em andamento

  Permissao* = object
    permitido*: bool
    motivo*: string        ## frase falada quando não é permitido

proc classificarAlvo*(id: string): Alvo =
  ## Individual (@c.us, @lid), grupo (@g.us) ou algo que não recebe ligação (status, listas, canais).
  if id.endsWith("@g.us"): alvoGrupo
  elif ',' in id: alvoGrupo     # ligação em grupo feita só com contatos: "a,b,c"
  elif id.endsWith("@c.us") or id.endsWith("@lid") or id.endsWith("@s.whatsapp.net"): alvoIndividual
  else: alvoInvalido

template TEXTO_PROPRIO_NUMERO*: string =
  t("O WhatsApp não permite ligar para o próprio número.", "WhatsApp doesn't let you call your own number.", "WhatsApp no permite llamar a tu propio número.")

proc validarInicio*(c: ContextoInicio): Permissao =
  ## Regras que dispensam o servidor. As que dependem do WhatsApp (grupo grande, não participa mais,
  ## contato bloqueado...) são conferidas no servidor e voltam como código (textoNegativa).
  if c.alvo.len == 0:
    return Permissao(motivo: t("Abra uma conversa para ligar.", "Open a chat to call.", "Abre un chat para llamar."))
  if classificarAlvo(c.alvo) == alvoInvalido:
    return Permissao(motivo: t("Esta conversa não permite ligação.", "This chat doesn't allow calls.", "Este chat no permite llamadas."))
  if c.proprio:
    return Permissao(motivo: TEXTO_PROPRIO_NUMERO)
  if not c.conectado:
    return Permissao(motivo: t("O WhatsApp não está conectado.", "WhatsApp isn't connected.", "WhatsApp no está conectado."))
  if c.reconectando:
    return Permissao(motivo: t("Sem conexão com o WhatsApp agora. Tente novamente em alguns instantes.", "No connection to WhatsApp right now. Try again in a moment.", "Sin conexión con WhatsApp ahora. Inténtalo de nuevo en unos instantes."))
  if c.emChamada:
    return Permissao(motivo: t("Você já está em uma ligação.", "You're already in a call.", "Ya estás en una llamada."))
  Permissao(permitido: true)

proc ehErroMicrofone*(detalhe: string): bool =
  let d = detalhe.toLowerAscii()
  for p in ["microfone", "alto-falante", "device", "dispositivo", "malgo", "permission", "notfound", "wasapi"]:
    if p in d: return true

template TEXTO_ERRO_MICROFONE: string =
  t("Não foi possível usar o microfone ou o alto-falante. Confira os dispositivos de som padrão do Windows.", "Couldn't use the microphone or the speaker. Check the default Windows sound devices.", "No se pudo usar el micrófono o el altavoz. Revisa los dispositivos de sonido predeterminados de Windows.")

proc textoFalhaLigar*(detalhe: string): string =
  ## Motivo devolvido pela DLL ao ligar -> frase falada.
  let d = detalhe.toLowerAscii()
  if ehErroMicrofone(detalhe): TEXTO_ERRO_MICROFONE
  elif "não faz ligações" in d or "doesn't support calls" in d or "no hace llamadas" in d: detalhe   # i18n-ok: matches SEM_LIGACAO_NA_DLL (neonize_ffi.nim) in the three languages
  elif "not on whatsapp" in d or "no devices" in d: t("Este contato não pode receber ligação.", "This contact can't receive calls.", "Este contacto no puede recibir llamadas.")
  elif "timeout" in d or "deadline" in d: t("A ligação não começou: o WhatsApp não respondeu. Verifique a internet.", "The call didn't start: WhatsApp didn't respond. Check your internet connection.", "La llamada no empezó: WhatsApp no respondió. Revisa tu conexión a internet.")
  elif "not connected" in d or "nao inicializado" in d or "não conectado" in d: t("O WhatsApp não está conectado.", "WhatsApp isn't connected.", "WhatsApp no está conectado.")   # i18n-ok: matches errors from the DLL (Portuguese)
  elif detalhe.len > 0: t("Não foi possível ligar. ", "Couldn't call. ", "No se pudo llamar. ") & detalhe
  else: t("Não foi possível ligar.", "Couldn't call.", "No se pudo llamar.")

proc textoFalhaAtender*(detalhe: string): string =
  if ehErroMicrofone(detalhe): TEXTO_ERRO_MICROFONE
  elif "nenhuma chamada" in detalhe.toLowerAscii(): t("A ligação não está mais disponível.", "The call is no longer available.", "La llamada ya no está disponible.")   # i18n-ok: matches errors from the DLL (Portuguese)
  elif detalhe.len > 0: t("Não foi possível atender. ", "Couldn't answer. ", "No se pudo contestar. ") & detalhe
  else: t("Não foi possível atender a ligação.", "Couldn't answer the call.", "No se pudo contestar la llamada.")
