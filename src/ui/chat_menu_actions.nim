## Regras das opções da lista de conversas e do menu de cada conversa (tecla Aplicação).
##
## ESTE É O ARQUIVO PARA PREENCHER. O menu (chat_menus.nim) só mostra as opções e devolve a escolha;
## tudo o que é "saber o estado" e "fazer" fica aqui:
##   1) os predicados `estaXxx` / `contatoSalvo` decidem o texto de cada item (Fixar x Desafixar etc.);
##   2) `executarAcaoLista` e `executarAcaoConversa` executam a escolha.
## Já funcionam: arquivar, fixar, silenciar, limpar conversa, bloquear, adicionar aos contatos (na UI, pelo
## diálogo de new_chat.nim), sair do grupo e adicionar membros. Ainda são esqueleto (só avisam por voz):
## as opções da lista (novo grupo, nova comunidade, marcar todas como lidas, favoritas).
## As ações de grupo e de dados do contato que vão ao servidor ficam em group_actions.nim.
import winim/lean
import std/[strutils, times, sets]
import accessibility, wppapi, group_rules, meta_ai_rules, group_actions, i18n, config_rules, question_dialog

type
  ConversaInfo* = object
    id*, nome*: string
    grupo*: bool              ## id termina em @g.us
    arquivada*: bool          ## estado atual (vem da lista que o WPP envia)
    silenciadaAte*: int64     ## 0 = não silenciada; -1 = para sempre; senão segundos Unix
    fixada*: bool
    totalFixadas*: int        ## quantas conversas estão fixadas agora (o limite é 3, como no WhatsApp)
    grupoFlags*: string       ## só em grupo: "0" não participa, "1" pode adicionar membros, "2" participa sem poder
    salvoAgenda*: int8 = -1   ## -1 = usar heurística de nome, 0 = não salvo na agenda, 1 = salvo
    trancada*: bool           ## fica só em "Conversas trancadas"

  EfeitoConv* = object        ## o que mudou, para a tela atualizar na hora (o WPP confirma logo depois)
    mudouArq*: bool
    arq*: bool
    mudouSil*: bool
    silAte*: int64
    mudouFix*: bool
    fix*: bool

  AcaoLista* = enum           ## botão "Mais opções das conversas"
    alNenhuma
    alNovoGrupo, alNovaComunidade, alAbrirLinkWhatsApp, alMarcarTodasLidas, alFavoritas

  AcaoConversa* = enum        ## tecla Aplicação sobre uma conversa da lista
    acNenhuma
    acDados                              ## "Dados do contato" / "Dados do grupo"
    acBloquear, acAdicionarContato, acLimparConversa, acApagarConversa, acArquivar, acFixar, acSilenciar
    acAdicionarMembros, acSairGrupo      ## só em grupo
    acTranscreverSozinha                 ## marca a conversa: mensagem de voz transcrita sem pedir (aba Transcrições)
    acTrancar                            ## tranca/destranca neste computador (vai para "Conversas trancadas")

  DuracaoSilencio* = enum     ## só vale para acSilenciar; dsNenhuma = ativar as notificações de novo
    dsNenhuma, ds8Horas, ds1Semana, dsSempre

  AcaoMaisOpcoes* = enum      ## botão "Mais opções" (⋮) do cabeçalho da conversa aberta, na ordem do WhatsApp
    amoNenhuma
    amoAdicionarMembros, amoEditarNome, amoEditarDescricao, amoMidia  ## só grupo
    amoAdicionarContato, amoPesquisar, amoSilenciar
    amoTemporarias, amoPermissoes, amoAdicionarComunidade                          ## só grupo
    amoLimparConversa, amoExportar, amoBloquear
    amoDenunciar, amoSairGrupo                                                    ## só grupo
    amoTranscreverSozinha    ## mesma marcação de acTranscreverSozinha

  ItemDadosContato* = enum    ## linhas de "Dados do contato" (nome/número no cabeçalho), na ordem da tela
    idcFoto, idcNome, idcNumero, idcRecado
    idcMidia, idcTemporarias, idcTrancar, idcGruposComum, idcFavoritos, idcDenunciar

  RecadoContato* = object     ## recado ("sobre") do perfil; vazio = nada guardado ainda
    texto*, data*: string

# ---------------------------------------------------------------------------------------------
# Estado da conversa (o texto do menu muda conforme estas respostas)
# ---------------------------------------------------------------------------------------------

