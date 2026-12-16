package main

// LiteZapp: registro de ligações do WhatsApp (aba Ligações). Vem do histórico que o celular manda ao conectar o
// aparelho (HistorySync), da cópia guardada no servidor (coleção "regular", lida uma vez por execução: o whatsmeow
// não repassa call_log na sincronização completa) e, ao vivo, de cada ligação nova. Cada uma vira o evento "calllog":
// peer = a outra pessoa da ligação de duas pessoas; detalhe = "início,duração,recebida,resultado,grupo,criador;pessoa;...".

import (
	"context"
	"fmt"
	"slices"
	"strings"
	"sync/atomic"
	"time"

	"go.mau.fi/whatsmeow"
	"go.mau.fi/whatsmeow/appstate"
	"go.mau.fi/whatsmeow/proto/waSyncAction"
	"go.mau.fi/whatsmeow/types"
	"go.mau.fi/whatsmeow/types/events"
	"google.golang.org/protobuf/reflect/protoreflect"
)

func registrarHistoricoLigacoes(uuid string, wa *whatsmeow.Client) {
	fone := func(jid string) string { return foneDoLid(wa, jid) }
	var lendo, lido atomic.Bool
	ler := func() {
		if lido.Load() || !lendo.CompareAndSwap(false, true) {
			return
		}
		go func() {
			defer lendo.Store(false)
			defer conterPanico("lerRegistroDoServidor", nil)
			lido.Store(lerRegistroDoServidor(uuid, wa, fone))
		}()
	}
	wa.AddEventHandler(func(evt interface{}) {
		defer conterPanico("registrarHistoricoLigacoes", nil)
		switch v := evt.(type) {
		case *events.Connected:
			ler()
		case *events.AppStateSyncComplete: // conta recém-conectada: só agora as chaves e a coleção existem
			if v.Name == appstate.WAPatchRegular {
				ler()
			}
		case *events.HistorySync:
			for _, r := range v.Data.GetCallLogRecords() {
				emitirRegistro(uuid, r, "", fone)
			}
		case *events.AppState:
			emitirCallLog(uuid, v.Index, v.SyncActionValue, fone)
		}
	})
}

// lerRegistroDoServidor devolve false quando vale tentar de novo na próxima conexão.
func lerRegistroDoServidor(uuid string, wa *whatsmeow.Client, fone func(string) string) bool {
	ctx, cancel := context.WithTimeout(wa.BackgroundEventCtx, 2*time.Minute)
	defer cancel()
	itens, err := wa.LerAppState(ctx, appstate.WAPatchRegular)
	fora := map[string]int{}
	for _, m := range itens {
		if motivo := emitirCallLog(uuid, m.Index, m.Action, fone); motivo != "" {
			fora[motivo]++
		}
	}
	if len(fora) > 0 || err != nil { // vai para o log do LiteZapp, sem dados das ligações
		emitCallEvent(uuid, "calllog_fora", "servidor", "", false, false, fmt.Sprintf("%v; erro: %v", fora, err))
	}
	return err == nil
}

// emitirCallLog trata um item ["call_log", outra pessoa ou grupo, id, ...] da sincronização. Devolve por que
// a ligação não foi aproveitada ("" = foi, ou o item não é uma ligação).
func emitirCallLog(uuid string, index []string, acao *waSyncAction.SyncActionValue, fone func(string) string) string {
	r := acao.GetCallLogAction().GetCallLogRecord()
	if r == nil {
		return ""
	}
	peer := ""
	if len(index) > 1 {
		peer = index[1]
	}
	if r.GetCallID() == "" && len(index) > 2 {
		r.CallID = &index[2]
	}
	if r.GetStartTime() <= 0 && acao.GetTimestamp() > 0 { // sem início: vale a hora em que o celular registrou
		r.StartTime = acao.Timestamp
	}
	return emitirRegistro(uuid, r, peer, fone)
}

func emitirRegistro(uuid string, r *waSyncAction.CallLogRecord, peer string, fone func(string) string) (motivo string) {
	peer, detalhe, motivo := textoRegistro(r, peer, fone)
	if motivo == "" {
		emitCallEvent(uuid, "calllog", r.GetCallID(), peer, r.GetIsVideo(), false, detalhe)
	}
	return motivo
}

