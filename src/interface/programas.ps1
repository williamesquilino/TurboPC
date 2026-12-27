# [parte] Instalar programas (winget/Chocolatey)
# ---------------------------------------------------------------- instalar programas (winget / Chocolatey)
# o catálogo ($AppCatalog) fica em src\dados\base.ps1
$script:AppBoxes = @{}
$script:AppCards = @()
$script:AppsLoaded = $false

function Find-Choco {
    $c = Get-Command choco.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    if (Test-Path "$env:ProgramData\chocolatey\bin\choco.exe") { return "$env:ProgramData\chocolatey\bin\choco.exe" }
    $null
}

function Get-InstalledNames {
    $u = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    @(Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*", "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
                       "Registry::HKEY_USERS\*\$u" -ErrorAction SilentlyContinue | Where-Object DisplayName | ForEach-Object DisplayName)
}

function Update-PkgStatus {
    $ui.TxtWinget.Text = if ($script:Winget) { '✔  winget disponível' } else { '✖  winget não encontrado. Clique em "Instalar winget" (Instalador de Aplicativo da Microsoft Store).' }
    $ui.TxtWinget.Foreground = if ($script:Winget) { '#4ADE80' } else { '#F87171' }
    $ui.TxtChoco.Text = if ($script:Choco) { '✔  Chocolatey disponível' } else { '•  Chocolatey não instalado (opcional: serve de reserva quando o winget falha)' }
    $ui.TxtChoco.Foreground = if ($script:Choco) { '#4ADE80' } else { '#8A91A3' }
    $ui.BtnInstallChoco.Visibility = if ($script:Choco -or -not $script:Winget) { 'Collapsed' } else { 'Visible' }
    $ui.BtnGetWinget.Visibility = if ($script:Winget) { 'Collapsed' } else { 'Visible' }
}

function Update-AppSel {
    $n = @($script:AppBoxes.Values | Where-Object { $_.IsChecked }).Count
    $ui.TxtAppSel.Text = if ($n) { "$n programa(s) marcado(s)." } else { 'Nenhum programa marcado.' }
}

function Load-Apps {
    $script:AppsLoaded = $true
    $script:Winget = Find-Winget
    $script:Choco  = Find-Choco
    Update-PkgStatus
    $installed = Get-InstalledNames
    $ui.PanelApps.Children.Clear()
    $script:AppBoxes = @{}
    $script:AppCards = @()
    foreach ($grp in ($AppCatalog | Group-Object Cat)) {
        $hdr = New-Object Windows.Controls.TextBlock
        $hdr.Text = $grp.Name.ToUpper(); $hdr.FontSize = 11.5; $hdr.FontWeight = 'SemiBold'; $hdr.Foreground = '#7C849A'; $hdr.Margin = '2,6,0,10'
        [void]$ui.PanelApps.Children.Add($hdr)
        $grid = New-Object Windows.Controls.Primitives.UniformGrid
        $grid.Columns = 3; $grid.Margin = '0,0,-10,10'
        [void]$ui.PanelApps.Children.Add($grid)
        foreach ($a in $grp.Group) {
            $isIn = $a.Match -and ($installed -match $a.Match)
            # embaixo da descrição: na linha do título não cabe com 3 colunas
            $pill = if ($isIn) { '<TextBlock Text="&#x2714;  Instalado" FontSize="11.5" Foreground="#4ADE80" FontWeight="SemiBold" Margin="0,5,0,0"/>' } else { '' }
            $glyph = if ($AppIcons[$a.Cat]) { $AppIcons[$a.Cat] } else { 'E71D' }
            $card = [Windows.Markup.XamlReader]::Parse((New-IconCardXaml $glyph '#8B7CFF' (Esc $a.Name) '' (Esc $a.Desc) $pill '0,0,10,10'))
            $cb = $card.Child
            $cb.Style = $window.FindResource('ToggleRight')
            $cb.Tag = $a
            $cb.Add_Checked({ Update-AppSel })
            $cb.Add_Unchecked({ Update-AppSel })
            $script:AppBoxes[$a.Id] = $cb
            $script:AppCards += [pscustomobject]@{ Card = $card; App = $a; Header = $hdr; Grid = $grid }
            [void]$grid.Children.Add($card)
        }
    }
    Update-AppSel
    Filter-Apps
}

function Filter-Apps {
    $q = $ui.TxtAppSearch.Text.Trim()
    $ui.TxtAppHint.Visibility = if ($q) { 'Collapsed' } else { 'Visible' }
    foreach ($c in $script:AppCards) {
        $show = (-not $q) -or ("$($c.App.Name) $($c.App.Desc) $($c.App.Cat)" -like "*$q*")
        $c.Card.Visibility = if ($show) { 'Visible' } else { 'Collapsed' }
    }
    foreach ($g in ($script:AppCards | Group-Object { $_.Header.GetHashCode() })) {
        $any = @($g.Group | Where-Object { $_.Card.Visibility -eq 'Visible' }).Count -gt 0
        $g.Group[0].Header.Visibility = if ($any) { 'Visible' } else { 'Collapsed' }
        $g.Group[0].Grid.Visibility   = if ($any) { 'Visible' } else { 'Collapsed' }
    }
}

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

function Start-AppJob([string]$Action, [object[]]$Apps) {
    if ($sync.Running) { return }
    $useChoco = [bool]$ui.ChkChoco.IsChecked
    if (-not $script:Winget -and -not ($useChoco -and $script:Choco)) {
        Show-Msg 'O winget não foi encontrado neste PC. Clique em "Instalar winget" para instalar o Instalador de Aplicativo pela Microsoft Store e tente de novo.' 'OK' 'Warning' | Out-Null
        return
    }
    if ($Action -ne 'upgrade') {
        if (-not $Apps) { Show-Msg 'Marque pelo menos um programa.' 'OK' 'Warning' | Out-Null; return }
        $verb = if ($Action -eq 'uninstall') { 'desinstalados' } else { 'instalados' }
        $names = ($Apps | ForEach-Object { "  •  $($_.Name)" }) -join "`n"
        $r = Show-Msg "Serão $verb $(@($Apps).Count) programa(s):`n`n$names`n`nPode demorar alguns minutos, dependendo da internet. Continuar?" 'YesNo' 'Question'
    } else {
        $r = Show-Msg "Atualizar todos os programas do PC que tenham versão nova?`n`nFeche os programas abertos antes. Pode demorar bastante." 'YesNo' 'Question'
    }
    if ($r -ne 'Yes') { return }
    $sync.Done = $false; $sync.Running = $true; $sync.Progress = 0; $sync.Mode = 'apps'; $sync.Current = ''
    Set-Busy $true
    $ui.Tabs.SelectedItem = $ui.TabLog
    Start-Worker $appWorker @($sync, [object[]]@($Apps), $Action, $useChoco, $script:Winget, $script:Choco, $Global:TLogFile)
}