proc mostraTranscreverSozinha*(info: ConversaInfo): bool =
  ## O item "Transcrever áudios automaticamente" só aparece quando faz diferença: transcrição ligada e a opção
  ## "todas as conversas" (aba Transcrições) desligada.
  let c = carregarConfigApp()
  c.transcricaoModo != mtNunca and not autoCobreTipo(c, info.grupo)

proc transcreveSozinhaMarcada*(info: ConversaInfo): bool =
  info.id in carregarConfigApp().transcreverConversas

proc contatoSalvo*(info: ConversaInfo): bool =
  ## Usa agenda real sincronizada quando disponível; senão usa heurística de nome vs telefone.
  if info.salvoAgenda >= 0: return info.salvoAgenda == 1
  let n = info.nome.strip()
  if n.len == 0 or n[0] == '~': return false   # "~Nome" é o perfil (PushName), nunca um nome da agenda
  for c in n:
    if c notin {'0'..'9', '+', ' ', '-', '(', ')'}: return true
  false

proc nomeDaConversa*(info: ConversaInfo): string =
  ## Nome como aparece na lista (contato salvo, nome comercial, número formatado ou "Nome (você)").
  let n = info.nome.strip()
  if n.len > 0: n
  elif info.grupo: t("este grupo", "this group", "este grupo")
  else: t("esta conversa", "this chat", "este chat")

proc tituloMenuConversa*(info: ConversaInfo): string =
  ## Cabeçalho do menu da tecla Aplicação, mostrado e falado: deixa claro de qual conversa são as opções.
  (if info.grupo: t("Grupo ", "Group ", "Grupo ") else: t("Conversa com ", "Chat with ", "Chat con ")) & nomeDaConversa(info)

var bloqueadosUi: HashSet[string]   ## o que o WhatsApp informou (EV_BLOQUEADOS) + o pedido em andamento

proc definirBloqueados*(payload: string) =
  ## EV_BLOQUEADOS: lista completa (corrige também um bloqueio otimista que falhou).
  bloqueadosUi.clear()
  for j in payload.split(SEP_REG):
    if j.len > 0: bloqueadosUi.incl j

proc contatoBloqueado*(jid: string): bool = jid.len > 0 and jid in bloqueadosUi

proc alternarBloqueioContato*(pai: HWND, jid, nome: string) =
  ## Mesma regra para o menu da conversa e a lista de contatos (Nova conversa): bloquear pede confirmação.
  if jid.len == 0 or jid.endsWith("@g.us"): return
  let bloquear = not contatoBloqueado(jid)
  if bloquear and not askQuestion(pai,
      t("Bloquear contato", "Block contact", "Bloquear contacto"),
      t("Bloquear ", "Block ", "¿Bloquear a ") & nome & "?",
      t("Contatos bloqueados não podem ligar nem enviar mensagens para você.",
        "Blocked contacts can't call you or send you messages.",
        "Los contactos bloqueados no pueden llamarte ni enviarte mensajes."),
      t("Bloquear", "Block", "Bloquear"), t("Cancelar", "Cancel", "Cancelar")):
    falar(t("Cancelado.", "Cancelled.", "Cancelado."))
    return
  if bloquear: bloqueadosUi.incl jid else: bloqueadosUi.excl jid
  falar(if bloquear: t("Bloqueando.", "Blocking.", "Bloqueando.") else: t("Desbloqueando.", "Unblocking.", "Desbloqueando."))
  enviarComando(CMD_BLOQUEAR, jid & SEP_CAMPO & (if bloquear: "1" else: "0"))

proc estaBloqueado*(info: ConversaInfo): bool = contatoBloqueado(info.id)
proc estaFixadaConv*(info: ConversaInfo): bool = info.fixada

const LIMITE_CONVERSAS_FIXADAS* = 3

proc podeAdicionarMembros*(info: ConversaInfo): bool =
  ## Grupo em que você participa e tem permissão para adicionar (administrador, ou o grupo deixa todos).
  info.grupo and info.grupoFlags notin ["0", "2"]

proc podeSairDoGrupo*(info: ConversaInfo): bool =
  info.grupo and info.grupoFlags != "0"
proc estaArquivada*(info: ConversaInfo): bool = info.arquivada
proc estaSilenciada*(info: ConversaInfo): bool =
  info.silenciadaAte == -1 or info.silenciadaAte > int64(epochTime())

