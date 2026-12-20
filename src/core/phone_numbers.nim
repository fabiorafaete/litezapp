## Telefones no padrão que o WhatsApp mostra (formato internacional): "+código do país" e o número nacional
## agrupado como no país. Módulo sem interface e sem dependências: recebe só dígitos e devolve o texto.
##
## O que mora aqui:
##   1. codigoDoPais  - separa o código do país (1 a 3 dígitos, lista da UIT) do número nacional.
##   2. formatarFoneLimpo - "+55 93 99208-8821", "+1 (206) 681-3928", "+54 9 11 2345-6789"...
## Países com padrão próprio: os da América Latina, os de língua portuguesa e os mais comuns. Os demais
## recebem "+código" e o número em grupos de 3 (o último com 3 ou 4), legível para o leitor de tela.
import std/strutils

const CodigosPais = [
  # 1 dígito
  "1", "7",
  # 2 dígitos
  "20", "27", "30", "31", "32", "33", "34", "36", "39", "40", "41", "43", "44", "45", "46", "47", "48", "49",
  "51", "52", "53", "54", "55", "56", "57", "58", "60", "61", "62", "63", "64", "65", "66", "81", "82", "84",
  "86", "90", "91", "92", "93", "94", "95", "98",
  # 3 dígitos
  "211", "212", "213", "216", "218", "220", "221", "222", "223", "224", "225", "226", "227", "228", "229",
  "230", "231", "232", "233", "234", "235", "236", "237", "238", "239", "240", "241", "242", "243", "244",
  "245", "246", "247", "248", "249", "250", "251", "252", "253", "254", "255", "256", "257", "258", "260",
  "261", "262", "263", "264", "265", "266", "267", "268", "269", "290", "291", "297", "298", "299",
  "350", "351", "352", "353", "354", "355", "356", "357", "358", "359", "370", "371", "372", "373", "374",
  "375", "376", "377", "378", "380", "381", "382", "383", "385", "386", "387", "389", "420", "421", "423",
  "500", "501", "502", "503", "504", "505", "506", "507", "508", "509", "590", "591", "592", "593", "594",
  "595", "596", "597", "598", "599", "670", "672", "673", "674", "675", "676", "677", "678", "679", "680",
  "681", "682", "683", "685", "686", "687", "688", "689", "690", "691", "692", "850", "852", "853", "855",
  "856", "880", "886", "960", "961", "962", "963", "964", "965", "966", "967", "968", "970", "971", "972",
  "973", "974", "975", "976", "977", "992", "993", "994", "995", "996", "998"]

proc codigoDoPais*(dig: string): string =
  ## Código do país no início dos dígitos ("5593..." -> "55", "35191..." -> "351"); "" se não reconhecer.
  for n in [3, 2, 1]:
    if dig.len > n and dig[0 ..< n] in CodigosPais: return dig[0 ..< n]
  ""

proc grupos(s: string, tamanhos: openArray[int], sep = " "): string =
  ## "912345678", [3, 3, 3] -> "912 345 678". O que sobrar entra no último grupo.
  var i = 0
  for k, t in tamanhos:
    if i >= s.len: break
    let fim = if k == tamanhos.high: s.len else: min(i + t, s.len)
    if result.len > 0: result.add sep
    result.add s[i ..< fim]
    i = fim

proc gruposGenericos(s: string): string =
  ## Sem padrão conhecido: grupos de 3 e o último com 3 ou 4 ("123 456 7890").
  if s.len <= 4: return s
  var tam: seq[int]
  var resto = s.len
  while resto > 7:
    tam.add 3
    resto -= 3
  case resto
  of 5: tam.add 2; tam.add 3
  of 6: tam.add 3; tam.add 3
  of 7: tam.add 3; tam.add 4
  else: tam.add resto
  grupos(s, tam)

