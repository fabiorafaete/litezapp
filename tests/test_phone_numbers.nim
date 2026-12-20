## Números no padrão do WhatsApp, inclusive de outros países.
import std/unittest
import phone_numbers

suite "código do país":
  test "1, 2 e 3 dígitos":
    check codigoDoPais("5593990000021") == "55"
    check codigoDoPais("12066813928") == "1"
    check codigoDoPais("351912345678") == "351"
    check codigoDoPais("5491123456789") == "54"
    check codigoDoPais("595981123456") == "595"

suite "formato do WhatsApp":
  test "Brasil":
    check formatarFoneLimpo("5593990000021") == "+55 93 99000-0021"
    check formatarFoneLimpo("559390000021") == "+55 93 9000-0021"
  test "América do Norte":
    check formatarFoneLimpo("12066813928") == "+1 (206) 681-3928"
  test "Portugal, Espanha, Reino Unido, França":
    check formatarFoneLimpo("351912345678") == "+351 912 345 678"
    check formatarFoneLimpo("34612345678") == "+34 612 34 56 78"
    check formatarFoneLimpo("447700900123") == "+44 7700 900123"
    check formatarFoneLimpo("33612345678") == "+33 6 12 34 56 78"
  test "América Latina":
    check formatarFoneLimpo("5215512345678") == "+52 1 55 1234 5678"
    check formatarFoneLimpo("5491123456789") == "+54 9 11 2345-6789"
    check formatarFoneLimpo("56912345678") == "+56 9 1234 5678"
    check formatarFoneLimpo("573123456789") == "+57 312 3456789"
    check formatarFoneLimpo("51912345678") == "+51 912 345 678"
    check formatarFoneLimpo("595981123456") == "+595 981 123456"
    check formatarFoneLimpo("59894123456") == "+598 94 123 456"
    check formatarFoneLimpo("59171234567") == "+591 71234567"
    check formatarFoneLimpo("50761234567") == "+507 6123-4567"
  test "África e Ásia":
    check formatarFoneLimpo("244923123456") == "+244 923 123 456"
    check formatarFoneLimpo("258841234567") == "+258 84 123 4567"
    check formatarFoneLimpo("6281234567890") == "+62 812-3456-7890"
    check formatarFoneLimpo("919876543210") == "+91 98765 43210"
    check formatarFoneLimpo("8613123456789") == "+86 131 2345 6789"
    check formatarFoneLimpo("966501234567") == "+966 50 123 4567"
  test "país sem padrão próprio: código separado e grupos":
    check formatarFoneLimpo("994501234567") == "+994 501 234 567"
    check formatarFoneLimpo("2659912345") == "+265 991 2345"
  test "nunca perde dígitos":
    for n in ["5593990000021", "12066813928", "994501234567", "2659912345", "6281234567890", "999"]:
      var d = ""
      for c in formatarFoneLimpo(n):
        if c in {'0'..'9'}: d.add c
      check d == n