proc silencioAte*(d: DuracaoSilencio): int64 =
  ## Tempos do WhatsApp: 8 horas, 1 semana e sempre (-1). dsNenhuma = 0 = ativar as notificações.
  case d
  of ds8Horas: int64(epochTime()) + 8 * 3600
  of ds1Semana: int64(epochTime()) + 7 * 24 * 3600
  of dsSempre: -1
  of dsNenhuma: 0

proc dadosComando(info: ConversaInfo, valor: string): string =
  info.id & SEP_CAMPO & (if info.grupo: "1" else: "0") & SEP_CAMPO & valor

# ---------------------------------------------------------------------------------------------
# Execução
# ---------------------------------------------------------------------------------------------

proc executarAcaoLista*(pai: HWND, acao: AcaoLista) =
  case acao
  of alNovoGrupo, alNovaComunidade, alAbrirLinkWhatsApp: discard   # telas próprias, abertas pela UI
  of alMarcarTodasLidas: falar(t("Marcar todas como lidas: ainda não disponível.",
    "Mark all as read: not available yet.", "Marcar todas como leídas: aún no disponible."))
  of alFavoritas: falar(t("Favoritas: ainda não disponível.", "Favorites: not available yet.",
    "Favoritas: aún no disponible."))
  of alNenhuma: discard

proc limparTodasConversas*(noWhatsapp, apagarConversas, apagarMidias: bool) =
  ## Quem chama já perguntou (Configurações, aba Armazenamento). Roda no thread do WPP; o resultado é falado de lá.
  falar(t("Aguarde, limpando todas as conversas em segundo plano.",
    "Please wait, clearing all chats in the background.",
    "Espera, vaciando todos los chats en segundo plano."))
  proc bit(b: bool): string = (if b: "1" else: "0")
  enviarComando(CMD_LIMPAR_TODAS, bit(noWhatsapp) & SEP_CAMPO & bit(apagarConversas) & SEP_CAMPO & bit(apagarMidias))

proc executarAcaoConversa*(pai: HWND, acao: AcaoConversa, info: ConversaInfo, duracao: DuracaoSilencio,
                           apagarMidias: bool): EfeitoConv =
  ## Quem chama já perguntou o que precisava (ex.: o diálogo de limpar). Arquivar, silenciar e limpar rodam no
  ## thread do WPP; a confirmação falada chega de lá.
  case acao
  of acBloquear:
    alternarBloqueioContato(pai, info.id, nomeDaConversa(info))
  of acAdicionarContato: discard   # tratado na UI reutilizando o diálogo de new_chat.nim
  of acLimparConversa:
    falar(t("Aguarde, limpando a conversa em segundo plano.",
      "Please wait, clearing the chat in the background.",
      "Espera, limpiando el chat en segundo plano."))
    enviarComando(CMD_LIMPAR_CONVERSA, dadosComando(info, (if apagarMidias: "1" else: "0")))
  of acApagarConversa:
    if podeSairDoGrupo(info): enviarComando(CMD_SAIR_GRUPO, info.id)   # grupo ativo: sai antes de apagar
    falar(t("Aguarde, apagando a conversa em segundo plano.",
      "Please wait, deleting the chat in the background.",
      "Espera, borrando el chat en segundo plano."))
    enviarComando(CMD_APAGAR_CONVERSA, dadosComando(info, (if apagarMidias: "1" else: "0")))
  of acArquivar:
    let novo = not estaArquivada(info)
    enviarComando(CMD_ARQUIVAR, dadosComando(info, (if novo: "1" else: "0")))
    result = EfeitoConv(mudouArq: true, arq: novo, mudouFix: novo and info.fixada, fix: false)
  of acFixar:
    let novo = not estaFixadaConv(info)
    if novo and info.totalFixadas >= LIMITE_CONVERSAS_FIXADAS:
      falar(t("Você só pode fixar até 3 conversas. Desafixe uma antes.",
        "You can pin up to 3 chats. Unpin one first.",
        "Solo puedes fijar hasta 3 chats. Quita uno antes."))
    else:
      enviarComando(CMD_FIXAR_CONVERSA, dadosComando(info, (if novo: "1" else: "0")))
      result = EfeitoConv(mudouFix: true, fix: novo)
  of acSilenciar:
    let ate = silencioAte(duracao)       # dsNenhuma (conversa já silenciada) = 0 = ativar as notificações
    enviarComando(CMD_SILENCIAR, dadosComando(info, $ate))
    result = EfeitoConv(mudouSil: true, silAte: ate)
  of acAdicionarMembros: discard        # quem chama escolhe os contatos e usa adicionarMembros
  of acDados: discard                   # a tela (Dados do contato / do grupo) é aberta pela UI
  of acSairGrupo:
    if askQuestion(pai, t("Sair do grupo", "Leave group", "Salir del grupo"),
        t("Sair do grupo ", "Leave the group ", "¿Salir del grupo ") & nomeDaConversa(info) & "?",
        t("Você deixará de receber as mensagens dele.",
          "You will stop receiving its messages.",
          "Dejarás de recibir sus mensajes."),
        t("Sair", "Leave", "Salir"), t("Cancelar", "Cancel", "Cancelar")):
      falar(t("Saindo do grupo.", "Leaving the group.", "Saliendo del grupo."))
      enviarComando(CMD_SAIR_GRUPO, info.id)
  of acTranscreverSozinha:
    var c = carregarConfigApp()
    let i = c.transcreverConversas.find(info.id)
    if i >= 0: c.transcreverConversas.delete(i)
    else: c.transcreverConversas.add info.id
    if not salvarConfigApp(c):
      falar(t("Não foi possível salvar.", "Could not save.", "No se pudo guardar."))
    elif i < 0:
      falar(t("As mensagens de voz desta conversa serão transcritas automaticamente.",
        "Voice messages in this chat will be transcribed automatically.",
        "Los mensajes de voz de este chat se transcribirán automáticamente."))
    else:
      falar(t("As mensagens de voz desta conversa não serão mais transcritas automaticamente.",
        "Voice messages in this chat will no longer be transcribed automatically.",
        "Los mensajes de voz de este chat ya no se transcribirán automáticamente."))
  of acTrancar:
    let trancar = not info.trancada
    # A confirmação falada vem do WPP (EV_ACAO_OK): diz se chegou ao WhatsApp ou ficou só aqui.
    enviarComando(CMD_TRANCAR_CONVERSA, info.id & SEP_CAMPO & (if trancar: "1" else: "0"))
  of acNenhuma: discard

