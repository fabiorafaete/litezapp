## Names saved in the user's folder: files and settings. They were in Portuguese until 1.0.0-alpha; what an older
## version saved is renamed once, at the start, and its settings are understood when they are read.
import std/[os, strutils]
import winim/lean
from std/times import `<`

type Renamed = tuple[old, new: string]

const
  SESSION_FOLDER* = "session"
  SESSION_DB* = "session.db"
  SESSION_PAIRED* = "paired.flag"
  SOUNDS_FILE* = "sounds.cfg"
  CHAT_SETTINGS_FILE* = "chat_settings.cfg"
  SEEN_STATUSES_FILE* = "seen_statuses.json"
  RECENT_EMOJIS_FILE* = "recent_emojis.txt"
  TRANSCRIPTION_KEYS_FILE* = "transcription_keys.dat"
  VIDEO_PLAYER_FOLDER* = "video_player"
  CHAT_VAULT_FILE* = "chat_vault.dat"
  CHAT_VAULT_DELETED_FILE* = "chat_vault.deleted"   ## the file above could not be deleted yet, and no longer counts

  FILES: array[7, Renamed] = [
    ("sessao", SESSION_FOLDER), ("sons.cfg", SOUNDS_FILE), ("config_conversas.cfg", CHAT_SETTINGS_FILE),
    ("status_vistos.json", SEEN_STATUSES_FILE), ("emojis_recentes.txt", RECENT_EMOJIS_FILE),
    ("transcricao_ia.dat", TRANSCRIPTION_KEYS_FILE), ("player_video", VIDEO_PLAYER_FOLDER)]
  # The journals of SQLite go before the database: if the program stops in between, the next start finishes, and what
  # was only in them is not lost.
  SESSION_FILES: array[4, Renamed] = [
    ("sessao.db-wal", SESSION_DB & "-wal"), ("sessao.db-shm", SESSION_DB & "-shm"), ("sessao.db", SESSION_DB),
    ("sessao_pareada.flag", SESSION_PAIRED)]

  GENERAL_KEYS: array[14, Renamed] = [
    ("idioma", "language"), ("idioma_escolhido", "language_chosen"), ("minimizar_bandeja_ao_fechar", "close_to_tray"),
    ("confirmar_antes_sair", "confirm_exit"), ("tema", "theme"), ("verificar_atualizacoes_auto", "auto_check_updates"),
    ("mostrar_notificacao_mensagem", "message_notifications"), ("baixar_midias_auto", "auto_download_all"),
    ("video_na_conversa", "video_in_chat"), ("dispositivo_saida_id", "output_device_id"),
    ("dispositivo_entrada_id", "input_device_id"), ("velocidade_audio", "voice_speed"),
    ("velocidade_midia", "media_speed"), ("atalho_mostrar", "show_shortcut")]
  CHAT_KEYS: array[12, Renamed] = [
    ("transcricao.modo", "transcription.mode"), ("transcricao.idioma", "transcription.language"),
    ("transcricao.qualidade", "transcription.quality"), ("transcricao.motor", "transcription.engine"),
    ("transcricao.auto", "transcription.auto"), ("transcricao.auto.conversas", "transcription.auto.chats"),   # i18n-ok: name saved by an older version
    ("notif.mensagens.sons", "notifications.messages.sounds"),   # i18n-ok: name saved by an older version
    ("notif.mensagens.alertas", "notifications.messages.alerts"),   # i18n-ok: name saved by an older version
    ("notif.mensagens.previas", "notifications.messages.previews"),   # i18n-ok: name saved by an older version
    ("notif.grupos.sons", "notifications.groups.sounds"), ("notif.grupos.alertas", "notifications.groups.alerts"),   # i18n-ok: name saved by an older version
    ("notif.grupos.previas", "notifications.groups.previews")]   # i18n-ok: name saved by an older version
  SOUND_KEYS: array[25, Renamed] = [
    ("volume_ligacao", "call_volume"), ("mensagem", "message"), ("grupo", "group"), ("fora_da_janela", "away"),   # i18n-ok: name saved by an older version
    ("ligacao", "call"), ("enviada", "sent"), ("gravacao_inicio", "recording_start"), ("gravacao_envio", "recording_sent"),
    ("nova_conversa", "message_in_chat"), ("chamando", "ringback"), ("chamada_fim", "call_end"),
    ("carregando", "loading"), ("conversas_prontas", "chats_ready"), ("proximo_audio", "next_voice"),   # i18n-ok: name saved by an older version
    ("fim_audios", "last_voice"), ("mudo", "mute"), ("desmudo", "unmute"), ("ligacao_conectou", "call_connected"),
    ("sem_resposta", "no_answer"), ("rede_fraca", "weak_network"), ("entrou_chamada", "call_joined"),
    ("saiu_chamada", "call_left"), ("ligacao_grupo", "group_call"), ("cancelar_gravacao", "recording_cancel"),
    ("parar_gravacao", "recording_stop")]
  SOUND_ENABLED: Renamed = (".ativo", ".enabled")
  VALUES: array[4, tuple[key: string, names: seq[Renamed]]] = [
    ("theme", @[("claro", "light"), ("escuro", "dark"), ("sistema", "system")]),
    ("transcription.mode", @[("nunca", "never"), ("manualmente", "manual")]),
    ("transcription.quality", @[("nenhuma", "none"), ("media", "medium"), ("alta", "high")]),
    ("transcription.auto", @[("nao", "off"), ("todas", "all")])]   # i18n-ok: name saved by an older version

