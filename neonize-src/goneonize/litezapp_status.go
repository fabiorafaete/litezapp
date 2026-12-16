package main

// LiteZapp — visto de Status (status@broadcast) entre aparelhos.
//
// O whatsmeow descarta (parse error + nack) recibos de broadcast que não trazem "participant" nem a lista
// "participants", e é nesse formato que o aviso de Status visto em outro aparelho pode chegar. Este logger
// envolve o do cliente: o whatsmeow registra cada nó recebido em Sub("Recv").Debugf("%s", node), então aqui
// dá para ver o nó bruto antes do parse. Recibos de Status são gravados em arquivo (diagnóstico) e, se o
// whatsmeow não for conseguir lê-los, viram events.Receipt despachados pelo caminho normal (índice 18).

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"go.mau.fi/libsignal/session"
	"go.mau.fi/whatsmeow"
	waBinary "go.mau.fi/whatsmeow/binary"
	"go.mau.fi/whatsmeow/proto/waE2E"
	"go.mau.fi/whatsmeow/proto/waHistorySync"
	"go.mau.fi/whatsmeow/proto/waWeb"
	"go.mau.fi/whatsmeow/store"
	"go.mau.fi/whatsmeow/types"
	"go.mau.fi/whatsmeow/types/events"
	waLog "go.mau.fi/whatsmeow/util/log"
)

type logStatusLz struct {
	base      waLog.Logger
	modulo    string
	despachar *func(*events.Receipt) // definido depois que o handler de eventos existe
}

var (
	diagStatusMu  sync.Mutex
	diagStatusArq = func() string {
		base := os.Getenv("LOCALAPPDATA")
		if base == "" {
			base = os.TempDir()
		}
		return filepath.Join(base, "liteZapp", "neonize_status.log")
	}()
)

func diagStatus(format string, args ...interface{}) {
	diagStatusMu.Lock()
	defer diagStatusMu.Unlock()
	if st, err := os.Stat(diagStatusArq); err == nil && st.Size() > 2<<20 {
		_ = os.Remove(diagStatusArq) // nunca passa de 2 MB
	}
	f, err := os.OpenFile(diagStatusArq, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o644)
	if err != nil {
		return
	}
	defer f.Close()
	fmt.Fprintf(f, "[%s] %s\n", time.Now().Format("2006-01-02 15:04:05"), fmt.Sprintf(format, args...))
}

func novoLogStatusLz(base waLog.Logger) (*logStatusLz, *func(*events.Receipt)) {
	desp := new(func(*events.Receipt))
	return &logStatusLz{base: base, despachar: desp}, desp
}

func (l *logStatusLz) Warnf(msg string, args ...interface{}) {
	if strings.Contains(strings.ToLower(msg), "receipt") {
		diagStatus("AVISO %s: %s", l.modulo, fmt.Sprintf(msg, args...))
	}
	l.base.Warnf(msg, args...)
}
func (l *logStatusLz) Errorf(msg string, args ...interface{}) {
	if strings.Contains(strings.ToLower(msg), "history") {
		diagStatus("ERRO %s: %s", l.modulo, fmt.Sprintf(msg, args...))
	}
	l.base.Errorf(msg, args...)
}
func (l *logStatusLz) Infof(msg string, args ...interface{})  { l.base.Infof(msg, args...) }
func (l *logStatusLz) Debugf(msg string, args ...interface{}) {
	if l.modulo == "Recv" && len(args) == 1 {
		if node, ok := args[0].(*waBinary.Node); ok && node != nil && node.Tag == "receipt" {
			l.reciboBruto(node)
		}
	}
	l.base.Debugf(msg, args...)
}
func (l *logStatusLz) Sub(modulo string) waLog.Logger {
	return &logStatusLz{base: l.base.Sub(modulo), modulo: modulo, despachar: l.despachar}
}

