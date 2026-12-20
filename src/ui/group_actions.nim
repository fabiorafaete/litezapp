## Ações de "Dados do grupo", "Dados do contato" e do "Mais opções" que vão ao servidor.
## A tela (group_details.nim, contact_details.nim, chat_menus.nim) decide o QUE aparece com group_rules/chat_menu_actions;
## aqui só se fala "aguarde" e se manda o comando ao thread do WPP (wpp_groups.inc), que responde falado
## (EV_ACAO_OK / EV_ERRO) e, quando o grupo muda, com a lista nova (EV_PARTICIPANTES_GRUPO).
## Também guarda o que chega para os dados do contato (recado, grupos em comum) e trata o link e a foto.
import winim/lean
import std/[strutils, tables]
import accessibility, wppapi, group_rules, message_tools, link_rules, i18n
from neonize_ffi import ConfigGrupo

static:   # a tela usa AjustePermissao (sem depender da DLL); o thread do WPP, ConfigGrupo: mesma ordem
  doAssert ord(apSoAdminsEnviam) == ord(cgSoAdminsEnviam) and ord(apSoAdminsEditam) == ord(cgSoAdminsEditam) and
           ord(apAprovarNovos) == ord(cgAprovarNovos) and ord(apSoAdminsAdicionam) == ord(cgSoAdminsAdicionam)

# ---------------------------------------------------------------------------------------------
# Grupo
# ---------------------------------------------------------------------------------------------

proc salvarNomeGrupo*(grupoId, nome: string) =
  let n = nome.strip()
  if n.len == 0:
    falar(t("O nome do grupo não pode ficar vazio.", "The group name can't be empty.", "El nombre del grupo no puede quedar vacío."))
    return
  falar(t("Salvando o nome do grupo.", "Saving the group name.", "Guardando el nombre del grupo."))
  enviarComando(CMD_GRUPO_NOME, grupoId & SEP_CAMPO & n)

proc salvarDescricaoGrupo*(grupoId, descricao: string) =
  falar(t("Salvando a descrição do grupo.", "Saving the group description.", "Guardando la descripción del grupo."))
  enviarComando(CMD_GRUPO_DESCRICAO, grupoId & SEP_CAMPO & descricao.replace("\r\n", "\n").strip())

proc salvarPermissoesGrupo*(grupoId: string, antes, depois: PermissoesGrupoUI) =
  ## Só o que mudou vai ao servidor (o que a DLL não informa nunca é sobrescrito sem o usuário mexer).
  var pares: seq[string]
  for m in mudancasPermissoes(antes, depois):
    pares.add $ord(m.ajuste) & SEP_CAMPO & (if m.ligar: "1" else: "0")
  if pares.len == 0:
    falar(t("Nada mudou nas permissões.", "Nothing changed in the permissions.", "No cambió nada en los permisos."))
    return
  falar(t("Salvando as permissões do grupo.", "Saving the group permissions.", "Guardando los permisos del grupo."))
  enviarComando(CMD_GRUPO_CONFIG, grupoId & SEP_CAMPO & pares.join($SEP_REG))

proc definirMensagensTemporarias*(chatId: string, d: DuracaoTemporaria) =
  let seg = segundosDaDuracao(d)
  if seg < 0: return
  falar(t("Mudando as mensagens temporárias para ", "Changing disappearing messages to ", "Cambiando los mensajes temporales a ") & textoTemporaria(d) & ".")
  enviarComando(CMD_TEMPORARIAS, chatId & SEP_CAMPO & $seg)

