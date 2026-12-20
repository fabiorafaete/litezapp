## Fachada pública do módulo de autoatualização do LiteZapp — separado do resto do programa.
## main.nim só chama estas procs e trata o WM_LZ_ATUALIZACAO (ver update_progress.nim) e EV_PRONTO.
import std/[os, strutils, options, atomics]
import winim/lean
import app_log
import github
import download
import installer
from minisign import CHAVE_PUBLICA_MINISIGN
import update_progress

export update_progress
export installer
export github

import app_version as versaoApp
import i18n

const
  DONO_REPO = "fabiorafaete"
  NOME_REPO = "litezapp"
  ARQ_VERSAO_PULADA = "atualizacao_versao_pulada.txt"

type
  RespostaUsuario* = enum ruAtualizarAgora, ruLembrarDepois, ruPularVersao
  PerguntarAoUsuario* = proc(hwndOwner: HWND, atual, nova, notas: string): RespostaUsuario

var
  atualizacaoEmAndamentoFlag: Atomic[bool]
  cancelamentoPedidoFlag: Atomic[bool]
  pedidoFechamentoFlag: Atomic[bool]   ## true: instalou com sucesso, main.nim deve fechar esta instância
  perguntarCb: PerguntarAoUsuario
  hwndAtual: HWND = 0

proc atualizacaoEmAndamento*(): bool = atualizacaoEmAndamentoFlag.load

proc definirPerguntaUsuario*(cb: PerguntarAoUsuario) =
  ## main.nim registra aqui a função que mostra o diálogo acessível (ui/update_dialog.nim).
  perguntarCb = cb

proc cancelarDownloadAtualizacao*() =
  cancelamentoPedidoFlag.store(true)

proc consumirPedidoFechamento*(): bool =
  ## true uma única vez, assim que a atualização instala com sucesso e relança uma nova instância
  ## já confirmada: main.nim deve fechar esta (a antiga) para não disputar a porta do servidor local
  ## com a nova. Chamado a partir do laço da GUI ao drenar o WM_LZ_ATUALIZACAO (ver update_progress.nim).
  pedidoFechamentoFlag.exchange(false)

proc versaoPulada(): string =
  try: readFile(getAppDir() / ARQ_VERSAO_PULADA).strip()
  except Exception: ""

proc marcarVersaoPulada(v: string) =
  try: writeFile(getAppDir() / ARQ_VERSAO_PULADA, v)
  except Exception: discard

proc nomeAtivoBinario(): string = "LiteZapp.exe"
const NOME_ATIVO_ANTIGO = "main.exe"   ## releases antigas só tinham o executável com este nome
proc nomeAtivoSums(): string = "SHA256SUMS"
proc nomeAtivoAssinatura(): string = "SHA256SUMS.minisig"

proc urlDoAtivo(release: github.ReleaseInfo, nome: string): string =
  for a in release.ativos:
    if a.nome == nome: return a.urlDownload
  ""

