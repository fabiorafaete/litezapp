package main

// LiteZapp — chamada por link: criar o link, entrar nele (como host, quem criou), sala de espera
// ("Aguardando aprovação") e mão levantada. A sinalização é toda da meowcaller (call_link_public.go,
// engine_group_api.go); aqui só se expõe ao Nim no mesmo padrão dos outros exports de ligação.
//
// Eventos novos (emitCallEvent, ver wireLinkListeners):
//   "waiting": detalhe "admin,espera;jid,pn,estado;..." (admin = 1 quando você aprova; espera = 1 enquanto VOCÊ
//              aguarda ser aprovado, ao entrar pelo link de outra pessoa; sem você na lista)
//   "hand":    peer = quem levantou ou abaixou (lid), detalhe "levantou,eu": "1" levantou / "0" abaixou, e "1"
//              no 2º campo quando é a sua mão
//   "limit":   detalhe = quantas pessoas o servidor aceita conectadas (connected-limit, você incluído); só quando muda

/*
   #include <stdlib.h>
   #include <stdbool.h>
*/
import "C"

import (
	"context"
	"strconv"
	"strings"
	"time"

	meowcaller "github.com/purpshell/meowcaller"
)

// urlLinkChamada: a URL oficial do link (o WhatsApp usa "voice" no caminho, não o "audio" do pedido de criação).
// A meowcaller monta ".../audio/TOKEN", que o WhatsApp não abre ("Este link de ligação não funciona").
func urlLinkChamada(token string, video bool) string {
	midia := "voice"
	if video {
		midia = "video"
	}
	return "https://call.whatsapp.com/" + midia + "/" + token
}

// tokenLinkChamada: o token de um link de chamada em qualquer forma (URL com voice, audio ou video, ou só o
// token). A meowcaller só aceita "audio" e "video" na URL; passando o token, aceita todos.
func tokenLinkChamada(link string) string {
	s := strings.TrimSpace(link)
	if i := strings.IndexAny(s, "?#"); i >= 0 {
		s = s[:i]
	}
	s = strings.Trim(s, "/")
	if i := strings.LastIndexByte(s, '/'); i >= 0 {
		s = s[i+1:]
	}
	return s
}

