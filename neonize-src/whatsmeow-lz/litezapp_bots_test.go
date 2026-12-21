package whatsmeow

import (
	"testing"

	waBinary "go.mau.fi/whatsmeow/binary"
	"go.mau.fi/whatsmeow/types"
)

func TestLitezappBotProfileFromUserMissingOptionalTags(t *testing.T) {
	user := waBinary.Node{
		Tag:   "user",
		Attrs: waBinary.Attrs{"jid": types.MuseJID},
		Content: []waBinary.Node{
			{
				Tag: "bot",
				Content: []waBinary.Node{
					{
						Tag:   "profile",
						Attrs: waBinary.Attrs{"persona_id": "1807055946647697$1"},
						Content: []waBinary.Node{
							{Tag: "name", Content: []byte("Muse")},
						},
					},
				},
			},
		},
	}
	info, ok := litezappBotProfileFromUser(user)
	if !ok {
		t.Fatal("expected profile to parse")
	}
	if info.JID != types.MuseJID || info.Name != "Muse" || info.PersonaID != "1807055946647697$1" {
		t.Fatalf("unexpected profile: %+v", info)
	}
}
