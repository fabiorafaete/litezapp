module github.com/krypton-byte/neonize

go 1.26.0

require (
	github.com/lib/pq v1.12.3
	github.com/mattn/go-sqlite3 v1.14.53
	github.com/purpshell/meowcaller v0.0.0
	github.com/purpshell/meowcaller/audio/malgo v0.0.0-00010101000000-000000000000
	go.mau.fi/util v0.11.1
	go.mau.fi/whatsmeow v0.0.0-20261202155347-f9f3b1a41006
	google.golang.org/protobuf v1.36.12
)

replace (
	// LiteZapp: whatsmeow com SendRequestExtra.BroadcastRecipients (curtida de Status só para o autor).
	go.mau.fi/whatsmeow => ../whatsmeow-lz
	github.com/purpshell/meowcaller => ../meowcaller
	github.com/purpshell/meowcaller/audio/malgo => ../meowcaller/audio/malgo
)

require (
	filippo.io/edwards25519 v1.2.0 // indirect
	github.com/beeper/argo-go v1.1.2 // indirect
	github.com/coder/websocket v1.8.15 // indirect
	github.com/elliotchance/orderedmap/v3 v3.1.1 // indirect
	github.com/gen2brain/malgo v0.11.23 // indirect
	github.com/google/uuid v1.6.0 // indirect
	github.com/hajimehoshi/go-mp3 v0.3.4 // indirect
	github.com/mattn/go-colorable v0.1.16 // indirect
	github.com/mattn/go-isatty v0.0.24 // indirect
	github.com/petermattis/goid v0.0.0-20261109124353-7cfa343ad0ab // indirect
	github.com/pion/datachannel v1.6.0 // indirect
	github.com/pion/dtls/v3 v3.1.2 // indirect
	github.com/pion/logging v0.2.4 // indirect
	github.com/pion/opus v0.1.0 // indirect
	github.com/pion/randutil v0.1.0 // indirect
	github.com/pion/sctp v1.9.4 // indirect
	github.com/pion/transport/v4 v4.0.1 // indirect
	github.com/rs/zerolog v1.35.1 // indirect
	github.com/vektah/gqlparser/v2 v2.5.64 // indirect
	go.mau.fi/libsignal v0.2.3
	golang.org/x/crypto v0.59.0 // indirect
	golang.org/x/exp v0.0.0-20261119141654-b15d094f3610 // indirect
	golang.org/x/net v0.63.0 // indirect
	golang.org/x/sync v0.25.0 // indirect
	golang.org/x/sys v0.50.0 // indirect
	golang.org/x/text v0.44.0 // indirect
)
