package meowcaller

import "testing"

func TestConnectedLimitSemAtualizacao(t *testing.T) {
	var c *Call
	if got := c.ConnectedLimit(); got != 0 {
		t.Fatalf("nil call = %d, want 0", got)
	}
	if got := (&Call{}).ConnectedLimit(); got != 0 {
		t.Fatalf("sem engine = %d, want 0", got)
	}
	e := &engine{calls: map[string]*engineCall{"c1": {groupUpdate: &groupCallUpdate{ConnectedLimit: 32}}}}
	if got := (&Call{eng: e, id: "c1"}).ConnectedLimit(); got != 32 {
		t.Fatalf("limite = %d, want 32", got)
	}
}
