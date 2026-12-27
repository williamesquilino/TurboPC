# Testes do TurboPC, sem Pester. Uso: powershell -NoProfile -ExecutionPolicy Bypass -File testes\rodar.ps1
# Carrega src\biblioteca e src\diagnostico na ordem do TurboPC2.main.ps1 e roda todo testes\*.teste.ps1.
# Sai com código 1 se algo falhar. -Arquivos <regex> roda só os arquivos com esse nome (para dividir em grupos ao mesmo tempo).
param([string]$Arquivos = '.')
$ErrorActionPreference = 'Stop'
$raiz = Split-Path $PSScriptRoot -Parent
$script:Total  = 0
$script:Falhas = 0

function Teste([string]$Nome, [scriptblock]$Corpo) {
    $script:Total++
    try { & $Corpo | Out-Null }
    catch {
        $script:Falhas++
        Write-Host "FALHOU: $Nome" -ForegroundColor Red
        Write-Host "        $($_.Exception.Message)"
    }
}
function Igual($Esperado, $Obtido) {
    if ("$Esperado" -cne "$Obtido") { throw "esperado '$Esperado', obtido '$Obtido'" }
}
function Verdade($Condicao) {
    if (-not $Condicao) { throw 'esperava verdadeiro' }
}

function Fechar([string]$Onde, $Erro) {
    $script:Total++; $script:Falhas++
    Write-Host "FALHOU: ao carregar $Onde" -ForegroundColor Red
    Write-Host "        $($Erro.Exception.Message)"
}

# a biblioteca de tarefas também: carregar só consulta o PC, nenhuma tarefa roda
try {
    $partes = @(Get-Content (Join-Path $raiz 'src\TurboPC2.main.ps1') -Encoding UTF8 |
        Where-Object { $_ -match '^\s*#include\s+(biblioteca/\S+)\s*$' } |
        ForEach-Object { Join-Path $raiz "src\$($Matches[1])" })
    $biblioteca = ($partes | ForEach-Object { [IO.File]::ReadAllText($_, [Text.Encoding]::UTF8) }) -join "`r`n"
    . ([scriptblock]::Create($biblioteca))
} catch { Fechar 'a biblioteca de tarefas (src\biblioteca)' $_ }

# as partes do motor abrem e fecham o mesmo scriptblock: só funcionam juntas
try {
    $partes = @(Get-Content (Join-Path $raiz 'src\TurboPC2.main.ps1') -Encoding UTF8 |
        Where-Object { $_ -match '^\s*#include\s+(diagnostico/\S+)\s*$' } |
        ForEach-Object { Join-Path $raiz "src\$($Matches[1])" })
    if ($partes.Count) {
        $motor = ($partes | ForEach-Object { [IO.File]::ReadAllText($_, [Text.Encoding]::UTF8) }) -join "`r`n"
        . ([scriptblock]::Create($motor))
    }
} catch { Fechar 'o motor (src\diagnostico)' $_ }

# os dados das telas, também um scriptblock só dividido em partes
try {
    $partes = @(Get-Content (Join-Path $raiz 'src\TurboPC2.main.ps1') -Encoding UTF8 |
        Where-Object { $_ -match '^\s*#include\s+(dados/\S+)\s*$' } |
        ForEach-Object { Join-Path $raiz "src\$($Matches[1])" })
    if ($partes.Count) {
        $dados = ($partes | ForEach-Object { [IO.File]::ReadAllText($_, [Text.Encoding]::UTF8) }) -join "`r`n"
        . ([scriptblock]::Create($dados))
    }
} catch { Fechar 'os dados das telas (src\dados)' $_ }

foreach ($arquivo in Get-ChildItem $PSScriptRoot -Filter *.teste.ps1 | Where-Object { $_.Name -match $Arquivos } | Sort-Object Name) {
    try { & { . $arquivo.FullName } } catch { Fechar $arquivo.Name $_ }
}

Write-Host "$($script:Total) testes, $($script:Total - $script:Falhas) passaram, $($script:Falhas) falharam"
if ($script:Falhas) { exit 1 }
exit 0
