package main

// LiteZapp: silenciar e remover alguém da chamada em grupo (administrador da chamada), como no
// WhatsApp oficial. Os formatos estão em meowcaller/signaling/litezapp_group_moderation.go.

/*
#include <stdbool.h>
*/
import "C"

import (
	"strings"
	"sync"
	"time"

	waBinary "go.mau.fi/whatsmeow/binary"
	"go.mau.fi/whatsmeow/types"
)

// pedidoModeracao: um pedido enviado, à espera do ack do servidor.
type pedidoModeracao struct {
	uuid, callID, quem, acao string
	quando                   time.Time
}

var pedidosModeracao sync.Map // id do nó -> pedidoModeracao

const validadePedidoModeracao = 2 * time.Minute

// CallModerate: acao "mute" (pede ao aparelho da pessoa que desligue o microfone) ou "remove"
// (tira a pessoa da chamada). NULL = enviado; o resultado chega como evento "moderation_ok" ou
// "moderation_failed" (detail = acao, peer = a pessoa). "ERR: ..." = nem chegou a enviar.
//
//export CallModerate
func CallModerate(id *C.char, callID *C.char, user *C.char, acao *C.char) (ret *C.char) {
	defer conterPanico("CallModerate", &ret) // LiteZapp (C2)
	uuid := C.GoString(id)
	mc := findManagedCall(uuid, strings.TrimSpace(C.GoString(callID)))
	if mc == nil || mc.call == nil {
		return C.CString("ERR: nenhuma chamada ativa")
	}
	quem := strings.TrimSpace(C.GoString(user))
	alvo, err := types.ParseJID(quem)
	if quem == "" || err != nil || alvo.User == "" {
		return C.CString("ERR: participante invalido")
	}
	if euLID, euPN := meusJids(uuid); ehEu(euLID, euPN, alvo.ToNonAD().String(), "") {
		return C.CString("ERR: participante invalido")
	}
	oQue := strings.TrimSpace(C.GoString(acao))
	var ids []string
	switch oQue {
	case "mute":
		ids, err = mc.call.RequestParticipantMute(alvo)
	case "remove":
		var idNo string
		if idNo, err = mc.call.RemoveParticipant(alvo); idNo != "" {
			ids = []string{idNo}
		}
	default:
		return C.CString("ERR: acao invalida")
	}
	guardarPedidosModeracao(uuid, mc.call.ID(), quem, oQue, ids)
	if err != nil {
		return C.CString("ERR: " + err.Error())
	}
	return nil
}

func guardarPedidosModeracao(uuid, callID, quem, acao string, ids []string) {
	agora := time.Now()
	pedidosModeracao.Range(func(k, v any) bool { // pedidos sem resposta não ficam para sempre
		if agora.Sub(v.(pedidoModeracao).quando) > validadePedidoModeracao {
			pedidosModeracao.Delete(k)
		}
		return true
	})
	for _, id := range ids {
		pedidosModeracao.Store(id, pedidoModeracao{uuid: uuid, callID: callID, quem: quem, acao: acao, quando: agora})
	}
}

// respostaModeracao lê o ack de um pedido daqui (espiarNosDeChamada): erro no atributo ou num filho <error>.
func respostaModeracao(n *waBinary.Node) (pedidoModeracao, bool, bool) {
	if n == nil || n.Tag != "ack" {
		return pedidoModeracao{}, false, false
	}
	id, _ := n.Attrs["id"].(string)
	v, ok := pedidosModeracao.LoadAndDelete(id)
	if !ok {
		return pedidoModeracao{}, false, false
	}
	_, temErro := n.Attrs["error"]
	if _, filho := n.GetOptionalChildByTag("error"); filho {
		temErro = true
	}
	return v.(pedidoModeracao), !temErro, true
}

func avisarRespostaModeracao(n *waBinary.Node) {
	p, aceito, ok := respostaModeracao(n)
	if !ok {
		return
	}
	evento := "moderation_failed"
	if aceito {
		evento = "moderation_ok"
	}
	emitCallEvent(p.uuid, evento, p.callID, p.quem, false, false, p.acao)
}
