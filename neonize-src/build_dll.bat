@echo off
rem Compila a neonize-windows-amd64.dll do LiteZapp e copia para a pasta bin do programa.
rem Uso: build_dll.bat [/semtestes] [pasta do LiteZapp]
rem Nao faz commit nem push. Explicacao em meowcaller\README_LITEZAPP_DLL.md.
setlocal
set "RAIZ=%~dp0"
set "DLL=neonize-windows-amd64.dll"
set "TESTES=1"
if /i "%~1"=="/semtestes" (
    set "TESTES=0"
    shift
)
set "LITEZAPP=%~1"
if "%LITEZAPP%"=="" set "LITEZAPP=%USERPROFILE%\projeto\litezapp"

where go >nul 2>nul || (echo ERRO: Go nao encontrado no PATH.& exit /b 1)
where gcc >nul 2>nul || (echo ERRO: gcc ^(MinGW-w64^) nao encontrado no PATH.& exit /b 1)
if not exist "%LITEZAPP%\bin\" (echo ERRO: pasta nao encontrada: "%LITEZAPP%\bin"& exit /b 1)

set "CGO_ENABLED=1"
set "GOOS=windows"
set "GOARCH=amd64"

if "%TESTES%"=="0" goto compilar
echo [1/3] Testes
rem Teste oficial que exige permissao 600 do Linux; falha no Windows tambem sem o codigo do LiteZapp.
set "PULAR=TestSPRRetryReturnsTargetAndDecoyAcrossRestart"
echo   pulado: %PULAR%
call :testar meowcaller || exit /b 1
call :testar meowcaller\audio\malgo || exit /b 1
call :testar goneonize || exit /b 1

:compilar
echo [2/3] Compilacao
pushd "%RAIZ%goneonize"
go build -buildmode=c-shared -ldflags=-s -o "%DLL%" .
if errorlevel 1 (popd & echo ERRO: a compilacao falhou.& exit /b 1)
popd

echo [3/3] Copia para "%LITEZAPP%\bin"
if exist "%LITEZAPP%\bin\%DLL%" copy /y "%LITEZAPP%\bin\%DLL%" "%RAIZ%goneonize\neonize-windows-amd64.anterior.dll" >nul
copy /y "%RAIZ%goneonize\%DLL%" "%LITEZAPP%\bin\%DLL%" >nul
if errorlevel 1 (echo ERRO: a DLL compilou, mas nao foi copiada. Feche o LiteZapp e rode de novo.& exit /b 2)
fc /b "%RAIZ%goneonize\%DLL%" "%LITEZAPP%\bin\%DLL%" >nul || (echo ERRO: a copia ficou diferente da DLL compilada.& exit /b 2)
echo PRONTO: DLL compilada e copiada. A anterior ficou em goneonize\neonize-windows-amd64.anterior.dll
exit /b 0

:testar
pushd "%RAIZ%%~1"
echo   %~1
go vet ./... && go test -skip "^%PULAR%$" ./...
if errorlevel 1 (popd & echo ERRO: falhou em %~1.& exit /b 1)
popd
exit /b 0
