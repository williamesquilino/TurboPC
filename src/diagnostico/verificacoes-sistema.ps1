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

    # ---------------- BitLocker
    # Só o andamento (GetConversionStatus) e o ligado/desligado do Explorador: nada aqui pede ou lê a chave
    $Global:AvisoBitLocker = 'O BitLocker está ligado: guarde a chave de recuperação antes de mexer na BIOS, no Modo de Segurança ou em reparo fora do Windows.'

    # $Volumes: @(@{Letra;Conversao;Porcentagem}) lidos com admin, ou $null. $Protecao: o valor do Explorador, que não pede admin
    function ConvertTo-EstadoBitLocker([object[]]$Volumes, $Protecao, [string]$Unidade, [string]$Motivo) {
        $e = @{ Estado = $null; Conversao = $null; Porcentagem = $null; Medido = $false; Motivo = $null }
        if ($null -ne $Volumes) {
            $e.Medido = $true
            $sistema = $Volumes | Where-Object { $_.Letra -eq $Unidade } | Select-Object -First 1
            if ($sistema) { $e.Estado = if ($sistema.Conversao -eq 0) { 'desligado' } else { 'ligado' } }
            # pausado (4 e 5) não é "agora"
            $agora = $Volumes | Where-Object { $_.Conversao -in 2, 3 } | Select-Object -First 1
            if ($agora) {
                $e.Conversao = if ($agora.Conversao -eq 2) { 'criptografando' } else { 'descriptografando' }
                $e.Porcentagem = [int]$agora.Porcentagem
            }
        }
        if (-not $e.Estado) {
            if ($Protecao -in 1, 3, 4, 5, 6) { $e.Estado = 'ligado' }
            elseif ($Protecao -eq 2) { $e.Estado = 'desligado'; $e.Medido = $true }
        }
        if (-not $e.Estado -or -not $e.Medido) { $e.Motivo = if ($Motivo) { $Motivo } else { 'erro' } }
        $e
    }

    function Get-EstadoBitLocker {
        param(
            [scriptblock]$LerVolumes = {
                Invoke-ComLimite -Segundos $Global:LimiteWmi -Bloco {
                    try {
                        @{ Volumes = @(Get-CimInstance -Namespace root\cimv2\Security\MicrosoftVolumeEncryption -ClassName Win32_EncryptableVolume -ErrorAction Stop | ForEach-Object {
                            $s = Invoke-CimMethod -InputObject $_ -MethodName GetConversionStatus -ErrorAction Stop
                            @{ Letra = $_.DriveLetter; Conversao = [int]$s.ConversionStatus; Porcentagem = [int]$s.EncryptionPercentage }
                        }) }
                    } catch { @{ Motivo = if ($_.CategoryInfo.Category -eq 'PermissionDenied') { 'permissao' } else { 'erro' } } }
                }
            },
            [scriptblock]$LerProtecao = {
                Invoke-ComLimite -Segundos $Global:LimiteWmi -Argumentos $env:SystemDrive -Bloco {
                    param($u) (New-Object -ComObject Shell.Application).NameSpace("$u\").Self.ExtendedProperty('System.Volume.BitLockerProtection')
                }
            })
        $volumes = $null; $protecao = $null; $motivo = $null
        $r = & $LerVolumes
        if (-not $r.Respondeu) { $motivo = 'tempo' }
        else {
            $d = @($r.Dados)[0]
            if ($d -and $d.ContainsKey('Volumes')) { $volumes = @($d.Volumes) } else { $motivo = $d.Motivo }
        }
        $r = & $LerProtecao
        if ($r.Respondeu) { $protecao = @($r.Dados)[0] }
        ConvertTo-EstadoBitLocker -Volumes $volumes -Protecao $protecao -Unidade $env:SystemDrive -Motivo $motivo
    }

    Add-Verificacao -Id bitlocker -Nome 'BitLocker' -Icone shield_20_regular -Limite 20 -Coletar {
        Get-EstadoBitLocker
        Close-SessaoWmi
    } -Avaliar {
        param($d)
        if ($d.Estado -eq 'ligado') {
            $detalhe = @($Global:AvisoBitLocker, 'Confira onde a chave está guardada: conta Microsoft, papel impresso ou pendrive.')
            if ($d.Conversao) { $detalhe += "O disco está $($d.Conversao) agora ($($d.Porcentagem)% criptografado)" }
            return New-Resultado -Id bitlocker -Estado certo -Texto 'Ligado: guarde a chave de recuperação' -Detalhe ($detalhe -join "`n")
        }
        if ($d.Estado -eq 'desligado') { return New-Resultado -Id bitlocker -Estado certo -Texto 'BitLocker desligado no disco do Windows' }
        New-Resultado -Id bitlocker -Estado naoverificado -Texto 'Não deu para ver o BitLocker' -Motivo $(if ($d.Motivo) { $d.Motivo } else { 'erro' })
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