proc nacionalFormatado(cc, n: string): string =
  ## Número nacional (sem o código do país) agrupado como o WhatsApp mostra; "" se o padrão não couber.
  case cc
  of "55":   # Brasil: DDD + 9 dígitos (celular) ou 8 (fixo)
    if n.len == 11: return n[0 .. 1] & " " & n[2 .. 6] & "-" & n[7 .. 10]
    if n.len == 10: return n[0 .. 1] & " " & n[2 .. 5] & "-" & n[6 .. 9]
  of "1":    # EUA e Canadá
    if n.len == 10: return "(" & n[0 .. 2] & ") " & n[3 .. 5] & "-" & n[6 .. 9]
  of "351":  # Portugal
    if n.len == 9: return grupos(n, [3, 3, 3])
  of "34":   # Espanha
    if n.len == 9: return grupos(n, [3, 2, 2, 2])
  of "44":   # Reino Unido (celular 7xxx)
    if n.len == 10: return grupos(n, [4, 6])
  of "33":   # França
    if n.len == 9: return grupos(n, [1, 2, 2, 2, 2])
  of "39":   # Itália
    if n.len == 10: return grupos(n, [3, 3, 4])
  of "49":   # Alemanha (celular 15x/16x/17x)
    if n.len in 10 .. 11: return grupos(n, [4, 7])
  of "52":   # México: celular no WhatsApp vem com 1 na frente (521 + 10)
    if n.len == 11 and n[0] == '1': return "1 " & grupos(n[1 .. ^1], [2, 4, 4])
    if n.len == 10: return grupos(n, [2, 4, 4])
  of "54":   # Argentina: celular com 9 na frente (549 + 10)
    if n.len == 11 and n[0] == '9': return "9 " & n[1 .. 2] & " " & n[3 .. 6] & "-" & n[7 .. 10]
    if n.len == 10: return n[0 .. 1] & " " & n[2 .. 5] & "-" & n[6 .. 9]
  of "56":   # Chile
    if n.len == 9: return grupos(n, [1, 4, 4])
  of "57":   # Colômbia
    if n.len == 10: return grupos(n, [3, 7])
  of "51":   # Peru
    if n.len == 9: return grupos(n, [3, 3, 3])
  of "58":   # Venezuela
    if n.len == 10: return n[0 .. 2] & "-" & n[3 .. 9]
  of "591":  # Bolívia
    if n.len == 8: return n
  of "593":  # Equador
    if n.len == 9: return grupos(n, [2, 3, 4])
  of "595":  # Paraguai
    if n.len == 9: return grupos(n, [3, 6])
  of "598":  # Uruguai
    if n.len == 8: return grupos(n, [2, 3, 3])
  of "507":  # Panamá
    if n.len == 8: return n[0 .. 3] & "-" & n[4 .. 7]
  of "244", "238", "245", "239":   # Angola, Cabo Verde, Guiné-Bissau, São Tomé
    if n.len == 9: return grupos(n, [3, 3, 3])
  of "258":  # Moçambique
    if n.len == 9: return grupos(n, [2, 3, 4])
  of "62":   # Indonésia
    if n.len in 9 .. 12: return n[0 .. 2] & "-" & grupos(n[3 .. ^1], [4, 5], "-")
  of "91":   # Índia
    if n.len == 10: return grupos(n, [5, 5])
  of "92":   # Paquistão
    if n.len == 10: return grupos(n, [3, 7])
  of "86":   # China
    if n.len == 11: return grupos(n, [3, 4, 4])
  of "966", "971":   # Arábia Saudita, Emirados
    if n.len == 9: return grupos(n, [2, 3, 4])
  of "234":  # Nigéria
    if n.len == 10: return grupos(n, [3, 3, 4])
  else: discard
  ""

proc formatarFoneLimpo*(dig: string): string =
  ## Número (só dígitos, com o código do país) no padrão internacional que o WhatsApp mostra para quem não
  ## está salvo. Ex.: +55 93 99208-8821, +1 (206) 681-3928, +351 912 345 678, +54 9 11 2345-6789.
  var d = ""
  for c in dig:
    if c in Digits: d.add c
  if d.len == 0: return ""
  let cc = codigoDoPais(d)
  if cc.len == 0: return "+" & d
  let nac = d[cc.len .. ^1]
  let f = nacionalFormatado(cc, nac)
  "+" & cc & " " & (if f.len > 0: f else: gruposGenericos(nac))
