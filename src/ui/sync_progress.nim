## Progress of the first sync and of the downloads: window title, sounds and what is spoken.

import winim/lean
import std/strutils
import accessibility, accounts, winutil, wppapi, background, sounds, config, progress_rules, i18n
import chat_list, chat_list_state, main_screens, main_window_state, unread_row
from std/times import epochTime
from settings_general import nil

var trayState = ""   ## last state of the connection: "2" = connected, "1" = syncing

proc unreadNow(): int =
  ## Messages or chats, as chosen in Settings.
  let now = int64(epochTime())
  case config.unreadCount()
  of ucMessages: unreadTotal(chats, now)
  of ucChats: unreadChats(chats, now)

proc unreadSummary*(): string =
  ## "5 unread messages" or "2 unread chats".
  let n = unreadNow()
  case config.unreadCount()
  of ucMessages: (if n > 0: unreadText(n) else: t("Nenhuma mensagem não lida", "No unread messages", "Ningún mensaje sin leer"))
  of ucChats: unreadChatsText(n)

proc refreshWindowTitle() =
  ## What Alt+Tab and the screen reader say: only the number of unread messages or chats goes with the name.
  let unread = unreadNow()
  let title = programTitle() & (case windowStage
    of ejSync: t(", Sincronizando conversas", ", Syncing chats", ", Sincronizando chats")
    of ejMidias: t(", baixando mídias", ", downloading media", ", descargando archivos")
    of ejNormal: (if unread > 0: ", " & $unread else: ""))
  if getWinText(hwndMain) != title: setWinText(hwndMain, title)

proc refreshTrayText() =
  definirDicaBandeja(programTitle() & (case trayState
    of "2": t(", conectado", ", connected", ", conectado") &
            (if unreadNow() > 0: ", " & unreadSummary() else: "")
    of "1": t(", sincronizando as conversas", ", syncing chats", ", sincronizando los chats")
    else: ""))

proc refreshUnreadCount*() =
  ## The chat list changed: the tray icon and the window title follow it.
  refreshWindowTitle()
  refreshTrayText()

aoMudarIdioma(proc () {.nimcall.} =
  refreshAccounts()        # "Account 2" is said in the new language
  refreshUnreadCount())
settings_general.unreadCountChanged = refreshUnreadCount

proc stopWindowStage*() =
  ## A conexão caiu ou a sessão acabou no meio da sincronização ou das mídias: o título volta ao normal,
  ## sem o som de conversas prontas (nada terminou).
  windowStage = ejNormal
  refreshUnreadCount()

proc isWindowActive*(): bool =
  ## O LiteZapp (ou uma caixa de diálogo dele) está em primeiro plano? O progresso de sincronização
  ## só é falado com a janela em uso: em outro programa o leitor de tela não deve ser interrompido.
  let fg = GetForegroundWindow()
  fg != 0 and (fg == hwndMain or GetAncestor(fg, 3) == hwndMain)   # 3 = GA_ROOTOWNER

proc applyWindowStage*(etapa: WindowStage) =
  ## Título da janela (Insert+T) e anúncio da etapa. O som de carregamento toca uma vez ao entrar
  ## na sincronização; o de conversas prontas, uma vez ao voltar ao título normal depois disso.
  if windowStage == etapa: return
  windowStage = etapa
  refreshWindowTitle()
  if etapa != ejNormal and isWindowActive(): falar(getWinText(hwndMain), false)
  if etapa == ejSync and not loadingSoundPlayed:
    loadingSoundPlayed = true
    tocarSom(sCarregando)
  elif etapa == ejNormal and loadingSoundPlayed and not chatsSoundPlayed:
    chatsSoundPlayed = true
    tocarSom(sConversasProntas)

template PARTIAL_SYNC_TEXT: string =
  t("Não deu para sincronizar tudo agora. O restante continua em segundo plano.",
    "Couldn't sync everything now. The rest continues in the background.",
    "No se pudo sincronizar todo ahora. El resto sigue en segundo plano.")

