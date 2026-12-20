## Text of messages with buttons, lists and templates, and the answers of Meta AI.

import std/[strutils, tables]
import pb_wire

proc textoCampos*(buf: string, campos: openArray[int]): seq[string] =
  ## Strings (wire 2) dos campos pedidos, na ordem da lista.
  var achados = initTable[int, string]()
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if wt == 2 and campo in campos and not achados.hasKey(campo):
      achados[campo] = lerSlice(buf, pos)
    else: pularCampo(buf, pos, wt)
  for c in campos:
    let s = achados.getOrDefault(c, "").strip()
    if s.len > 0: result.add s

proc subMsg*(buf: string, alvo: int): string =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == alvo and wt == 2: return lerSlice(buf, pos)
    pularCampo(buf, pos, wt)

proc textoHsm*(buf: string): string =
  ## HighlyStructuredMessage: hydratedHsm = 9 (TemplateMessage); fallbackLg = 4 não é texto útil.
  let hyd = subMsg(buf, 9)
  if hyd.len > 0:
    let h4 = subMsg(hyd, 2)
    if h4.len > 0: return textoCampos(h4, [2, 6, 7]).join("\n")
  ""

proc textoInterativo*(buf: string): string =
  ## InteractiveMessage: header(1).title(1), body(2).text(1), footer(3).text(1).
  var partes: seq[string]
  for (c, sub) in [(1, 1), (2, 1), (3, 1)]:
    let m = subMsg(buf, c)
    if m.len > 0: partes.add textoCampos(m, [sub])
  partes.join("\n")

proc textoTemplate*(buf: string): string =
  ## TemplateMessage: hydratedFourRowTemplate = 2 (título 2, conteúdo 6, rodapé 7),
  ## fourRowTemplate = 1 (conteúdo 6 = HSM), interactiveMessageTemplate = 5.
  let h4 = subMsg(buf, 2)
  if h4.len > 0:
    let t = textoCampos(h4, [2, 6, 7]).join("\n")
    if t.len > 0: return t
  let f4 = subMsg(buf, 1)
  if f4.len > 0:
    let c = subMsg(f4, 6)
    if c.len > 0:
      let t = textoHsm(c)
      if t.len > 0: return t
  let im = subMsg(buf, 5)
  if im.len > 0: return textoInterativo(im)
  ""

proc textoRespostaIA*(buf: string): string =
  ## AIRichResponseMessage (resposta da Meta IA): submessages = 2, cada uma com texto (3), imagem com
  ## legenda (4 → 2), código (5 → blocos 2 → conteúdo 2) ou tabela (6 → título 2, linhas 1 → itens 1).
  ## Vira texto simples, na ordem, para o leitor de tela ler como qualquer mensagem.
  var partes: seq[string]
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo != 2 or wt != 2:
      pularCampo(buf, pos, wt)
      continue
    let sub = lerSlice(buf, pos)
    var p2 = 0
    var c2, w2: int
    while lerTag(sub, p2, c2, w2):
      if w2 != 2:
        pularCampo(sub, p2, w2)
        continue
      let corpo = lerSlice(sub, p2)
      case c2
      of 3: partes.add corpo
      of 4: partes.add textoCampos(corpo, [2])
      of 5:
        var p3 = 0
        var c3, w3: int
        while lerTag(corpo, p3, c3, w3):
          if c3 == 2 and w3 == 2: partes.add textoCampos(lerSlice(corpo, p3), [2])
          else: pularCampo(corpo, p3, w3)
      of 6:
        var p3 = 0
        var c3, w3: int
        while lerTag(corpo, p3, c3, w3):
          if c3 == 2 and w3 == 2: partes.add lerSlice(corpo, p3)
          elif c3 == 1 and w3 == 2:
            let linha = lerSlice(corpo, p3)
            var itens: seq[string]
            var p4 = 0
            var c4, w4: int
            while lerTag(linha, p4, c4, w4):
              if c4 == 1 and w4 == 2: itens.add lerSlice(linha, p4)
              else: pularCampo(linha, p4, w4)
            partes.add itens.join(" | ")
          else: pularCampo(corpo, p3, w3)
      else: discard
  var limpas: seq[string]
  for p in partes:
    let t = p.strip()
    if t.len > 0: limpas.add t
  limpas.join("\n")
