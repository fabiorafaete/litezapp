## What the Status player is showing now, and its window.

import winim/lean
import status_media

const
  WM_STATUS_PRONTO* = (WM_APP + 41).UINT
  TIMER_VIDEO* = 901.UINT_PTR

type
  ModoCanvasStatus* = enum
    mcsVazio
    mcsResumo
    mcsCarregando
    mcsTexto
    mcsImagem
    mcsVideo
    mcsAudio
    mcsErro

var
  hwndCanvas*: HWND
  videoHost*: HWND
  currentMode* = mcsVazio
  currentItem*: ItemPlayerStatus
  summaryText* = ""
  errorText* = ""

proc textoCaixaStatusAtual*(): string =
  ## Text or caption of the current Status, to read by character or word and to copy.
  if currentMode in {mcsVazio, mcsResumo, mcsErro}: return ""
  let t = textoSeguroExibicao(currentItem.texto)
  if t == "[conteúdo da mídia]": return ""
  t

proc textoLeituraAtual*(): string = statusReadingText(currentItem)
