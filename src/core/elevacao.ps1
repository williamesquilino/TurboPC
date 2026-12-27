# [parte] Pede administrador e prepara a pasta de logs
# ---------------------------------------------------------------- elevação
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)

# -Verificar só lê: roda sem administrador, com o que der para ler
# $ModoLeituraSeNegar (a janela 2.0): quem nega a elevação segue só lendo, em vez de sair
$ModoLeitura = $false
if (-not $isAdmin -and -not $List -and -not $Verificar) {
    $argLine = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    if ($Auto)           { $argLine += ' -Auto' }
    if ($Tasks)          { $argLine += ' -Tasks ' + ($Tasks -join ',') }
    if ($NoRestorePoint) { $argLine += ' -NoRestorePoint' }
    if ($Perfil)         { $argLine += " -Perfil $Perfil" }
    if (-not $Auto)      { $argLine = '-WindowStyle Hidden ' + $argLine }
    try {
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argLine
    } catch {
        if ($ModoLeituraSeNegar) { $ModoLeitura = $true }
        else { Write-Host 'O TurboPC precisa ser executado como administrador.' -ForegroundColor Red }
    }
    if (-not $ModoLeitura) { exit }
}

$Global:TLogFile = $null
if (-not $Verificar -and -not $ModoLeitura) {
    $LogDir = Join-Path $env:ProgramData 'TurboPC\logs'
    if (-not (Test-Path $LogDir)) { New-Item -ItemType Directory -Path $LogDir -Force | Out-Null }
    $Global:TLogFile = Join-Path $LogDir ('TurboPC_{0}_{1}.log' -f $env:COMPUTERNAME, (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'))
}

