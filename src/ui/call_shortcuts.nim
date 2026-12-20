## Shortcuts of the call that work from any program. They exist only while the call needs them:
## Alt A answers, Alt R declines or ends, Control Shift D is the microphone. When another program already
## owns one of them, the next option of ATALHOS_GLOBAIS (core/chamadas.nim) is used.

import winim/lean
import call_state, chamadas, somdopc, videochamada

var
  registeredOption: array[AcaoAtalho, int]      ## índice do conjunto de atalho globais registeredOption; -1 = nenhum

for a in AcaoAtalho: registeredOption[a] = -1

proc shortcutLabel*(a: AcaoAtalho): string =
  if registeredOption[a] >= 0: ATALHOS_GLOBAIS[a][registeredOption[a]].rotulo else: ""

proc registerShortcut(a: AcaoAtalho) =
  if registeredOption[a] >= 0 or callWindow == 0: return
  for i in 0 ..< QUANTIDADE_ATALHOS_GLOBAIS[a]:
    let t = ATALHOS_GLOBAIS[a][i]
    if RegisterHotKey(callWindow, (ID_SHORTCUT_BASE + ord(a)).int32, (t.mods or MOD_SEMREPETIR).UINT, t.tecla.UINT) != 0:
      registeredOption[a] = i
      return

proc releaseShortcut*(a: AcaoAtalho) =
  if registeredOption[a] >= 0 and callWindow != 0:
    discard UnregisterHotKey(callWindow, (ID_SHORTCUT_BASE + ord(a)).int32)
  registeredOption[a] = -1

proc syncShortcuts*() =
  ## Atender só enquanto toca; recusar/encerrar durante toda a ligação; microfone só em ligação.
  if podeAtender(call) and not answering: registerShortcut(atAtender) else: releaseShortcut(atAtender)
  if call.ativa: registerShortcut(atRecusar) else: releaseShortcut(atRecusar)
  if podeMudo(call): registerShortcut(atMicrofone) else: releaseShortcut(atMicrofone)
