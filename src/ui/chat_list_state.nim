## The chat list: every chat, what is on screen and the current search.

import winim/lean
import contact_rules, chat_list

var
  chatsPrimeiraCarga* = true
  cacheMostrado* = false            ## a lista na tela veio do cache e ainda não foi trocada pela real
  chats*: seq[Chat]              ## every chat, in list order (the list shows part of them: chatVisiveis)
  modoTrancadas*: bool            ## a guia Conversas mostra só as trancadas
  listaConvIds*: seq[string]      ## o que está de fato na ListBox agora: permite atualizar sem esvaziá-la
  listaConvLinhas*: seq[string]
  chatVisiveis*: seq[int]        ## linha da lista -> posição em chats (depois de aba e pesquisa)
                                 ## (>= chats.len: contato sem conversa achado na pesquisa, em buscaContatos)
  buscaContatos*: seq[ItemContatoUi]   ## contatos sem conversa que casam com a pesquisa atual
  buscaIds*: seq[string]          ## conversas achadas pelo conteúdo das mensagens
  buscaAnunciar* = false
  ultimoPayloadChats* = ""
  ultimaAbaFiltro* = -1
  ultimaChaveLista* = TAB_CHATS * 10 + FILTER_ALL   # where the program starts: -1 kept the search on the first tab change

var limpandoBusca* = false   ## true enquanto a troca de aba apaga a pesquisa (o EN_CHANGE não refiltra)
