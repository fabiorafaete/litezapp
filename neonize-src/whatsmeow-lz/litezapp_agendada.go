package whatsmeow

// LiteZapp — avisos do servidor sobre mensagens agendadas. Chegam como notificação "mex", {"data":{<nome>:{...}}}:
//   xwa2_notify_scheduled_message_post {chat_jid, rkid, status, error_code}: uma que esta conta agendou saiu ou foi
//   recusada. Como no WhatsApp Web, só o status SUCCESS vale como enviada.
//   xwa2_notify_scheduled_message_reveal {chat_jid, sender_user_jid, rkid, rk, st}: a chave (rk, base64 de URL) de uma
//   que outra pessoa agendou para cá.

import (
	"encoding/base64"
	"encoding/json"
	"strconv"
	"strings"
	"time"

	"go.mau.fi/whatsmeow/types/events"
)

const chaveAgendadaLz = 32 // bytes da chave que abre a mensagem

// agendadaReveladaLz devolve nil se a notificação não traz a chave de uma mensagem agendada. quando = hora da
// notificação, para o caso de vir sem a hora marcada.
func agendadaReveladaLz(dados []byte, quando time.Time) *events.LzAgendadaRevelada {
	var aviso struct {
		Data struct {
			Reveal *struct {
				RevealKeyID string          `json:"rkid"`
				RevealKey   string          `json:"rk"`
				Hora        json.RawMessage `json:"st"`
			} `json:"xwa2_notify_scheduled_message_reveal"`
		} `json:"data"`
	}
	if json.Unmarshal(dados, &aviso) != nil || aviso.Data.Reveal == nil || aviso.Data.Reveal.RevealKeyID == "" {
		return nil
	}
	r := aviso.Data.Reveal
	texto := strings.NewReplacer("+", "-", "/", "_").Replace(strings.TrimRight(r.RevealKey, "="))
	chave, err := base64.RawURLEncoding.DecodeString(texto)
	if err != nil || len(chave) != chaveAgendadaLz {
		return nil
	}
	if st, err := strconv.ParseInt(strings.Trim(string(r.Hora), `"`), 10, 64); err == nil && st > 0 {
		quando = time.Unix(st, 0)
	}
	return &events.LzAgendadaRevelada{RevealKeyID: r.RevealKeyID, RevealKey: chave, Quando: quando}
}

// agendadaPublicadaLz devolve nil se a notificação não é sobre uma mensagem agendada.
func agendadaPublicadaLz(dados []byte) *events.LzAgendadaPublicada {
	var aviso struct {
		Data struct {
			Post *struct {
				RevealKeyID string          `json:"rkid"`
				Status      string          `json:"status"`
				ErrorCode   json.RawMessage `json:"error_code"`
			} `json:"xwa2_notify_scheduled_message_post"`
		} `json:"data"`
	}
	if json.Unmarshal(dados, &aviso) != nil || aviso.Data.Post == nil || aviso.Data.Post.RevealKeyID == "" {
		return nil
	}
	post := aviso.Data.Post
	evt := &events.LzAgendadaPublicada{RevealKeyID: post.RevealKeyID}
	if !strings.EqualFold(post.Status, "SUCCESS") {
		evt.Erro = strings.TrimSpace("status " + post.Status + " " + strings.Trim(string(post.ErrorCode), `"`))
	}
	return evt
}
