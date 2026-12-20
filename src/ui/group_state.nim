## Members, permissions and community of the open group.

import winim/lean
import std/tables
import mentions, group_rules

var
  grupoParticipantesCache* = initTable[string, seq[ParticipanteGrupo]]()
  grupoAdminCache* = initTable[string, bool]()
  grupoParticipantesAberto*: seq[ParticipanteGrupo]
  grupoSouAdminAberto* = false
  grupoMetaCache* = initTable[string, MetaGrupoUI]()   ## descrição, permissões e temporárias de cada grupo
  grupoMetaAberto*: MetaGrupoUI
  mapaNomesChatAberto* = initTable[string, string]()
  comAvisos* = false                 ## a conversa aberta é o grupo de avisos de uma comunidade
  comNomeAberta* = ""                ## nome da comunidade da conversa aberta
  comMapa*: seq[int]                 ## por linha da lista de grupos: -1 avisos, -2 título de seção, >= 0 índice em comIds
  comAdmin* = ""                     ## "" ainda não sei, "1" sou administrador, "0" não sou, "?" o servidor não soube dizer
  comPaiAberta* = ""                 ## id da comunidade aberta
  comIds*, comNomes*: seq[string]     ## grupos da comunidade (sem os avisos), na ordem da lista
  comPart*: seq[bool]                ## true = já participo
  comPedido*: seq[bool]              ## true = pedi para entrar (aguarda um admin)
  comAvisouLeitura* = false
  comCache* = initTable[string, string]()   ## avisos -> última resposta do servidor (abre sem esperar)
  versaoComunidade* = initTable[string, int]()   ## avisos -> sobe a cada resposta: a tela Comunidade aberta se refaz

var versaoGrupoUi*: Table[string, int]   ## sobe a cada EV_PARTICIPANTES_GRUPO: a tela Dados do grupo aberta se refaz

var aoGrupoCarregado*: proc (gid: string) = nil   ## set in contact_info.nim (abrirDadosGrupoPendente)
