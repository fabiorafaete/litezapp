package main

// LiteZapp: erros críticos das ligações (meowcaller) em arquivo, na pasta "log" ao lado do .exe.
// O arquivo só é criado no primeiro erro: ligação normal não deixa arquivo. Para investigar uma ligação,
// troque ErrorLevel por DebugLevel em logChamada.

import (
	"os"
	"path/filepath"
	"sync"
	"time"

	"github.com/rs/zerolog"
)

type arquivoLogChamada struct {
	mu   sync.Mutex
	f    *os.File
	falh bool
}

func (a *arquivoLogChamada) Write(p []byte) (int, error) {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.f == nil && !a.falh {
		pasta := "log"
		if exe, err := os.Executable(); err == nil {
			pasta = filepath.Join(filepath.Dir(exe), "log")
		}
		_ = os.MkdirAll(pasta, 0o755)
		nome := filepath.Join(pasta, "chamada_"+time.Now().Format("2006-01-02_15-04-05")+".txt")
		f, err := os.OpenFile(nome, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o644)
		if err != nil {
			a.falh = true
		} else {
			a.f = f
		}
	}
	if a.f == nil {
		return len(p), nil
	}
	return a.f.Write(p)
}

var (
	logChamadaOnce sync.Once
	logChamadaVal  zerolog.Logger
)

func logChamada() zerolog.Logger {
	logChamadaOnce.Do(func() {
		// LiteZapp (QL3): timestamps com nanossegundos para o ConsoleWriter exibir milissegundos reais (não .000).
		zerolog.TimeFieldFormat = time.RFC3339Nano
		saida := zerolog.ConsoleWriter{Out: &arquivoLogChamada{}, NoColor: true, TimeFormat: "2006-01-02 15:04:05.000"}
		logChamadaVal = zerolog.New(saida).Level(zerolog.ErrorLevel).With().Timestamp().Logger()
	})
	return logChamadaVal
}
