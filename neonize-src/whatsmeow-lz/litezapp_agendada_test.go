package whatsmeow

import (
	"context"
	"testing"
	"time"

	waBinary "go.mau.fi/whatsmeow/binary"
	"go.mau.fi/whatsmeow/store"
	"go.mau.fi/whatsmeow/types/events"
)

func TestAgendadaPublicada(t *testing.T) {
	casos := []struct{ nome, dados, rkid, erro string }{
		{"sucesso", `{"data":{"xwa2_notify_scheduled_message_post":{"chat_jid":"1@lid","rkid":"R1","status":"SUCCESS","error_code":null}}}`, "R1", ""},
		{"falha com número", `{"data":{"xwa2_notify_scheduled_message_post":{"rkid":"R2","status":"FAILED","error_code":403}}}`, "R2", "status FAILED 403"},
		{"falha com texto", `{"data":{"xwa2_notify_scheduled_message_post":{"rkid":"R3","status":"FAILED","error_code":"X"}}}`, "R3", "status FAILED X"},
		{"outra notificação", `{"data":{"xwa2_notify_newsletter_on_join":{}}}`, "", ""},
		{"sem rkid", `{"data":{"xwa2_notify_scheduled_message_post":{"status":"SUCCESS"}}}`, "", ""},
		{"inválido", `{`, "", ""},
	}
	for _, c := range casos {
		t.Run(c.nome, func(t *testing.T) {
			evt := agendadaPublicadaLz([]byte(c.dados))
			if c.rkid == "" {
				if evt != nil {
					t.Fatalf("não deveria gerar evento: %+v", evt)
				}
				return
			}
			if evt == nil || evt.RevealKeyID != c.rkid || evt.Erro != c.erro {
				t.Fatalf("evento errado: %+v", evt)
			}
		})
	}
}

func TestAgendadaRevelada(t *testing.T) {
	const chave = "-_8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" // 32 bytes em base64 de URL
	agora := time.Unix(500, 0)
	casos := []struct {
		nome, campos string
		quando       int64 // 0 = não deve gerar evento
	}{
		{"hora em texto", `"rkid":"R1","rk":"` + chave + `","st":"1800000000"`, 1800000000},
		{"hora em número e preenchimento", `"rkid":"R1","rk":"` + chave + `=","st":1800000000`, 1800000000},
		{"sem hora", `"rkid":"R1","rk":"` + chave + `"`, 500},
		{"chave curta", `"rkid":"R1","rk":"AAAA","st":1`, 0},
		{"sem chave", `"rkid":"R1","st":1`, 0},
		{"sem rkid", `"rk":"` + chave + `"`, 0},
	}
	for _, c := range casos {
		t.Run(c.nome, func(t *testing.T) {
			evt := agendadaReveladaLz([]byte(`{"data":{"xwa2_notify_scheduled_message_reveal":{`+c.campos+`}}}`), agora)
			if c.quando == 0 {
				if evt != nil {
					t.Fatalf("não deveria gerar evento: %+v", evt)
				}
				return
			}
			if evt == nil || evt.RevealKeyID != "R1" || evt.Quando.Unix() != c.quando ||
				len(evt.RevealKey) != 32 || evt.RevealKey[0] != 0xfb || evt.RevealKey[1] != 0xff {
				t.Fatalf("evento errado: %+v", evt)
			}
		})
	}
}

func TestNotificacaoMexChegaComoEvento(t *testing.T) {
	cli := NewClient(&store.Device{}, nil)
	var veio *events.LzAgendadaPublicada
	cli.AddEventHandler(func(evt any) {
		if v, ok := evt.(*events.LzAgendadaPublicada); ok {
			veio = v
		}
	})
	cli.handleMexNotification(context.Background(), &waBinary.Node{
		Tag: "notification",
		Content: []waBinary.Node{{
			Tag:     "update",
			Attrs:   waBinary.Attrs{"op_name": "NotificationScheduledMessagePost"},
			Content: []byte(`{"data":{"xwa2_notify_scheduled_message_post":{"rkid":"R1","status":"SUCCESS"}}}`),
		}},
	})
	if veio == nil || veio.RevealKeyID != "R1" || veio.Erro != "" {
		t.Fatalf("o evento não chegou: %+v", veio)
	}
}
