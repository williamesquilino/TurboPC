# [parte] Histórico: por dia, com o que dá para desfazer e por que não dá
    function Get-DiasDoHistorico {
        param([object[]]$Execucoes, [datetime]$Agora = (Get-Date),
              [scriptblock]$CarregadoNoRegistro = { param($sid) Test-Path "Registry::HKEY_USERS\$sid" })
        if (-not $PSBoundParameters.ContainsKey('Execucoes')) { $Execucoes = @(Get-UndoRuns) }
        $br = [Globalization.CultureInfo]::GetCultureInfo('pt-BR')
        $limpeza = @($TTasks | Where-Object Cat -eq 'Limpeza' | ForEach-Object Name)
        $dias = [ordered]@{}
        foreach ($r in @($Execucoes | Where-Object { $_ }) | Sort-Object { "$($_.Date)" } -Descending) {
            $data = [datetime]::MinValue
            if (-not [datetime]::TryParse("$($r.Date)", [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$data)) { continue }
            $dia = if ($data.Date -eq $Agora.Date) { 'Hoje' }
                   elseif ($data.Date -eq $Agora.Date.AddDays(-1)) { 'Ontem' }
                   else { "$($data.Day) $($br.DateTimeFormat.GetAbbreviatedMonthName($data.Month).TrimEnd('.'))." + $(if ($data.Year -ne $Agora.Year) { " $($data.Year)" }) }

            $tarefas = @($r.Tasks | Where-Object { $_ })
            $notas = @($r.Notes | Where-Object { $_ })
            $itens = @($r.Items | Where-Object { $_ })
            $correcao = "$($r.Label)" -like 'Correção: *'
            $texto = if ($correcao) { "$($r.Label)" -replace '^Correção: ' } elseif ($tarefas.Count -eq 1) { $tarefas[0] } else { "$($r.Label)" }
            $icone = if ($correcao) { 'wrench_20_regular' }
                     elseif ($tarefas.Count -and -not @($tarefas | Where-Object { $limpeza -notcontains $_ }).Count) { 'broom_20_regular' }
                     else { 'top_speed_20_regular' }

            $motivo = $null; $aviso = $null
            $pendentes = @($itens | Where-Object { -not $_.Voltou })
            # ajuste de usuário de outra pessoa só volta com ela logada
            $fora = @($pendentes | Where-Object { $_.T -eq 'reg' -and $_.P -match '^Registry::HKEY_USERS\\(S-[\d-]+)' -and -not (& $CarregadoNoRegistro $Matches[1]) })
            if ($r.Undone) {
                $quando = [datetime]::MinValue
                $motivo = if ([datetime]::TryParse("$($r.Undone)", [ref]$quando)) { "Já desfeito em $($quando.ToString('dd/MM', [Globalization.CultureInfo]::InvariantCulture))" } else { 'Já desfeito' }
            }
            elseif (-not $itens.Count) { $motivo = if ($notas.Count) { $notas -join ' ' } else { 'Não há o que desfazer' } }
            elseif (-not $pendentes.Count) { $motivo = 'Já voltou pela chave' }
            elseif ($fora.Count -eq $pendentes.Count) { $motivo = 'As mudanças são de um usuário que não está logado agora: entre com ele para desfazer' }
            else {
                $avisos = @($notas) + @(if ($fora.Count) { "$($fora.Count) ajuste(s) são de um usuário que não está logado agora e ficam como estão" })
                if ($avisos.Count) { $aviso = $avisos -join ' ' }
            }

            if (-not $dias.Contains($dia)) { $dias[$dia] = New-Object Collections.ArrayList }
            [void]$dias[$dia].Add(@{
                Icone = $icone; Texto = $texto; Hora = $data.ToString('HH:mm', [Globalization.CultureInfo]::InvariantCulture)
                Desfaz = -not $motivo; Motivo = $motivo; Aviso = $aviso; Arquivo = $r.File; Correcao = $correcao
                Tarefas = $tarefas; Rotulo = "$($r.Label)"
            })
        }
        @{ Dias = @(foreach ($d in $dias.Keys) { @{ Nome = $d; Itens = @($dias[$d]) } }) }
    }
