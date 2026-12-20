## Types and limits shared by mentions, names and message reading.

const
  LIMITE_NOMES_VISIVEIS* = 4
  MAX_MENTION_ALL* = 256
  JID_MENTION_ALL* = "@todos"

type
  ParticipanteGrupo* = object
    jid*: string            ## JID normalizado (ex.: 5511999999999@c.us ou ...@lid)
    numero*: string         ## dígitos do telefone ou usuário do JID (sem @)
    nome*: string           ## nome salvo na agenda (prioridade 1)
    pushname*: string       ## nome público / perfil no WhatsApp (prioridade 2)
    nomeExibicao*: string   ## melhor nome resolvido: salvo > perfil > número
    ehAdmin*: bool          ## true se admin ou superadmin no grupo

  RegistroContato* = object
    nomeSalvo*: string
    nomePerfil*: string
    numero*: string

  MencaoAtiva* = object
    jid*: string            ## JID do participante ou JID_MENTION_ALL
    numero*: string         ## token numérico sem '@' usado no envio (@numero)
    rotulo*: string         ## texto literal inserido no editor (ex.: "@João Silva")

  InfoCitacao* = object
    autorJid*: string
    autorNome*: string
    previa*: string
    tipo*: string
    autorEu*: bool

const
  ## Dicionário i18n centralizado para menção global no grupo (`@todos` / `@everyone`).
  DicionarioTodos*: array[3, tuple[idioma, palavra: string]] = [
    ("pt-BR", "todos"),
    ("en", "everyone"),
    ("es", "todos")
  ]
