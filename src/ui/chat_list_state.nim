## The chat list: every chat, what is on screen and the current search.

import winim/lean
import contact_rules, chat_list, list_marks

var
  firstChatsLoad* = true
  cacheShown* = false            ## a lista na tela veio do cache e ainda não foi trocada pela real
  chats*: seq[Chat]              ## every chat, in list order (the list shows part of them: visibleChats)
  lockedMode*: bool            ## a guia Conversas mostra só as trancadas
  chatRowIds*: seq[string]      ## o que está de fato na ListBox agora: permite atualizar sem esvaziá-la
  chatRowTexts*: seq[string]
  visibleChats*: seq[int]        ## linha da lista -> posição em chats (depois de aba e pesquisa)
                                 ## (>= chats.len: contato sem conversa achado na pesquisa, em searchContacts)
  searchContacts*: seq[ItemContatoUi]   ## contatos sem conversa que casam com a pesquisa atual
  searchIds*: seq[string]          ## conversas achadas pelo conteúdo das mensagens
  chatMarks*: seq[string]        ## ids of the chats marked to act on several at once
  chatRange*: MarkRange          ## the ones being marked with Shift
  marksListKey* = -1             ## tab, filter and locked chats where they were marked
  announceSearch* = false
  lastChatsPayload* = ""
  lastFilterTab* = -1
  lastListKey* = TAB_CHATS * 10 + FILTER_ALL   # where the program starts: -1 kept the search on the first tab change

var clearingSearch* = false   ## true enquanto a troca de aba apaga a pesquisa (o EN_CHANGE não refiltra)