proc executarFluxo(manual: bool) =
  {.cast(gcsafe).}:
    if atualizacaoEmAndamentoFlag.exchange(true):
      return   # já havia uma verificação/atualização em andamento
    cancelamentoPedidoFlag.store(false)

    try:
      update_progress.reportarFase(t("Verificando atualizações", "Checking for updates", "Buscando actualizaciones"))
      let releaseOpt = github.buscarUltimoRelease(DONO_REPO, NOME_REPO)
      if releaseOpt.isNone:
        if manual:
          update_progress.enviarProgresso(t("Não foi possível verificar atualizações agora. Tente novamente mais tarde.",
            "Couldn't check for updates now. Try again later.",
            "No se pudo buscar actualizaciones ahora. Inténtalo más tarde."), true)
        return
      let release = releaseOpt.get()

      if not github.haNovaVersao(versaoApp.VERSAO_APP, release):
        if manual:
          update_progress.enviarProgresso(t("Você já está na versão mais recente do LiteZapp.",
            "You already have the latest LiteZapp version.",
            "Ya tienes la versión más reciente de LiteZapp."), true)
        return

      if CHAVE_PUBLICA_MINISIGN.len == 0:
        # Without the public key no download can be verified, so it would always be refused at the end.
        escreverLog("Atualização: há a versão " & release.versao & ", mas este executável não tem a chave pública.")
        if manual:
          update_progress.enviarProgresso(
            t("Há uma versão nova, ", "There is a new version, ", "Hay una versión nueva, ") & release.versao &
            t(", mas esta cópia não consegue se atualizar sozinha. Baixe pela página do LiteZapp no GitHub.",
              ", but this copy can't update itself. Download it from the LiteZapp page on GitHub.",
              ", pero esta copia no puede actualizarse sola. Descárgala de la página de LiteZapp en GitHub."), true)
        return

      if not manual and release.versao == versaoPulada():
        return   # o usuário pediu para pular esta versão

      if perguntarCb == nil:
        escreverLog("Atualização: diálogo de confirmação não registrado; abortando por segurança.")
        return
      let resposta = perguntarCb(hwndAtual, versaoApp.VERSAO_APP, release.versao, release.notas)
      case resposta
      of ruLembrarDepois:
        return
      of ruPularVersao:
        marcarVersaoPulada(release.versao)
        return
      of ruAtualizarAgora:
        discard

      let urlSums = urlDoAtivo(release, nomeAtivoSums())
      let urlAssinatura = urlDoAtivo(release, nomeAtivoAssinatura())
      var nomeBinario = nomeAtivoBinario()
      var urlBinario = urlDoAtivo(release, nomeBinario)
      if urlBinario.len == 0:
        nomeBinario = NOME_ATIVO_ANTIGO
        urlBinario = urlDoAtivo(release, nomeBinario)
      if urlSums.len == 0 or urlAssinatura.len == 0 or urlBinario.len == 0:
        escreverLog("Atualização: a release " & release.tag & " não tem os arquivos esperados.")
        update_progress.enviarProgresso(t("A atualização não pôde continuar: faltam arquivos na publicação.",
          "The update couldn't continue: files are missing from the release.",
          "La actualización no pudo seguir: faltan archivos en la publicación."), true)
        return

      let cbProgresso = proc(fase: FaseDownload, baixado, total: int64) {.gcsafe.} =
        {.cast(gcsafe).}:
          case fase
          of fdBaixando:
            let pct = if total > 0: int(baixado * 100 div total) else: 0
            let detalhe = $(baixado div 1_000_000) & t(" de ", " of ", " de ") & $(max(total, 1) div 1_000_000) & " MB"
            update_progress.reportarPercentual(t("Baixando atualização", "Downloading update", "Descargando actualización"), pct, detalhe)
          of fdVerificandoAssinatura, fdVerificandoHash:
            update_progress.reportarFase(t("Verificando segurança do arquivo", "Checking the file security", "Comprobando la seguridad del archivo"))

      let res = download.baixarEVerificar(urlSums, urlAssinatura, urlBinario, nomeBinario,
                                           cbProgresso, addr cancelamentoPedidoFlag)
      if not res.ok:
        if res.erro == "CANCELADO":
          update_progress.enviarProgresso(t("Atualização cancelada.", "Update cancelled.", "Actualización cancelada."), true)
        else:
          update_progress.enviarProgresso(res.erro, true)
        return

      update_progress.reportarFase(t("Instalando", "Installing", "Instalando"))
      let (ok, erro) = installer.instalarEReiniciar(res.caminhoArquivo, versaoApp.VERSAO_APP)
      if not ok:
        update_progress.enviarProgresso(erro, true)
        return
      update_progress.enviarProgresso(t("Atualização concluída, reinicie o LiteZapp.",
        "Update finished. Restart LiteZapp.",
        "Actualización terminada, reinicia LiteZapp."), true)
      ## A troca já relançou uma nova instância (verificada e confirmada). Avisa main.nim (via
      ## consumirPedidoFechamento(), lido ao drenar o WM_LZ_ATUALIZACAO) para fechar esta instância
      ## antiga e não deixar duas disputando a mesma porta do servidor local.
      pedidoFechamentoFlag.store(true)
      if hwndAtual != 0: discard PostMessageW(hwndAtual, update_progress.WM_LZ_ATUALIZACAO, 0, 0)
    finally:
      atualizacaoEmAndamentoFlag.store(false)

proc verificarAtualizacoesThread(args: tuple[hwnd: HWND, manual: bool]) {.thread.} =
  update_progress.definirJanelaProgresso(args.hwnd)
  executarFluxo(args.manual)

var thrAtu: Thread[tuple[hwnd: HWND, manual: bool]]

proc verificarAtualizacoes*(hwnd: HWND, manual: bool) =
  if atualizacaoEmAndamento(): return
  hwndAtual = hwnd
  update_progress.definirJanelaProgresso(hwnd)
  if thrAtu.running: return
  createThread(thrAtu, verificarAtualizacoesThread, (hwnd, manual))
