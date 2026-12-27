@echo off
rem Abre a janela nova (2.0): Inicio e Reparar leem este PC. Sem administrador, nenhum reparo roda.
rem Dados de exemplo, com todas as telas: acrescente -Exemplo na linha do start.
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File build.ps1 -Novo
if errorlevel 1 (pause & exit /b 1)
start "" powershell -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File TurboPC2.ps1
