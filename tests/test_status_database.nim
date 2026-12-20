import std/[unittest, os]
import app_data, database

suite "status_banco":
  test "metadados 24h, ordenação is_viewed/timestamp, visto otimista e limpeza de expirados":
    let dirTmp = getTempDir() / "litezapp_test_status_db"
    if dirExists(dirTmp): removeDir(dirTmp)
    createDir(dirTmp)
    let oldLocal = getEnv("LOCALAPPDATA")
    putEnv("LOCALAPPDATA", dirTmp)
    fecharBanco()
    try:
      check abrirBanco() == ""
      let agora = 2_000_000'i64
      let ativos = @[
        StatusMetaInfo(statusId: "s_antigo_nao_visto", authorJid: "a@c.us", contato: "Ana",
          timestamp: agora - 3600, expiration: agora - 3600 + DURACAO_STATUS_SEG,
          mediaType: "image", caption: "Foto", horario: "09:00", media: true, isViewed: false),
        StatusMetaInfo(statusId: "s_novo_visto", authorJid: "b@c.us", contato: "Bruno",
          timestamp: agora - 600, expiration: agora - 600 + DURACAO_STATUS_SEG,
          mediaType: "chat", caption: "Oi", horario: "09:50", media: false, isViewed: true),
        StatusMetaInfo(statusId: "s_novo_nao_visto", authorJid: "c@c.us", contato: "Carla",
          timestamp: agora - 300, expiration: agora - 300 + DURACAO_STATUS_SEG,
          mediaType: "ptt", caption: "", horario: "09:55", media: true, isViewed: false),
        StatusMetaInfo(statusId: "s_expirado", authorJid: "d@c.us", contato: "Davi",
          timestamp: agora - DURACAO_STATUS_SEG - 10, expiration: agora - 10,
          mediaType: "video", caption: "Velho", horario: "08:00", media: true, isViewed: false)
      ]
      salvarStatusMetasBanco(ativos, reconciliarAusentes = false, agora = agora)
      fecharBanco() # fecha RW para ler pela conexão RO da UI no mesmo thread de teste

      let lidos = listarStatusLocal(agora)
      check lidos.len == 3
      check lidos[0].statusId == "s_novo_nao_visto"
      check lidos[1].statusId == "s_antigo_nao_visto"
      check lidos[2].statusId == "s_novo_visto"
      fecharBanco()

      # Reabre RW para testar visto otimista + fila de recibo + preservação em sync
      check abrirBanco() == ""
      marcarStatusVistoBanco("s_novo_nao_visto", "c@c.us", enfileirarRecibo = true, agora = agora)
      let pend = listarRecibosStatusPendentesBanco(10, agora)
      check pend.len == 1
      check pend[0].statusId == "s_novo_nao_visto"

      # Servidor devolve isViewed=false em poll atrasado: não pode desfazer visto otimista
      salvarStatusMetasBanco(@[
        StatusMetaInfo(statusId: "s_novo_nao_visto", authorJid: "c@c.us", contato: "Carla",
          timestamp: agora - 300, expiration: agora - 300 + DURACAO_STATUS_SEG,
          mediaType: "ptt", caption: "", horario: "09:55", media: true, isViewed: false)
      ], reconciliarAusentes = true, agora = agora)

      # Reconciliação apagou s_antigo_nao_visto / s_novo_visto (ausentes do snapshot e > 2 min),
      # mas preservou s_novo_nao_visto com isViewed = true
      confirmarReciboStatusBanco("s_novo_nao_visto")
      check listarRecibosStatusPendentesBanco(10, agora).len == 0

      fecharBanco()
      let aposSync = listarStatusLocal(agora)
      check aposSync.len == 1
      check aposSync[0].statusId == "s_novo_nao_visto"
      check aposSync[0].isViewed
      fecharBanco()

      # Servidor envia dois itens de Helena ainda não vistos; um é visto por onack, outro por snapshot isViewed=true
      check abrirBanco() == ""
      salvarStatusMetasBanco(@[
        StatusMetaInfo(statusId: "s_visto_no_celular", authorJid: "h@c.us", contato: "Helena",
          timestamp: agora - 100, expiration: agora - 100 + DURACAO_STATUS_SEG,
          mediaType: "image", caption: "Dia", horario: "09:58", media: true, isViewed: false),
        StatusMetaInfo(statusId: "s_visto_snapshot", authorJid: "h@c.us", contato: "Helena",
          timestamp: agora - 90, expiration: agora - 90 + DURACAO_STATUS_SEG,
          mediaType: "image", caption: "Noite", horario: "09:59", media: true, isViewed: false),
        StatusMetaInfo(statusId: "s_novo_nao_visto", authorJid: "c@c.us", contato: "Carla",
          timestamp: agora - 300, expiration: agora - 300 + DURACAO_STATUS_SEG,
          mediaType: "ptt", caption: "", horario: "09:55", media: true, isViewed: false)
      ], reconciliarAusentes = true, agora = agora)

      # 1) onack externo marca s_visto_no_celular como visto sem enfileirar recibo de volta
      marcarStatusVistoBanco("s_visto_no_celular", "", enfileirarRecibo = false, agora = agora)
      check listarRecibosStatusPendentesBanco(10, agora).len == 0

      # 2) Snapshot do servidor devolve isViewed=true para s_visto_snapshot (visto no celular)
      salvarStatusMetasBanco(@[
        StatusMetaInfo(statusId: "s_visto_no_celular", authorJid: "h@c.us", contato: "Helena",
          timestamp: agora - 100, expiration: agora - 100 + DURACAO_STATUS_SEG,
          mediaType: "image", caption: "Dia", horario: "09:58", media: true, isViewed: false),
        StatusMetaInfo(statusId: "s_visto_snapshot", authorJid: "h@c.us", contato: "Helena",
          timestamp: agora - 90, expiration: agora - 90 + DURACAO_STATUS_SEG,
          mediaType: "image", caption: "Noite", horario: "09:59", media: true, isViewed: true),
        StatusMetaInfo(statusId: "s_novo_nao_visto", authorJid: "c@c.us", contato: "Carla",
          timestamp: agora - 300, expiration: agora - 300 + DURACAO_STATUS_SEG,
          mediaType: "ptt", caption: "", horario: "09:55", media: true, isViewed: false)
      ], reconciliarAusentes = true, agora = agora)

      fecharBanco()
      let aposVistoCelular = listarStatusLocal(agora)
      check aposVistoCelular.len == 3
      for it in aposVistoCelular:
        check it.isViewed
      fecharBanco()

      # Avança 24h+1s: limpeza automática remove do banco sem acumular
      check abrirBanco() == ""
      limparStatusExpiradosBanco(agora + DURACAO_STATUS_SEG + 1)
      fecharBanco()
      check listarStatusLocal(agora + DURACAO_STATUS_SEG + 1).len == 0
      fecharBanco()
    finally:
      fecharBanco()
      putEnv("LOCALAPPDATA", oldLocal)
      if dirExists(dirTmp): removeDir(dirTmp)
