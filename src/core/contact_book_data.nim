## LiteZapp — Contact book: saved name, profile name and number of each contact.
import std/[strutils, tables]
import mentions

proc primeiroNaoNumerico*(itens: openArray[string]): string =
  for it in itens:
    let t = it.strip()
    if t.len > 0 and not pareceTelefone(t): return t
  ""



proc mesclarRegistroContato(base, novo: RegistroContato): RegistroContato =
  result = base
  if result.nomeSalvo.len == 0: result.nomeSalvo = novo.nomeSalvo
  if result.nomePerfil.len == 0: result.nomePerfil = novo.nomePerfil
  if result.numero.len == 0: result.numero = novo.numero

proc guardarRegistroPorChave(agenda: var Table[string, RegistroContato], chave: string, reg: RegistroContato) =
  let k = normalizarJidContato(chave)
  if k.len == 0: return
  if agenda.hasKey(k): agenda[k] = mesclarRegistroContato(agenda[k], reg)
  else: agenda[k] = reg

proc registrarContatoAgenda*(agenda: var Table[string, RegistroContato], jid, altLid: string, reg: RegistroContato) =
  if reg.nomeSalvo.len == 0 and reg.nomePerfil.len == 0 and reg.numero.len == 0: return
  guardarRegistroPorChave(agenda, jid, reg)
  if altLid.len > 0: guardarRegistroPorChave(agenda, altLid, reg)
  if reg.numero.len >= 8:
    guardarRegistroPorChave(agenda, reg.numero, reg)
    guardarRegistroPorChave(agenda, reg.numero & "@c.us", reg)
    let altBr = chaveBrAlternativa(reg.numero)
    if altBr.len > 0:
      guardarRegistroPorChave(agenda, altBr, reg)
      guardarRegistroPorChave(agenda, altBr & "@c.us", reg)

proc buscarRegistroAgenda*(agenda: Table[string, RegistroContato], jid, num: string,
                           lidFone: Table[string, string]): RegistroContato =
  let jNorm = normalizarJidContato(jid)
  var chaves = @[jNorm]
  if jNorm.endsWith("@lid") and lidFone.hasKey(jNorm):
    let res = normalizarJidContato(lidFone[jNorm])
    chaves.add res
    let dRes = extrairNumeroJid(res)
    if dRes.len > 0: chaves.add dRes
  let dJid = if not jNorm.endsWith("@lid"): extrairNumeroJid(jNorm) else: ""
  for d in [num, dJid]:
    if d.len > 0:
      chaves.add(d & "@c.us")
      chaves.add d
      let alt = chaveBrAlternativa(d)
      if alt.len > 0:
        chaves.add(alt & "@c.us")
        chaves.add alt
  for k in chaves:
    if k.len > 0 and agenda.hasKey(k):
      result = mesclarRegistroContato(result, agenda[k])