proc membroDoGrupo*(pai: HWND, grupoId: string, acao: AcaoMembro, jid, nome: string) =
  ## Tornar admin, remover da lista de admins e remover do grupo (este pede confirmação, como no WhatsApp).
  let (cmd, aviso) = case acao
    of ambTornarAdmin: ("promote", t("Tornando ", "Making ", "Haciendo ") & nome & t(" admin do grupo.", " a group admin.", " admin del grupo."))
    of ambRemoverAdmin: ("demote", t("Removendo ", "Removing ", "Quitando a ") & nome & t(" da lista de admins.", " from the admin list.", " de la lista de admins."))
    of ambRemoverDoGrupo: ("remove", t("Removendo ", "Removing ", "Quitando a ") & nome & t(" do grupo.", " from the group.", " del grupo."))
    else: ("", "")
  if cmd.len == 0 or jid.len == 0: return
  if acao == ambRemoverDoGrupo and MessageBoxW(pai,
      t("Remover ", "Remove ", "Quitar a ") & nome & t(" do grupo?", " from the group?", " del grupo?"),
      t("Remover do grupo", "Remove from group", "Quitar del grupo"),
      MB_YESNO or MB_ICONQUESTION) != IDYES:
    falar(t("Cancelado.", "Cancelled.", "Cancelado."))
    return
  falar(aviso)
  enviarComando(CMD_GRUPO_MEMBRO, grupoId & SEP_CAMPO & cmd & SEP_CAMPO & jid)

var linkPedido = ""   ## grupo cujo link o usuário pediu (o evento só é tratado se foi pedido)

proc compartilharLinkGrupo*(grupoId: string) =
  ## "Compartilhar" (link de convite): o link é copiado para a área de transferência ao chegar.
  linkPedido = grupoId
  falar(t("Obtendo o link de convite do grupo.", "Getting the group invite link.", "Obteniendo el enlace de invitación del grupo."))
  enviarComando(CMD_GRUPO_LINK, grupoId & SEP_CAMPO & "0")

proc aoLinkGrupo*(pai: HWND, payload: string) =
  ## EV_GRUPO_LINK: grupo SEP_CAMPO link SEP_CAMPO revogado.
  let f = payload.split(SEP_CAMPO)
  if f.len < 2 or f[0] != linkPedido: return
  linkPedido = ""
  if f[1].len == 0: return
  if paraAreaDeTransferencia(pai, f[1]):
    falar(t("Link de convite copiado para a área de transferência: ", "Invite link copied to the clipboard: ", "Enlace de invitación copiado al portapapeles: ") & f[1])
  else:
    falar(t("Link de convite: ", "Invite link: ", "Enlace de invitación: ") & f[1])

proc denunciarGrupo*(grupoId: string) =
  ## A DLL não exporta denúncia (NEONIZE_API_MAP, seção 7): avisa sem fingir sucesso.
  discard grupoId
  falar(t("Denunciar grupo: ainda não disponível.", "Report group: not available yet.", "Denunciar grupo: aún no disponible."))

proc salvarEtiquetaMembro*(grupoId, etiqueta: string) =
  ## Etiqueta de membro: o whatsmeow ainda não tem a chamada.
  discard grupoId
  falar((if etiqueta.len == 0: t("Remover etiqueta de membro", "Remove member label", "Quitar etiqueta de miembro")
         else: t("Etiqueta de membro", "Member label", "Etiqueta de miembro")) &
        t(": ainda não disponível.", ": not available yet.", ": aún no disponible."))

proc executarTopoGrupoPendente*(item: ItemTopoGrupo) =
  case item
  of itgStatus: falar(t("Status do grupo: ainda não disponível.", "Group status: not available yet.", "Estado del grupo: aún no disponible."))
  else: discard

# ---------------------------------------------------------------------------------------------
# Novo grupo e nova comunidade (o thread do WPP responde com EV_GRUPO_CRIADO ou EV_ERRO)
# ---------------------------------------------------------------------------------------------

proc criarGrupo*(nome: string, membros: seq[string]) =
  ## `membros`: números (só dígitos) ou jids dos contatos escolhidos.
  falar(t("Criando o grupo.", "Creating the group.", "Creando el grupo."))
  enviarComando(CMD_CRIAR_GRUPO, nome.strip() & SEP_CAMPO & membros.join(","))

proc criarComunidade*(nome, descricao: string, grupos: seq[string]) =
  ## `grupos`: ids dos grupos (dos quais sou admin) que entram na comunidade.
  falar(t("Criando a comunidade.", "Creating the community.", "Creando la comunidad."))
  enviarComando(CMD_CRIAR_COMUNIDADE, nome.strip() & SEP_CAMPO & descricao.strip().replace($SEP_CAMPO, " ") &
                SEP_CAMPO & grupos.join(","))

