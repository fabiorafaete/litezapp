## Messages that carry something other than text or a file: a place, an event, a group invite, a product, an order.
## Each one becomes the text that goes after its label ("Localização: ...").

import std/[strutils, times]
import i18n, pb_wire

type SharedContent* = object
  text*: string
  context*: string    ## ContextInfo bytes: quote and mentions

proc textFields(buf: string, fields: openArray[int]): seq[string] =
  ## The text of each field asked, in the order asked ("" when it did not come).
  for f in fields: result.add campoBytes(buf, f).strip()

proc joined(parts: varargs[string]): string =
  var kept: seq[string]
  for p in parts:
    if p.len > 0 and p notin kept: kept.add p
  kept.join("\n")

proc readDouble(buf: string, field: int): tuple[found: bool, value: float64] =
  var pos = 0
  var f, wt: int
  while lerTag(buf, pos, f, wt):
    if f == field and wt == 1 and pos + 8 <= buf.len:
      copyMem(addr result.value, unsafeAddr buf[pos], 8)
      result.found = true
      pos += 8
    else: pularCampo(buf, pos, wt)

proc placeText(buf: string): string =
  ## LocationMessage: degreesLatitude 1, degreesLongitude 2, name 3, address 4, comment 11. The map link is what can be
  ## opened with Enter. LiveLocationMessage has the same two coordinates.
  let f = textFields(buf, [3, 4, 11])
  let (hasLat, lat) = readDouble(buf, 1)
  let (hasLon, lon) = readDouble(buf, 2)
  let map = if hasLat and hasLon: "https://www.google.com/maps?q=" & formatFloat(lat, ffDecimal, 6) & "," &
                                  formatFloat(lon, ffDecimal, 6) else: ""
  joined(f[0], f[1], f[2], map)

proc locationContent*(buf: string): SharedContent =
  SharedContent(text: placeText(buf), context: campoBytes(buf, 17))

proc liveLocationContent*(buf: string): SharedContent =
  ## LiveLocationMessage: the numbers 3 and 4 are not texts there; caption 6.
  let (hasLat, lat) = readDouble(buf, 1)
  let (hasLon, lon) = readDouble(buf, 2)
  let map = if hasLat and hasLon: "https://www.google.com/maps?q=" & formatFloat(lat, ffDecimal, 6) & "," &
                                  formatFloat(lon, ffDecimal, 6) else: ""
  SharedContent(text: joined(campoBytes(buf, 6).strip(), map), context: campoBytes(buf, 17))

proc whenText(unix: int64): string =
  if unix <= 0: return ""
  let seconds = if unix > 100_000_000_000'i64: unix div 1000 else: unix
  let d = fromUnix(seconds).local
  shortDate(d) & " " & d.format("HH:mm")

proc eventContent*(buf: string): SharedContent =
  ## EventMessage: contextInfo 1, isCanceled 2, name 3, description 4, location 5, joinLink 6, startTime 7, endTime 8.
  let f = textFields(buf, [3, 4, 6])
  let starts = whenText(readNumber(buf, 7))
  let ends = whenText(readNumber(buf, 8))
  let place = placeText(campoBytes(buf, 5))
  result.text = joined((if readNumber(buf, 2) != 0: t("Cancelado", "Canceled", "Cancelado") else: ""), f[0],
                       (if starts.len > 0: t("Início: ", "Starts: ", "Inicio: ") & starts else: ""),
                       (if ends.len > 0: t("Fim: ", "Ends: ", "Fin: ") & ends else: ""), place, f[1], f[2])
  result.context = campoBytes(buf, 1)

proc inviteContent*(buf: string): SharedContent =
  ## GroupInviteMessage: groupName 4, caption 6, contextInfo 7.
  let f = textFields(buf, [4, 6])
  SharedContent(text: joined(f[0], f[1]), context: campoBytes(buf, 7))

proc money(amount1000: int64, currency: string): string =
  if amount1000 <= 0: "" else: (currency & " " & formatFloat(amount1000.float / 1000, ffDecimal, 2)).strip()

proc productContent*(buf: string): SharedContent =
  ## ProductMessage: product 1 {title 3, description 4, currencyCode 5, priceAmount1000 6, url 8}, body 5, footer 6,
  ## contextInfo 17.
  let snapshot = campoBytes(buf, 1)
  let p = textFields(snapshot, [3, 4, 5, 8])
  let f = textFields(buf, [5, 6])
  SharedContent(text: joined(p[0], money(readNumber(snapshot, 6), p[2]), p[1], f[0], f[1], p[3]),
                context: campoBytes(buf, 17))

proc orderContent*(buf: string): SharedContent =
  ## OrderMessage: itemCount 3, message 6, orderTitle 7, totalAmount1000 10, totalCurrencyCode 11, contextInfo 17.
  let f = textFields(buf, [7, 6, 11])
  let items = readNumber(buf, 3)
  SharedContent(text: joined(f[0], (if items == 1: t("1 item", "1 item", "1 artículo")
                                    elif items > 1: $items & t(" itens", " items", " artículos") else: ""),
                             money(readNumber(buf, 10), f[2]), f[1]), context: campoBytes(buf, 17))
