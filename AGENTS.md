# AGENTS.md

Regras obrigatórias para qualquer alteração feita neste repositório por um agente de IA.

## 1. Git: sincronizar antes de enviar

- Antes de qualquer `push`, atualize a branch com a `main`:
  ```
  git fetch origin
  git merge origin/main
  ```
  (ou `git rebase origin/main`, se a branch for só local e ainda não publicada)
- Resolva **todos** os conflitos antes de enviar. Nunca use `git push --force` para "empurrar por cima" de conflitos.
- Nunca descarte mudanças do usuário sem confirmar antes (`git status` primeiro, sempre).
- No resumo final da tarefa, diga explicitamente:
  - se houve merge/rebase com a `main`,
  - quais arquivos tiveram conflito,
  - como cada conflito foi resolvido.
- Nunca use `--no-verify`, `--no-gpg-sign` ou pule hooks sem o usuário pedir explicitamente.

## 2. Acessibilidade é obrigatória

Este é um cliente **acessível** (NVDA/JAWS/leitores de tela). Toda tela, componente, controle, texto ou saída nova deve:

- Ter nome/rótulo/descrição claros (nunca um controle "mudo" para o leitor de tela).
- Ter ordem de foco (tab order) lógica e navegação por teclado completa — nada que só funcione com mouse.
- Nunca depender só de cor ou posição visual para passar informação (ex.: "mensagem em vermelho" também precisa de um texto/estado lido pelo leitor de tela).
- Anunciar mudanças de estado relevantes (nova mensagem, status de envio, erro) chamando `falar()` de `core/acessibilidade.nim` (já usada em `ui/chatview.nim`, `ui/convmenu.nim`, `ui/msgmenu.nim` etc.) — não criar um novo mecanismo de fala paralelo.
- Ser testado mentalmente (ou de fato) com leitor de tela em mente antes de considerar a tarefa concluída: "um usuário cego conseguiria usar isso só com teclado e áudio?"

Qualquer PR/commit que adicione UI sem esse cuidado é considerado incompleto.

## 3. Tradução é obrigatória

O LiteZapp é em português, inglês e espanhol. Todo texto novo, ou alterado, precisa sair nos três:

- Use `t("português", "english", "español")` de `core/i18n.nim` em tudo que o usuário vê ou ouve: rótulos, botões, menus, mensagens do `falar()`, avisos, erros, títulos de janela, nomes de sons nas Configurações e a lista de atalhos (`ui/atalhos.nim`).
- Nunca deixe texto fixo só em português numa tela ou fala nova.
- Ao mudar um texto que já existe, mude as três versões juntas.
- Texto só de log (`escreverLog`, `registrarEvento`) não precisa de tradução.

## 4. Seguir o padrão existente do projeto

Antes de criar algo novo, olhe como já é feito aqui:

- **Estrutura**: `src/` = código do app; `src/updater/atualizadorapp/` = versão e atualização; `tests/` = testes; conexão com o WhatsApp via Neonize.
- **Nomenclatura**: nomes de arquivos, funções e variáveis em português, no mesmo estilo dos arquivos vizinhos (ex.: `wpp_*.inc` para protocolo WhatsApp, `acessibilidade.nim` para a camada de acessibilidade).
- **Nim**: siga o estilo de indentação, convenções de nome (camelCase para procs/vars, conforme já usado) e a forma como módulos são importados/incluídos (`.inc` vs `.nim`) já presente no arquivo mais próximo do que você está editando.
- Não invente abstração nova, dependência nova ou padrão novo se já existe um jeito estabelecido de fazer a mesma coisa no repositório.

## 5. Como escrever/manter este arquivo

- Este arquivo é em português, com frases curtas e tópicos diretos.
- Ao atualizar, mantenha o mesmo tom: direto, sem rodeios, fácil de escanear.
