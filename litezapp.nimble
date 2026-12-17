# litezapp.nimble — versões validadas para compilar o app desktop.
# Instalar dependências:  nimble install -d
# Compilar:               nim c src/main.nim

version       = "0.2.0"
author        = "litezapp"
license       = "Proprietary"
description   = "Cliente desktop nativo, leve e acessível para WhatsApp (Win32 API + Neonize)"
srcDir        = "src"
bin           = @["main"]

requires "nim >= 2.4.2"
requires "winim >= 4.0.0"