# ---------------------------------------------------------------------------------------------
# Dados do contato: recado, grupos em comum e foto do perfil
# ---------------------------------------------------------------------------------------------

type InfoContatoUI* = object
  carregada*: bool               ## grupos em comum já calculados
  recadoCarregado*: bool         ## o servidor já respondeu o recado (vazio = oculto ou sem recado)
  recado*: string
  grupos*: seq[tuple[id, nome: string]]
  temporaria*: DuracaoTemporaria ## mensagens temporárias da conversa; dtNenhuma = ainda não informado

var infoContatos: Table[string, InfoContatoUI]   ## jid normalizado -> o que o servidor/cache informou

proc chaveInfo(jid: string): string =
  result = jid.strip().toLowerAscii()
  if result.endsWith("@s.whatsapp.net"): result = result.split('@')[0] & "@c.us"

proc pedirInfoContato*(jid: string) =
  ## Pede (em segundo plano) recado e grupos em comum. Chamado ao abrir a conversa e os dados do contato.
  if jid.len == 0 or jid.endsWith("@g.us"): return
  enviarComando(CMD_INFO_CONTATO, jid)

proc aoInfoContato*(payload: string) =
  ## EV_INFO_CONTATO: jid SEP_GRUPO recado SEP_GRUPO grupos (id SEP_CAMPO nome, SEP_REG) SEP_GRUPO o que traz
  ## ("g" grupos em comum, "r" recado, "t" temporárias) SEP_GRUPO temporárias em segundos (-1 = nunca informado).
  ## Cada parte chega numa resposta e completa a outra.
  let p = payload.split(SEP_GRUPO)
  if p.len < 3 or p[0].len == 0: return
  let chave = chaveInfo(p[0])
  var info = infoContatos.getOrDefault(chave)
  let tipo = if p.len > 3: p[3] else: "gr"
  if 'g' in tipo:
    info.carregada = true
    info.grupos.setLen(0)
    for reg in p[2].split(SEP_REG):
      let f = reg.split(SEP_CAMPO)
      if f.len >= 2 and f[0].len > 0: info.grupos.add (id: f[0], nome: f[1])
  if 'r' in tipo:
    info.recadoCarregado = true
    info.recado = p[1].strip()
  if 't' in tipo and p.len > 4:
    var seg = -1'i64
    try: seg = parseBiggestInt(p[4].strip())
    except ValueError: discard
    # Nunca informado: o padrão do WhatsApp (desativadas). Prazo fora da lista padrão fica desconhecido.
    info.temporaria = if seg < 0: dtDesativadas else: duracaoDeSegundos(seg)
  infoContatos[chave] = info

proc infoContato*(jid: string): InfoContatoUI = infoContatos.getOrDefault(chaveInfo(jid))

var fotoPedida = ""

proc pedirFotoPerfil*(jid, nome: string) =
  fotoPedida = jid
  falar(t("Abrindo a foto do perfil de ", "Opening the profile photo of ", "Abriendo la foto de perfil de ") & nome & ".")
  enviarComando(CMD_FOTO_PERFIL, jid)

proc aoFotoPerfil*(pai: HWND, payload: string) =
  ## EV_FOTO_PERFIL: jid SEP_CAMPO url SEP_CAMPO erro(1/0). A foto abre no navegador padrão.
  let f = payload.split(SEP_CAMPO)
  if f.len < 3 or f[0] != fotoPedida: return
  fotoPedida = ""
  if f[1].len == 0:
    falar(if f[2] == "1": t("Não foi possível carregar a foto do perfil.",
                            "Couldn't load the profile photo.",
                            "No se pudo cargar la foto de perfil.")
          else: t("Sem foto do perfil, ou a privacidade dele não mostra a foto para você.",
                  "No profile photo, or their privacy hides the photo from you.",
                  "Sin foto de perfil, o su privacidad no te muestra la foto."))
    return
  let r = abrirUrl(pai, f[1])
  if r.ok: falar(t("Foto do perfil aberta no navegador.", "Profile photo opened in the browser.", "Foto de perfil abierta en el navegador."))
  else: falar(r.mensagem)
