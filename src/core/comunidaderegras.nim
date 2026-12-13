## LiteZapp — regras da tela "Comunidade" (guia Comunidades): o que ela mostra e para quem.
##
## Módulo SEM interface: lê a resposta do CMD_COMUNIDADE e diz as linhas de cada parte da tela, como no
## WhatsApp: a comunidade (nome, descrição, avisos), os grupos de que você participa, os grupos para
## participar e as opções (as de admin só para admin).
import std/strutils
from wppapi import SEP_GRUPO, SEP_REG, SEP_CAMPO

type
  EstadoGrupoCom* = enum
    egcParticipa   ## já está no grupo: Enter abre a conversa
    egcDisponivel  ## pode entrar: Enter pede para entrar
    egcPedido      ## já pediu: aguarda um admin aprovar

  GrupoCom* = object
    id*, nome*: string
    estado*: EstadoGrupoCom

  ComunidadeUI* = object
    avisos*, id*, nome*, descricao*: string
    admin*: string            ## "1" sou admin, "0" não sou, "?" não se sabe
    grupos*: seq[GrupoCom]
    carregada*: bool          ## o servidor já respondeu

  ItemComunidade* = enum
    icNome, icDescricao, icAvisos, icEditarNome, icEditarDescricao,   ## parte "Comunidade"
    icConvidar, icAdicionarGrupos, icSair                             ## parte "Opções"

proc lerComunidade*(payload: string): ComunidadeUI =
  ## payload = COM ␝ idAvisos ␝ admin ␝ regs ␝ idComunidade ␝ nome ␝ descrição (formato em wpp_grupos.inc).
  let p = payload.split(SEP_GRUPO)
  if p.len < 4 or p[0] != "COM": return
  result.avisos = p[1]
  result.admin = p[2]
  result.carregada = true
  if p.len > 4: result.id = p[4]
  if p.len > 5: result.nome = p[5]
  if p.len > 6: result.descricao = p[6].strip()
  for reg in p[3].split(SEP_REG):
    let f = reg.split(SEP_CAMPO)
    if f.len < 3 or f[0].len == 0: continue
    result.grupos.add GrupoCom(id: f[0], nome: f[1],
                               estado: (case f[2]
                                        of "p": egcParticipa
                                        of "s": egcPedido
                                        else: egcDisponivel))

proc souAdminCom*(c: ComunidadeUI): bool = c.admin == "1"

proc gruposQueParticipo*(c: ComunidadeUI): seq[GrupoCom] =
  for g in c.grupos:
    if g.estado == egcParticipa: result.add g

proc gruposParaParticipar*(c: ComunidadeUI): seq[GrupoCom] =
  for g in c.grupos:
    if g.estado != egcParticipa: result.add g

proc itensComunidade*(c: ComunidadeUI): seq[ItemComunidade] =
  ## Parte "Comunidade": nome, descrição (se houver), avisos e, para admin, editar nome e descrição.
  result.add icNome
  if c.descricao.len > 0: result.add icDescricao
  result.add icAvisos
  if c.souAdminCom: result.add [icEditarNome, icEditarDescricao]

proc itensOpcoesComunidade*(c: ComunidadeUI): seq[ItemComunidade] =
  ## Parte "Opções": convidar e adicionar grupos só para admin (como no WhatsApp); sair para todos.
  if c.souAdminCom: result.add [icConvidar, icAdicionarGrupos]
  result.add icSair

proc textoItemComunidade*(c: ComunidadeUI, it: ItemComunidade): string =
  case it
  of icNome: "Nome: " & c.nome
  of icDescricao: "Descrição: " & c.descricao
  of icAvisos: "Avisos"
  of icEditarNome: "Editar nome"
  of icEditarDescricao: (if c.descricao.len > 0: "Editar descrição" else: "Adicionar descrição")
  of icConvidar: "Convidar membros (copiar o link)"
  of icAdicionarGrupos: "Adicionar grupos existentes"
  of icSair: "Sair da comunidade"

proc textoGrupoCom*(g: GrupoCom): string =
  case g.estado
  of egcParticipa, egcDisponivel: g.nome
  of egcPedido: g.nome & " — pedido enviado"

proc tituloGruposQueParticipo*(n: int): string =
  "Grupos de que você participa (" & $n & ")"

proc tituloGruposParaParticipar*(n: int): string =
  "Grupos para participar (" & $n & ")"

proc textoSemGrupos*(c: ComunidadeUI, participo: bool): string =
  ## Linha que fica no lugar de uma parte vazia (a parte não some: a lista pode chegar depois).
  if not c.carregada: "Carregando os grupos..."
  elif participo: "Nenhum grupo além dos avisos."
  else: "Nenhum outro grupo para participar."
