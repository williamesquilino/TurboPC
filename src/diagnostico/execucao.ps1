# [parte] Rodar as verificações em paralelo, com tempo limite e cancelamento; fim do motor
    # roda dentro da thread de cada verificação
    $Global:DiagTrabalho = {
        param($Motor, $Coletar)
        $ErrorActionPreference = 'Stop'
        try {
            . ([scriptblock]::Create($Motor))
            $dados = @(& ([scriptblock]::Create($Coletar))) | Where-Object { $_ -is [Collections.IDictionary] } | Select-Object -Last 1
            if ($null -eq $dados) { throw 'a coleta não devolveu dados' }
            @{ Dados = $dados }
        } catch {
            @{ Motivo = Get-MotivoErro $_; Erro = $_.Exception.Message }
        }
    }.ToString()

    function New-NaoVerificado([string]$Id, [string]$Motivo, [string]$Detalhe) {
        $texto = switch ($Motivo) {
            'tempo'     { 'Demorou demais para responder' }
            'permissao' { 'Sem permissão para verificar' }
            'cancelado' { 'Verificação cancelada' }
            default     { 'Não deu para verificar' }
        }
        New-Resultado -Id $Id -Estado naoverificado -Texto $texto -Motivo $Motivo -Detalhe $Detalhe
    }

    # o limite geral é de 60 s, mas nunca corta uma verificação demorada pedida de propósito (a lentidão leva 1 minuto)
    function Get-LimiteGeral([object[]]$Selecionadas) { [math]::Max(60, [int]($Selecionadas | ForEach-Object { $_.Limite } | Measure-Object -Maximum).Maximum + 15) }

    # Devolve um resultado por verificação, na ordem do registro. $Controle.Cancelar = $true interrompe.
    # $AoMudar recebe ($id, $fase, $resultado), com fase 'inicio' ou 'fim', na thread de quem chamou.
    function Invoke-Verificacoes {
        param([string[]]$Ids, [int]$LimiteGeral, [int]$Paralelo = 4, [hashtable]$Controle, [scriptblock]$AoMudar)
        $sel = @($Global:Verificacoes | Where-Object { if ($Ids) { $Ids -contains $_.Id } else { -not $_.SobDemanda } })
        if (-not $sel.Count) { return }
        if (-not $LimiteGeral) { $LimiteGeral = Get-LimiteGeral $sel }

        $feitos = @{}
        $fila   = New-Object Collections.Queue
        foreach ($v in $sel) { $fila.Enqueue($v) }
        $ativos = New-Object Collections.ArrayList
        $presos = 0
        $avisar = {
            param($id, $fase, $resultado)
            if ($AoMudar) { try { $null = & $AoMudar $id $fase $resultado } catch { Write-Warning "AoMudar: $($_.Exception.Message)" } }
        }
        $fechar = { param($id, $resultado) $feitos[$id] = $resultado; & $avisar $id 'fim' $resultado }
        # consulta presa não dá para interromper: pede para parar e segue sem esperar
        $largar = { param($a, $motivo) [void]$a.Ps.BeginStop($null, $null); $ativos.Remove($a); & $fechar $a.V.Id (New-NaoVerificado $a.V.Id $motivo) }

        # o pool tem vaga para todas, senão uma consulta presa seguraria a fila; o $Paralelo é controlado no laço
        $pool = [runspacefactory]::CreateRunspacePool(1, $sel.Count)
        $pool.Open()
        $relogio = [Diagnostics.Stopwatch]::StartNew()
        try {
            while ($fila.Count -or $ativos.Count) {
                # primeiro colhe o que já terminou, para não perder nada no cancelamento
                foreach ($a in @($ativos | Where-Object { $_.Handle.IsCompleted })) {
                    $ativos.Remove($a)
                    try {
                        $saida = @($a.Ps.EndInvoke($a.Handle))[-1]
                        if ($saida.Motivo) { $r = New-NaoVerificado $a.V.Id $saida.Motivo $saida.Erro }
                        else {
                            $r = @(& $a.V.Avaliar $saida.Dados)[-1]
                            if (-not $r.Estado) { throw 'a avaliação não devolveu resultado' }
                        }
                    } catch { $r = New-NaoVerificado $a.V.Id 'erro' $_.Exception.Message }
                    $a.Ps.Dispose()
                    & $fechar $a.V.Id $r
                }

                $parar = if ($Controle -and $Controle.Cancelar) { 'cancelado' } elseif ($relogio.Elapsed.TotalSeconds -ge $LimiteGeral) { 'tempo' }
                if ($parar) {
                    foreach ($a in @($ativos)) { $presos++; & $largar $a $parar }
                    while ($fila.Count) { $v = $fila.Dequeue(); & $fechar $v.Id (New-NaoVerificado $v.Id $parar) }
                    break
                }
                foreach ($a in @($ativos | Where-Object { $_.Relogio.Elapsed.TotalSeconds -ge $_.V.Limite })) { $presos++; & $largar $a 'tempo' }

                while ($fila.Count -and $ativos.Count -lt $Paralelo -and -not ($Controle -and $Controle.Cancelar)) {
                    $v = $fila.Dequeue()
                    & $avisar $v.Id 'inicio' $null
                    $ps = [powershell]::Create()
                    $ps.RunspacePool = $pool
                    [void]$ps.AddScript($Global:DiagTrabalho).AddArgument($Global:DiagTexto).AddArgument($v.Coletar.ToString())
                    [void]$ativos.Add([pscustomobject]@{ V = $v; Ps = $ps; Handle = $ps.BeginInvoke(); Relogio = [Diagnostics.Stopwatch]::StartNew() })
                }
                if ($ativos.Count) { Start-Sleep -Milliseconds 30 }
            }
        } finally {
            # fechar esperando travaria junto com a consulta presa
            if ($presos -or $ativos.Count) { [void]$pool.BeginClose($null, $null) } else { $pool.Dispose() }
        }
        foreach ($v in $sel) { $feitos[$v.Id] }
    }
}

. $DiagLibrary