# ---------------------------------------------------------------------------------------------
# Cabeçalho da conversa aberta: "Mais opções" (⋮) e "Dados do contato"
# Aqui só QUAIS itens existem e o estado deles; os rótulos e a tela ficam em chat_menus.nim / contact_details.nim.
# ---------------------------------------------------------------------------------------------

proc acoesMaisOpcoesGrupo(g: GrupoPerfilUI): seq[AcaoMaisOpcoes] =
  ## Menu do grupo, na ordem do WhatsApp; some o que o usuário não tem permissão de usar. "Dados do grupo"
  ## não fica aqui: abre pelo nome do grupo no cabeçalho (Enter ou clique) ou por Ctrl+I.
  if g.mostrarAdicionarMembros: result.add amoAdicionarMembros
  if g.mostrarEditarNome: result.add amoEditarNome
  if g.mostrarEditarDescricao: result.add amoEditarDescricao
  result.add [amoMidia, amoPesquisar, amoSilenciar]
  # Temporárias: quem pode editar os dados do grupo (admin, ou todos se o grupo não for restrito).
  if g.podeEditarDadosGrupo: result.add amoTemporarias
  if g.mostrarPermissoes: result.add [amoPermissoes, amoAdicionarComunidade]
  result.add [amoLimparConversa, amoExportar, amoDenunciar]
  if g.mostrarSairGrupo: result.add amoSairGrupo

proc acoesMaisOpcoes*(info: ConversaInfo, propria: bool, grupo = GrupoPerfilUI()): seq[AcaoMaisOpcoes] =
  ## Ordem do WhatsApp. Grupo: menu próprio (acoesMaisOpcoesGrupo, conforme `grupo`). Contato: "Adicionar aos
  ## contatos" só se ainda não salvo; a conversa consigo mesmo não tem "Adicionar aos contatos" nem "Bloquear".
  ## Robô (Meta IA) não é contato da agenda: sem "Adicionar aos contatos".
  if info.grupo:
    result = acoesMaisOpcoesGrupo(grupo)
    if mostraTranscreverSozinha(info): result.insert(amoTranscreverSozinha, result.find(amoSilenciar) + 1)
    return
  let contato = not propria
  if contato and not contatoSalvo(info) and not ehRoboWhatsApp(info.id): result.add amoAdicionarContato
  result.add amoPesquisar
  result.add amoSilenciar
  if mostraTranscreverSozinha(info): result.add amoTranscreverSozinha
  if contato and not ehRoboWhatsApp(info.id): result.add amoTemporarias
  result.add amoLimparConversa
  result.add amoExportar
  if contato: result.add amoBloquear

