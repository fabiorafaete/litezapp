@echo off
rem Builds LiteZapp's neonize-windows-amd64.dll and copies it to the app's bin folder.
rem Usage: build_dll.bat [/notests] [LiteZapp folder]
rem Never commits or pushes. See meowcaller\README_LITEZAPP_DLL.md.
setlocal
set "ROOT=%~dp0"
set "DLL=neonize-windows-amd64.dll"
set "TESTS=1"
if /i "%~1"=="/notests" (
    set "TESTS=0"
    shift
)
set "LITEZAPP=%~1"
if "%LITEZAPP%"=="" set "LITEZAPP=%ROOT%.."

where go >nul 2>nul || (echo ERROR: Go not found in PATH.& exit /b 1)
where gcc >nul 2>nul || (echo ERROR: gcc ^(MinGW-w64^) not found in PATH.& exit /b 1)
if not exist "%LITEZAPP%\config.nims" (echo ERROR: not a LiteZapp folder: "%LITEZAPP%"& exit /b 1)
if not exist "%LITEZAPP%\bin\" mkdir "%LITEZAPP%\bin"

set "CGO_ENABLED=1"
set "GOOS=windows"
set "GOARCH=amd64"

if "%TESTS%"=="0" goto build
echo [1/3] Tests
rem Official test that needs the Linux 600 permission; it also fails on Windows without LiteZapp's code.
set "SKIP=TestSPRRetryReturnsTargetAndDecoyAcrossRestart"
echo   skipped: %SKIP%
call :test meowcaller || exit /b 1
call :test meowcaller\audio\malgo || exit /b 1
call :test goneonize || exit /b 1

:build
echo [2/3] Build
pushd "%ROOT%goneonize"
go build -buildmode=c-shared -ldflags=-s -o "%DLL%" .
if errorlevel 1 (popd & echo ERROR: the build failed.& exit /b 1)
popd

echo [3/3] Copy to "%LITEZAPP%\bin"
if exist "%LITEZAPP%\bin\%DLL%" copy /y "%LITEZAPP%\bin\%DLL%" "%ROOT%goneonize\neonize-windows-amd64.previous.dll" >nul
copy /y "%ROOT%goneonize\%DLL%" "%LITEZAPP%\bin\%DLL%" >nul
if errorlevel 1 (echo ERROR: the DLL was built but not copied. Close LiteZapp and run again.& exit /b 2)
fc /b "%ROOT%goneonize\%DLL%" "%LITEZAPP%\bin\%DLL%" >nul || (echo ERROR: the copy differs from the built DLL.& exit /b 2)
echo DONE: DLL built and copied. The previous one is goneonize\neonize-windows-amd64.previous.dll
exit /b 0

:test
pushd "%ROOT%%~1"
echo   %~1
go vet ./... && go test -skip "^%SKIP%$" ./...
if errorlevel 1 (popd & echo ERROR: failed in %~1.& exit /b 1)
popd
exit /b 0
