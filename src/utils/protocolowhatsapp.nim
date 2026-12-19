## LiteZapp — links "whatsapp:" abertos pelo LiteZapp (registro no Windows, só do usuário: HKCU).
##
## O site do WhatsApp (chat.whatsapp.com/CODIGO aberto no navegador) passa o convite ao aplicativo com o protocolo
## "whatsapp://chat/?code=CODIGO". O Windows entrega esse endereço ao programa registrado para "whatsapp:".
##
## Boa prática do Windows para não tomar o lugar de outro programa:
##   - o LiteZapp se anuncia em RegisteredApplications/Capabilities (aparece em Configurações > Aplicativos
##     padrão > "Escolher padrões por tipo de link", e na pergunta "Como deseja abrir?");
##   - a classe "whatsapp" própria do usuário só é criada se nenhum outro programa já responde por ela
##     (ex.: WhatsApp oficial instalado); se ela já é do LiteZapp, só atualiza o caminho do .exe.
## Nada aqui muda a escolha que o usuário já fez no Windows.
import winim/lean
import std/[os, strutils]

const
  PROGID = "LiteZapp.whatsapp"
  CHAVE_CAPACIDADES = "Software\\LiteZapp\\Capabilities"

proc lerPadrao(raiz: HKEY, caminho: string): tuple[existe: bool, valor: string] =
  ## Valor padrão (texto) de uma chave; existe = false se a chave não existe.
  var h: HKEY
  if RegOpenKeyExW(raiz, caminho, 0, KEY_READ, addr h) != ERROR_SUCCESS: return (false, "")
  defer: discard RegCloseKey(h)
  result.existe = true
  var tam: DWORD = 0
  var tipo: DWORD = 0
  if RegQueryValueExW(h, nil, nil, addr tipo, nil, addr tam) != ERROR_SUCCESS or tam == 0: return
  var buf = newSeq[uint16](tam.int div 2 + 1)
  if RegQueryValueExW(h, nil, nil, addr tipo, cast[LPBYTE](addr buf[0]), addr tam) == ERROR_SUCCESS:
    result.valor = $cast[LPWSTR](addr buf[0])

proc gravar(caminho, nome, valor: string): bool =
  ## Cria a chave em HKCU (se faltar) e grava um valor de texto. nome vazio = valor padrão.
  var h: HKEY
  if RegCreateKeyExW(HKEY_CURRENT_USER, caminho, 0, nil, 0, KEY_WRITE, nil, addr h, nil) != ERROR_SUCCESS: return false
  defer: discard RegCloseKey(h)
  let largo = newWideCString(valor)
  let nomeW = newWideCString(nome)
  RegSetValueExW(h, (if nome.len == 0: nil else: cast[LPCWSTR](nomeW[0].unsafeAddr)), 0, REG_SZ,
                 cast[ptr BYTE](largo[0].unsafeAddr), DWORD((largo.len + 1) * 2)) == ERROR_SUCCESS

proc gravarClasse(raiz, exe: string): bool =
  ## Classe de protocolo (ProgID) que abre o LiteZapp com o endereço: "exe" "%1".
  gravar(raiz, "", "URL:WhatsApp (LiteZapp)") and gravar(raiz, "URL Protocol", "") and
    gravar(raiz & "\\DefaultIcon", "", "\"" & exe & "\",0") and
    gravar(raiz & "\\shell\\open\\command", "", "\"" & exe & "\" \"%1\"")

proc comandoEhDoLiteZapp*(comando, exe: string): bool =
  ## O comando registrado abre este programa? (compara o nome do .exe, sem diferenciar maiúsculas)
  let alvo = exe.extractFilename.toLowerAscii()
  alvo.len > 0 and alvo in comando.toLowerAscii()

proc registrarProtocoloWhatsApp*(): string =
  ## Chamar ao abrir o programa. Devolve o que foi feito (para o log); vazio = nada mudou.
  let exe = getAppFilename()
  if exe.len == 0: return ""
  var feito: seq[string]
  let progid = "Software\\Classes\\" & PROGID
  let atualProgid = lerPadrao(HKEY_CURRENT_USER, progid & "\\shell\\open\\command")
  if atualProgid.valor != "\"" & exe & "\" \"%1\"":
    if gravarClasse(progid, exe): feito.add "classe " & PROGID
  if lerPadrao(HKEY_CURRENT_USER, CHAVE_CAPACIDADES & "\\URLAssociations").existe == false or
     atualProgid.valor.len == 0:
    if gravar(CHAVE_CAPACIDADES, "ApplicationName", "LiteZapp") and
       gravar(CHAVE_CAPACIDADES, "ApplicationDescription", "Cliente acessível do WhatsApp") and
       gravar(CHAVE_CAPACIDADES & "\\URLAssociations", "whatsapp", PROGID) and
       gravar("Software\\RegisteredApplications", "LiteZapp", CHAVE_CAPACIDADES):
      feito.add "capacidades"
  # "whatsapp" direto: só se ninguém responde por ele (visão HKCR = usuário + máquina) ou se já é o LiteZapp.
  let atual = lerPadrao(HKEY_CLASSES_ROOT, "whatsapp\\shell\\open\\command")
  if not atual.existe or atual.valor.len == 0:
    if gravarClasse("Software\\Classes\\whatsapp", exe): feito.add "protocolo whatsapp"
  elif comandoEhDoLiteZapp(atual.valor, exe) and atual.valor != "\"" & exe & "\" \"%1\"":
    if gravarClasse("Software\\Classes\\whatsapp", exe): feito.add "protocolo whatsapp (caminho novo)"
  if feito.len > 0: "registrado: " & feito.join(", ") else: ""