func (l *logStatusLz) reciboBruto(node *waBinary.Node) {
	ag := node.AttrGetter()
	from := ag.OptionalJIDOrEmpty("from")
	tipo := ag.OptionalString("type")
	if from != types.StatusBroadcastJID {
		return // o whatsmeow lê normalmente: chega ao cliente pelo evento Receipt
	}
	recipient := ag.OptionalJIDOrEmpty("recipient")
	// Broadcast: o whatsmeow só aceita com "participant" ou com a lista "participants".
	if _, temLista := node.GetOptionalChildByTag("participants"); temLista || !ag.OptionalJIDOrEmpty("participant").IsEmpty() {
		return
	}
	id := ag.OptionalString("id")
	if id == "" || l.despachar == nil || *l.despachar == nil {
		return
	}
	ids := []types.MessageID{id}
	if filhos := node.GetChildren(); len(filhos) == 1 && filhos[0].Tag == "list" {
		for _, item := range filhos[0].GetChildren() {
			if v, ok := item.Attrs["id"].(string); ok && item.Tag == "item" {
				ids = append(ids, v)
			}
		}
	}
	r := &events.Receipt{
		MessageSource: types.MessageSource{
			Chat:     types.StatusBroadcastJID,
			Sender:   recipient,
			// Sem "participant", o recibo de status@broadcast só pode ser do meu próprio aparelho (o visto que
			// dei no celular); "recipient" é o autor do Status.
			IsFromMe: true,
			IsGroup:  true,
		},
		MessageIDs: ids,
		Timestamp:  ag.UnixTime("t"),
		Type:       types.ReceiptType(tipo),
	}
	// Fora da goroutine que lê a rede: o envio ao canal de eventos pode bloquear se o Nim estiver ocupado.
	desp := *l.despachar
	go func() {
		diagStatus("RECIBO de Status repassado ao cliente: tipo=%s ids=%v", tipo, ids)
		desp(r)
	}()
}

// ---------------------------------------------------------------------------------------------------------
// Mensagens peer (pedido de histórico sob demanda etc.) — sessão Signal com o aparelho primário.
//
// SendPeerMessage do whatsmeow manda para o próprio PN (device 0), mas preparePeerMessageNode troca a
// identidade de criptografia para o LID (GetLIDForPN) e criptografa SEM bundle de pre-keys: se a sessão com
// <LID>:0 ainda não existe (comum logo após parear contas migradas para LID), falha com "no signal session".
// Não há fallback para PN possível sem patchear o whatsmeow (ele sempre converte PN -> LID), então aqui a
// sessão é criada antes do envio: busca o bundle de pre-keys do primário e processa com o libsignal.

// identidadePeerLz devolve o JID que o whatsmeow usará para criptografar mensagens peer (LID do device 0,
// ou o PN se não houver mapeamento). Se faltar o mapeamento PN->LID próprio mas o Store conhecer o LID,
// grava o mapeamento (senão o whatsmeow criptografaria para um JID vazio).
func identidadePeerLz(ctx context.Context, cli *whatsmeow.Client) (pn, alvo types.JID, err error) {
	if cli.Store.ID == nil {
		return types.EmptyJID, types.EmptyJID, whatsmeow.ErrNotLoggedIn
	}
	pn = types.NewJID(cli.Store.ID.User, types.DefaultUserServer) // device 0
	lid, err := cli.Store.LIDs.GetLIDForPN(ctx, pn)
	if err != nil {
		return pn, types.EmptyJID, fmt.Errorf("falha ao ler LID do próprio PN %s: %w", pn, err)
	}
	if lid.IsEmpty() && !cli.Store.LID.IsEmpty() {
		lid = cli.Store.LID.ToNonAD()
		if err := cli.Store.LIDs.PutLIDMapping(ctx, lid, pn); err != nil {
			return pn, types.EmptyJID, fmt.Errorf("falha ao gravar mapeamento %s -> %s: %w", lid, pn, err)
		}
		diagStatus("PEER mapeamento próprio PN->LID ausente; gravado %s -> %s", pn, lid)
	}
	if lid.IsEmpty() {
		return pn, pn, nil
	}
	return pn, lid, nil
}

// garantirSessaoPeerLz garante a sessão Signal com o aparelho primário (device 0) antes de uma mensagem peer.
func garantirSessaoPeerLz(ctx context.Context, cli *whatsmeow.Client) (types.JID, error) {
	pn, alvo, err := identidadePeerLz(ctx, cli)
	if err != nil {
		return alvo, err
	}
	tem, err := cli.Store.ContainsSession(ctx, alvo.SignalAddress())
	if err != nil {
		return alvo, fmt.Errorf("falha ao consultar sessão com %s: %w", alvo, err)
	}
	if tem {
		return alvo, nil
	}
	temPN := false
	if alvo != pn {
		temPN, _ = cli.Store.ContainsSession(ctx, pn.SignalAddress())
	}
	diagStatus("PEER sem sessão Signal com %s (sessão PN %s: %v); buscando pre-keys do primário", alvo, pn, temPN)

	ctxPk, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	bundles := cli.DangerousInternals().FetchPreKeysNoError(ctxPk, []types.JID{alvo})
	bundle := bundles[alvo]
	if bundle == nil && len(bundles) == 1 {
		for _, b := range bundles { // servidor pode devolver o JID com outra forma (ex.: agent)
			bundle = b
		}
	}
	if bundle == nil {
		return alvo, fmt.Errorf("servidor não devolveu pre-key bundle para %s", alvo)
	}
	builder := session.NewBuilderFromSignal(cli.Store, alvo.SignalAddress(), store.SignalProtobufSerializer)
	if err := builder.ProcessBundle(ctx, bundle); err != nil {
		return alvo, fmt.Errorf("falha ao processar pre-key bundle de %s: %w", alvo, err)
	}
	diagStatus("PEER sessão Signal estabelecida com %s", alvo)
	return alvo, nil
}

