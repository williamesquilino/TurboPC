@echo off
rem Abre a janela nova (2.0) com dados de exemplo. Nao le nem muda nada no PC.
cd /d "%~dp0"
if not exist TurboPC2.ps1 powershell -NoProfile -ExecutionPolicy Bypass -File build.ps1 -Novo
start "" powershell -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File TurboPC2.ps1
