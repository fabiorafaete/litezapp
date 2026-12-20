## Small protobuf encoder and decoder for the messages exchanged with the Neonize DLL, with no dependencies.
## Each subject has its own pb_ module. This one gathers them for who needs several.

import pb_app_state, pb_channels, pb_contacts, pb_events, pb_groups, pb_history, pb_jid,
  pb_message, pb_message_text, pb_polls, pb_replies, pb_send, pb_session, pb_wire

export pb_jid, pb_replies, pb_session, pb_groups, pb_app_state, pb_polls, pb_send,
  pb_channels, pb_events
export pb_message_text except textoCampos, subMsg, textoHsm, textoInterativo, textoTemplate
export pb_contacts except decodificarVerifiedName
export pb_message except decodificarMessageKey
export pb_history except extrairRawMidia
export decodificarStrErro, campoBytes, codificarArrayString