// enviarPeerLz substitui client.SendPeerMessage nos exports: garante a sessão, envia e, se ainda assim faltar
// sessão (corrida com outro envio), tenta de novo uma vez.
func enviarPeerLz(ctx context.Context, cli *whatsmeow.Client, msg *waE2E.Message, rotulo string) (whatsmeow.SendResponse, error) {
	alvo, errSessao := garantirSessaoPeerLz(ctx, cli)
	if errSessao != nil {
		diagStatus("PEER %s: aviso ao garantir sessão com %s: %v (enviando assim mesmo)", rotulo, alvo, errSessao)
	}
	resp, err := cli.SendPeerMessage(ctx, msg)
	if err != nil && strings.Contains(err.Error(), "no signal session") {
		diagStatus("PEER %s: %v; nova tentativa após estabelecer sessão", rotulo, err)
		if alvo, errSessao = garantirSessaoPeerLz(ctx, cli); errSessao == nil {
			resp, err = cli.SendPeerMessage(ctx, msg)
		} else {
			diagStatus("PEER %s: segunda tentativa de sessão com %s falhou: %v", rotulo, alvo, errSessao)
		}
	}
	if err != nil {
		diagStatus("PEER %s -> %s: ERRO %v", rotulo, alvo, err)
	} else {
		diagStatus("PEER %s -> %s: enviado id=%s", rotulo, alvo, resp.ID)
	}
	return resp, err
}

// ---------------------------------------------------------------------------------------------------------
// Diagnóstico: HistorySync (campos de visto do Status), AppState e ressincronização de AppState ao conectar.

// diagHistorySyncLz registra se o HistorySync trouxe Status e se os campos status(4), userReceipt(40) ou
// statusAlreadyViewed(48) vieram preenchidos. ON_DEMAND é sempre registrado (é a resposta ao pedido peer).
func diagHistorySyncLz(v *events.HistorySync) {
	if v == nil || v.Data == nil {
		return
	}
	tipo := v.Data.GetSyncType()
	msgs := append([]*waWeb.WebMessageInfo{}, v.Data.GetStatusV3Messages()...)
	for _, conv := range v.Data.GetConversations() {
		if conv.GetID() == types.StatusBroadcastJID.String() {
			for _, hm := range conv.GetMessages() {
				if m := hm.GetMessage(); m != nil {
					msgs = append(msgs, m)
				}
			}
		}
	}
	if len(msgs) == 0 && tipo != waHistorySync.HistorySync_ON_DEMAND {
		// Registra também os lotes sem Status: mostra se o lote INITIAL_STATUS_V3 do pareamento chegou.
		diagStatus("HISTSYNC tipo=%s chunk=%d progresso=%d conversas=%d statusV3=0",
			tipo, v.Data.GetChunkOrder(), v.Data.GetProgress(), len(v.Data.GetConversations()))
		return
	}
	com4, com40, com48 := 0, 0, 0
	for _, m := range msgs {
		if m.Status != nil {
			com4++
		}
		if len(m.UserReceipt) > 0 {
			com40++
		}
		if m.StatusAlreadyViewed != nil {
			com48++
		}
	}
	diagStatus("HISTSYNC tipo=%s chunk=%d status=%d com_campo4=%d com_campo40=%d com_campo48=%d",
		tipo, v.Data.GetChunkOrder(), len(msgs), com4, com40, com48)
	for i, m := range msgs {
		if i == 5 {
			break
		}
		diagStatus("HISTSYNC   id=%s autor=%s status=%v userReceipt=%d alreadyViewed=%v",
			m.GetKey().GetID(), m.GetParticipant(), m.Status, len(m.UserReceipt), m.StatusAlreadyViewed)
	}
}

// registrarDiagStatusLz adiciona um handler próprio (não interfere no handler principal / índices do Nim).
func registrarDiagStatusLz(cli *whatsmeow.Client) {
	// Só diagnóstico leve. O fullSync de AppState ao conectar foi removido: o whatsmeow já sincroniza o AppState
	// sozinho, e o fullSync só reenviava ao Nim eventos de mute/fixar/arquivar/contatos, atrasando as conversas.
	cli.AddEventHandler(func(evt interface{}) {
		switch v := evt.(type) {
		case *events.HistorySync:
			diagHistorySyncLz(v)
		case *events.OfflineSyncCompleted:
			diagStatus("OFFLINE sync completo: %d itens", v.Count)
		}
	})
}
