## The number typed to connect with a pairing code, in the form WhatsApp wants, from any country.
import std/[strutils, unittest]
import phone_pairing

const WANTED = "5593999990000"

suite "a Brazilian number, written in every way":
  test "with the country code, with or without +, 00 or the 0 before the area code":
    for typed in ["+55 93 99999-0000", "55 93 99999-0000", "5593999990000", "+55 (93) 99999-0000",
                  "+55 0 93 99999-0000", "55 093 99999 0000", "+55 (093) 99999-0000", "0055 93 99999 0000",
                  "00 55 0 93 99999-0000", "+5509399999-0000"]:
      check internationalNumber(typed, "55") == WANTED
      check internationalNumber(typed, "1") == WANTED     # it says its country: Windows does not matter

  test "without the country code, in Brazil":
    for typed in ["93 99999-0000", "(93) 99999-0000", "093 99999-0000", "0 93 99999 0000", "(093)999990000"]:
      check internationalNumber(typed, "55") == WANTED
    check internationalNumber("93 3333-0000", "55") == "559333330000"
    check internationalNumber("093 3333-0000", "55") == "559333330000"

  test "an area code 55 is not taken for the country":
    check internationalNumber("55 99999-0000", "55") == "5555999990000"

  test "with and without the ninth digit, the one typed first":
    check pairingNumbers("93 99999-0000", "55") == @[WANTED, "559399990000"]
    check pairingNumbers("93 9999-0000", "55") == @["559399990000", WANTED]
    check pairingNumbers("93 3333-0000", "55") == @["559333330000"]       # landline: no ninth digit

suite "other countries":
  test "Portugal and the United Kingdom, with and without the trunk 0":
    check internationalNumber("+351 912 345 678", "55") == "351912345678"
    check internationalNumber("+44 07911 123456", "55") == "447911123456"
    check internationalNumber("07911 123456", "44") == "447911123456"
    check internationalNumber("7911 123456", "44") == "447911123456"
    check internationalNumber("44 7911 123456", "44") == "447911123456"

  test "the United States and Canada":
    check internationalNumber("+1 (415) 555-0100", "55") == "14155550100"
    check internationalNumber("(415) 555-0100", "1") == "14155550100"
    check internationalNumber("1 415 555 0100", "1") == "14155550100"

  test "Argentina and Mexico keep what follows the country code":
    check internationalNumber("+54 9 11 2345-6789", "55") == "5491123456789"
    check internationalNumber("+52 55 1234 5678", "55") == "525512345678"

  test "where the 0 is part of the number, it stays":
    check internationalNumber("+39 06 1234 5678", "55") == "390612345678"
    check internationalNumber("06 1234 5678", "39") == "390612345678"
    check internationalNumber("+225 07 12 34 56 78", "55") == "2250712345678"

  test "Windows country unknown: what was typed, without the 0":
    check internationalNumber("+55 93 99999-0000", "") == WANTED
    check internationalNumber("351 912 345 678", "") == "351912345678"

suite "country codes and short numbers":
  test "codes of one, two and three digits":
    check countryCodeOf("14155550100") == "1"
    check countryCodeOf("79161234567") == "7"
    check countryCodeOf(WANTED) == "55"
    check countryCodeOf("351912345678") == "351"
    check countryCodeOf("2250712345678") == "225"
    check countryCodeOf("") == ""

  test "too short to be a number":
    check pairingNumbers("", "55").len == 0
    check pairingNumbers("+55", "55").len == 0
    check pairingNumbers("12345", "55").len == 0

suite "when WhatsApp refuses":
  test "too many tries: it stops, and says to wait or use the QR code":
    let limit = "info query returned status 429: rate-overlimit"
    check tooManyTries(limit)
    check not triesOtherForm(limit)
    check "QR" in pairingErrorText(limit)

  test "another refusal: the other form of the number is tried":
    let bad = "info query returned status 400: bad-request"
    check not tooManyTries(bad)
    check triesOtherForm(bad)
    check not triesOtherForm("")
    check bad in pairingErrorText(bad)