// CallLinkCreate cria um link de chamada reutilizável. Devolve a URL oficial (https://call.whatsapp.com/voice|video/token)
// ou "ERR: ...". Não abre dispositivo de som.
//
//export CallLinkCreate
func CallLinkCreate(id *C.char, video C.bool) (ret *C.char) {
	defer conterPanico("CallLinkCreate", &ret) // LiteZapp (C2)
	cc := lookupCallClient(C.GoString(id))
	if cc == nil {
		return C.CString("ERR: modulo de chamada nao inicializado para esta sessao")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	link, err := cc.CreateCallLink(ctx, meowcaller.CallLinkOptions{Video: bool(video)})
	if err != nil {
		return C.CString("ERR: " + err.Error())
	}
	return C.CString(urlLinkChamada(link.Token, link.Video))
}

// CallLinkJoin entra na chamada do link. Quem criou o link entra como host; `aprovacao` (1 exige aprovação,
// 0 deixa entrar direto, -1 não mexe) só vale para o host e é aplicada logo depois de entrar, porque o pedido
// de criação do link não leva essa opção. Abre microfone e alto-falante: chamar numa thread MTA, como CallStart.
// Devolve "id\x1fespera" (espera = 1 quando você ficou na sala de espera do link de outra pessoa) ou "ERR: ...".
//
//export CallLinkJoin
func CallLinkJoin(id *C.char, link *C.char, video C.bool, aprovacao C.int) (ret *C.char) {
	defer conterPanico("CallLinkJoin", &ret) // LiteZapp (C2)
	uuid := C.GoString(id)
	alvo := tokenLinkChamada(C.GoString(link))
	cc := lookupCallClient(uuid)
	if cc == nil {
		return C.CString("ERR: modulo de chamada nao inicializado para esta sessao")
	}
	if alvo == "" {
		return C.CString("ERR: link de chamada invalido")
	}
	anunciarDisponivel(uuid) // o servidor mostra o seu nome de perfil a quem está na chamada
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	call, err := cc.JoinCallLink(ctx, alvo, meowcaller.CallLinkOptions{Video: bool(video)})
	if err != nil {
		return C.CString("ERR: " + err.Error())
	}
	mc := &managedCall{uuid: uuid, call: call, inbound: false}
	storeManagedCall(mc)
	wireCallListeners(mc)
	mc.attachVideo()
	if err = mc.attachAudio(); err != nil {
		_ = call.Hangup()
		cleanupCallSession(mc)
		return C.CString("ERR: " + err.Error())
	}
	if ws, ok := call.WaitingRoomState(); !ok || !ws.InWaitingRoom {
		call.KeepGroupCallAlive() // sozinho no link, sem mídia ainda: sem isto o servidor encerra em ~60 s
	}
	if ws, ok := call.WaitingRoomState(); ok && ws.IsAdmin && aprovacao >= 0 && ws.Enabled != (aprovacao == 1) {
		if err = call.SetApprovalRequired(ctx, aprovacao == 1); err != nil {
			lg := logChamada()
			lg.Warn().Err(err).Str("call_id", call.ID()).Msg("LiteZapp: aprovação do link não aplicada")
		}
	}
	emitCallEvent(uuid, "state", call.ID(), call.Peer().String(), call.IsVideo(), call.IsMuted(), callPhaseName(call.State()))
	espera := false
	if ws, ok := call.WaitingRoomState(); ok && ws.InWaitingRoom {
		espera = true
		// o estado inicial não passa pelo OnWaitingRoomState (ele foi gravado antes de a escuta ser ligada)
		emitCallEvent(uuid, "waiting", call.ID(), call.Peer().String(), call.IsVideo(), call.IsMuted(), textoSalaEspera(uuid, ws))
	}
	return C.CString(call.ID() + sepCampo + boolFlag(espera))
}

// CallWaitingAdmit aprova (admit = true) ou recusa quem está na sala de espera. `user` = jid do evento "waiting".
// NULL = enviado; "ERR: ..." = motivo.
//
//export CallWaitingAdmit
func CallWaitingAdmit(id *C.char, callID *C.char, user *C.char, admit C.bool) (ret *C.char) {
	defer conterPanico("CallWaitingAdmit", &ret) // LiteZapp (C2)
	mc := findManagedCall(C.GoString(id), strings.TrimSpace(C.GoString(callID)))
	if mc == nil || mc.call == nil {
		return C.CString("ERR: nenhuma chamada ativa")
	}
	quem := strings.TrimSpace(C.GoString(user))
	if quem == "" {
		return C.CString("ERR: participante invalido")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	var err error
	if bool(admit) {
		err = mc.call.AdmitParticipant(ctx, quem)
	} else {
		err = mc.call.DenyParticipant(ctx, quem)
	}
	if err != nil {
		return C.CString("ERR: " + err.Error())
	}
	return nil
}

// CallSetHandRaised levanta ou abaixa a sua mão. A confirmação volta como evento "hand" com você no peer.
//
//export CallSetHandRaised
func CallSetHandRaised(id *C.char, callID *C.char, raised C.bool) (ret *C.char) {
	defer conterPanico("CallSetHandRaised", &ret) // LiteZapp (C2)
	mc := findManagedCall(C.GoString(id), strings.TrimSpace(C.GoString(callID)))
	if mc == nil || mc.call == nil {
		return C.CString("ERR: nenhuma chamada ativa")
	}
	anterior := mc.maoPedida.Swap(pedidoMao(bool(raised))) // antes: a meowcaller avisa a mão local ainda aqui dentro
	if err := mc.call.SetHandRaised(bool(raised)); err != nil {
		mc.maoPedida.Store(anterior)
		return C.CString("ERR: " + err.Error())
	}
	return nil
}

func pedidoMao(levantar bool) int32 {
	if levantar {
		return 2
	}
	return 1
}

// ecoDaMinhaMao: o servidor devolve a sua própria ação, às vezes depois de você já ter mudado de ideia
// (levantou e abaixou rápido: o "levantou" chega por último). Para a sua mão vale o último pedido daqui.
func ecoDaMinhaMao(pedida int32, levantada bool) bool {
	return pedida != 0 && pedida != pedidoMao(levantada)
}

// textoSalaEspera: "admin,espera;jid,pn,estado;..." sem você. Os campos não têm "," nem ";".
func textoSalaEspera(uuid string, s meowcaller.WaitingRoomState) string {
	euLID, euPN := meusJids(uuid)
	limpar := strings.NewReplacer(",", " ", ";", " ")
	partes := []string{boolFlag(s.IsAdmin) + "," + boolFlag(s.InWaitingRoom)}
	for _, u := range s.Users {
		jid := u.JID.ToNonAD().String()
		pn := ""
		if !u.PN.IsEmpty() {
			pn = u.PN.ToNonAD().String()
		}
		if ehEu(euLID, euPN, jid, pn) {
			continue
		}
		// jid,pn,estado,nome que a pessoa definiu (quem entra pelo navegador digita um nome)
		partes = append(partes, jid+","+pn+","+limpar.Replace(u.State)+","+nomeProprioDe(uuid, u.JID, u.PN))
	}
	return strings.Join(partes, ";")
}

// wireLinkListeners liga a sala de espera e a mão levantada aos eventos do Nim (chamado por wireCallListeners).
func wireLinkListeners(mc *managedCall) {
	c := mc.call
	callID := c.ID()
	peer := c.Peer().String()
	c.OnWaitingRoomState(func(s meowcaller.WaitingRoomState) {
		emitCallEvent(mc.uuid, "waiting", callID, peer, c.IsVideo(), c.IsMuted(), textoSalaEspera(mc.uuid, s))
	})
	c.OnHandRaise(func(s meowcaller.HandRaiseState) {
		quem := s.Participant.ToNonAD()
		eu := false
		if cli := clientFor(mc.uuid); cli != nil && cli.Store != nil {
			eu = quem == cli.Store.GetLID().ToNonAD() || (cli.Store.ID != nil && quem == cli.Store.ID.ToNonAD())
		}
		if eu && ecoDaMinhaMao(mc.maoPedida.Load(), s.Raised) {
			return
		}
		emitCallEvent(mc.uuid, "hand", callID, quem.String(), c.IsVideo(), false, boolFlag(s.Raised)+","+boolFlag(eu))
	})
}

// limiteDaChamada: o connected-limit do servidor ou, antes de ele chegar, limiteChamadaGrupo.
func limiteDaChamada(c *meowcaller.Call) int {
	if n := c.ConnectedLimit(); n > 0 {
		return n
	}
	return limiteChamadaGrupo
}

// emitirLimite avisa o Nim quando o servidor informa (ou muda) o limite de pessoas da chamada.
func emitirLimite(mc *managedCall) {
	n := mc.call.ConnectedLimit()
	if n <= 0 || int32(n) == mc.limite.Swap(int32(n)) {
		return
	}
	c := mc.call
	emitCallEvent(mc.uuid, "limit", c.ID(), c.Peer().String(), c.IsVideo(), c.IsMuted(), strconv.Itoa(n))
}
