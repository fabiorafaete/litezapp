package main

// LiteZapp: o nome que cada pessoa definiu para si (nome de perfil, ou o nome digitado por quem entra pelo
// navegador, sem conta), para a lista de participantes e a sala de espera. Padrão do WhatsApp: o nome salvo
// na agenda vem primeiro (lado Nim); sem ele, "~Nome" que a pessoa escolheu.
//
// Fontes, nesta ordem:
//  1. o que o servidor mandou nas mensagens <call> desta sessão (atributo de nome junto do jid);
//  2. o nome de perfil (PushName) que o whatsmeow já guardou, por exemplo de mensagens em grupos.
//
// A meowcaller só lê jid, telefone e estado de cada participante, e consome as mensagens da lista
// (group_update) e da sala de espera (waiting_room_update) antes de o whatsmeow gerar evento. Por isso o
// nome é lido envolvendo os tratadores "call" e "ack" do whatsmeow depois da meowcaller (espiarNosDeChamada),
// sem mexer nos arquivos dela: a mensagem segue intacta para ela.

import (
	"context"
	"errors"
	"reflect"
	"strings"
	"sync"
	"time"
	"unsafe"

	"go.mau.fi/whatsmeow"
	waBinary "go.mau.fi/whatsmeow/binary"
	"go.mau.fi/whatsmeow/types"
	"go.mau.fi/whatsmeow/types/events"
)

var (
	nomesNaChamada sync.Map // jid sem aparelho ("123@lid") -> nome que a pessoa definiu
	convidados     sync.Map // jid sem aparelho -> true: entrou pelo navegador, sem conta (account_kind=guest)
)

// Atributos com o nome da pessoa (o servidor não documenta qual usa; todos são aceitos).
var atributosDeNome = []string{"name", "push_name", "pushname", "notify", "display_name", "displayname",
	"username", "user_name", "guest_name"}

// Atributos com o jid de quem o nó descreve.
var atributosDeJid = []string{"jid", "user", "participant"}

func limparNome(s string) string {
	s = strings.Map(func(r rune) rune {
		switch {
		case r == ',' || r == ';' || r < ' ' || r == 0x7f:
			return ' '
		}
		return r
	}, s)
	s = strings.Join(strings.Fields(s), " ")
	if r := []rune(s); len(r) > 60 {
		s = string(r[:60])
	}
	return s
}

func textoDoAtributo(v any) string {
	switch x := v.(type) {
	case string:
		return x
	case types.JID:
		return x.String()
	}
	return ""
}

// guardarNomesDaChamada percorre uma mensagem <call> e guarda "jid -> nome" de cada nó que traz os dois.
func guardarNomesDaChamada(n *waBinary.Node) {
	guardarNomes(n, 0)
}

func guardarNomes(n *waBinary.Node, nivel int) {
	if n == nil || nivel > 12 {
		return
	}
	jid := ""
	for _, a := range atributosDeJid {
		if j, err := types.ParseJID(textoDoAtributo(n.Attrs[a])); err == nil && j.User != "" {
			jid = j.ToNonAD().String()
			break
		}
	}
	filhos := n.GetChildren()
	if jid != "" && textoDoAtributo(n.Attrs["account_kind"]) == "guest" {
		convidados.Store(jid, true)
	}
	if jid != "" {
		nome := ""
		for _, a := range atributosDeNome {
			if nome = limparNome(textoDoAtributo(n.Attrs[a])); nome != "" {
				break
			}
		}
		if nome == "" { // <participant jid=...><name>Ana</name></participant>
			for _, f := range filhos {
				if b, ok := f.Content.([]byte); ok && contem(atributosDeNome, f.Tag) {
					if nome = limparNome(string(b)); nome != "" {
						break
					}
				}
			}
		}
		if nome != "" {
			nomesNaChamada.Store(jid, nome)
		}
	}
	for i := range filhos {
		guardarNomes(&filhos[i], nivel+1)
	}
}

func contem(lista []string, s string) bool {
	for _, x := range lista {
		if x == s {
			return true
		}
	}
	return false
}

