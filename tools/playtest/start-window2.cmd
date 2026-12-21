@echo off
rem Window 2: separate identity and saves, used as the guest in LAN tests.
rem Data lives on drive E and never touches window 1's real saves.
set "GODOT=D:\Godot4\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64.exe"
set "PROJECT=E:\Projects\Godot\FateDominationGame-master"
set "APPDATA=E:\Hermes\scratch\godot-home\appdata2"
if not exist "%APPDATA%" mkdir "%APPDATA%"
echo Starting window 2 (separate data: %APPDATA%\FateDomination)...
start "" "%GODOT%" --path "%PROJECT%"
