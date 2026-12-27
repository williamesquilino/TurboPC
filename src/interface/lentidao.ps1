# [parte] Por que o PC está lento: medição em segundo plano e relatório
# ---------------------------------------------------------------- por que o PC está lento (só leitura)
$slowWorker = {
    param($sync, $Motor, $Relatorio, $Versao)
    try {
        $AppVersion = $Versao
        . ([scriptblock]::Create($Motor))
        . ([scriptblock]::Create($Relatorio))
        # a medição roda sozinha, para as outras verificações não pesarem no resultado
        $sync.SlowStatus = 'Medindo por 1 minuto. Use o PC normalmente, do jeito que ele fica lento...'
        $lentidao = @(Invoke-Verificacoes -Ids lentidao -LimiteGeral 150)
        $sync.SlowStatus = 'Conferindo disco, desligamentos, internet, atualizações e proteção...'
        $resto = @(Invoke-Verificacoes)
        $todos = $lentidao + $resto
        $sync.SlowHtml = New-RelatorioHtml -Resultados $todos -Pc (Get-PcRelatorio)
        $graves = @($resto | Where-Object { $_.Estado -eq 'urgente' })
        $sync.SlowText = "$($lentidao[0].Texto).$(if ($graves.Count) { " Também achamos: $(($graves | ForEach-Object { $_.Texto }) -join '; ')." }) Os detalhes estão no relatório."
    } catch { $sync.SlowError = $_.Exception.Message }
    finally { $sync.SlowDone = $true }
}

function Start-SlowTest {
    if ($sync.SlowBusy) { return }
    $sync.SlowBusy = $true; $sync.SlowDone = $false; $sync.SlowHtml = $null; $sync.SlowText = $null; $sync.SlowError = $null; $sync.SlowStatus = 'Preparando...'
    $ui.BtnSlow.IsEnabled = $false
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($slowWorker.ToString()).AddArgument($sync).AddArgument($DiagLibrary.ToString()).AddArgument($RelatorioLibrary.ToString()).AddArgument($AppVersion)
    $script:slowJob = @{ PS = $ps; H = $ps.BeginInvoke() }
}

function Complete-SlowTest {
    $sync.SlowBusy = $false
    try { [void]$script:slowJob.PS.EndInvoke($script:slowJob.H); $script:slowJob.PS.Runspace.Dispose(); $script:slowJob.PS.Dispose() } catch {}
    $ui.BtnSlow.IsEnabled = $true
    $ui.StatusText.Text = 'Pronto.'
    if ($sync.SlowError -or -not $sync.SlowHtml) {
        $ui.SlowInfo.Text = "Não deu para medir: $($sync.SlowError)"
        return
    }
    $ui.SlowInfo.Text = $sync.SlowText
    Write-TLog "Por que está lento: $($sync.SlowText)" 'OK'
    $nome = 'Lentidao_TurboPC_{0}.html' -f (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss')
    $pasta = Join-Path $env:ProgramData 'TurboPC\relatorios'
    try {
        New-Item -ItemType Directory -Path $pasta -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $pasta $nome), $sync.SlowHtml, (New-Object Text.UTF8Encoding $true))
        $arquivo = Join-Path (Get-UserDesktop) $nome
        try { [IO.File]::WriteAllText($arquivo, $sync.SlowHtml, (New-Object Text.UTF8Encoding $true)) } catch { $arquivo = Join-Path $pasta $nome }
        Start-Process $arquivo
    } catch { $ui.SlowInfo.Text = "$($sync.SlowText) Não deu para salvar o relatório: $($_.Exception.Message)" }
}