proc onDownloadStage*(payload: string) =
  ## History and automatic media download. Only the media queue changes the window title.
  ## Nothing is spoken outside the window, and then the milestone is not spent: the next one is announced on return.
  if currentScreen in {tLogin, tQr, tNumero}: return   # left over from a session that ended
  let fields = payload.split(SEP_CAMPO)
  if fields.len < 2: return
  let percent = try: parseInt(fields[1]) except ValueError: 0
  let stage = try: DownloadStage(parseInt(fields[0])) except ValueError, RangeDefect: return
  var text = ""
  case stage
  of dsMediaStarted:
    if config.baixarMidiasAuto(): applyWindowStage(ejMidias)
    return
  of dsMediaDone:
    if windowStage == ejMidias: applyWindowStage(ejNormal)
    return
  of dsChatsStarted:
    text = t("Baixando todas as conversas. Você pode continuar usando o aplicativo.",
             "Downloading all chats. You can keep using the app.",
             "Descargando todos los chats. Puedes seguir usando la aplicación.")
  of dsChatsDone:
    if windowStage != ejMidias: applyWindowStage(ejNormal)
    text = t("Download das conversas concluído.", "Chats downloaded.", "Descarga de los chats completada.")
  of dsChatsProgress:
    # Milestones: 1%, 2%, 3%, 4%, 5%, 10%... The core sends every new percentage.
    if not (isWindowActive() and passedMilestone(percent, progressLastMilestone, progressLastPercent)): return
    text = t("Baixando conversas ", "Downloading chats ", "Descargando chats ") & $percent & "%"
  if stage != dsChatsProgress:
    progressLastMilestone = 0
    progressLastPercent = 0
  if isWindowActive(): falar(text, false)

proc handleInitialSyncProgress*(s: string) =
  let f = s.split(SEP_CAMPO, 1)
  if f.len == 2:
    let pct = try: parseInt(f[0]) except ValueError: 0
    # Só a tela de espera troca para a de progresso. Se a lista de conversas já está aberta, ela
    # continua utilizável e o progresso apenas é falado; em outras telas (login, QR) nem isso.
    if currentScreen notin {tCarregando, tSync, tChat}: return
    if currentScreen in {tCarregando, tSync}:
      # O foco fica na barra de progresso (controle de verdade, com nome e porcentagem), não no rótulo de
      # texto: num rótulo focado o leitor de tela dizia "desconhecido" logo depois de "Sincronizando".
      setWinText(hwndLblStatus, f[1])
      setWinText(hwndProgress, f[1])
      discard SendMessageW(hwndProgress, 0x0402, pct, 0)   # PBM_SETPOS antes de mostrar: nunca aparece vazia
    if currentScreen == tCarregando:
      showScreen(tSync, hwndProgress, "")
    applyWindowStage(ejSync)
    if isWindowActive() and passedMilestone(pct, bootLastSpeech, bootLastPercent):
      falar(f[1], false)

proc updateTrayStatus*(s: string) =
  trayState = s
  refreshTrayText()
  # "2" = conectado, fora da sincronização inicial e da rajada offline. O histórico antigo
  # em segundo plano não segura o título.
  if s == "2" and windowStage == ejSync: applyWindowStage(ejNormal)
  elif s notin ["1", "2"]: stopWindowStage()   # sem conexão nada está sendo baixado

proc finishInitialSync*(s: string) =
  bootLastSpeech = 0
  bootLastPercent = 0
  if windowStage == ejSync: applyWindowStage(ejNormal)
  let ativa = isWindowActive()
  if currentScreen == tSync:
    setWinText(hwndLblStatus, t("Conectado. Abrindo as conversas...",
      "Connected. Opening chats...", "Conectado. Abriendo los chats..."))
    showScreen(tCarregando, hwndLblStatus,
      (if not ativa: ""
       elif s == "1": t("Sincronização concluída. Abrindo as conversas.",
         "Sync finished. Opening chats.", "Sincronización terminada. Abriendo los chats.")
       else: PARTIAL_SYNC_TEXT))
  elif currentScreen == tChat and s != "1" and ativa:
    falar(PARTIAL_SYNC_TEXT, false)   # lista já aberta: só avisa que o resto continua em segundo plano
