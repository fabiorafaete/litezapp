package appstate

import (
	"bytes"
	"context"
	"testing"

	"google.golang.org/protobuf/proto"

	"go.mau.fi/whatsmeow/proto/waServerSync"
	"go.mau.fi/whatsmeow/proto/waSyncAction"
	"go.mau.fi/whatsmeow/store"
)

type duasChaves struct{ store.AppStateSyncKeyStore }

func (duasChaves) GetAppStateSyncKey(_ context.Context, id []byte) (*store.AppStateSyncKey, error) {
	return &store.AppStateSyncKey{Data: bytes.Repeat(id[:1], 32)}, nil
}

// Guarda versão e MACs em memória, como o banco da sessão.
type estadoTeste struct {
	store.AppStateStore
	macs   map[string][]byte
	versao uint64
	hash   [128]byte
}

func (e *estadoTeste) GetAppStateMutationMAC(_ context.Context, _ string, i []byte) ([]byte, error) {
	return e.macs[string(i)], nil
}
func (e *estadoTeste) PutAppStateVersion(_ context.Context, _ string, v uint64, h [128]byte) error {
	e.versao, e.hash = v, h
	return nil
}
func (e *estadoTeste) DeleteAppStateMutationMACs(_ context.Context, _ string, is [][]byte) error {
	for _, i := range is {
		delete(e.macs, string(i))
	}
	return nil
}
func (e *estadoTeste) PutAppStateMutationMACs(_ context.Context, _ string, _ uint64, ms []store.AppStateMutationMAC) error {
	for _, m := range ms {
		e.macs[string(m.IndexMAC)] = m.ValueMAC
	}
	return nil
}

// Envia como o LiteZapp e recebe como outro aparelho: cada lote passa por todas as conferências (LTHash, MACs).
func TestRemoverContato(t *testing.T) {
	ctx := context.Background()
	for _, chave := range []string{"a", "b"} { // contato gravado com a chave antiga e com a atual
		est := &estadoTeste{macs: map[string][]byte{}}
		proc := NewProcessor(&store.Device{AppStateKeys: duasChaves{}, AppState: est}, nil)
		aplicar := func(keyID string, info PatchInfo) []Mutation {
			t.Helper()
			estado := HashState{Version: est.versao, Hash: est.hash}
			raw, err := proc.EncodePatch(ctx, []byte(keyID), estado, info)
			if err != nil {
				t.Fatal(err)
			}
			var p waServerSync.SyncdPatch
			if err = proto.Unmarshal(raw, &p); err != nil {
				t.Fatal(err)
			}
			p.Version = &waServerSync.SyncdVersion{Version: proto.Uint64(est.versao + 1)}
			muts, _, err := proc.DecodePatches(ctx, &PatchList{Name: info.Type, Patches: []*waServerSync.SyncdPatch{&p}}, estado, true)
			if err != nil {
				t.Fatal(err)
			}
			return muts
		}
		contato := func(jid string) PatchInfo {
			return PatchInfo{Type: WAPatchCriticalUnblockLow, Mutations: []MutationInfo{{Index: []string{IndexContact, jid}, Version: 2,
				Value: &waSyncAction.SyncActionValue{ContactAction: &waSyncAction.ContactAction{FullName: proto.String("Ana")}}}}}
		}
		const ana, bia = "5511900000001@s.whatsapp.net", "5511900000002@s.whatsapp.net"
		aplicar("b", contato(bia))
		soBia := est.hash
		aplicar(chave, contato(ana))

		alvo := Mutation{KeyID: []byte(chave), Index: []string{IndexContact, ana}}
		if tem, err := proc.TemItem(ctx, WAPatchCriticalUnblockLow, alvo.KeyID, alvo.Index); err != nil || !tem {
			t.Fatalf("antes de remover: %v %v", tem, err)
		}
		muts := aplicar("b", MontarRemocaoContato([]Mutation{alvo}))
		if len(muts) != 1 || muts[0].Operation != waServerSync.SyncdMutation_REMOVE || muts[0].Index[1] != ana {
			t.Fatalf("%+v", muts)
		}
		if est.hash != soBia {
			t.Fatal("a agenda não voltou ao estado de antes do contato")
		}
		if tem, _ := proc.TemItem(ctx, WAPatchCriticalUnblockLow, alvo.KeyID, alvo.Index); tem {
			t.Fatal("o contato continua na agenda")
		}
		if tem, _ := proc.TemItem(ctx, WAPatchCriticalUnblockLow, []byte("b"), []string{IndexContact, bia}); !tem {
			t.Fatal("removeu o contato errado")
		}
	}
}
