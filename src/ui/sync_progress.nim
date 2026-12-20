## Progress of the first sync and of the downloads: window title, sounds and what is spoken.

import winim/lean
import std/strutils
import acessibilidade, winutil, wppapi, segundoplano, sons, config, i18n
import main_screens, main_window_state

proc interromperEtapaJanela*() =
  ## A conexão caiu ou a sessão acabou no meio da sincronização ou das mídias: o título volta ao normal,
  ## sem o som de conversas prontas (nada terminou).
  if etapaJanela == ejNormal: return
  etapaJanela = ejNormal
  setWinText(hwndMain, "LiteZapp")

proc marcoDeProgresso(pct: int): int =
  ## Marcos dinâmicos para sincronização (Evita encher o buffer do leitor de tela)
  ## Fala 1, 2, 3, 4, 5, 10, 15, 20, 30, 40...
  if pct >= 20: (pct div 10) * 10
  elif pct >= 5: (pct div 5) * 5
  else: pct

proc passouMarco(pct: int, ultimoMarco, ultimoPct: var int): bool =
  ## true quando `pct` chegou a um marco novo que vale a pena falar. Se a porcentagem voltou atrás
  ## (começou outra sincronização), recomeça a contar. Serve à sincronização inicial e à em segundo plano.
  if pct < ultimoPct: ultimoMarco = 0
  ultimoPct = pct
  let m = marcoDeProgresso(pct)
  if m <= ultimoMarco: return false
  ultimoMarco = m
  true

proc janelaAtiva*(): bool =
  ## O LiteZapp (ou uma caixa de diálogo dele) está em primeiro plano? O progresso de sincronização
  ## só é falado com a janela em uso: em outro programa o leitor de tela não deve ser interrompido.
  let fg = GetForegroundWindow()
  fg != 0 and (fg == hwndMain or GetAncestor(fg, 3) == hwndMain)   # 3 = GA_ROOTOWNER

proc aplicarEtapaJanela*(etapa: EtapaJanela) =
  ## Título da janela (Insert+T) e anúncio da etapa. O som de carregamento toca uma vez ao entrar
  ## na sincronização; o de conversas prontas, uma vez ao voltar ao título normal depois disso.
  if etapaJanela == etapa: return
  etapaJanela = etapa
  let titulo = case etapa
    of ejSync: t("LiteZapp, Sincronizando conversas", "LiteZapp, Syncing chats", "LiteZapp, Sincronizando chats")
    of ejMidias: t("LiteZapp, baixando mídias", "LiteZapp, downloading media", "LiteZapp, descargando archivos")
    of ejNormal: "LiteZapp"
  setWinText(hwndMain, titulo)
  if etapa != ejNormal and janelaAtiva(): falar(titulo, false)
  if etapa == ejSync and not somCarregandoTocado:
    somCarregandoTocado = true
    tocarSom(sCarregando)
  elif etapa == ejNormal and somCarregandoTocado and not somConversasTocado:
    somConversasTocado = true
    tocarSom(sConversasProntas)

template TEXTO_SYNC_PARCIAL: string =
  t("Não deu para sincronizar tudo agora. O restante continua em segundo plano.",
    "Couldn't sync everything now. The rest continues in the background.",
    "No se pudo sincronizar todo ahora. El resto sigue en segundo plano.")