const maxPessoasRegistro = 32 // limite de uma ligação; o evento inteiro cabe em 4096 bytes

// textoRegistro monta o evento; motivo != "" para o que não aconteceu (agendada) ou não diz com quem foi.
// ONGOING passa: numa ligação em grupo o celular pode deixar o registro assim, sem nunca gravar o fim.
func textoRegistro(r *waSyncAction.CallLogRecord, peer string, fone func(string) string) (outro, detalhe, motivo string) {
	switch {
	case r.GetCallID() == "":
		return "", "", "sem id"
	case r.GetStartTime() <= 0:
		return "", "", "sem hora"
	case r.GetCallResult() == waSyncAction.CallLogRecord_UPCOMING:
		return "", "", "agendada"
	}
	inicio := r.GetStartTime()
	if inicio > 100_000_000_000 { // em milissegundos
		inicio /= 1000
	}
	limpar := strings.NewReplacer(",", "", ";", "")
	criador := limpar.Replace(fone(r.GetCallCreatorJID()))
	var pessoas []string
	for _, p := range r.GetParticipants() {
		j := limpar.Replace(fone(p.GetUserJID()))
		if j != "" && !slices.Contains(pessoas, j) && len(pessoas) < maxPessoasRegistro {
			pessoas = append(pessoas, j)
		}
	}
	// Quem ligou pode não vir na lista. Só entra se estiver escrito como os outros: um @lid sem telefone conhecido
	// seria a mesma pessoa duas vezes e faria uma ligação de duas pessoas parecer de grupo.
	if len(pessoas) > 0 && len(pessoas) < maxPessoasRegistro && criador != "" && !slices.Contains(pessoas, criador) &&
		strings.HasSuffix(pessoas[0], criador[strings.LastIndex(criador, "@"):]) {
		pessoas = append(pessoas, criador)
	}
	grupo := limpar.Replace(r.GetGroupJID())
	outro = limpar.Replace(fone(peer))
	if strings.HasSuffix(outro, "@g.us") { // o índice de uma ligação de grupo pode trazer o próprio grupo
		grupo, outro = outro, ""
	}
	recebida := r.GetIsIncoming() || criador != "" // o celular nem sempre marca: se outra pessoa ligou, foi recebida
	if outro == "" {
		outro = criador
	}
	if outro == "" && len(pessoas) > 0 {
		outro = pessoas[0]
	}
	if outro == "" && grupo == "" {
		return "", "", "sem pessoa: " + camposPresentes(r)
	}
	detalhe = fmt.Sprintf("%d,%d,%s,%s,%s,%s", inicio, r.GetDuration(), boolFlag(recebida),
		r.GetCallResult().String(), grupo, criador)
	for _, p := range pessoas {
		detalhe += ";" + p
	}
	return outro, detalhe, ""
}

// camposPresentes lista só os nomes dos campos que vieram, sem nenhum valor (vai para o log).
func camposPresentes(r *waSyncAction.CallLogRecord) string {
	var nomes []string
	r.ProtoReflect().Range(func(f protoreflect.FieldDescriptor, _ protoreflect.Value) bool {
		nomes = append(nomes, string(f.Name()))
		return true
	})
	slices.Sort(nomes)
	return strings.Join(nomes, " ")
}

// foneDoLid troca um @lid pelo telefone quando a base local sabe. "" = não é um JID ou é a própria conta.
func foneDoLid(wa *whatsmeow.Client, jid string) string {
	j, err := types.ParseJID(jid)
	if err != nil || j.User == "" {
		return ""
	}
	j = j.ToNonAD()
	if wa.Store != nil && (j == wa.Store.GetLID().ToNonAD() || j == wa.Store.GetJID().ToNonAD()) {
		return ""
	}
	if j.Server == types.HiddenUserServer && wa.Store != nil && wa.Store.LIDs != nil {
		if pn, err := wa.Store.LIDs.GetPNForLID(context.Background(), j); err == nil && !pn.IsEmpty() {
			j = pn.ToNonAD()
		}
	}
	return j.String()
}
