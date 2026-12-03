# litezapp

Cliente desktop nativo, leve e acessível para WhatsApp desenvolvido em Nim (Win32 API).

## Estrutura

- `main.nim` / `config.nims` — ponto de entrada e configuração de build do app Nim.
- `core/` — lógica de sessão, banco, criptografia, protocolo WhatsApp (wpp_*.inc).
- `ui/` — telas e componentes (chat, QR code, menus, chamadas).
- `updater/` — atualização automática e patches.
- `utils/` — áudio (`audio.nim`, `opusdec.nim`) e código-fonte vendorizado da libopus (`utils/opus/`).
- `sounds/` — efeitos sonoros usados pelo app.
- `wppconnect-server/` — servidor Node (TypeScript) que faz a ponte com o WhatsApp Web.

Arquivos binários (`node/`, `*.exe`, `*.dll`, `*.a`, `node_modules/`) **não são versionados** — veja como obtê-los abaixo.

## Pré-requisitos

1. **Nim** (compilador) — https://nim-lang.org/install.html
   - No Windows, inclui o MinGW necessário para compilar os módulos em C (`audio.nim`, `opusdec.nim`).
2. **winim** — binding Win32 usado pelo `main.nim`:
   ```
   nimble install winim
   ```
3. **Node.js** (LTS) — https://nodejs.org/ — necessário para o `wppconnect-server`.
   - Se preferir, baixe o Node portátil e extraia em `./node/` (essa pasta está no `.gitignore` e é só para uso local).

### Bibliotecas externas necessárias (não incluídas no repo)

- `utils/libopus.a` — biblioteca estática compilada da libopus. Compile a partir de `utils/opus/` (ver `utils/opus/README`) ou baixe um build pré-compilado para Windows/MinGW e coloque em `utils/`.
- `sqlcipher.dll`, `libcrypto-1_1-x64.dll`, `libssl-1_1-x64.dll` — dependências do SQLCipher (banco de dados criptografado). Baixe os binários do SQLCipher para Windows e coloque na raiz do projeto, junto do `.exe` gerado.
- `lib/nvdaControllerClient32.dll` e `lib/nvdaControllerClient64.dll` — cliente do NVDA (leitor de tela) usado por `acessibilidade.nim`. Baixe do pacote oficial do NVDA Controller Client e coloque em `lib/`.

## Build (app desktop)

Na raiz do projeto:

```
nim c main.nim
```

Isso gera `main.exe` na raiz (o `config.nims` já configura os paths de `ui/`, `core/`, `updater/`, `utils/` e os headers C da libopus).

Para rodar:

```
./main.exe
```

> As DLLs (`sqlcipher.dll`, `libcrypto-1_1-x64.dll`, `libssl-1_1-x64.dll`, `lib/nvdaControllerClient*.dll`) precisam estar na mesma pasta do `.exe` (ou em `lib/`, conforme o caso) para o app rodar.

Build de release (otimizado):

```
nim c -d:release main.exe
```

## Servidor WPPConnect

Dentro de `wppconnect-server/`:

```
cd wppconnect-server
npm install
npm run build
npm start
```

Para desenvolvimento com hot-reload:

```
npm run dev
```

Veja `wppconnect-server/README.md` para detalhes de configuração (variáveis de ambiente, Docker, etc.).

## Fluxo de execução completo

1. Suba o `wppconnect-server` (`npm start` dentro da pasta).
2. Compile e execute o `main.exe` na raiz — ele se conecta ao servidor local para autenticar e sincronizar o WhatsApp.
