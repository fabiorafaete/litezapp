## LiteZapp — "iniciar com o Windows", via a chave de registro do usuário
## HKCU\Software\Microsoft\Windows\CurrentVersion\Run.
##
## A fonte da verdade é o próprio registro (não o config.cfg): se o usuário remover a entrada por
## fora (ex: Gerenciador de Tarefas > Inicialização), a tela de Configurações precisa refletir isso.
import winim/lean
import std/os
import registro

const
  CHAVE_RUN = r"Software\Microsoft\Windows\CurrentVersion\Run"
  NOME_VALOR = "LiteZapp"

proc autostartAtivo*(): bool =
  ## true se existir uma entrada "LiteZapp" na chave Run do usuário atual.
  var hKey: HKEY
  if RegOpenKeyExW(HKEY_CURRENT_USER, CHAVE_RUN, 0, KEY_READ, hKey.addr) != 0:
    return false
  defer: discard RegCloseKey(hKey)
  var tamanho: DWORD = 0
  result = RegQueryValueExW(hKey, NOME_VALOR, nil, nil, nil, tamanho.addr) == 0

proc definirAutostart*(ativo: bool): bool =
  ## Grava ou remove a entrada. Retorna false se a operação de registro falhar.
  try:
    var hKey: HKEY
    if RegOpenKeyExW(HKEY_CURRENT_USER, CHAVE_RUN, 0, KEY_WRITE, hKey.addr) != 0:
      return false
    defer: discard RegCloseKey(hKey)
    if ativo:
      let caminho = "\"" & getAppFilename() & "\""
      var w = newWideCString(caminho)
      let bytes = (w.len + 1) * 2   # inclui o terminador nulo, em bytes (wide chars)
      result = RegSetValueExW(hKey, NOME_VALOR, 0, REG_SZ,
        cast[ptr BYTE](w[0].addr), DWORD(bytes)) == 0
    else:
      let r = RegDeleteValueW(hKey, NOME_VALOR)
      result = r == 0 or r == ERROR_FILE_NOT_FOUND   # já não existir também é sucesso
  except Exception:
    registrarExcecao("Erro ao configurar autostart")
    result = false
