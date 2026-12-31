@echo off
rem MidiMAT launcher. Setup drops this next to install.ps1 (and, if the user
rem opts in during setup, a copy on the Desktop) so double-clicking it either
rem starts the app (already installed) or runs setup (not installed yet).
setlocal

set "INSTALL_ROOT=%LOCALAPPDATA%\Programs\MidiMAT"
set "APP_EXE=%INSTALL_ROOT%\MidiMAT.exe"

if exist "%APP_EXE%" (
    start "" "%APP_EXE%"
    exit /b 0
)

echo MidiMAT isn't installed yet - running setup...
echo.

rem The copy setup saved comes first: run.cmd may be sitting on the Desktop, where
rem an unrelated install.ps1 must not get picked up. It lives outside INSTALL_ROOT
rem so it survives the app folder being deleted.
set "INSTALLER=%LOCALAPPDATA%\MidiMAT\setup\install.ps1"
if not exist "%INSTALLER%" set "INSTALLER=%~dp0install.ps1"

rem Keep this a single parenthesised block: setup can overwrite or delete this very
rem file, and cmd has already read the whole block by then.
if exist "%INSTALLER%" (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%INSTALLER%"
    if errorlevel 1 pause
    exit /b
)

echo Couldn't find the MidiMAT setup script.
echo Download the MidiMAT release and run install.ps1 from it:
echo   https://github.com/jardaKarlik/MidiMAT/releases/latest
echo.
pause
exit /b 1
