## Group calls still running that you left or did not answer ("Active call" in the Calls tab).

import std/strutils
import i18n, call_group_rules, call_translation

# Chamada em grupo em andamento da qual você saiu (ou que não atendeu): "Ligação ativa" na aba Ligações
type
  ChamadaAtiva* = object
    ## Evento "joinable" da DLL: a chamada continua com outras pessoas e dá para entrar de novo (CallJoin).
    id*, criador*: string
    video*: bool
    lista*: string   ## quem segue nela, no formato da DLL: "jid,pn,estado;..."

template TEXTO_LIGACAO_TERMINOU*: string =
  t("Essa ligação já terminou.", "That call has already ended.", "Esa llamada ya terminó.")

proc aplicarEventoChamadaAtiva*(v: var seq[ChamadaAtiva], n: EventoNeonizeCh): bool =
  ## "joinable" põe (ou atualiza) a chamada; "joinable_end" tira (acabou ou você entrou de novo).
  ## true = a lista mudou (a aba Ligações precisa ser redesenhada).
  if n.id.len == 0: return false
  var i = -1
  for k, a in v:
    if a.id == n.id:
      i = k
      break
  case n.nome
  of "joinable":
    let nova = ChamadaAtiva(id: n.id, criador: n.peer, video: n.video, lista: n.detalhe)
    if i < 0:
      v.insert(nova, 0)                       # a mais recente no topo
      return true
    if v[i] == nova: return false
    v[i] = nova
    return true
  of "joinable_end":
    if i < 0: return false
    v.delete(i)
    return true
  else: false

proc pessoasDaChamadaAtiva*(lista: string): seq[tuple[id, pn: string]] =
  ## Quem está conectado na chamada (a lista da DLL já vem sem você), sem repetir a mesma pessoa.
  for item in lista.split(';'):
    let f = item.split(',')
    if f.len < 3 or f[0].len == 0: continue
    if f.len >= 5: lembrarPerfil(f[0], f[1], f[4])   # o nome serve também a quem esperava ou saiu
    if classeEstado(f[2]) != ceConectado: continue
    var repetido = false
    for p in result:
      if chaveJid(p.id) == chaveJid(f[0]) or (f[1].len > 0 and chaveJid(p.pn) == chaveJid(f[1])):
        repetido = true
    if not repetido: result.add((f[0], f[1]))

proc textoFalhaEntrar*(erro: string): string =
  if "no longer active" in erro or "not joinable" in erro: TEXTO_LIGACAO_TERMINOU
  elif "already in this call" in erro: t("Você já está nessa ligação.", "You're already in this call.", "Ya estás en esa llamada.")
  else: t("Não foi possível entrar na ligação.", "Couldn't join the call.", "No se pudo entrar en la llamada.")
