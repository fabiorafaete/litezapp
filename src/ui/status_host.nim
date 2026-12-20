## What the Status screen needs from the chat screen. chatview.nim fills `chatScreen` when the program starts; the
## Status modules only call it, so they never import chatview (it imports them).
import winim/lean

type
  ChatScreenHooks* = object
    mainWindow*: proc (): HWND {.nimcall.}
    font*: proc (): HFONT {.nimcall.}
    # Who is who
    isOwnChat*: proc (chatId: string): bool {.nimcall.}
    chatTitle*: proc (chatId: string): string {.nimcall.}     ## title in the chat list ("" if there is no chat)
    savedName*: proc (chatId: string): string {.nimcall.}     ## name in the address book ("" if not saved)
    # Status tab of the main window
    tabActive*: proc (): bool {.nimcall.}
    selectTab*: proc () {.nimcall.}                           ## only marks the tab: refreshTab fills the list
    refreshTab*: proc (emptyText: string) {.nimcall.}         ## emptyText: row shown when there is no Status ("" = default)
    focusTabRow*: proc (row: int) {.nimcall.}
    countText*: proc (): string {.nimcall.}
    windowClosed*: proc () {.nimcall.}                        ## Status window closed: the tab takes the focus back
    # One sound at a time
    discardChatRecording*: proc () {.nimcall.}
    stopChatMedia*: proc () {.nimcall.}
    stopChatLinkVideo*: proc () {.nimcall.}
    forgetPendingAudio*: proc () {.nimcall.}                  ## an audio message still downloading no longer plays when ready
    saveVideoTitle*: proc (url, title: string) {.nimcall.}

var chatScreen*: ChatScreenHooks
