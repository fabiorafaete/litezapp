package appstate

import (
	"bytes"
	"context"
	"crypto/sha256"
	"testing"

	"google.golang.org/protobuf/proto"

	"go.mau.fi/whatsmeow/proto/waServerSync"
	"go.mau.fi/whatsmeow/proto/waSyncAction"
	"go.mau.fi/whatsmeow/store"
	"go.mau.fi/whatsmeow/util/cbcutil"
)

type chavesTeste struct{ store.AppStateSyncKeyStore }

func (chavesTeste) GetAppStateSyncKey(_ context.Context, id []byte) (*store.AppStateSyncKey, error) {
	if string(id) != "k" {
		return nil, nil
	}
	return &store.AppStateSyncKey{Data: bytes.Repeat([]byte{7}, 32)}, nil
}

func itemTeste(t *testing.T, proc *Processor, op waServerSync.SyncdMutation_SyncdOperation, id string) *waServerSync.SyncdMutation {
	t.Helper()
	k, err := proc.getAppStateKey(context.Background(), []byte("k"))
	if err != nil {
		t.Fatal(err)
	}
	index := []byte(`["call_log","55@s.whatsapp.net","` + id + `","0"]`)
	claro, _ := proto.Marshal(&waSyncAction.SyncActionData{Index: index, Value: &waSyncAction.SyncActionValue{
		CallLogAction: &waSyncAction.CallLogAction{CallLogRecord: &waSyncAction.CallLogRecord{CallID: &id}}}})
	cifrado, err := cbcutil.Encrypt(k.ValueEncryption, nil, claro)
	if err != nil {
		t.Fatal(err)
	}
	blob := append(cifrado, generateContentMAC(op, cifrado, []byte("k"), k.ValueMAC)...)
	return &waServerSync.SyncdMutation{Operation: op.Enum(), Record: &waServerSync.SyncdRecord{
		Index: &waServerSync.SyncdIndex{Blob: concatAndHMAC(sha256.New, k.Index, index)},
		Value: &waServerSync.SyncdValue{Blob: blob}, KeyID: &waServerSync.KeyId{ID: []byte("k")}}}
}

// O Store só tem as chaves: se a leitura tentasse gravar a sincronização, o teste quebraria aqui.
func TestLeituraNaoGravaEAplicaRemocao(t *testing.T) {
	proc := NewProcessor(&store.Device{AppStateKeys: chavesTeste{}}, nil)
	set, rem := waServerSync.SyncdMutation_SET, waServerSync.SyncdMutation_REMOVE
	ruim := itemTeste(t, proc, set, "RUIM")
	ruim.Record.Value.Blob[20] ^= 1
	var l Leitura
	l.Aplicar(context.Background(), proc, &PatchList{
		Snapshot: &waServerSync.SyncdSnapshot{Records: []*waServerSync.SyncdRecord{
			itemTeste(t, proc, set, "A").Record, itemTeste(t, proc, set, "B").Record, ruim.Record, {}}},
		Patches: []*waServerSync.SyncdPatch{{Mutations: []*waServerSync.SyncdMutation{
			itemTeste(t, proc, rem, "A"), itemTeste(t, proc, set, "C")}}},
	})
	itens := l.Itens()
	if len(itens) != 2 || itens[0].Index[2] != "B" || itens[1].Action.GetCallLogAction().GetCallLogRecord().GetCallID() != "C" {
		t.Fatalf("%+v", itens)
	}
	if l.Erro == nil {
		t.Fatal("o item adulterado tinha de virar erro")
	}
}
