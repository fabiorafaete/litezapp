package whatsmeow

import (
	"context"
	"fmt"
	"strings"

	"go.mau.fi/whatsmeow/appstate"
	"go.mau.fi/whatsmeow/proto/waSyncAction"
	"go.mau.fi/whatsmeow/types"
)

// LigacaoDaqui (LiteZapp) é uma ligação de duas pessoas feita ou recebida neste aparelho.
type LigacaoDaqui struct {
	ID       string // id da ligação
	Peer     string // a outra pessoa (@s.whatsapp.net ou @lid)
	Inicio   int64  // segundos
	Duracao  int64  // segundos
	Recebida bool
	Video    bool
	Result   waSyncAction.CallLogRecord_CallResult
}

// modeloLigacao é o formato dos itens "call_log" do registro de ligações: ["call_log", outra pessoa, id, marca].
type modeloLigacao struct {
	peerLid       bool  // a outra pessoa vem como @lid
	marcaFeita    bool  // a marca "1" quer dizer ligação feita (como fromMe nas mensagens)
	milissegundos bool  // startTime em milissegundos
	criadorLid    bool  // callCreatorJID vem como @lid
	versao        int32 // versão da ação
	padrao        bool  // não havia item do celular para copiar
}

// modeloPadrao: o formato visto nos itens que o celular gravou nesta conta ([call_log, @lid, id de 32 letras, 0|1]),
// para quando o registro do servidor está vazio.
var modeloPadrao = modeloLigacao{peerLid: true, marcaFeita: true, milissegundos: true, criadorLid: true, versao: 2, padrao: true}

// aprenderModelo lê o formato nos itens que o celular gravou; sem nenhum de duas pessoas, vale o modeloPadrao.
func aprenderModelo(itens []appstate.Mutation) modeloLigacao {
	var lid, jid, feitaUm, recebidaUm, ms, s, crLid, crJid, n int
	versoes := map[int32]int{}
	for _, it := range itens {
		r := it.Action.GetCallLogAction().GetCallLogRecord()
		if len(it.Index) < 4 || it.Index[0] != appstate.IndexCallLog || r == nil || strings.HasSuffix(it.Index[1], "@g.us") {
			continue
		}
		n++
		versoes[it.Version]++
		if strings.HasSuffix(it.Index[1], "@lid") {
			lid++
		} else {
			jid++
		}
		if r.IsIncoming != nil { // "1" numa feita (ou "0" numa recebida) diz que "1" = feita
			if (it.Index[3] == "1") != r.GetIsIncoming() {
				feitaUm++
			} else {
				recebidaUm++
			}
		}
		if t := r.GetStartTime(); t > 100_000_000_000 {
			ms++
		} else if t > 0 {
			s++
		}
		if c := r.GetCallCreatorJID(); strings.HasSuffix(c, "@lid") {
			crLid++
		} else if c != "" {
			crJid++
		}
	}
	if n == 0 {
		return modeloPadrao
	}
	m := modeloLigacao{peerLid: lid >= jid, marcaFeita: feitaUm >= recebidaUm, milissegundos: ms >= s, criadorLid: crLid >= crJid}
	for v, k := range versoes {
		if m.versao == 0 || k > versoes[m.versao] {
			m.versao = v
		}
	}
	if m.versao == 0 {
		m.versao = modeloPadrao.versao
	}
	return m
}

// montarRegistro é o item que o celular gravaria para esta ligação.
func montarRegistro(m modeloLigacao, l LigacaoDaqui, peer, eu string) appstate.MutationInfo {
	marca := "0"
	if l.Recebida != m.marcaFeita {
		marca = "1"
	}
	inicio := l.Inicio
	if m.milissegundos {
		inicio *= 1000
	}
	criador := eu
	if l.Recebida {
		criador = peer
	}
	r := &waSyncAction.CallLogRecord{
		CallResult:     l.Result.Enum(),
		Duration:       &l.Duracao,
		StartTime:      &inicio,
		IsIncoming:     &l.Recebida,
		IsVideo:        &l.Video,
		IsCallLink:     new(bool),
		CallID:         &l.ID,
		CallCreatorJID: &criador,
		CallType:       waSyncAction.CallLogRecord_REGULAR.Enum(),
	}
	return appstate.MutationInfo{
		Index:   []string{appstate.IndexCallLog, peer, l.ID, marca},
		Version: m.versao,
		Value:   &waSyncAction.SyncActionValue{CallLogAction: &waSyncAction.CallLogAction{CallLogRecord: r}},
	}
}

// RegistrarLigacao (LiteZapp) grava no registro de ligações do WhatsApp uma ligação feita ou recebida aqui, para ela
// aparecer no celular e nos outros aparelhos, como o WhatsApp faz. Só acrescenta (SET): nunca apaga nem muda um item
// que já existe; se o celular já registrou a mesma ligação, não faz nada. padrao = usou o formato padrão.
func (cli *Client) RegistrarLigacao(ctx context.Context, l LigacaoDaqui) (padrao bool, err error) {
	if cli == nil {
		return false, ErrClientIsNil
	} else if l.ID == "" || l.Peer == "" || l.Inicio <= 0 {
		return false, fmt.Errorf("ligação sem id, pessoa ou início")
	}
	itens, err := cli.LerAppState(ctx, appstate.WAPatchRegular)
	if err != nil {
		return false, err
	}
	for _, it := range itens {
		if len(it.Index) > 2 && it.Index[0] == appstate.IndexCallLog && strings.EqualFold(it.Index[2], l.ID) {
			return false, nil
		}
	}
	m := aprenderModelo(itens)
	peer, err := types.ParseJID(l.Peer)
	if err != nil {
		return m.padrao, err
	}
	if m.peerLid && peer.Server == types.DefaultUserServer {
		lid, errLid := cli.Store.LIDs.GetLIDForPN(ctx, peer)
		if errLid != nil || lid.IsEmpty() {
			return m.padrao, fmt.Errorf("sem o @lid da pessoa: %v", errLid)
		}
		peer = lid
	} else if !m.peerLid && peer.Server == types.HiddenUserServer {
		pn, errPn := cli.Store.LIDs.GetPNForLID(ctx, peer)
		if errPn != nil || pn.IsEmpty() {
			return m.padrao, fmt.Errorf("sem o número da pessoa: %v", errPn)
		}
		peer = pn
	}
	eu := cli.getOwnID().ToNonAD()
	if m.criadorLid {
		eu = cli.getOwnLID().ToNonAD()
	}
	info := montarRegistro(m, l, peer.ToNonAD().String(), eu.String())
	return m.padrao, cli.SendAppState(ctx, appstate.PatchInfo{Type: appstate.WAPatchRegular, Mutations: []appstate.MutationInfo{info}})
}
