@echo off
rem Start both windows: window 1 first, then window 2 after 6 seconds.
call "%~dp0start-window1.cmd"
timeout /t 6 /nobreak >nul
call "%~dp0start-window2.cmd"
