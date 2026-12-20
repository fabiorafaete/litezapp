## Reasons WhatsApp gives for closing the connection.
import std/[strutils, unittest]
import config, connection_rules

idiomaUi = idPt.ord

suite "connection refused":
  test "server in trouble is not a refusal":
    for reason in [0, 1, 8, 9, 10]: check connectFailureText(reason) == ""
    for reason in [2, 3, 4, 5, 6, 7]: check connectFailureText(reason).len > 0

  test "a block says why and for how long":
    check "a mesma mensagem" in banText(4, 3600)
    check banText(4, 3600).endsWith("em 1 hora.")
    check banText(99, 30).endsWith("em 1 minuto.")
    check banText(99, 90 * 60).endsWith("em 2 horas.")
    check banText(0, 0).endsWith("por um tempo.")

  test "pairing that ran out of time names what expired":
    check "QR" in loginFailureText("timeout", false)
    check "código no celular" in loginFailureText("timeout", true)
    check loginFailureText("err-unexpected-state", false).len > 0
