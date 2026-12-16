package meowcaller

import (
	"fmt"
	"testing"
)

// Adding C, D, E... one at a time, up to 31 others: each gets a subscription and a stream of their
// own, and nobody already in the call is rebuilt.
func TestAddingPeopleKeepsEveryoneElsesStream(t *testing.T) {
	reg, err := newParticipantReceiveRegistry("R", make([]byte, 32), "111@lid", "1000@lid", nil)
	if err != nil {
		t.Fatal(err)
	}
	pids := map[string]uint32{"111": 1, "1000": 0}
	known := map[uint32]*participantAudioReceiver{}
	for i := 0; i < 31; i++ {
		if i > 0 {
			pids[fmt.Sprint(1000+i)] = uint32(i + 1)
		}
		update := linkTestRoster(uint32(i+1), pids)
		if err := reg.ApplyGroupUpdate(update); err != nil {
			t.Fatalf("%d others: %v", i+1, err)
		}
		if n := len(connectedRemoteParticipantPIDs(update, reg.selfID)); n != i+1 {
			t.Fatalf("%d subscriptions for %d people", n, i+1)
		}
		if n := len(reg.ActiveAudioSSRCs()); n != i+1 {
			t.Fatalf("%d streams for %d people", n, i+1)
		}
		for pid, r := range known {
			if reg.byPID[pid] != r {
				t.Fatalf("adding person %d rebuilt PID %d", i+1, pid)
			}
		}
		for pid, r := range reg.byPID {
			known[pid] = r
		}
	}
}
