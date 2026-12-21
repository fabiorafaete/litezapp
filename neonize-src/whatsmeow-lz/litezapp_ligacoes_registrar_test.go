package whatsmeow

import (
	"testing"

	"go.mau.fi/whatsmeow/appstate"
	"go.mau.fi/whatsmeow/proto/waSyncAction"
)

func itemDoCelular(peer, marca string, recebida bool, inicio int64, criador string) appstate.Mutation {
	return appstate.Mutation{
		Index:   []string{"call_log", peer, "ABC", marca},
		Version: 3,
		Action: &waSyncAction.SyncActionValue{CallLogAction: &waSyncAction.CallLogAction{CallLogRecord: &waSyncAction.CallLogRecord{
			IsIncoming: &recebida, StartTime: &inicio, CallCreatorJID: &criador}}},
	}
}

func TestRegistroVazioUsaPadrao(t *testing.T) {
	if m := aprenderModelo(nil); m != modeloPadrao {
		t.Fatalf("registro vazio: %+v", m)
	}
	grupo := []appstate.Mutation{itemDoCelular("3@g.us", "0", false, 1, "x@s.whatsapp.net")}
	if m := aprenderModelo(grupo); !m.padrao {
		t.Fatal("ligação em grupo não serve de modelo")
	}
}

func TestAprenderModeloECopiar(t *testing.T) {
	itens := []appstate.Mutation{
		itemDoCelular("1@lid", "1", false, 1_766_000_000_000, "9@lid"),
		itemDoCelular("2@lid", "0", true, 1_766_000_000_000, "2@lid"),
	}
	m := aprenderModelo(itens)
	if m.padrao || !m.peerLid || !m.marcaFeita || !m.milissegundos || !m.criadorLid || m.versao != 3 {
		t.Fatalf("modelo errado: %+v", m)
	}
	l := LigacaoDaqui{ID: "CALL1", Inicio: 1_766_000_000, Duracao: 30, Result: waSyncAction.CallLogRecord_CONNECTED}
	info := montarRegistro(m, l, "5@lid", "9@lid")
	r := info.Value.GetCallLogAction().GetCallLogRecord()
	if info.Index[0] != "call_log" || info.Index[1] != "5@lid" || info.Index[2] != "CALL1" || info.Index[3] != "1" ||
		r.GetStartTime() != 1_766_000_000_000 || r.GetCallCreatorJID() != "9@lid" || r.GetIsIncoming() || info.Version != 3 {
		t.Fatalf("ligação feita errada: %v %v", info.Index, r)
	}
	l.Recebida = true
	info = montarRegistro(m, l, "5@lid", "9@lid")
	if info.Index[3] != "0" || info.Value.GetCallLogAction().GetCallLogRecord().GetCallCreatorJID() != "5@lid" {
		t.Fatalf("ligação recebida errada: %v", info.Index)
	}
	inv := []appstate.Mutation{itemDoCelular("1@lid", "0", false, 5, "9@lid"), itemDoCelular("2@lid", "1", true, 5, "2@lid")}
	if m = aprenderModelo(inv); m.marcaFeita || m.milissegundos {
		t.Fatalf("marca invertida não percebida: %+v", m)
	}
}
