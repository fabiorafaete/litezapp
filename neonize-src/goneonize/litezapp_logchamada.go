package main

// LiteZapp: errors of the calls (meowcaller), in dll-calls.log. A call without errors writes nothing. To investigate one,
// change ErrorLevel to DebugLevel in logChamada.

import (
	"strings"
	"sync"

	"github.com/rs/zerolog"
)

type callLogWriter struct{}

func (callLogWriter) Write(p []byte) (int, error) {
	writeLog("dll-calls", strings.TrimRight(string(p), "\n"))
	return len(p), nil
}

var (
	logChamadaOnce sync.Once
	logChamadaVal  zerolog.Logger
)

func logChamada() zerolog.Logger {
	logChamadaOnce.Do(func() {
		saida := zerolog.ConsoleWriter{Out: callLogWriter{}, NoColor: true, PartsExclude: []string{zerolog.TimestampFieldName}}
		logChamadaVal = zerolog.New(saida).Level(zerolog.ErrorLevel).With().Logger()
	})
	return logChamadaVal
}
