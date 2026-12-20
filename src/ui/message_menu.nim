## Menu of a message.

import winim/lean
import std/strutils
import accessibility, message_tools, message_popup, poll_dialog, i18n
import chat_layout, chat_list_open, chat_windows, contact_info, group_state, message_actions, message_rows,
  open_chat_state, pinned_messages, voice_transcripts
from link_rules import definirConfirmarAbertura
from app_data import minhaReacaoNaMsg

proc abrirMenuMensagem*() =
  ## Tecla Aplicação: opções iguais ao WhatsApp (regras em message_popup.acoesDisponiveis).
  let alvos = alvosMsgs()
  if alvos.len == 0: return
  let grupo = ehGrupoId(chatAbertoId)
  var emoji = ""
  soAcoesDeCanal = chatAbertoId.endsWith("@newsletter")
  let acao = escolherAcaoMsg(hwndPai, alvos, grupo, emoji,
                             contatoSalvo = alvos.len == 1 and msgEhContato(alvos[0]) and contatosDaMsgSalvos(alvos[0]))
  case acao
  of amDados: mostrarDadosMsg(hwndPai, alvos[0], grupo, meusContatos, mapaNomesChatAberto)
  of amResponder: iniciarResposta(alvos[0])
  of amResponderPrivado: responderEmParticular(alvos[0])
  of amIrRespondida:
    discard SetFocus(hwndListMsg)
    irParaMsgRespondida(alvos[0])
  of amAbrirConversa: discard abrirConversaDoAutor(alvos[0])
  of amAbrirLink: abrirLinkDaMensagem(alvos[0])
  of amConfirmarLinks:
    discard definirConfirmarAbertura(true)
    falar(t("Vou voltar a perguntar antes de abrir links.", "I'll ask again before opening links.", "Volveré a preguntar antes de abrir enlaces."))
  of amLerTexto: lerTextoCompleto(alvos[0])
  of amCopiar:
    if copiarMsgs(hwndPai, alvos) and selIds.len > 0:
      limparSel()
      redesenharMarcas()
  of amReagir:
    if emoji.len == 0:
      let cur = minhaReacaoNaMsg(alvos[0].reacoes)
      if cur.len > 0: reagirMsgSelecionadaCom("")
      else: reagirMsg(chatAbertoId, alvos[0].id, "")
    else:
      reagirMsgSelecionadaCom(emoji)
  of amEncaminhar: encaminharAlvos()
  of amFixar:
    fixarMsg(hwndPai, chatAbertoId, alvos[0])
    atualizarFixadasUI()
    redesenharMsgsPorId(@[alvos[0].id])
  of amFavoritar:
    favoritarMsgs(chatAbertoId, alvos)
    if selIds.len > 0:
      limparSel()
      redesenharMarcas()
    else:
      redesenharMsgsPorId(@[alvos[0].id])
  of amEditar: iniciarEdicao(alvos[0])
  of amVisualizar: visualizarMidia(alvos[0])
  of amConversarContato:
    if not conversarComContatoDaMsg(alvos[0]): discard SetFocus(hwndListMsg)
  of amAdicionarContato: adicionarContatoDaMsg(alvos[0])
  of amAbrirEnquete: abrirEnquete(alvos[0].id, chatAbertoId)
  of amTranscrever: transcreverMensagemSelecionada()
  of amSalvar: salvarMidia(alvos[0])
  of amDenunciar: discard denunciarMsg(hwndPai, chatAbertoId, alvos[0])
  of amApagar: apagarAlvos()
  of amTentarNovamente: tentarReenviarFalha(alvos[0])
  of amNenhuma: discard
  if acao in {amAdicionarContato, amDados, amConfirmarLinks, amCopiar, amLerTexto, amReagir, amFixar, amFavoritar, amVisualizar, amTranscrever, amSalvar, amDenunciar, amNenhuma}:
    discard SetFocus(hwndListMsg)