proc onDownloadStage*(payload: string) =
  ## History and automatic media download. Only the media queue changes the window title.
  ## Nothing is spoken outside the window, and then the milestone is not spent: the next one is announced on return.
  if telaAtual in {tLogin, tQr, tNumero}: return   # left over from a session that ended
  let fields = payload.split(SEP_CAMPO)
  if fields.len < 2: return
  let percent = try: parseInt(fields[1]) except ValueError: 0
  let stage = try: DownloadStage(parseInt(fields[0])) except ValueError, RangeDefect: return
  var text = ""
  case stage
  of dsMediaStarted:
    if config.baixarMidiasAuto(): aplicarEtapaJanela(ejMidias)
    return
  of dsMediaDone:
    if etapaJanela == ejMidias: aplicarEtapaJanela(ejNormal)
    return
  of dsChatsStarted:
    text = t("Baixando todas as conversas. Você pode continuar usando o aplicativo.",
             "Downloading all chats. You can keep using the app.",
             "Descargando todos los chats. Puedes seguir usando la aplicación.")
  of dsChatsDone:
    if etapaJanela != ejMidias: aplicarEtapaJanela(ejNormal)
    text = t("Download das conversas concluído.", "Chats downloaded.", "Descarga de los chats completada.")
  of dsChatsProgress:
    # Milestones: 1%, 2%, 3%, 4%, 5%, 10%... The core sends every new percentage.
    if not (janelaAtiva() and passouMarco(percent, progUltimoMarco, progUltimoPct)): return
    text = t("Baixando conversas ", "Downloading chats ", "Descargando chats ") & $percent & "%"
  if stage != dsChatsProgress:
    progUltimoMarco = 0
    progUltimoPct = 0
  if janelaAtiva(): falar(text, false)

proc handleInitialSyncProgress*(s: string) =
  let f = s.split(SEP_CAMPO, 1)
  if f.len == 2:
    let pct = try: parseInt(f[0]) except ValueError: 0
    # Só a tela de espera troca para a de progresso. Se a lista de conversas já está aberta, ela
    # continua utilizável e o progresso apenas é falado; em outras telas (login, QR) nem isso.
    if telaAtual notin {tCarregando, tSync, tChat}: return
    if telaAtual in {tCarregando, tSync}:
      # O foco fica na barra de progresso (controle de verdade, com nome e porcentagem), não no rótulo de
      # texto: num rótulo focado o leitor de tela dizia "desconhecido" logo depois de "Sincronizando".
      setWinText(hwndLblStatus, f[1])
      setWinText(hwndProg, f[1])
      discard SendMessageW(hwndProg, 0x0402, pct, 0)   # PBM_SETPOS antes de mostrar: nunca aparece vazia
    if telaAtual == tCarregando:
      mostrarTela(tSync, hwndProg, "")
    aplicarEtapaJanela(ejSync)
    if janelaAtiva() and passouMarco(pct, bootUltimaFala, bootUltimoPct):
      falar(f[1], false)

proc updateTrayStatus*(s: string) =
  definirDicaBandeja(case s
                     of "2": t("liteZapp Conectado", "liteZapp Connected", "liteZapp Conectado")
                     of "1": t("liteZapp sincronizando as conversas", "liteZapp syncing chats", "liteZapp sincronizando los chats")
                     else: "liteZapp")
  # "2" = conectado, fora da sincronização inicial e da rajada offline. O histórico antigo
  # em segundo plano não segura o título.
  if s == "2" and etapaJanela == ejSync: aplicarEtapaJanela(ejNormal)
  elif s notin ["1", "2"]: interromperEtapaJanela()   # sem conexão nada está sendo baixado

proc finishInitialSync*(s: string) =
  bootUltimaFala = 0
  bootUltimoPct = 0
  if etapaJanela == ejSync: aplicarEtapaJanela(ejNormal)
  let ativa = janelaAtiva()
  if telaAtual == tSync:
    setWinText(hwndLblStatus, t("Conectado. Abrindo as conversas...",
      "Connected. Opening chats...", "Conectado. Abriendo los chats..."))
    mostrarTela(tCarregando, hwndLblStatus,
      (if not ativa: ""
       elif s == "1": t("Sincronização concluída. Abrindo as conversas.",
         "Sync finished. Opening chats.", "Sincronización terminada. Abriendo los chats.")
       else: TEXTO_SYNC_PARCIAL))
  elif telaAtual == tChat and s != "1" and ativa:
    falar(TEXTO_SYNC_PARCIAL, false)   # lista já aberta: só avisa que o resto continua em segundo plano
