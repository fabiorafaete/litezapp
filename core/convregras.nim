## Regras das opções da lista de conversas e do menu de cada conversa (tecla Aplicação).
##
## ESTE É O ARQUIVO PARA PREENCHER. O menu (convmenu.nim) só mostra as opções e devolve a escolha;
## tudo o que é "saber o estado" e "fazer" fica aqui:
##   1) os predicados `estaXxx` / `contatoSalvo` decidem o texto de cada item (Fixar x Desafixar etc.);
##   2) `executarAcaoLista` e `executarAcaoConversa` executam a escolha.
## Já funcionam: arquivar, fixar, silenciar, limpar conversa, sair do grupo e adicionar membros. Ainda são
## esqueleto (só avisam por voz): bloquear, adicionar aos contatos e as opções da lista (novo grupo, nova
## comunidade, marcar todas como lidas, favoritas).
import winim/lean
import std/[strutils, times]
import acessibilidade, wppapi

type
  ConversaInfo* = object
    id*, nome*: string
    grupo*: bool              ## id termina em @g.us
    arquivada*: bool          ## estado atual (vem da lista que o WPP envia)
    silenciadaAte*: int64     ## 0 = não silenciada; -1 = para sempre; senão segundos Unix
    fixada*: bool
    totalFixadas*: int        ## quantas conversas estão fixadas agora (o limite é 3, como no WhatsApp)
    grupoFlags*: string       ## só em grupo: "0" não participa, "1" pode adicionar membros, "2" participa sem poder
    bloqueado*: bool
    canal*: bool              ## id termina em @newsletter (canal que o usuário segue)

  EfeitoConv* = object        ## o que mudou, para a tela atualizar na hora (o WPP confirma logo depois)
    mudouArq*: bool
    arq*: bool
    mudouSil*: bool
    silAte*: int64
    mudouFix*: bool
    fix*: bool

  AcaoLista* = enum           ## botão "Mais opções das conversas"
    alNenhuma
    alNovoGrupo, alNovaComunidade, alMarcarTodasLidas, alFavoritas, alAgendadas, alProcurarCanais

  AcaoConversa* = enum        ## tecla Aplicação sobre uma conversa da lista
    acNenhuma
    acBloquear, acAdicionarContato, acLimparConversa, acArquivar, acFixar, acSilenciar
    acAdicionarMembros, acSairGrupo      ## só em grupo
    acInfoCanal, acDeixarDeSeguir        ## só em canal

  DuracaoSilencio* = enum     ## só vale para acSilenciar; dsNenhuma = ativar as notificações de novo
    dsNenhuma, ds8Horas, ds1Semana, dsSempre

# ---------------------------------------------------------------------------------------------
# Estado da conversa (o texto do menu muda conforme estas respostas)
# ---------------------------------------------------------------------------------------------

proc contatoSalvo*(info: ConversaInfo): bool =
  ## PROVISÓRIO: conversa cujo nome é só número/telefone é tratada como contato não salvo.
  ## Troque pela consulta real quando existir.
  let n = info.nome.strip()
  if n.len == 0: return false
  for c in n:
    if c notin {'0'..'9', '+', ' ', '-', '(', ')'}: return true
  false

proc estaBloqueado*(info: ConversaInfo): bool = info.bloqueado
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
  of alNovoGrupo: discard
  of alNovaComunidade: falar("Nova comunidade: ainda não disponível.")
  of alMarcarTodasLidas: falar("Marcar todas como lidas: ainda não disponível.")
  of alFavoritas: falar("Favoritas: ainda não disponível.")
  of alAgendadas: discard              # o chatview abre a lista (ui/agendadas.nim)
  of alProcurarCanais: discard         # o chatview abre a busca (ui/canais.nim)
  of alNenhuma: discard

proc executarAcaoConversa*(pai: HWND, acao: AcaoConversa, info: ConversaInfo, duracao: DuracaoSilencio,
                           apagarMidias: bool): EfeitoConv =
  ## Quem chama já perguntou o que precisava (ex.: o diálogo de limpar). Arquivar, silenciar e limpar rodam no
  ## thread do WPP; a confirmação falada chega de lá.
  case acao
  of acBloquear:
    falar(if estaBloqueado(info): "Desbloqueando contato." else: "Bloqueando contato.")
    enviarComando(CMD_BLOQUEAR_CONTATO, info.id & SEP_CAMPO & (if estaBloqueado(info): "0" else: "1"))
  of acAdicionarContato: falar("Adicionar aos contatos: ainda não disponível.")
  of acLimparConversa:
    falar("Aguarde, limpando a conversa em segundo plano.")
    enviarComando(CMD_LIMPAR_CONVERSA, dadosComando(info, (if apagarMidias: "1" else: "0")))
  of acArquivar:
    let novo = not estaArquivada(info)
    enviarComando(CMD_ARQUIVAR, dadosComando(info, (if novo: "1" else: "0")))
    result = EfeitoConv(mudouArq: true, arq: novo, mudouFix: novo and info.fixada, fix: false)
  of acFixar:
    let novo = not estaFixadaConv(info)
    if novo and info.totalFixadas >= LIMITE_CONVERSAS_FIXADAS:
      falar("Você só pode fixar até 3 conversas. Desafixe uma antes.")
    else:
      enviarComando(CMD_FIXAR_CONVERSA, dadosComando(info, (if novo: "1" else: "0")))
      result = EfeitoConv(mudouFix: true, fix: novo)
  of acSilenciar:
    if info.canal:                       # canal: ligado/desligado, sem duração (como no WhatsApp)
      let novo = not estaSilenciada(info)
      enviarComando(CMD_SILENCIAR, dadosComando(info, (if novo: "-1" else: "0")))
      return EfeitoConv(mudouSil: true, silAte: (if novo: -1'i64 else: 0'i64))
    let ate = silencioAte(duracao)       # dsNenhuma (conversa já silenciada) = 0 = ativar as notificações
    enviarComando(CMD_SILENCIAR, dadosComando(info, $ate))
    result = EfeitoConv(mudouSil: true, silAte: ate)
  of acAdicionarMembros: discard        # quem chama escolhe os contatos e usa adicionarMembros
  of acSairGrupo:
    if MessageBoxW(pai, "Sair do grupo " & info.nome & "? Você deixará de receber as mensagens dele.",
                   "Sair do grupo", MB_YESNO or MB_ICONQUESTION) == IDYES:
      falar("Saindo do grupo.")
      enviarComando(CMD_SAIR_GRUPO, info.id)
  of acInfoCanal:
    falar("Abrindo informações do canal.")
    enviarComando(CMD_CANAL_INFO, info.id)
  of acDeixarDeSeguir:
    if MessageBoxW(pai, "Deixar de seguir o canal " & info.nome & "? Ele sai da aba Canais.",
                   "Deixar de seguir", MB_YESNO or MB_ICONQUESTION) == IDYES:
      falar("Deixando de seguir o canal.")
      enviarComando(CMD_CANAL_SEGUIR, info.id & SEP_CAMPO & "0")
  of acNenhuma: discard

proc adicionarMembros*(info: ConversaInfo, numeros: seq[string]) =
  ## Contatos já escolhidos pelo usuário (números sem @c.us). O servidor confere a permissão no grupo.
  if numeros.len == 0: return
  falar("Adicionando membros ao grupo.")
  enviarComando(CMD_ADD_MEMBROS, info.id & SEP_CAMPO & numeros.join(","))
