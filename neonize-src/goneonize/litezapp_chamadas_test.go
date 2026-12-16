package main

import (
	"sync"
	"testing"

	"github.com/purpshell/meowcaller"
)

func TestCleanupCallSessionIdempotent(t *testing.T) {
	uuid := "test-cleanup-uuid"
	call := &meowcaller.Call{}
	callID := call.ID()
	mc := &managedCall{
		uuid: uuid,
		call: call,
	}
	// Simula chamada ativa sem abrir dispositivo de áudio real.
	callsMu.Lock()
	activeCalls[uuid] = map[string]*managedCall{callID: mc}
	latestCall[uuid] = callID
	callsMu.Unlock()

	var wg sync.WaitGroup
	for i := 0; i < 4; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			cleanupCallSession(mc)
		}()
	}
	wg.Wait()

	if got := findManagedCall(uuid, callID); got != nil {
		t.Fatalf("expected active call to be removed after cleanupCallSession, got %v", got)
	}
	if !mc.closed {
		t.Fatal("expected managedCall.closed to be true")
	}
}
