# litezapp.nimble: versions known to build the desktop app.
# Install dependencies:  nimble install -d
# Build:                  nim c src/main.nim

version       = "0.2.0"
author        = "litezapp"
license       = "GPL-3.0-or-later"
description   = "Native, lightweight and accessible WhatsApp client for Windows (Win32 API + Neonize)"
srcDir        = "src"
bin           = @["main"]

requires "nim >= 2.4.2"
requires "winim >= 4.0.0"
