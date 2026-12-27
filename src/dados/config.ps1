# [parte] Configurações: as preferências da 2.0, em arquivo próprio
    $Global:ArquivoConfig = Join-Path $env:ProgramData 'TurboPC\config.json'
    $Global:Temas = 'windows', 'claro', 'escuro'

    function Get-PreferenciasPadrao { @{ Tema = 'windows'; ModoLeve = $false; PontoRestauracao = $true; Chocolatey = $false } }

    function Test-Preferencia([string]$Nome, $Valor) {
        $padrao = Get-PreferenciasPadrao
        if (-not $padrao.ContainsKey($Nome)) { return $false }
        if ($Nome -eq 'Tema') { return $Valor -is [string] -and $Global:Temas -ccontains $Valor }
        $Valor -is [bool]
    }

    # arquivo ausente, ilegível ou com valor estranho: vale o padrão, campo a campo, sem erro
    function Get-Preferencias {
        param([string]$Caminho = $Global:ArquivoConfig)
        $p = Get-PreferenciasPadrao
        try {
            $lido = [IO.File]::ReadAllText($Caminho, [Text.Encoding]::UTF8) | ConvertFrom-Json
            foreach ($nome in @($p.Keys)) { if (Test-Preferencia $nome $lido.$nome) { $p[$nome] = $lido.$nome } }
        } catch {}
        $p
    }

    # devolve $false se o nome ou o valor não valem ou se não deu para gravar
    function Set-Preferencia {
        param([Parameter(Mandatory)][string]$Nome, [Parameter(Mandatory)]$Valor, [string]$Caminho = $Global:ArquivoConfig)
        if (-not (Test-Preferencia $Nome $Valor)) { return $false }
        $p = Get-Preferencias -Caminho $Caminho
        $p[$Nome] = $Valor
        try {
            [void][IO.Directory]::CreateDirectory((Split-Path $Caminho -Parent))
            # grava ao lado e troca: desligar no meio não deixa o arquivo pela metade
            $novo = "$Caminho.novo"
            [IO.File]::WriteAllText($novo, ($p | ConvertTo-Json), (New-Object Text.UTF8Encoding $true))
            if (Test-Path -LiteralPath $Caminho) { [IO.File]::Replace($novo, $Caminho, [NullString]::Value) } else { [IO.File]::Move($novo, $Caminho) }
            $true
        } catch { $false }
    }
