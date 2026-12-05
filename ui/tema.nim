## LiteZapp — tema visual (claro/escuro/sistema) da interface.
##
## A preferência (config.Tema) é lida de core/config.nim; aqui fica só a resolução para um tema
## efetivo (claro ou escuro) e os recursos GDI (pincéis/cores) prontos para as janelas usarem.
##
## Quem desenha uma janela/controle chama `paleta()` para saber as cores atuais, `tratarCorControle`
## dentro do seu WM_CTLCOLORSTATIC/WM_CTLCOLOREDIT, e `aplicarFundoJanela(hwnd)` uma vez ao criar a
## janela. Dali em diante, uma troca de tema (`recarregar()`, chamado após `config.definirTema` ou ao
## receber WM_SETTINGCHANGE do Windows) já reaplica e repinta automaticamente todas as janelas que
## chamaram `aplicarFundoJanela` — não é preciso chamar de novo.
import winim/lean
import config

type
  Paleta* = object
    fundo*: COLORREF          ## fundo da janela/diálogo
    texto*: COLORREF          ## texto normal sobre o fundo da janela
    fundoControle*: COLORREF  ## fundo de campos de edição/lista
    textoControle*: COLORREF  ## texto dentro desses campos

const
  PALETA_CLARA = Paleta(
    fundo: RGB(240, 240, 240), texto: RGB(0, 0, 0),
    fundoControle: RGB(255, 255, 255), textoControle: RGB(0, 0, 0))
  PALETA_ESCURA = Paleta(
    fundo: RGB(32, 32, 32), texto: RGB(230, 230, 230),
    fundoControle: RGB(45, 45, 45), textoControle: RGB(230, 230, 230))
  CHAVE_PERSONALIZACAO = r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"
  VALOR_APPS_TEMA_CLARO = "AppsUseLightTheme"

var
  carregado = false
  escuroEfetivo = false
  paletaAtual = PALETA_CLARA
  pincelFundo: HBRUSH = 0
  pincelFundoControle: HBRUSH = 0
  janelasComFundo: seq[HWND]   ## janelas que já chamaram aplicarFundoJanela, para reaplicar ao trocar o tema

proc sistemaUsaTemaEscuro*(): bool =
  ## Lê a preferência de tema do próprio Windows (Personalização > Cores). Assume claro se a chave
  ## não existir (Windows mais antigos não têm essa opção).
  var hKey: HKEY
  if RegOpenKeyExW(HKEY_CURRENT_USER, CHAVE_PERSONALIZACAO, 0, KEY_READ, hKey.addr) != 0:
    return false
  defer: discard RegCloseKey(hKey)
  var valor: DWORD = 1
  var tamanho: DWORD = sizeof(DWORD).DWORD
  if RegQueryValueExW(hKey, VALOR_APPS_TEMA_CLARO, nil, nil, cast[LPBYTE](valor.addr), tamanho.addr) != 0:
    return false
  valor == 0   ## 0 = usa tema escuro, 1 = usa tema claro

proc recalcular() =
  ## Cria os pincéis novos e só então reaplica/descarta os antigos — nenhuma janela fica, mesmo que
  ## por um instante, com um HBRUSH de classe apontando para um handle já destruído.
  escuroEfetivo = case config.tema()
    of temClaro: false
    of temEscuro: true
    of temSistema: sistemaUsaTemaEscuro()
  paletaAtual = if escuroEfetivo: PALETA_ESCURA else: PALETA_CLARA
  let fundoAntigo = pincelFundo
  let fundoControleAntigo = pincelFundoControle
  pincelFundo = CreateSolidBrush(paletaAtual.fundo)
  pincelFundoControle = CreateSolidBrush(paletaAtual.fundoControle)
  for hwnd in janelasComFundo:
    if IsWindow(hwnd) != 0:
      discard SetClassLongPtr(hwnd, GCLP_HBRBACKGROUND, cast[LONG_PTR](pincelFundo))
      discard InvalidateRect(hwnd, nil, TRUE)
  if fundoAntigo != 0: discard DeleteObject(fundoAntigo)
  if fundoControleAntigo != 0: discard DeleteObject(fundoControleAntigo)

proc garantirCarregado() =
  if not carregado:
    carregado = true
    recalcular()

proc recarregar*() =
  ## Chamar depois de `config.definirTema` (troca manual).
  recalcular()

proc recarregarSeSistema*(lParamSettingChange: LPARAM) =
  ## Para WM_SETTINGCHANGE: o Windows dispara essa mensagem para qualquer configuração (mouse,
  ## política, etc.), não só tema, e às vezes sem nenhuma string de identificação (lParam nulo).
  ## Só recalcula (registro + pincéis + repintura) quando a preferência é "sistema" E o parâmetro
  ## da mensagem identifica explicitamente a troca de tema ("ImmersiveColorSet", nome usado pelo
  ## Windows para a cor clara/escura) — um lParam nulo ou qualquer outra string não é tema, então
  ## não vale o custo de recalcular.
  garantirCarregado()
  if config.tema() != temSistema: return
  if lParamSettingChange == 0: return
  if lstrcmpW(cast[LPCWSTR](lParamSettingChange), "ImmersiveColorSet") != 0: return
  recalcular()

proc temaEscuro*(): bool =
  garantirCarregado()
  escuroEfetivo

proc paleta*(): Paleta =
  garantirCarregado()
  paletaAtual

proc pincelFundoJanela*(): HBRUSH =
  garantirCarregado()
  pincelFundo

proc pincelFundoDeControle*(): HBRUSH =
  garantirCarregado()
  pincelFundoControle

proc tratarCorControle*(hdc: HDC, deEdicao: bool): HBRUSH =
  ## Usar dentro de WM_CTLCOLORSTATIC (deEdicao=false) / WM_CTLCOLOREDIT (deEdicao=true):
  ## define as cores de texto/fundo no HDC recebido e devolve o pincel a retornar da mensagem.
  garantirCarregado()
  if deEdicao:
    discard SetTextColor(hdc, paletaAtual.textoControle)
    discard SetBkColor(hdc, paletaAtual.fundoControle)
    pincelFundoControle
  else:
    discard SetTextColor(hdc, paletaAtual.texto)
    discard SetBkColor(hdc, paletaAtual.fundo)
    pincelFundo

proc removerJanela*(hwnd: HWND) =
  ## Chamar no WM_DESTROY de qualquer janela que tenha chamado aplicarFundoJanela, para não deixar
  ## um HWND antigo registrado (o Windows pode reciclar o valor para outra janela depois).
  let i = janelasComFundo.find(hwnd)
  if i >= 0: janelasComFundo.del(i)

proc aplicarFundoJanela*(hwnd: HWND) =
  ## Troca o pincel de fundo da CLASSE da janela (afeta WM_ERASEBKGND) e força repintura. A janela
  ## fica registrada: uma futura troca de tema (recarregar()) reaplica o pincel novo automaticamente,
  ## sem precisar que quem desenhou a janela chame isto de novo.
  garantirCarregado()
  if hwnd notin janelasComFundo: janelasComFundo.add hwnd
  discard SetClassLongPtr(hwnd, GCLP_HBRBACKGROUND, cast[LONG_PTR](pincelFundo))
  discard InvalidateRect(hwnd, nil, TRUE)
