package appstate

import "testing"

func TestUmaPorIndice(t *testing.T) {
	ms := []MutationInfo{
		{Index: []string{"archive", "1@lid"}, Version: 1},
		{Index: []string{"pin_v1", "1@lid"}, Version: 2},
		{Index: []string{"archive", "1@lid"}, Version: 3},
	}
	got := umaPorIndice(ms)
	if len(got) != 2 || got[0].Version != 2 || got[1].Version != 3 {
		t.Fatalf("errado: %+v", got)
	}
	if len(umaPorIndice(ms[:2])) != 2 {
		t.Fatal("sem repetição deveria ficar igual")
	}
}
