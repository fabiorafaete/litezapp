## Call records and the names of who was in a call.

import std/strutils
import call_log, db_open, db_sqlcipher

proc gravarLigacoesBanco*(regs: openArray[RegistroLigacao]) =
  ## A mesma ligação pode vir daqui e do celular, ou ter mais de uma parte (você saiu e voltou): fica uma linha só.
  ## Duas partes vistas aqui somam a duração; senão vale a medida aqui ou, sem ela, a do celular.
  if regs.len == 0: return
  emTransacao:
    let st = preparar("""INSERT INTO ligacoes (id, peer, grupo_id, criador, pessoas, t, duracao, feita, video, grupo,
      resultado, daqui, link, aprovacao) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        link = CASE WHEN excluded.link <> '' THEN excluded.link ELSE link END,
        aprovacao = CASE WHEN excluded.link <> '' THEN excluded.aprovacao ELSE aprovacao END,
        peer = CASE WHEN peer = '' THEN excluded.peer ELSE peer END,
        grupo_id = CASE WHEN grupo_id = '' THEN excluded.grupo_id ELSE grupo_id END,
        criador = CASE WHEN criador = '' THEN excluded.criador ELSE criador END,
        pessoas = CASE WHEN length(excluded.pessoas) > length(pessoas) THEN excluded.pessoas ELSE pessoas END,
        feita = max(feita, excluded.feita), t = min(t, excluded.t),
        duracao = CASE WHEN daqui = 1 AND excluded.daqui = 1 THEN duracao + excluded.duracao
                       WHEN daqui = 1 AND duracao > 0 THEN duracao
                       WHEN excluded.daqui = 1 AND excluded.duracao > 0 THEN excluded.duracao
                       ELSE max(duracao, excluded.duracao) END,
        video = max(video, excluded.video), grupo = max(grupo, excluded.grupo),
        resultado = min(resultado, excluded.resultado), daqui = max(daqui, excluded.daqui)""")
    try:
      for r in regs:
        for i, campo in [r.id, r.peer, r.grupoId, r.criador, r.pessoas.join(",")]: liga(st, i + 1, campo)
        for i, n in [r.t, int64(r.duracaoSeg), b(r.feita), b(r.video), b(r.grupo), int64(ord(r.resultado)), b(r.daqui)]:
          liga(st, i + 6, n)
        liga(st, 13, r.link)
        liga(st, 14, b(r.aprovacao))
        executar(st)
    finally:
      fim(st)

proc listarLigacoesBanco*(limite = 500): seq[RegistroLigacao] =
  ## Da mais recente para a mais antiga.
  let st = preparar("""SELECT id, peer, grupo_id, criador, pessoas, t, duracao, feita, video, grupo, resultado, daqui,
    link, aprovacao FROM ligacoes ORDER BY t DESC, id LIMIT ?""")
  try:
    liga(st, 1, int64(limite))
    while passo(st) == SQLITE_ROW:
      var campos: seq[string]
      for i in 0 .. 13: campos.add col(st, i)
      var r: RegistroLigacao
      if decodificar(campos.join("\x1f"), r): result.add r
  finally:
    fim(st)

proc removerLigacaoBanco*(id: string) =
  ## "Remover do registro" (aba Ligações, Delete): só neste computador. Como antes, a sincronização com o WhatsApp
  ## pode trazer a ligação de volta.
  let st = preparar("DELETE FROM ligacoes WHERE id = ? COLLATE NOCASE")
  try:
    liga(st, 1, id)
    executar(st)
  finally:
    fim(st)

proc limparLigacoesBanco*() =
  ## Ctrl+Shift+Delete na aba Ligações: o registro todo sai deste computador; a sincronização traz de volta o que
  ## está no WhatsApp.
  let st = preparar("DELETE FROM ligacoes")
  try: executar(st)
  finally: fim(st)

proc guardarPerfilLigacao*(jid, nome: string) =
  ## O nome que a pessoa definiu (perfil, ou o digitado por quem entra pelo navegador, sem conta), para o
  ## registro das ligações mostrar quem era depois de reabrir o programa (chamadas.lembrarPerfil).
  if jid.len == 0 or nome.len == 0: return
  let st = preparar("INSERT OR REPLACE INTO perfis_ligacao (jid, nome) VALUES (?, ?)")
  try:
    liga(st, 1, jid)
    liga(st, 2, nome)
    executar(st)
  finally:
    fim(st)

proc lerPerfisLigacao*(): seq[(string, string)] =
  ## Para a thread da interface: todos os nomes guardados (jid, nome).
  if not abrirBancoLeitura(): return
  try:
    let st = preparar("SELECT jid, nome FROM perfis_ligacao")
    try:
      while passo(st) == SQLITE_ROW: result.add (col(st, 0), col(st, 1))
    finally:
      fim(st)
  except Exception:
    fecharBanco()
