## Regras da janela "Dados da conversa" (sem Win32, testáveis): abas, em que aba cada mensagem entra,
## o texto de cada linha (lido pelo leitor de tela) e as linhas da aba Geral a partir do JSON do servidor.
## A janela fica em ui/dadosconversa.nim; o servidor em updater/patchdados.nim.
import std/[json, strutils, times, tables, algorithm]
import dados, linkregras, msgstatus

type
  AbaDados* = enum
    adGeral, adMidia, adAudios, adDocumentos, adLinks, adFavoritas, adParticipantes

  ItemDados* = object
    linha*: string          ## o que o leitor de tela lê
    msgId*: string          ## mensagem de origem ("" = linha da aba Geral ou participante)
    arquivo*: string        ## arquivo já baixado neste computador ("" = não baixado)
    url*: string            ## aba Links
    copiar*: string         ## texto copiado pelo botão Copiar (aba Geral e Participantes)
    participante*: string   ## aba Participantes: id do participante
    admin*, dono*, eu*: bool

const
  NOMES_ABAS: array[AbaDados, string] = ["Geral", "Mídia", "Áudios", "Documentos", "Links", "Favoritas",
                                         "Participantes"]
  MESES = ["janeiro", "fevereiro", "março", "abril", "maio", "junho", "julho", "agosto", "setembro",
           "outubro", "novembro", "dezembro"]

proc nomeAba*(a: AbaDados): string = NOMES_ABAS[a]

proc abasDe*(grupo: bool): seq[AbaDados] =
  ## Participantes só existe em grupo.
  for a in AbaDados:
    if a != adParticipantes or grupo: result.add a

proc dataExtenso*(t: int64, comHora = true): string =
  ## 1731422400 -> "12 de novembro de 2024, 14:30" (hora local).
  if t <= 0: return ""
  let d = fromUnix(t).local
  result = $d.monthday & " de " & MESES[ord(d.month) - 1] & " de " & $d.year
  if comHora: result.add ", " & d.format("HH:mm")

proc abaDaMensagem*(m: MsgInfo): AbaDados =
  ## Mídia, Áudios ou Documentos; adGeral = não entra em nenhuma dessas (links são vistos à parte).
  let tipo = m.tipo.toLowerAscii()
  case tipo
  of "image", "video", "ptv", "album": adMidia
  of "ptt", "audio": adAudios
  of "document": (if m.ehAudio: adAudios else: adDocumentos)
  else: adGeral

proc autorDe*(m: MsgInfo): string =
  if m.euMesmo: "Você" elif m.remetente.len > 0: m.remetente else: "Contato"

proc limparLinha(s: string): string =
  result = s.replace("\r\n", " ").replace('\n', ' ').replace('\r', ' ').strip()
  if result.len > 200: result = result[0 ..< 200] & "..."

proc linhaMsg*(m: MsgInfo, baixado = false): string =
  ## "Imagem: praia, de Fulano, 12 de novembro de 2024, 14:30, baixada".
  var desc = limparLinha(m.texto)
  if desc.len == 0: desc = "Mensagem"
  if m.tipo in ["ptt", "audio"] and m.duracao > 0 and textoDuracao(m.duracao) notin desc:
    desc.add " (" & textoDuracao(m.duracao) & ")"
  result = desc & ", de " & autorDe(m)
  let quando = dataExtenso(m.t)
  if quando.len > 0: result.add ", " & quando
  if baixado: result.add ", baixada"

proc linhaLink*(url: string, m: MsgInfo): string =
  url & ", de " & autorDe(m) & (if m.t > 0: ", " & dataExtenso(m.t) else: "")

proc itensDasMensagens*(msgs: seq[tuple[m: MsgInfo, arquivo: string]]):
    array[adMidia .. adLinks, seq[ItemDados]] =
  ## Mídia, Áudios, Documentos e Links, da mais nova para a mais antiga.
  var ordem = msgs
  ordem.sort(proc (a, b: tuple[m: MsgInfo, arquivo: string]): int = cmp(b.m.t, a.m.t))
  for (m, arquivo) in ordem:
    if m.id.len == 0 or m.tipo == "revoked": continue
    let aba = abaDaMensagem(m)
    if aba in {adMidia, adAudios, adDocumentos}:
      result[aba].add ItemDados(linha: linhaMsg(m, arquivo.len > 0), msgId: m.id, arquivo: arquivo,
                                copiar: limparLinha(m.texto))
    if aba != adAudios:
      for l in extrairLinks(m.texto):
        result[adLinks].add ItemDados(linha: linhaLink(l.url, m), msgId: m.id, url: l.url, copiar: l.url)

