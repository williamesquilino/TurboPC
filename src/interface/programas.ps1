# [parte] Instalar programas (winget/Chocolatey): o trabalho que roda fora da janela
# o catálogo ($AppCatalog) fica em src\dados\base.ps1
$appWorker = {
    param($sync, $apps, $action, $useChoco, $winget, $choco, $logFile)
    function Log([string]$Message, [string]$Level = 'INFO') {
        $line = '[{0}] {1,-4} {2}' -f (Get-Date -Format 'HH:mm:ss'), $Level, $Message
        try { Add-Content -Path $logFile -Value $line -Encoding UTF8 } catch {}
        $sync.Queue.Enqueue($line)
    }
    # roda sem abrir janela e joga a saída no log, sem as barras de progresso
    function Run([string]$Exe, [string]$Arguments) {
        $psi = New-Object Diagnostics.ProcessStartInfo $Exe, $Arguments
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
        $p = [Diagnostics.Process]::Start($psi)
        $err = $p.StandardError.ReadToEndAsync()
        while ($null -ne ($line = $p.StandardOutput.ReadLine())) {
            $t = $line.Trim()
            if ($t.Length -lt 3 -or $t -match '[█▒]|^[-\\|/]+$|\d+(\.\d+)?\s*[KMG]B\s*/\s*\d') { continue }
            Log "    $t"
        }
        $p.WaitForExit()
        if ($err.Result.Trim()) { Log "    $($err.Result.Trim())" 'WARN' }
        return $p.ExitCode
    }
    function Run-Winget([string]$Arguments) {
        $c = Run $winget "$Arguments --accept-source-agreements --disable-interactivity"
        # winget antigo não conhece --disable-interactivity
        if ($c -eq -1978335230) { $c = Run $winget "$Arguments --accept-source-agreements" }
        return $c
    }
    $okCodes = 0, 3010, 1641, -1978335189, -1978335135   # sucesso, pedir reinício, já instalado/atualizado
    $ok = 0; $fail = 0
    try {
        if ($action -eq 'upgrade') {
            if ($winget) {
                $sync.Current = 'Atualizando programas pelo winget...'
                Log '> Atualizando todos os programas (winget)' 'STEP'
                $c = Run-Winget 'upgrade --all --silent --accept-package-agreements'
                if ($okCodes -contains $c) { $ok++; Log '  winget: atualização concluída' 'OK' } else { $fail++; Log "  winget terminou com código $c" 'WARN' }
            }
            if ($useChoco -and $choco) {
                $sync.Progress = 50
                $sync.Current = 'Atualizando programas pelo Chocolatey...'
                Log '> Atualizando todos os programas (Chocolatey)' 'STEP'
                $c = Run $choco 'upgrade all -y --no-progress'
                if ($okCodes -contains $c) { $ok++; Log '  Chocolatey: atualização concluída' 'OK' } else { $fail++; Log "  Chocolatey terminou com código $c" 'WARN' }
            }
        } else {
            $verb = if ($action -eq 'uninstall') { 'Desinstalando' } else { 'Instalando' }
            for ($i = 0; $i -lt $apps.Count; $i++) {
                $a = $apps[$i]
                $sync.Progress = [int](100 * $i / $apps.Count)
                $sync.Current = "$verb $($a.Name) ($($i + 1) de $($apps.Count))"
                Log "> $verb $($a.Name)" 'STEP'
                $done = $false
                if ($winget -and $a.Winget) {
                    if ($action -eq 'uninstall') { $c = Run-Winget "uninstall --id $($a.Winget) -e --silent" }
                    else {
                        # para todos os usuários do PC: com a senha de admin do técnico, "só para este usuário" instalaria na conta do técnico
                        $install = "install --id $($a.Winget) -e --source $($a.Source) --silent --accept-package-agreements"
                        $c = Run-Winget "$install --scope machine"
                        if ($okCodes -notcontains $c) { Log '  o programa não instala para todos os usuários; tentando só para este usuário...'; $c = Run-Winget $install }
                    }
                    if ($okCodes -contains $c) { $done = $true } else { Log "  winget não conseguiu (código $c)" 'WARN' }
                }
                if (-not $done -and $useChoco -and $a.Choco) {
                    if (-not $choco -and (Test-Path "$env:ProgramData\chocolatey\bin\choco.exe")) { $choco = "$env:ProgramData\chocolatey\bin\choco.exe" }
                    if ($choco) {
                        Log '  tentando pelo Chocolatey...'
                        $c = Run $choco "$(if ($action -eq 'uninstall') { 'uninstall' } else { 'install' }) $($a.Choco) -y --no-progress"
                        if ($okCodes -contains $c) { $done = $true } else { Log "  Chocolatey não conseguiu (código $c)" 'WARN' }
                    }
                }
                if ($done) { $ok++; Log "  $($a.Name): pronto" 'OK' } else { $fail++; Log "  $($a.Name): não foi possível" 'ERRO' }
            }
        }
    } catch {
        Log "Erro: $($_.Exception.Message)" 'ERRO'
    } finally {
        $sync.AppOk = $ok; $sync.AppFail = $fail
        $sync.Progress = 100
        $sync.Done = $true
    }
}
