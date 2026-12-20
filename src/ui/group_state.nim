## Members, permissions and community of the open group.

import winim/lean
import std/tables
import mentions, group_rules

var
  groupMembersCache* = initTable[string, seq[ParticipanteGrupo]]()
  groupAdminCache* = initTable[string, bool]()
  openGroupMembers*: seq[ParticipanteGrupo]
  openGroupIAmAdmin* = false
  groupMetaCache* = initTable[string, MetaGrupoUI]()   ## descrição, permissões e temporárias de cada grupo
  openGroupMeta*: MetaGrupoUI
  openChatNames* = initTable[string, string]()
  communityNotices* = false                 ## a conversa aberta é o grupo de avisos de uma comunidade
  openCommunityName* = ""                ## nome da comunidade da conversa aberta
  communityRowMap*: seq[int]                 ## por linha da lista de grupos: -1 avisos, -2 título de seção, >= 0 índice em communityGroupIds
  communityAdmin* = ""                     ## "" ainda não sei, "1" sou administrador, "0" não sou, "?" o servidor não soube dizer
  openCommunityParent* = ""                 ## id da comunidade aberta
  communityGroupIds*, communityGroupNames*: seq[string]     ## grupos da comunidade (sem os avisos), na ordem da lista
  communityJoined*: seq[bool]                ## true = já participo
  communityRequested*: seq[bool]              ## true = pedi para entrar (aguarda um admin)
  communityReadAnnounced* = false
  communityCache* = initTable[string, string]()   ## avisos -> última resposta do servidor (abre sem esperar)
  communityVersion* = initTable[string, int]()   ## avisos -> sobe a cada resposta: a tela Comunidade aberta se refaz

var groupUiVersion*: Table[string, int]   ## sobe a cada EV_PARTICIPANTES_GRUPO: a tela Dados do grupo aberta se refaz

var onGroupLoaded*: proc (gid: string) = nil   ## set in contact_info.nim (openPendingGroupDetails)
