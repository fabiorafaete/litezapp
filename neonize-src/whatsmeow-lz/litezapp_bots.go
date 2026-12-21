// Copyright (c) 2026 LiteZapp
// Safe bot profile parsing helpers for GetBotProfiles.

package whatsmeow

import (
	"fmt"

	"go.mau.fi/whatsmeow/types"
	waBinary "go.mau.fi/whatsmeow/binary"
)

func litezappBotListFromNode(botNode waBinary.Node) []types.BotListInfo {
	var list []types.BotListInfo
	seen := make(map[string]struct{})
	addBot := func(bot waBinary.Node) {
		ag := bot.AttrGetter()
		jid := ag.JID("jid")
		if jid.IsEmpty() {
			return
		}
		key := jid.String()
		if _, ok := seen[key]; ok {
			return
		}
		seen[key] = struct{}{}
		list = append(list, types.BotListInfo{
			PersonaID: ag.String("persona_id"),
			BotJID:    jid,
		})
	}
	for _, section := range botNode.GetChildrenByTag("section") {
		for _, bot := range section.GetChildrenByTag("bot") {
			addBot(bot)
		}
	}
	for _, bot := range botNode.GetChildrenByTag("bot") {
		addBot(bot)
	}
	return list
}

func litezappNodeText(parent waBinary.Node, tag string) string {
	child, ok := parent.GetOptionalChildByTag(tag)
	if !ok || child.Content == nil {
		return ""
	}
	b, ok := child.Content.([]byte)
	if !ok {
		return ""
	}
	return string(b)
}

func litezappBotProfileFromUser(user waBinary.Node) (types.BotProfileInfo, bool) {
	jid := user.AttrGetter().JID("jid")
	bot, ok := user.GetOptionalChildByTag("bot")
	if !ok {
		return types.BotProfileInfo{}, false
	}
	profile, ok := bot.GetOptionalChildByTag("profile")
	if !ok {
		return types.BotProfileInfo{}, false
	}
	_, isDefault := profile.GetOptionalChildByTag("default")
	personaID := profile.AttrGetter().String("persona_id")

	var commands []types.BotProfileCommand
	var commandDescription string
	if commandsNode, ok := profile.GetOptionalChildByTag("commands"); ok {
		commandDescription = litezappNodeText(commandsNode, "description")
		for _, commandNode := range commandsNode.GetChildrenByTag("command") {
			commands = append(commands, types.BotProfileCommand{
				Name:        litezappNodeText(commandNode, "name"),
				Description: litezappNodeText(commandNode, "description"),
			})
		}
	}

	var prompts []string
	if promptsNode, ok := profile.GetOptionalChildByTag("prompts"); ok {
		for _, promptNode := range promptsNode.GetChildrenByTag("prompt") {
			emoji := litezappNodeText(promptNode, "emoji")
			text := litezappNodeText(promptNode, "text")
			if emoji != "" || text != "" {
				prompts = append(prompts, fmt.Sprintf("%s %s", emoji, text))
			}
		}
	}

	return types.BotProfileInfo{
		JID:                 jid,
		Name:                litezappNodeText(profile, "name"),
		Attributes:          litezappNodeText(profile, "attributes"),
		Description:         litezappNodeText(profile, "description"),
		Category:            litezappNodeText(profile, "category"),
		IsDefault:           isDefault,
		Prompts:             prompts,
		PersonaID:           personaID,
		Commands:            commands,
		CommandsDescription: commandDescription,
	}, true
}
