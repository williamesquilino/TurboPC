# [parte] Lentidão: relaciona os sinais medidos e aponta causas, com os números que as sustentam
    # Função pura: recebe a medição e não consulta o Windows. Campo não medido ($null) nunca vira causa.
    function Get-CausasLentidao {
        param([Parameter(Mandatory)][hashtable]$Medicao)
        $m = $Medicao
        $causas = New-Object Collections.ArrayList
        function Somar($Id, $Confianca, $Texto, $Provas, $Sugestoes, $Correcao) {
            [void]$causas.Add(@{ Id = $Id; Confianca = $Confianca; Texto = $Texto; Provas = @($Provas); Sugestoes = @($Sugestoes); Correcao = $Correcao })
        }
        $processos = @($m.Processos | Where-Object { $_ })
        function CpuDe([scriptblock]$Quais) { [double]($processos | Where-Object $Quais | ForEach-Object { $_.Cpu } | Measure-Object -Sum).Sum }
        $recentes = @($m.Mudancas | Where-Object { $_ -and $_.Data -ge (Get-Date).AddDays(-3) } | Sort-Object { $_.Data } -Descending)
        $livrePct = if ($null -ne $m.Memoria.LivreMB -and $m.Memoria.TotalMB) { 100 * $m.Memoria.LivreMB / $m.Memoria.TotalMB }
        $ms = $m.Disco.SustentadoMs

        if ($null -ne $ms -and $ms -ge 25) {
            $confianca = if ($ms -ge 50 -or $m.Eventos.Disco -gt 0) { 'provavel' } else { 'possivel' }
            $provas = @("resposta de $([math]::Round($ms)) ms sustentada por 20 s (o normal é abaixo de 25 ms)")
            if ($null -ne $m.Disco.Uso) { $provas += "disco ocupado $([math]::Round($m.Disco.Uso))% do tempo" }
            if ($m.Eventos.Disco -gt 0) { $provas += "$($m.Eventos.Disco) erro(s) de disco no registro em 7 dias" }
            Somar disco $confianca 'O disco está demorando a responder' $provas @(
                'Faça backup dos arquivos importantes antes de qualquer coisa', 'Veja a saúde do disco em Reparar', 'Procure erros no disco (chkdsk /scan)') $null
        }

        $antivirus = CpuDe { $_.Grupo -eq 'antivirus' }
        if ($antivirus -ge 15 -or $m.Antivirus -ge 2) {
            $texto = if ($m.Antivirus -ge 2) { 'Dois antivírus ativos ao mesmo tempo estão pesando no PC' } else { 'O antivírus está ocupando o PC' }
            $provas = @()
            if ($antivirus -gt 0) { $provas += "antivírus usando $([math]::Round($antivirus))% do processador, em média" }
            if ($m.Antivirus -ge 2) { $provas += "$($m.Antivirus) antivírus ativos" }
            $sugestoes = if ($m.Antivirus -ge 2) { 'Deixe só um antivírus: remova o outro em Programas', 'Depois reinicie o PC' }
                         else { 'Espere a verificação do antivírus terminar', 'Se isso acontece sempre, agende a verificação para fora do horário de uso' }
            Somar antivirus provavel $texto $provas $sugestoes $null
        }

        $update = CpuDe { $_.Grupo -eq 'windowsupdate' }
        if ($update -ge 10) {
            $confianca = if (@($recentes | Where-Object { $_.Tipo -eq 'atualizacao' }).Count) { 'provavel' } else { 'possivel' }
            Somar update $confianca 'O Windows ainda está terminando uma atualização' "Windows Update usando $([math]::Round($update))% do processador, em média" @(
                'Espere alguns minutos com o PC ligado', 'Reinicie o PC', 'Se continuar por dias, conserte o Windows Update em Reparar') reiniciar
        }

        if ($null -ne $m.Cpu.Media -and $m.Cpu.Media -ge 50) {
            $v = $m.Velocidade
            $lento = $null -ne $v.SobCarga -and $v.SobCarga -lt 80
            $confianca = if ($lento -or $v.Limite) { 'provavel' } elseif ($m.Eventos.LimiteCpu -gt 0) { 'possivel' }
            if ($confianca) {
                $provas = @("processador com $([math]::Round($m.Cpu.Media))% de uso")
                if ($lento) { $provas += "velocidade em $([math]::Round($v.SobCarga))% da base sob carga" }
                if ($v.Limite) { $provas += 'o Windows informa um limite de velocidade ativo' }
                if ($m.Eventos.LimiteCpu -gt 0) { $provas += "$($m.Eventos.LimiteCpu) aviso(s) de velocidade limitada pelo firmware em 7 dias" }
                Somar limitecpu $confianca 'O processador está sendo segurado por calor ou energia' $provas @(
                    'Limpe as entradas de ar e confira os coolers', 'Em notebook, use o carregador original', 'Confira o plano de energia') $null
            }
        }

        if ($null -ne $livrePct -and $livrePct -lt 10) {
            $confianca = if ($m.Memoria.Comprometido -gt 90) { 'provavel' } elseif ($m.Memoria.PaginasSeg -ge 300) { 'possivel' }
            if ($confianca) {
                $maiores = @($processos | Sort-Object { $_.MemoriaMB } -Descending | Select-Object -First 3 | ForEach-Object { "$($_.Nome) ($($_.MemoriaMB) MB)" })
                $provas = @("só $($m.Memoria.LivreMB) MB livres de $($m.Memoria.TotalMB) MB")
                if ($null -ne $m.Memoria.Comprometido) { $provas += "memória comprometida em $([math]::Round($m.Memoria.Comprometido))%" }
                if ($maiores.Count) { $provas += "quem mais usa: $($maiores -join ', ')" }
                Somar memoria $confianca 'Falta memória' $provas @('Feche o que não estiver usando', 'Desative o que abre junto com o Windows', 'Se acontece sempre, coloque mais memória') $null
            }
        }

        if ($null -ne $m.Cpu.Dpc -and $null -ne $m.Cpu.Interrupcao -and ($m.Cpu.Dpc + $m.Cpu.Interrupcao) -ge 10) {
            Somar driver provavel 'Um driver está travando o PC' "drivers ocupando $([math]::Round($m.Cpu.Dpc + $m.Cpu.Interrupcao))% do processador" @(
                'Veja os drivers instalados ou atualizados há pouco', 'Atualize os drivers de vídeo, rede e som pelo site do fabricante') $null
        }

        # data sozinha não basta: precisa haver sinal de esforço, e jogo aberto é uso, não defeito
        $esforco = -not $m.EmJogo -and (($null -ne $m.Cpu.Media -and $m.Cpu.Media -ge 30) -or $ms -ge 15 -or ($null -ne $livrePct -and $livrePct -lt 15))
        if ($recentes.Count -and $esforco -and -not @($causas | Where-Object { $_.Confianca -eq 'provavel' }).Count) {
            $provas = @($recentes | Select-Object -First 5 | ForEach-Object { "$($_.Data.ToString('dd/MM', [Globalization.CultureInfo]::InvariantCulture)): $($_.Tipo) $($_.Nome)" })
            # serviço é o registro mais ruidoso: só vira manchete se não houver outra mudança
            $principal = @($recentes | Where-Object { $_.Tipo -ne 'serviço' }) + @($recentes) | Select-Object -First 1
            Somar mudanca possivel "Começou perto de: $($principal.Nome)" $provas @('Se a lentidão começou nesse dia, desfaça essa mudança (desinstale ou volte o driver)') $null
        }

        $svchost = CpuDe { $_.Nome -eq 'svchost' }
        if ($m.Build -ge 26100 -and $m.TemTpm -eq $false -and $svchost -ge 15 -and $m.KbMaisNovo -ge 5132061) {
            Somar conhecido possivel 'Problema conhecido desta versão do Windows em PC sem TPM' @("serviços do Windows usando $([math]::Round($svchost))% do processador", 'TPM não encontrado') @(
                'A Microsoft orienta ativar o TPM 2.0 nas configurações da BIOS') $null
        }

        @($causas | Where-Object { $_.Confianca -eq 'provavel' }) + @($causas | Where-Object { $_.Confianca -eq 'possivel' })
    }