proc englishName(names: openArray[Renamed], name: string): string =
  for n in names:
    if n.old == name: return n.new
  name

iterator settings(text: string, keys: openArray[Renamed]): tuple[key, value: string] =
  for line in text.splitLines():
    let l = line.strip()
    let at = l.find('=')
    if at <= 0 or l[0] == '#': continue
    let key = englishName(keys, l[0 ..< at].strip().toLowerAscii())
    var value = l[at + 1 .. ^1].strip()
    for v in VALUES:
      if v.key == key: value = englishName(v.names, value.toLowerAscii())
    yield (key, value)

iterator generalSettings*(text: string): tuple[key, value: string] =
  ## Each "key=value" of config.cfg, whatever the version that saved it.
  for s in settings(text, GENERAL_KEYS): yield s

iterator chatSettings*(text: string): tuple[key, value: string] =
  for s in settings(text, CHAT_KEYS): yield s

iterator soundSettings*(text: string): tuple[key, value: string] =
  for s in settings(text, []):
    if s.key.endsWith(SOUND_ENABLED.old):
      yield (englishName(SOUND_KEYS, s.key[0 ..< s.key.len - SOUND_ENABLED.old.len]) & SOUND_ENABLED.new, s.value)
    else: yield (englishName(SOUND_KEYS, s.key), s.value)

proc pathExists(path: string): bool = fileExists(path) or dirExists(path)

proc savedPath*(folder, name: string): string =
  ## Where `name` is. The old name goes on being used if Windows did not let it be changed.
  result = folder / name
  if pathExists(result): return
  for list in [@FILES, @SESSION_FILES]:
    for n in list:
      if n.new == name and pathExists(folder / n.old): return folder / n.old

proc renamePath*(old, new: string): bool =
  ## All or nothing. moveDir and moveFile of Nim copy and delete when Windows refuses, which can leave a folder in half.
  MoveFileExW(newWideCString(old), newWideCString(new), 0) != 0

proc renameIn(folder: string, names: openArray[Renamed]): bool =
  ## Stops at the first one that fails: a database must not go without its journals.
  for n in names:
    if not pathExists(folder / n.old) or pathExists(folder / n.new): continue
    if not renamePath(folder / n.old, folder / n.new): return false
  true

proc newerOldSession(folder: string): bool =
  ## Both folders exist: an older version was used after the change, and did not know the new name. True = the person
  ## signed in there later, so that is the session that counts.
  let (old, new) = (folder / "sessao", folder / SESSION_FOLDER)   # i18n-ok: name saved by an older version
  if not dirExists(old) or not dirExists(new) or not fileExists(old / "sessao_pareada.flag"): return false   # i18n-ok: name saved by an older version
  if not fileExists(new / SESSION_PAIRED): return true
  try: getLastModificationTime(old / "sessao_pareada.flag") > getLastModificationTime(new / SESSION_PAIRED)   # i18n-ok: name saved by an older version
  except CatchableError: false

proc renameSavedFiles*(folder: string): bool =
  ## At the start, with no other copy using `folder`. False = something kept the old name; see savedPath.
  result = true
  if newerOldSession(folder):
    var copy = 1
    while dirExists(folder / SESSION_FOLDER & ".replaced" & $copy): inc copy
    result = renamePath(folder / SESSION_FOLDER, folder / SESSION_FOLDER & ".replaced" & $copy)   # kept, not deleted
  for n in FILES:
    if not renameIn(folder, [n]): result = false
  let session = savedPath(folder, SESSION_FOLDER)
  if dirExists(session) and not renameIn(session, SESSION_FILES):
    result = false
    # The journals go back to the side of the database that could not be renamed.
    if fileExists(session / "sessao.db"):
      for ext in ["-wal", "-shm"]:
        discard renamePath(session / SESSION_DB & ext, session / "sessao.db" & ext)
