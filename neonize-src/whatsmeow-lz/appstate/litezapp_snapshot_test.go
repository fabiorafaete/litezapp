package appstate

import (
	"context"
	"errors"
	"testing"

	"google.golang.org/protobuf/proto"

	"go.mau.fi/whatsmeow/proto/waServerSync"
	"go.mau.fi/whatsmeow/proto/waSyncAction"
	"go.mau.fi/whatsmeow/store"
)

// A chat pinned with the old key and unpinned with the new one: the server sends both records, signed without the old.
func TestSnapshotWithSupersededRecord(t *testing.T) {
	ctx := context.Background()
	state := &estadoTeste{macs: map[string][]byte{}}
	proc := NewProcessor(&store.Device{AppStateKeys: duasChaves{}, AppState: state}, nil)
	record := func(key, chat string, pinned bool, when int64) *waServerSync.SyncdRecord {
		raw, err := proc.EncodePatch(ctx, []byte(key), HashState{}, PatchInfo{Type: WAPatchRegularLow, Mutations: []MutationInfo{{
			Index: []string{IndexPin, chat}, Version: 5,
			Value: &waSyncAction.SyncActionValue{Timestamp: &when, PinAction: &waSyncAction.PinAction{Pinned: &pinned}}}}})
		if err != nil {
			t.Fatal(err)
		}
		var patch waServerSync.SyncdPatch
		if err = proto.Unmarshal(raw, &patch); err != nil {
			t.Fatal(err)
		}
		return patch.Mutations[0].Record
	}
	const ana, bia = "5511900000001@s.whatsapp.net", "5511900000002@s.whatsapp.net"
	oldAna, newAna, onlyBia := record("a", ana, true, 1), record("b", ana, false, 2), record("a", bia, true, 1)
	signed := func(all []*waServerSync.SyncdRecord, counted ...*waServerSync.SyncdRecord) *PatchList {
		hash := HashState{Version: 9}
		var sets []*waServerSync.SyncdMutation
		for _, r := range counted {
			sets = append(sets, &waServerSync.SyncdMutation{Operation: waServerSync.SyncdMutation_SET.Enum(), Record: r})
		}
		if _, err := hash.updateHash(sets, func([]byte, int) ([]byte, error) { return nil, nil }); err != nil {
			t.Fatal(err)
		}
		keys, _ := proc.getAppStateKey(ctx, []byte("b"))
		return &PatchList{Name: WAPatchRegularLow, Snapshot: &waServerSync.SyncdSnapshot{
			Version: &waServerSync.SyncdVersion{Version: proto.Uint64(9)}, Records: all,
			KeyID: &waServerSync.KeyId{ID: []byte("b")}, Mac: hash.generateSnapshotMAC(WAPatchRegularLow, keys.SnapshotMAC)}}
	}

	for _, all := range [][]*waServerSync.SyncdRecord{{oldAna, onlyBia, newAna}, {newAna, onlyBia, oldAna}} {
		got, after, err := proc.DecodePatches(ctx, signed(all, newAna, onlyBia), HashState{}, true)
		if err != nil {
			t.Fatal(err)
		}
		if len(got) != 2 || after.Hash != state.hash || state.versao != 9 {
			t.Fatalf("%+v", got)
		}
		for _, m := range got {
			if m.Action.GetPinAction().GetPinned() != (m.Index[1] == bia) {
				t.Fatalf("the old record won: %+v", m)
			}
		}
	}

	if got, _, err := proc.DecodePatches(ctx, signed([]*waServerSync.SyncdRecord{onlyBia, newAna}, onlyBia, newAna), HashState{}, true); err != nil || len(got) != 2 {
		t.Fatalf("plain snapshot: %v", err)
	}
	// A record that is missing can't be hidden.
	if _, _, err := proc.DecodePatches(ctx, signed([]*waServerSync.SyncdRecord{oldAna, newAna}, newAna, onlyBia), HashState{}, true); !errors.Is(err, ErrMismatchingLTHash) {
		t.Fatalf("incomplete snapshot accepted: %v", err)
	}
}