// espiarNosDeChamada envolve os tratadores "call" e "ack" do whatsmeow (já trocados pela meowcaller): lê os
// nomes e a resposta a silenciar/remover, e repassa a mensagem ao tratador de antes, sem mudar nada. Chamar depois de meowcaller.NewClient e
// antes de conectar (o mapa não pode mudar com o cliente em uso).
func espiarNosDeChamada(wa *whatsmeow.Client) error {
	v := reflect.ValueOf(wa)
	if v.Kind() != reflect.Pointer || v.IsNil() {
		return errors.New("cliente inválido")
	}
	campo := v.Elem().FieldByName("nodeHandlers")
	if !campo.IsValid() || !campo.CanAddr() || campo.Kind() != reflect.Map || campo.Type().Elem().Kind() != reflect.Func ||
		campo.Type().Elem().NumIn() != 2 || campo.Type().Elem().In(1) != reflect.TypeOf((*waBinary.Node)(nil)) {
		return errors.New("formato dos tratadores do whatsmeow mudou")
	}
	tratadores := reflect.NewAt(campo.Type(), unsafe.Pointer(campo.UnsafeAddr())).Elem()
	if tratadores.IsNil() {
		return errors.New("tratadores do whatsmeow indisponíveis")
	}
	for _, tag := range []string{"call", "ack"} {
		anterior := tratadores.MapIndex(reflect.ValueOf(tag))
		if !anterior.IsValid() || anterior.IsNil() {
			continue
		}
		ehAck := tag == "ack"
		tratadores.SetMapIndex(reflect.ValueOf(tag), reflect.MakeFunc(campo.Type().Elem(), func(args []reflect.Value) []reflect.Value {
			if n, ok := args[1].Interface().(*waBinary.Node); ok && n != nil &&
				(!ehAck || n.AttrGetter().OptionalString("class") == "call") {
				func() {
					defer conterPanico("espiarNosDeChamada", nil)
					guardarNomesDaChamada(n)
					if ehAck {
						avisarRespostaModeracao(n)
					}
				}()
			}
			return anterior.Call(args)
		}))
	}
	return nil
}

// registrarNomesDaChamada liga a leitura dos nomes aos eventos de chamada do whatsmeow (registerCallClient).
func registrarNomesDaChamada(wa *whatsmeow.Client) {
	wa.AddEventHandler(func(evt interface{}) {
		defer conterPanico("registrarNomesDaChamada", nil)
		switch v := evt.(type) {
		case *events.UnknownCallEvent: // lista do grupo, sala de espera, mão levantada...
			guardarNomesDaChamada(v.Node)
		case *events.CallOffer:
			guardarNomesDaChamada(v.Data)
		case *events.CallOfferNotice:
			guardarNomesDaChamada(v.Data)
		case *events.CallAccept:
			guardarNomesDaChamada(v.Data)
		case *events.CallPreAccept:
			guardarNomesDaChamada(v.Data)
		}
	})
}

// nomeProprioDe: o nome que a pessoa definiu, pelo lid ou pelo telefone ("" = nenhum conhecido).
func nomeProprioDe(uuid string, ids ...types.JID) string {
	for _, j := range ids {
		if j.IsEmpty() {
			continue
		}
		if v, ok := nomesNaChamada.Load(j.ToNonAD().String()); ok {
			return v.(string)
		}
	}
	cli := clientFor(uuid)
	if cli == nil || cli.Store == nil || cli.Store.Contacts == nil {
		return ""
	}
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	for _, j := range ids {
		if j.IsEmpty() {
			continue
		}
		if c, err := cli.Store.Contacts.GetContact(ctx, j.ToNonAD()); err == nil && c.Found {
			for _, n := range []string{c.PushName, c.BusinessName} {
				if n = limparNome(n); n != "" {
					return n
				}
			}
		}
	}
	return ""
}

// ehConvidado: a pessoa entrou pelo navegador, sem conta do WhatsApp (não tem conversa nem dá para bloquear).
func ehConvidado(ids ...types.JID) bool {
	for _, j := range ids {
		if j.IsEmpty() {
			continue
		}
		if _, ok := convidados.Load(j.ToNonAD().String()); ok {
			return true
		}
	}
	return false
}

// anunciarDisponivel: o WhatsApp leva o seu nome de perfil no aviso de "disponível". Ao entrar por link, ele
// garante que o servidor tem o nome para mostrar a quem está na chamada (inclusive pelo navegador).
func anunciarDisponivel(uuid string) {
	cli := clientFor(uuid)
	if cli == nil || cli.Store == nil {
		return
	}
	if cli.Store.PushName == "" { // sem ele o aviso não leva nome: o servidor mostraria "Conta desconhecida"
		return
	}
	lg := logChamada()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := cli.SendPresence(ctx, types.PresenceAvailable); err != nil {
		lg.Error().Err(err).Msg("LiteZapp: aviso de disponível antes do link de chamada")
	}
}

// meusJids: o seu lid e o seu telefone, sem aparelho (para tirar você das listas).
func meusJids(uuid string) (lid, pn string) {
	if cli := clientFor(uuid); cli != nil && cli.Store != nil {
		lid = cli.Store.GetLID().ToNonAD().String()
		if cli.Store.ID != nil {
			pn = cli.Store.ID.ToNonAD().String()
		}
	}
	return
}

func ehEu(euLID, euPN, jid, pn string) bool {
	return (euLID != "" && (jid == euLID || pn == euLID)) || (euPN != "" && (jid == euPN || pn == euPN))
}
