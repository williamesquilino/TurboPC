# [parte] Verificações do sistema: espaço, reinício pendente, desligamentos e telas azuis
    function Format-DataEvento([datetime]$Data) { $Data.ToString('dd/MM/yyyy HH:mm', [Globalization.CultureInfo]::InvariantCulture) }

    # Explicação dos códigos de tela azul mais comuns (nomes da documentação da Microsoft)
    $Global:CodigosTelaAzul = @{
        '0xA'   = 'um driver ou programa do Windows acessou memória que não podia'
        '0x19'  = 'uma área de memória do Windows foi corrompida'
        '0x1A'  = 'erro no gerenciamento de memória'
        '0x1E'  = 'um programa do Windows falhou sem tratar o erro'
        '0x24'  = 'erro no sistema de arquivos do disco (NTFS)'
        '0x3B'  = 'erro em um serviço do Windows'
        '0x50'  = 'o Windows procurou um dado na memória e não encontrou'
        '0x7A'  = 'não deu para ler do disco um dado que estava na memória'
        '0x7E'  = 'um processo do Windows parou com erro, muitas vezes por driver'
        '0x7F'  = 'o processador encontrou um erro que o Windows não soube tratar'
        '0x9F'  = 'um driver não respondeu ao suspender ou ligar um aparelho'
        '0xC2'  = 'um driver usou a memória do jeito errado'
        '0xD1'  = 'um driver acessou memória que não podia'
        '0xEF'  = 'um processo essencial do Windows parou'
        '0x101' = 'um núcleo do processador parou de responder'
        '0x116' = 'o driver de vídeo parou de responder'
        '0x124' = 'o equipamento avisou o Windows de um erro (hardware)'
        '0x133' = 'um driver demorou demais para terminar uma tarefa'
        '0x139' = 'o Windows detectou dados corrompidos na memória'
        '0x154' = 'o Windows não conseguiu manter dados na memória ou no disco'
    }

    Add-Verificacao -Id espaco -Nome 'Espaço em disco' -Icone hard_drive_20_regular -Limite 10 -Coletar {
        $d = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'"
        @{ Livre = $d.FreeSpace; Total = $d.Size }
    } -Avaliar {
        param($d)
        if (-not $d.Total) { return New-Resultado -Id espaco -Estado naoverificado -Texto 'Não deu para ler o tamanho do disco' -Motivo erro }
        $pct = [math]::Floor(100 * $d.Livre / $d.Total)
        $detalhe = '{0:N1} GB livres de {1:N1} GB' -f ($d.Livre / 1GB), ($d.Total / 1GB)
        $dados = @{ Livre = $d.Livre; Total = $d.Total; Porcentagem = $pct }
        if ($pct -lt 10) { New-Resultado -Id espaco -Estado urgente -Texto "Disco do Windows quase cheio: $pct% livre" -Detalhe $detalhe -Dados $dados -Correcao limpar }
        elseif ($pct -lt 20) { New-Resultado -Id espaco -Estado atencao -Texto "Pouco espaço no disco do Windows: $pct% livre" -Detalhe $detalhe -Dados $dados -Correcao limpar }
        else { New-Resultado -Id espaco -Estado certo -Texto "Espaço em disco: $pct% livre" -Detalhe $detalhe -Dados $dados }
    }

    Add-Verificacao -Id reinicio -Nome 'Reinício pendente' -Icone arrow_sync_20_regular -Limite 10 -Coletar {
        @{ Pendente = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or
                      (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') }
    } -Avaliar {
        param($d)
        if ($d.Pendente) { New-Resultado -Id reinicio -Estado atencao -Texto 'O Windows está esperando reiniciar' -Correcao reiniciar }
        else { New-Resultado -Id reinicio -Estado certo -Texto 'Nenhum reinício pendente' }
    }

    Add-Verificacao -Id desligamentos -Nome 'Desligamentos inesperados' -Icone power_20_regular -Limite 20 -Coletar {
        $eventos = Get-Eventos -Max 200 -Filtro @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = (Get-Date).AddDays(-30) }
        @{ Quedas = @(foreach ($e in $eventos) {
            $campos = @{}
            foreach ($c in ([xml]$e.ToXml()).Event.EventData.Data) { $campos[$c.Name] = $c.'#text' }
            @{ Data = $e.TimeCreated; Codigo = [long]$campos.BugcheckCode; Botao = "$($campos.PowerButtonTimestamp)" -notin '', '0' }
        }) }
    } -Avaliar {
        param($d)
        $quedas = @($d.Quedas | Where-Object { $_ })
        if (-not $quedas.Count) { return New-Resultado -Id desligamentos -Estado certo -Texto 'Nenhum desligamento inesperado em 30 dias' }
        $botao = 0; $azul = 0; $sem = 0
        $linhas = foreach ($q in $quedas) {
            # com código de erro foi tela azul, mesmo que depois alguém tenha segurado o botão
            if ($q.Codigo) { $azul++; $tipo = 'tela azul, código 0x{0:X}' -f [long]$q.Codigo }
            elseif ($q.Botao) { $botao++; $tipo = 'botão de ligar segurado' }
            else { $sem++; $tipo = 'sem causa registrada' }
            "$(Format-DataEvento $q.Data): $tipo"
        }
        $partes = @(
            if ($botao) { "$botao com o botão de ligar segurado" }
            if ($azul)  { "$azul com tela azul" }
            if ($sem)   { "$sem sem causa registrada" }
        )
        $n = $quedas.Count
        $titulo = if ($n -eq 1) { '1 desligamento inesperado' } else { "$n desligamentos inesperados" }
        New-Resultado -Id desligamentos -Estado $(if ($n -ge 3) { 'urgente' } else { 'atencao' }) `
            -Texto "$titulo em 30 dias: $($partes -join ', ')" -Detalhe ($linhas -join "`n") `
            -Dados @{ Total = $n; Botao = $botao; TelaAzul = $azul; SemCausa = $sem }
    }

    Add-Verificacao -Id telasazuis -Nome 'Telas azuis' -Icone error_circle_20_filled -Limite 20 -Coletar {
        $eventos = Get-Eventos -Max 200 -Filtro @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001; StartTime = (Get-Date).AddDays(-30) }
        @{ Eventos = @(foreach ($e in $eventos) {
            # o primeiro campo é o código seguido dos parâmetros: "0x00000101 (0x..., ...)"
            $codigo = if ("$($e.Properties[0].Value)" -match '^\s*(0x[0-9a-fA-F]+)') { [Convert]::ToInt64($Matches[1], 16) }
            @{ Data = $e.TimeCreated; Codigo = $codigo }
        }) }
    } -Avaliar {
        param($d)
        $eventos = @($d.Eventos | Where-Object { $_ })
        if (-not $eventos.Count) { return New-Resultado -Id telasazuis -Estado certo -Texto 'Nenhuma tela azul em 30 dias' }
        $linhas = foreach ($e in $eventos) {
            if ($null -eq $e.Codigo) { "$(Format-DataEvento $e.Data): código não registrado" }
            else {
                $codigo = '0x{0:X}' -f [long]$e.Codigo
                $porque = $Global:CodigosTelaAzul[$codigo]
                if (-not $porque) { $porque = 'código sem explicação nesta lista' }
                "$(Format-DataEvento $e.Data): $codigo, $porque"
            }
        }
        $n = $eventos.Count
        $titulo = if ($n -eq 1) { '1 tela azul em 30 dias' } else { "$n telas azuis em 30 dias" }
        New-Resultado -Id telasazuis -Estado urgente -Texto $titulo -Detalhe ($linhas -join "`n") -Dados @{ Total = $n } -Correcao sfc
    }
