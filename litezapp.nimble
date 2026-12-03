# litezapp.nimble — versões validadas para compilar o app desktop.
# Instalar dependências:  nimble install -d
# Compilar:               nim c main.nim

version       = "0.1.0"
author        = "litezapp"
description   = "Cliente desktop nativo, leve e acessível para WhatsApp (Win32 API)"
srcDir        = "."
bin           = @["main"]

requires "nim >= 2.4.2"
requires "winim >= 4.0.0"
