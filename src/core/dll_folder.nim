## dll_folder.nim — faz o Windows achar as DLLs da pasta bin/ já na inicialização.
##
## As DLLs ficam só em bin/, fora da busca padrão do Windows (pasta do .exe, System32, PATH). Sem isto, uma DLL
## que depende de outra, como a do SQLCipher (libcrypto-1_1-x64.dll), não carrega.
##
## O construtor em C abaixo roda antes do main() e registra bin/ com SetDllDirectoryW.
## Procura bin/ ao lado do .exe e, se não houver, na pasta de cima (mesma ordem de
## database.nim e neonize_ffi.nim). O .exe também continua achando DLLs na própria pasta.

{.emit: """/*INCLUDESECTION*/
#include <windows.h>

static int litezappPastaExiste(const wchar_t* p) {
  DWORD a = GetFileAttributesW(p);
  return a != INVALID_FILE_ATTRIBUTES && (a & FILE_ATTRIBUTE_DIRECTORY);
}

__attribute__((constructor)) void litezappRegistrarPastaBin(void) {
  wchar_t dir[MAX_PATH + 8];
  DWORD n = GetModuleFileNameW(NULL, dir, MAX_PATH);
  if (n == 0 || n >= MAX_PATH) return;
  for (int volta = 0; volta < 2; volta++) {
    wchar_t* barra = wcsrchr(dir, L'\\');
    if (barra == NULL) return;
    *barra = 0;                       /* tira o nome do .exe (ou sobe uma pasta) */
    size_t len = wcslen(dir);
    if (len + 5 > MAX_PATH) return;
    wcscpy(dir + len, L"\\bin");
    if (litezappPastaExiste(dir)) {
      SetDllDirectoryW(dir);
      return;
    }
    dir[len] = 0;
  }
}
""".}

proc garantirPastaDlls*() =
  ## Registra bin/ de novo (idempotente). O main.nim chama isto: além de reforçar o caminho,
  ## mantém este módulo na compilação (sem nenhum uso, o Nim descarta o módulo e o construtor some).
  {.emit: "litezappRegistrarPastaBin();".}
