## Choice of speaker and microphone, microphone test and warning when one is unplugged.

import winim/lean, accessibility, config, i18n, opus_decoder, audio_effects, audio_engine, audio_native, audio_recorder

const
  MAX_DISPOSITIVOS = 32

proc listarDispositivos(tipoCaptura: cint): seq[string] =
  var buf = newSeq[byte](MAX_DISPOSITIVOS * 256)
  let n = lz_audio_listar_dispositivos(tipoCaptura, buf[0].addr, MAX_DISPOSITIVOS.cint)
  for i in 0 ..< n.int:
    result.add $cast[cstring](buf[i * 256].addr)

proc listarDispositivosSaida*(): seq[string] = listarDispositivos(0)

proc listarDispositivosEntrada*(): seq[string] = listarDispositivos(1)

proc definirDispositivoSaida*(nome: string): bool =
  ## Troca o dispositivo de saída do motor de reprodução. "" = padrão do sistema. Recusa trocar
  ## enquanto algo está tocando (ver nota em lz_audio_definir_saida, no bloco C): reinicializar o
  ## engine com algo tocando invalidaria o ma_sound em uso.
  ## Retorna true só quando o dispositivo PEDIDO (ou o padrão, se nome == "") ficou realmente em
  ## uso — se `nome` não existir mais, a função C já recupera o padrão sozinha, mas aqui isso conta
  ## como false, para quem chama não persistir um nome que não está de fato ativo.
  if not engineOk or enginePtr == nil or motorAudioEmUso(): return false
  pararEfeitoPrevia()   # só uma prévia das Configurações: não impede a troca, mas não pode sobrar no motor antigo
  let r = lz_audio_definir_saida(enginePtr, nome.cstring)
  engineOk = r != 0
  r == 1

proc definirDispositivoEntrada*(nome: string) =
  ## Dispositivo a usar na PRÓXIMA captura (gravação de voz, ou teste de microfone). "" = padrão.
  ## Não afeta uma captura já em andamento.
  lz_audio_definir_entrada_preferida(nome.cstring)

proc nivelCapturaAtual*(): float =
  ## Pico 0..1 do bloco de áudio mais recente, enquanto uma captura está ativa (ver `gravando`/
  ## start_miniaudio_capture). Para o medidor de volume do microfone na tela de Configurações.
  lz_audio_nivel_captura_atual().float

var
  testandoMicrofone = false

proc iniciarTesteMicrofone*(): bool =
  ## Abre o microfone só para o medidor de volume da aba "Dispositivos de Som" — sem gravar
  ## nenhuma mensagem de voz. Recusa se já há uma gravação real em andamento.
  if gravando or testandoMicrofone: return false
  # Com retorno: a voz sai na hora no fone/alto-falante escolhido.
  if lz_monitor_microfone_iniciar() != 0: return false
  testandoMicrofone = true
  true

proc pararTesteMicrofone*() =
  if not testandoMicrofone: return
  lz_monitor_microfone_parar()
  testandoMicrofone = false

var
  saidaJaAvisada = ""   ## evita repetir o aviso de voz a cada 5s enquanto a troca fica bloqueada

proc verificarDispositivosDesconectados*() =
  ## Chamado periodicamente (ver main.nim): se o dispositivo de saída/entrada escolhido pelo usuário
  ## não existe mais na lista atual, avisa por voz e volta ao padrão do sistema. Roda mesmo com a
  ## tela de Configurações fechada. Nada customizado (ambos "" = padrão): sai sem nem enumerar os
  ## dispositivos, para não gastar esse custo a cada 5s no caso comum.
  let saida = config.dispositivoSaidaId()
  let entrada = config.dispositivoEntradaId()
  if saida.len == 0 and entrada.len == 0: return

  if saida.len > 0 and saida notin listarDispositivosSaida():
    if saida != saidaJaAvisada:
      falar(t("Dispositivo ", "Device ", "Dispositivo ") & saida &
        t(" desconectado. O padrão do sistema está em uso agora.",
          " disconnected. The system default is in use now.",
          " desconectado. El predeterminado del sistema está en uso ahora."))
      saidaJaAvisada = saida   # avisa uma vez só; não repete a cada tick enquanto fica bloqueado
    if definirDispositivoSaida(""):
      config.definirDispositivoSaidaId("")
      saidaJaAvisada = ""
    # senão (algo tocando agora, ver definirDispositivoSaida): tenta de novo no próximo tick, em
    # silêncio — a preferência salva não é apagada até a troca para o padrão realmente acontecer.
  if entrada.len > 0 and entrada notin listarDispositivosEntrada():
    config.definirDispositivoEntradaId("")
    definirDispositivoEntrada("")
    falar(t("Dispositivo ", "Device ", "Dispositivo ") & entrada &
      t(" desconectado. O padrão do sistema está em uso agora.",
        " disconnected. The system default is in use now.",
        " desconectado. El predeterminado del sistema está en uso ahora."))
