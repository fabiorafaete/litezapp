package main

// LiteZapp: conversas trancadas. A trava ("lock") e o código secreto ("setting_chatLock") ficam na coleção
// regular_low do app state. Numa sincronização completa o whatsmeow não emite eventos (só grava o estado),
// então o que já estava trancado antes de conectar nunca chegava ao LiteZapp. Esta função refaz a
// sincronização completa da coleção com os eventos ligados: cada trava e o código chegam como AppState (55).

import "C"

import (
	"context"
	"sync"
	"time"

	"go.mau.fi/whatsmeow/appstate"
)

var travaRecarga sync.Mutex

// RecarregarAppStateComEventos busca de novo, do zero, a coleção `name` (ex.: "regular_low") e emite um
// evento para cada item. Devolve nil se deu certo; senão, o erro.
//
//export RecarregarAppStateComEventos
func RecarregarAppStateComEventos(id, name *C.char) *C.char {
	client, ok := lookupClientC(id)
	if !ok || client == nil {
		return C.CString("client not found for the given uuid")
	}
	travaRecarga.Lock()
	defer travaRecarga.Unlock()
	antes := client.EmitAppStateEventsOnFullSync
	client.EmitAppStateEventsOnFullSync = true
	defer func() { client.EmitAppStateEventsOnFullSync = antes }()
	ctx, cancelar := context.WithTimeout(context.Background(), 90*time.Second)
	defer cancelar()
	if err := client.FetchAppState(ctx, appstate.WAPatchName(C.GoString(name)), true, false); err != nil {
		return C.CString(err.Error())
	}
	return nil
}