proc itensFavoritas*(j: JsonNode, locais: Table[string, MsgInfo], grupo: bool,
                     nomes: Table[string, string] = initTable[string, string]()): seq[ItemDados] =
  ## Favoritas vêm do servidor (ids); o texto vem do banco local quando a mensagem já está aqui.
  if j.isNil or j.kind != JArray: return
  for f in j:
    let id = f{"id"}.getStr
    if id.len == 0: continue
    if locais.hasKey(id):
      result.add ItemDados(linha: linhaMsg(locais[id]), msgId: id, copiar: limparLinha(locais[id].texto))
    else:
      var m = MsgInfo(id: id, t: f{"t"}.getBiggestInt(0), euMesmo: f{"eu"}.getBool, tipo: f{"tipo"}.getStr)
      let autor = f{"autor"}.getStr
      m.remetente = nomes.getOrDefault(autor, "")
      let texto = f{"texto"}.getStr.strip()
      let rotulo = case m.tipo
        of "image": "Imagem"
        of "video": "Vídeo"
        of "ptt": "Mensagem de voz"
        of "audio": "Áudio"
        of "document": "Documento"
        of "sticker": "Figurinha"
        else: ""
      m.texto = if rotulo.len > 0 and texto.len > 0: rotulo & ": " & texto
                elif texto.len > 0: texto
                elif rotulo.len > 0: rotulo
                else: "Mensagem favorita"
      result.add ItemDados(linha: linhaMsg(m), msgId: id, copiar: texto)
  discard grupo

proc textoSilencio(ate: int64): string =
  if ate == 0: return "Notificações ativadas"
  if ate < 0: return "Silenciada para sempre"
  let agora = getTime().toUnix
  if ate <= agora: "Notificações ativadas" else: "Silenciada até " & dataExtenso(ate)

proc textoTemporarias(seg: int): string =
  case seg
  of 0: "Mensagens temporárias desativadas"
  of 86400: "Mensagens temporárias: 24 horas"
  of 604800: "Mensagens temporárias: 7 dias"
  of 7776000: "Mensagens temporárias: 90 dias"
  else:
    if seg mod 86400 == 0: "Mensagens temporárias: " & $(seg div 86400) & " dias"
    else: "Mensagens temporárias: " & $(seg div 3600) & " horas"

proc qtd(n: int, um, varios: string): string = (if n == 1: "1 " & um else: $n & " " & varios)

proc linhaGeral(texto: string, copiar = ""): ItemDados =
  ItemDados(linha: texto, copiar: if copiar.len > 0: copiar else: texto)

