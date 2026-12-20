## Mentions (`@`) of the message being written.

import winim/lean
import std/tables
import mencoes

var
  mencoesAtivas*: seq[MencaoAtiva]
  rascunhoMencoesPreEdicao*: seq[MencaoAtiva]
  rascunhosMencoes* = initTable[string, seq[MencaoAtiva]]()
  candidatosMencao*: seq[ParticipanteGrupo]
  mencoesAberto* = false
  mencaoEncadeada* = false
  mencaoInicioByte* = -1
  mencaoCursorByte* = -1
  indiceMencao* = 0
  ultimoAnunciadoMencao* = ""
  ignorarMudancaEdit* = false
