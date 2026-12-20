## Mentions (@), contact names and the accessible text of messages, with no dependency on windows.
## This module gathers those subjects for who needs several.

import contact_ids, mention_editing, mention_model, mention_names, message_reading

export mention_model, contact_ids, mention_editing, mention_names, message_reading

import phone_numbers, contact_display
export phone_numbers   # formatarFoneLimpo / codigoDoPais (the WhatsApp number format)
export contact_display # how a contact name appears in each place (nomeParaMostrar)
