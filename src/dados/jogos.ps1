# [parte] Jogos: placa de vídeo, link do driver e monitor
    # sem resposta do WMI devolve $null; a segunda consulta nem é tentada
    function Read-Video {
        $Global:WmiMudo = $false
        $placas = @(Get-Wmi -Consulta { Get-CimInstance Win32_VideoController -ErrorAction Stop } -Demorada)
        $modos = @(if ($placas.Count) { Get-Wmi -Consulta { Get-CimInstance CIM_VideoControllerResolution -ErrorAction Stop } -Demorada })
        Close-SessaoWmi
        if ($placas.Count) { @{ Placas = $placas; Modos = $modos } }
    }

    function Get-DadosDeJogos {
        param([scriptblock]$Ler = { Read-Video })
        $r = @{ Placa = $null; Monitor = $null; Motivo = $null; Equipamento = @() }
        $v = & $Ler
        $placas = @($v.Placas | Where-Object { $_ -and $_.Name -notmatch 'Remote|Virtual|Parsec|Mirage|DisplayLink|Meta ' })
        if (-not $v) { $r.Motivo = 'o Windows não respondeu sobre a placa de vídeo' }
        elseif (-not $placas.Count) { $r.Motivo = 'nenhuma placa de vídeo encontrada' }

        # prefere a placa dedicada quando há mais de uma
        $gpu = $placas | Sort-Object { if ($_.Name -match 'NVIDIA|Radeon|Arc') { 0 } else { 1 } } | Select-Object -First 1
        if ($gpu) {
            $nome = ($gpu.Name -replace '\(R\)|\(TM\)', '').Trim()
            $r.Placa = @{ Nome = $nome; Driver = "$($gpu.DriverVersion)"; Data = $gpu.DriverDate; Link = Get-LinkDoDriver $gpu.Name }
            $r.Equipamento += @{ Id = 'driver'; Icone = 'developer_board_20_regular'; Texto = $nome; Botao = $(if ($r.Placa.Link) { 'Baixar driver' }) }
        }
        $ativa = $placas | Where-Object CurrentRefreshRate | Select-Object -First 1
        if ($ativa) {
            $w = $ativa.CurrentHorizontalResolution; $h = $ativa.CurrentVerticalResolution; $hz = [int]$ativa.CurrentRefreshRate
            $max = ($v.Modos | Where-Object { $_.HorizontalResolution -eq $w -and $_.VerticalResolution -eq $h } | Measure-Object RefreshRate -Maximum).Maximum
            $r.Monitor = @{ Largura = [int]$w; Altura = [int]$h; Hz = $hz; HzMax = [math]::Max([int]$max, $hz) }
            $r.Equipamento += @{ Id = 'hz'; Icone = 'desktop_20_regular'; Texto = "Monitor em $hz Hz"
                                 Botao = $(if ($r.Monitor.HzMax -gt $hz) { "Usar $($r.Monitor.HzMax) Hz" }) }
        }
        $r.Equipamento += @{ Id = 'fps'; Icone = 'top_speed_20_regular'; Texto = 'Teste de FPS'; Botao = 'Medir' }
        $r
    }
