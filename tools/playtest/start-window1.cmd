@echo off
setlocal
rem Window 1: direct E-drive profile for safe single-player and host tests.
set "GODOT=D:\Godot4\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64.exe"
set "PROJECT=E:\Projects\Godot\FateDominationGame-master"
set "APPDATA=E:\Hermes\scratch\godot-home\appdata1"
if not exist "%APPDATA%\." mkdir "%APPDATA%" || exit /b 1
echo Starting window 1 (test profile: %APPDATA%\FateDomination)...
start "" "%GODOT%" --path "%PROJECT%"
