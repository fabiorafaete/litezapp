# AGENTS.md

Mandatory rules for any change made to this repository by an AI agent.

## 1. Git: sync before you push

- Before any `push`, bring the branch up to date with `main`:
  ```
  git fetch origin
  git merge origin/main
  ```
  (or `git rebase origin/main` if the branch is local only and was never published)
- Resolve **every** conflict before pushing. Never use `git push --force` to push over conflicts.
- Never discard the user's changes without confirming first (always start with `git status`).
- In the final summary of the task, state explicitly:
  - whether there was a merge or rebase with `main`,
  - which files had conflicts,
  - how each conflict was resolved.
- Never use `--no-verify` or `--no-gpg-sign`, and never skip hooks, unless the user explicitly asks.

## 2. Accessibility is mandatory

This is an **accessible** client (NVDA, JAWS and other screen readers). Every new screen, component, control, text or output must:

- Have a clear name, label or description (never a control the screen reader cannot identify).
- Have a logical focus (tab) order and full keyboard navigation. Nothing may work with the mouse only.
- A field with several lines never wraps by the width of the window: create it with `ES_AUTOHSCROLL`, so each arrow reads a
  whole line of the original text. Fill it with `comQuebras(text)`: Windows only breaks the line on CR LF.
- Never rely only on color or visual position to convey information (a "message in red" also needs a text or state the screen reader can read).
- Announce relevant state changes (new message, sending status, error) by calling `falar()` from `core/accessibility.nim`. Do not create a parallel speech mechanism.
- Be checked, mentally or for real, with a screen reader in mind before the task is considered done: "could a blind person use this with only keyboard and audio?"

Any PR or commit that adds UI without this care is considered incomplete.

## 3. Translation is mandatory

The LiteZapp interface is in Portuguese, English and Spanish. Every new or changed text must ship in all three:

- Use `t("português", "english", "español")` from `core/i18n.nim` for everything the user sees or hears: labels, buttons, menus, `falar()` messages, warnings, errors, window titles, sound names in Settings and the shortcut list (`core/shortcut_help.nim`).
- Never leave text in a single language in a new screen or announcement.
- When you change an existing text, change the three versions together.
- Log-only text (`escreverLog`, `logInfo`, `registrarEvento`) does not need translation.

### Notes for the user

- A change that the user notices goes into `docs/changelog/unreleased.md`, `.en.md` and `.es.md`, in the same commit.
- Say what the person can do now, not how the code does it. The three files must have the same topics and items.
- Do not list a correction of something that was never published. See `docs/updates.md`.
- The manual is `docs/manual.md`, `.en.md` and `.es.md`. When a feature, a limit or the name of a button that it mentions
  changes, change the three in the same commit. `##` is a section and `###` is a topic. Do not use tables.

## 4. Code language: English, migrated gradually

- Write new code in English: file names, identifiers, comments, tests, documentation and commit messages.
- Existing Portuguese code is renamed only when its area is being refactored or fixed. Do not mass-rename untouched areas: it conflicts with everyone else's work.
- Keep renames in commits separate from behavior changes, so both are easy to review.
- Inside an old file you are only patching, call the existing Portuguese names as they are.
- Never rename persisted or external names: database tables and columns, keys and file names in the user's data folder, window class names, DLL exports and WhatsApp protocol fields. It breaks existing installations.
- If a file or a key in the user's data folder must change its name, `core/saved_names.nim` is the only place for it: it converts what an older version saved. Add the old name there, with a test.
- Each WhatsApp account is another copy of the program with its own data folder (`core/accounts.nim`). Read the folder with `dirDados()`, and never share a file, mutex or window class between accounts.

## 5. One responsibility per module

- `src/core` holds rules, data and the WhatsApp connection. It must not import from `src/ui`.
- `src/ui` holds windows, dialogs and keyboard handling. `src/utils` holds generic helpers.
- `src/updater/app_update` holds the app version and self-update. `tests` holds the tests.
- Prefer a real module (`.nim` with explicit imports and exports) to a new `.inc` file. `.inc` files share every variable of the including module.
- In `src/core`, the prefix tells the area: `pb_` protobuf, `db_` local database, `neonize_` DLL bridge, `call_` calls,
  `video_` link videos, `wpp_` connection. `protobuf_mini`, `database`, `neonize_ffi`, `calls`, `player_rules` and
  `mentions` only gather their modules. Add code to the module of the subject, not to them.
- In `src/ui`, the chat screen is split by subject. `*_state` and `chat_windows` hold shared data and import no screen.
  Lower modules never import higher ones: `chatview` and `main_window` sit at the top and fill the hooks.
- Keep state in the module that owns it. Expose procs instead of exporting variables when possible.
- Put decisions that do not need a window in a rules module, with tests.
- Split long procs by responsibility when you work on them.
- Do not add a new abstraction, dependency or pattern when the repository already has a way to do the same thing.

### Log

- `escreverLog` and `registrarExcecao` are for errors, `logInfo` for what is not an error. The file comes from the module.
- Phone numbers, ids, links and paths are hidden by `utils/log_privacy.nim`. Names of people, chats and files and the
  text of messages are not: never log them. See `docs/logs.md`.

## 6. Build and test

```
python tools/get_dlls.py
nim c src/main.nim
python tools/run_tests.py
python tools/check_translations.py
```

- Use `nim c -d:release src/main.nim` for every copy that someone will install or use. The plain build is for development.
- While you are editing, run `nim check --hints:off src/main.nim` first: it finds the compile errors without generating the
  program. It does not replace the build at the end.
- `get_dlls.py` puts the DLLs of this code in `bin/`. Never commit a DLL. See `docs/dlls.md`.
- Before you finish, build, run `check_translations.py` and run the tests of what you changed:
  `python tools/run_tests.py chat_list polls` runs the tests whose name contains one of the words.
- Pick also the tests of the modules that use what you changed. Say in the summary which ones you ran.
- Run the whole suite only when the change reaches many areas (build, dependencies, a module used everywhere), before a
  release, or when the user asks.
- Report failures as they are.
- `check_translations.py` lists texts that exist in one language only. Mark a literal that is not shown to the user with
  `# i18n-ok: reason`.
- Show dates with `shortDate()` and `dayAndMonth()` from `core/i18n.nim`.
- `neonize-src/` holds modified copies of Neonize, meowcaller and whatsmeow. Read `neonize-src/meowcaller/README_LITEZAPP_DLL.md` before changing it.

## 7. Commit messages

- Write them in English. Be objective: say what changes for the person or for the code, without filler.
- Title: one short sentence with the area and the concrete change, starting with a verb in the present. No `feat:`, `fix:` or
  similar prefix. Good: `Speeds up the release build on Windows`. Bad: `General fixes`, `Update files`.
- Body: one or two short paragraphs with the reason and the resulting behavior, and limits that matter. Do not repeat the
  title, list files or report routine tests.
- One commit per subject. The fix, its tests and the cleanup it brought go together. Independent subjects go apart.
- Never rewrite a commit that was already pushed. Local ones of the same subject can be joined.
- End with `Co-Authored-By` of the tool that helped.
- Add `Requested-by: <name>` only in a cloud session, when the author of the commit is the tool and not the person who asked.

```
Speeds up the release build on Windows

GCC linked the 83 parts of the program one by one, because it looks for a program called make and MinGW calls it
mingw32-make. Now they run at the same time, and the executable is the same.

Co-Authored-By: <tool> <email>
```

## 8. Writing and maintaining this file

- This file is in English, with short sentences and direct topics.
- Keep the same tone when updating it: direct and easy to scan.