proc itensDadosContato*(info: ConversaInfo, propria: bool): seq[ItemDadosContato] =
  ## Contato: todas as linhas. Conversa consigo mesmo: sem grupos em comum e sem denunciar.
  ## Robô (Meta IA): sem grupos em comum (não participa de grupos).
  ## (Grupo tem tela própria: group_rules.nim / group_details.nim.)
  result = @[idcFoto, idcNome, idcNumero, idcRecado, idcMidia, idcTemporarias, idcTrancar]
  if not propria and not ehRoboWhatsApp(info.id): result.add idcGruposComum
  result.add idcFavoritos
  if not propria: result.add idcDenunciar

const
  DADOS_INFORMACAO* = {idcNome, idcNumero, idcRecado}   ## só para ler; o resto são ações (botões)
  DADOS_SEM_IMPLEMENTACAO* = {idcMidia, idcFavoritos, idcDenunciar}
    ## Ficam fora da tela até existirem de verdade. Ao implementar, tirar daqui e de executarDadosContatoPendente.

proc itensNaTelaDadosContato*(info: ConversaInfo, propria: bool): seq[ItemDadosContato] =
  ## O que a janela mostra: os itens do contato, menos os que ainda não fazem nada.
  for it in itensDadosContato(info, propria):
    if it notin DADOS_SEM_IMPLEMENTACAO: result.add it

proc recadoLocal*(jid: string): RecadoContato =
  ## Ponto único de leitura do recado, local-first (sem rede, a tela abre na hora): o que veio por último do
  ## servidor (GetUserInfo, pedido ao abrir a conversa e os dados do contato; group_actions.infoContato).
  RecadoContato(texto: infoContato(jid).recado)

proc contatoFavorito*(jid: string): bool =
  ## Favoritos (lista de contatos favoritos do WhatsApp) ainda não existe no projeto: sempre "não".
  discard jid
  false

proc avisarIndisponivel*(nome: string) =
  ## Placeholder único para as opções que só existem na tela por enquanto.
  falar(nome & t(": ainda não disponível.", ": not available yet.", ": aún no disponible."))

proc executarMaisOpcoesPendente*(acao: AcaoMaisOpcoes) =
  ## Itens do "Mais opções" sem implementação ainda (a DLL não exporta). Ao implementar, trocar o aviso.
  case acao
  of amoMidia: avisarIndisponivel(t("Mídia do grupo", "Group media", "Medios del grupo"))
  of amoAdicionarComunidade: avisarIndisponivel(t("Adicionar grupo a uma comunidade",
    "Add group to a community", "Añadir grupo a una comunidad"))
  else: discard

proc executarDadosContatoPendente*(item: ItemDadosContato, info: ConversaInfo) =
  ## Itens de "Dados do contato" sem implementação ainda. Ao implementar, trocar o aviso pela rotina real.
  case item
  of idcMidia: avisarIndisponivel(t("Mídia, links e docs", "Media, links and docs", "Medios, enlaces y docs"))
  of idcTrancar: discard executarAcaoConversa(0.HWND, acTrancar, info, dsNenhuma, false)
  of idcFavoritos:
    avisarIndisponivel(if contatoFavorito(info.id):
      t("Remover dos Favoritos", "Remove from Favorites", "Quitar de Favoritos")
    else: t("Adicionar aos Favoritos", "Add to Favorites", "Añadir a Favoritos"))
  of idcDenunciar: avisarIndisponivel(t("Denunciar ", "Report ", "Denunciar ") & nomeDaConversa(info))
  of idcFoto, idcTemporarias, idcGruposComum, idcNome, idcNumero, idcRecado: discard

proc adicionarMembros*(info: ConversaInfo, numeros: seq[string]) =
  ## Contatos já escolhidos pelo usuário (números sem @c.us). O servidor confere a permissão no grupo.
  if numeros.len == 0: return
  falar(t("Adicionando membros ao grupo.", "Adding members to the group.", "Añadiendo miembros al grupo."))
  enviarComando(CMD_ADD_MEMBROS, info.id & SEP_CAMPO & numeros.join(","))