proc itensGerais*(j: JsonNode, nome, telefone: string, grupo: bool,
                  contagem: array[adMidia .. adLinks, int], favoritas: int): seq[ItemDados] =
  ## Aba Geral. `j` é o JSON de EV_CONVERSA_DADOS; nil ou ok=false mostra só o que se sabe aqui.
  result.add linhaGeral("Nome: " & (if nome.len > 0: nome else: "Sem nome"), nome)
  let temServidor = not j.isNil and j.kind == JObject and j{"ok"}.getBool
  if grupo:
    result.add linhaGeral("Grupo")
    if temServidor:
      let g = j{"grupo"}
      let desc = g{"descricao"}.getStr.strip()
      result.add linhaGeral(if desc.len > 0: "Descrição: " & desc.replace("\n", " ") else: "Sem descrição", desc)
      let tam = g{"tamanho"}.getInt(0)
      if tam > 0: result.add linhaGeral(qtd(tam, "participante", "participantes"))
      let criado = g{"criadoEm"}.getBiggestInt(0)
      let criador = g{"criadorNome"}.getStr
      if criado > 0 or criador.len > 0:
        result.add linhaGeral("Criado" & (if criador.len > 0: " por " & criador else: "") &
                              (if criado > 0: " em " & dataExtenso(criado, false) else: ""))
      let com = g{"comunidade"}.getStr
      if com.len > 0: result.add linhaGeral("Faz parte da comunidade " & com, com)
      result.add linhaGeral(if g{"euAdmin"}.getBool: "Você é admin deste grupo" else: "Você não é admin deste grupo")
      if g{"soAdminsEnviam"}.getBool: result.add linhaGeral("Só admins podem enviar mensagens")
      if g{"soAdminsEditam"}.getBool: result.add linhaGeral("Só admins podem editar os dados do grupo")
      let link = g{"link"}.getStr
      if link.len > 0: result.add linhaGeral("Link de convite: " & link, link)
  else:
    result.add linhaGeral("Contato")
    var fone = telefone
    if temServidor:
      let c = j{"contato"}
      if c{"telefone"}.getStr.len > 0: fone = c{"telefone"}.getStr
      let perfil = c{"perfil"}.getStr
      if perfil.len > 0 and perfil != nome: result.add linhaGeral("Nome no perfil: " & perfil, perfil)
    if fone.len > 0: result.add linhaGeral("Telefone: " & fone, fone)
    if temServidor:
      let c = j{"contato"}
      let usuario = c{"usuario"}.getStr
      if usuario.len > 0: result.add linhaGeral("Nome de usuário: " & usuario, usuario)
      let recado = c{"recado"}.getStr.strip()
      if recado.len > 0: result.add linhaGeral("Recado: " & recado, recado)
      if c{"comercial"}.getBool:
        let ver = c{"verificado"}.getStr
        result.add linhaGeral("Conta comercial" & (if ver.len > 0: ", verificada como " & ver else: ""))
        let dc = c{"dadosComerciais"}
        if not dc.isNil:
          let d = dc{"descricao"}.getStr.strip()
          if d.len > 0: result.add linhaGeral("Descrição da empresa: " & d.replace("\n", " "), d)
          let em = dc{"email"}.getStr
          if em.len > 0: result.add linhaGeral("E-mail: " & em, em)
          let en = dc{"endereco"}.getStr
          if en.len > 0: result.add linhaGeral("Endereço: " & en, en)
          for s in dc{"sites"}.getElems:
            if s.getStr.len > 0: result.add linhaGeral("Site: " & s.getStr, s.getStr)
      if c{"bloqueado"}.getBool: result.add linhaGeral("Contato bloqueado")
      var comum: seq[string]
      for g in c{"gruposEmComum"}.getElems:
        if g.getStr.len > 0: comum.add g.getStr
      if comum.len > 0:
        result.add linhaGeral(qtd(comum.len, "grupo em comum", "grupos em comum") & ": " & comum.join(", "),
                              comum.join(", "))
  if temServidor and not j{"conversa"}.isNil:
    let cv = j{"conversa"}
    result.add linhaGeral(textoSilencio(cv{"silenciadoAte"}.getBiggestInt(0)))
    if cv{"fixada"}.getBool: result.add linhaGeral("Conversa fixada")
    if cv{"arquivada"}.getBool: result.add linhaGeral("Conversa arquivada")
    if cv{"trancada"}.getBool: result.add linhaGeral("Conversa trancada")
    result.add linhaGeral(textoTemporarias(cv{"temporarias"}.getInt(0)))
  result.add linhaGeral(qtd(contagem[adMidia], "foto ou vídeo", "fotos e vídeos") & ", " &
                        qtd(contagem[adAudios], "áudio", "áudios") & ", " &
                        qtd(contagem[adDocumentos], "documento", "documentos") & ", " &
                        qtd(contagem[adLinks], "link", "links") & " salvos neste computador")
  if temServidor: result.add linhaGeral(qtd(favoritas, "mensagem favorita", "mensagens favoritas"))
  elif not j.isNil and j{"codigo"}.getStr == "offline":
    result.add linhaGeral("Sem conexão: recado, descrição e favoritas aparecem quando o WhatsApp conectar.")
  elif not j.isNil:
    result.add linhaGeral("Não foi possível carregar os dados do WhatsApp agora.")
  else:
    result.add linhaGeral("Carregando os dados do WhatsApp...")
  result.add linhaGeral("Criptografia de ponta a ponta: as mensagens ficam só entre vocês")

proc itensParticipantes*(j: JsonNode): seq[ItemDados] =
  ## Admins primeiro (como no WhatsApp), depois em ordem de nome; "Você" no topo.
  if j.isNil or j.kind != JObject: return
  var lista: seq[ItemDados]
  for p in j{"grupo", "participantes"}.getElems:
    let id = p{"id"}.getStr
    if id.len == 0: continue
    let eu = p{"eu"}.getBool
    let numero = p{"numero"}.getStr
    var nome = if eu: "Você" else: p{"nome"}.getStr
    if nome.len == 0: nome = numero
    var linha = nome
    if not eu and numero.len > 0 and numero != nome: linha.add ", " & numero
    if p{"dono"}.getBool: linha.add ", criador do grupo"
    elif p{"admin"}.getBool: linha.add ", admin"
    lista.add ItemDados(linha: linha, participante: id, admin: p{"admin"}.getBool, dono: p{"dono"}.getBool,
                        eu: eu, copiar: if numero.len > 0: numero else: nome)
  lista.sort(proc (a, b: ItemDados): int =
    result = cmp(ord(b.eu), ord(a.eu))
    if result == 0: result = cmp(ord(b.admin), ord(a.admin))
    if result == 0: result = cmpIgnoreCase(a.linha, b.linha))
  lista

proc textoVazio*(a: AbaDados): string =
  case a
  of adMidia: "Nenhuma foto ou vídeo salvo neste computador."
  of adAudios: "Nenhum áudio salvo neste computador."
  of adDocumentos: "Nenhum documento salvo neste computador."
  of adLinks: "Nenhum link nas mensagens salvas neste computador."
  of adFavoritas: "Nenhuma mensagem favorita."
  of adParticipantes: "Participantes ainda não carregados."
  of adGeral: ""
