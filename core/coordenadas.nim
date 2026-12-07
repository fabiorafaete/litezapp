## Coordenadas para "Enviar localização": entende "lat, lng" digitado ou colado e links de mapa
## (Google Maps, Apple Maps, OpenStreetMap). Só texto; quem envia é o wppapi (CMD_ENVIAR_LOCAL).
import std/[strutils, parseutils]

proc numeroDecimal(s: string, v: var float): bool =
  let t = s.strip()
  if t.len == 0: return false
  var lido = 0.0
  let n = parseFloat(t, lido)
  if n != t.len: return false
  v = lido
  true

proc coordenadasValidas*(lat, lng: float): bool =
  lat >= -90.0 and lat <= 90.0 and lng >= -180.0 and lng <= 180.0 and not (lat == 0.0 and lng == 0.0)

proc parDeNumeros(s: string, lat, lng: var float): bool =
  ## "−23.5, −46.6" / "-23.5 -46.6" / "-23.5;-46.6". Vírgula decimal só quando o separador for ; ou espaço.
  var t = s.strip()
  var partes: seq[string]
  if ';' in t: partes = t.split(';')
  elif t.count(',') == 1: partes = t.split(',')
  elif t.count(',') == 3:                       # "-23,5, -46,6": vírgula decimal e vírgula separando
    let p = t.split(',')
    partes = @[p[0] & "." & p[1], p[2] & "." & p[3]]
  else: partes = t.splitWhitespace()
  if partes.len != 2: return false
  var a, b: float
  if not numeroDecimal(partes[0].replace(',', '.'), a) or not numeroDecimal(partes[1].replace(',', '.'), b):
    return false
  if not coordenadasValidas(a, b): return false
  lat = a
  lng = b
  true

proc lerCoordenadas*(texto: string, lat, lng: var float): bool =
  ## true = achou coordenadas válidas no texto digitado/colado.
  let t = texto.strip().replace("%2C", ",").replace("%2c", ",")
  if t.len == 0: return false
  if parDeNumeros(t, lat, lng): return true
  # Links: .../@-23.5,-46.6,15z  |  ?q=-23.5,-46.6  |  ?ll=  |  query=  |  #map=15/-23.5/-46.6
  for marca in ["@", "q=", "ll=", "query=", "destination=", "daddr=", "center="]:
    var i = t.find(marca)
    while i >= 0:
      var j = i + marca.len
      var fim = j
      while fim < t.len and t[fim] in {'0'..'9', '.', '-', '+', ','}: inc fim
      let trecho = t[j ..< fim]
      let p = trecho.split(',')
      if p.len >= 2 and parDeNumeros(p[0] & "," & p[1], lat, lng): return true
      i = t.find(marca, i + 1)
  let m = t.find("map=")
  if m >= 0:
    let p = t[m + 4 .. ^1].split({'/', '&'})
    if p.len >= 3 and parDeNumeros(p[1] & "," & p[2], lat, lng): return true
  false

proc textoCoordenadas*(lat, lng: float): string =
  ## Para ler em voz e mostrar no campo: ponto decimal, 6 casas.
  formatFloat(lat, ffDecimal, 6) & ", " & formatFloat(lng, ffDecimal, 6)
