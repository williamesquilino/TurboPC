# [parte] Verificações de disco, aparelhos, proteção, programas travando e equipamento; atalhos por sintoma
    # ---------------- disco
    # o módulo de armazenamento, quando carregado, troca o número por texto (0 vira 'Healthy'): pega o valor cru
    function Get-ValorCim($Objeto, [string]$Nome) { $Objeto.CimInstanceProperties[$Nome].Value }

    Add-Verificacao -Id disco -Nome 'Saúde do disco' -Icone hard_drive_20_regular -Limite 15 -Coletar {
        @{ Discos = @(foreach ($d in Get-CimInstance -Namespace root\Microsoft\Windows\Storage -ClassName MSFT_PhysicalDisk) {
            # os contadores exigem admin e nem todo disco tem: sem eles, os campos ficam vazios
            $c = try { $d | Get-StorageReliabilityCounter -ErrorAction Stop } catch { $null }
            $saude = Get-ValorCim $d HealthStatus
            @{
                Tipo          = switch (Get-ValorCim $d MediaType) { 3 { 'HDD' } 4 { 'SSD' } }
                Saude         = if (@(0, 1, 2) -contains $saude) { [int]$saude } else { $null }
                Desgaste      = $c.Wear
                ErrosLeitura  = $c.ReadErrorsUncorrected
                ErrosEscrita  = $c.WriteErrorsUncorrected
                Temperatura   = $c.Temperature
            }
        }) }
    } -Avaliar {
        param($d)
        $discos = @($d.Discos | Where-Object { $_ })
        $ruins = @($discos | Where-Object { ($null -ne $_.Saude -and $_.Saude -ne 0 -and $_.Saude -ne 5) -or $_.ErrosLeitura -gt 0 -or $_.ErrosEscrita -gt 0 })
        if ($ruins.Count) {
            $detalhe = ($ruins | ForEach-Object { "$($_.Tipo): saúde $($_.Saude), erros de leitura $($_.ErrosLeitura), de escrita $($_.ErrosEscrita)" }) -join "`n"
            return New-Resultado -Id disco -Estado urgente -Texto 'O disco está avisando problema: faça backup dos arquivos agora' -Detalhe $detalhe -Dados $d
        }
        if (-not @($discos | Where-Object { $null -ne $_.Saude -and $_.Saude -ne 5 }).Count) {
            return New-Resultado -Id disco -Estado naoverificado -Texto 'Não deu para ler a saúde do disco' -Motivo erro
        }
        $gasto = ($discos | ForEach-Object { $_.Desgaste } | Measure-Object -Maximum).Maximum
        if ($gasto -ge 80) { return New-Resultado -Id disco -Estado atencao -Texto "O SSD já gastou $gasto% da vida útil: planeje a troca" -Dados $d }
        New-Resultado -Id disco -Estado certo -Texto 'Disco sem avisos de problema' -Dados $d
    }

    # ---------------- aparelhos
    $Global:ClassesAparelho = @{
        Display = 'vídeo'; Net = 'rede'; MEDIA = 'som'; AudioEndpoint = 'som'; USB = 'USB'; Bluetooth = 'Bluetooth'; Camera = 'câmera'; Image = 'câmera ou scanner'
        Printer = 'impressora'; HIDClass = 'teclado ou mouse'; Keyboard = 'teclado'; Mouse = 'mouse'; DiskDrive = 'disco'; SCSIAdapter = 'disco'; System = 'sistema'
    }

    Add-Verificacao -Id aparelhos -Nome 'Aparelhos' -Icone developer_board_20_regular -Limite 15 -Coletar {
        @{ Aparelhos = @(foreach ($a in Get-CimInstance Win32_PnPEntity -Filter 'ConfigManagerErrorCode <> 0') {
            @{ Classe = $a.PNPClass; Codigo = [int]$a.ConfigManagerErrorCode; Nome = $a.Name }
        }) }
    } -Avaliar {
        param($d)
        # 22 = desativado por alguém; 45 = não está conectado
        $ruins = @($d.Aparelhos | Where-Object { $_ -and @(0, 22, 45) -notcontains $_.Codigo })
        if (-not $ruins.Count) { return New-Resultado -Id aparelhos -Estado certo -Texto 'Nenhum aparelho com erro' }
        $classes = @($ruins | ForEach-Object {
            if (-not $_.Classe) { 'sem driver' } elseif ($Global:ClassesAparelho[$_.Classe]) { $Global:ClassesAparelho[$_.Classe] } else { $_.Classe }
        } | Select-Object -Unique)
        $titulo = if ($ruins.Count -eq 1) { '1 aparelho com problema' } else { "$($ruins.Count) aparelhos com problema" }
        New-Resultado -Id aparelhos -Estado atencao -Texto "${titulo}: $($classes -join ', ')" -Dados @{ Total = $ruins.Count; Classes = $classes } `
            -Detalhe (($ruins | ForEach-Object { "$($_.Nome): código $($_.Codigo)" }) -join "`n")
    }

    # ---------------- proteção
    # productState da Central de Segurança: o segundo byte diz se está ligado, o último se está em dia
    function Get-EstadoAntivirus([int]$Estado) { @{ Ativo = ($Estado -band 0xF000) -eq 0x1000; Atualizado = ($Estado -band 0xF0) -eq 0 } }

    function Get-FabricanteAntivirus([string]$Nome) { if ($Nome -match 'Defender|Microsoft') { 'Microsoft' } else { ($Nome -split '\s+')[0] } }

    Add-Verificacao -Id protecao -Nome 'Proteção' -Icone shield_20_regular -Limite 15 -Coletar {
        $antivirus = @(try {
            foreach ($a in Get-CimInstance -Namespace root\SecurityCenter2 -ClassName AntiVirusProduct) {
                $e = Get-EstadoAntivirus $a.productState
                @{ Nome = $a.displayName; Ativo = $e.Ativo; Atualizado = $e.Atualizado }
            }
        } catch {})
        $mp = try { Get-MpComputerStatus -ErrorAction Stop } catch { $null }
        $firewall = @(try { Get-NetFirewallProfile -PolicyStore ActiveStore -ErrorAction Stop | ForEach-Object { "$($_.Enabled)" -eq 'True' } } catch {})
        # firewall de outra empresa desliga o do Windows: ele conta como ligado
        $outro = @(try { Get-CimInstance -Namespace root\SecurityCenter2 -ClassName FirewallProduct | Where-Object { (Get-EstadoAntivirus $_.productState).Ativo } } catch {})
        if ($outro.Count) { $firewall += $true }
        @{
            Antivirus = $antivirus; Firewall = $firewall
            DefenderModo = $mp.AMRunningMode; TempoReal = $mp.RealTimeProtectionEnabled; IdadeAssinatura = $mp.AntivirusSignatureAge
        }
    } -Avaliar {
        param($d)
        $lista = @($d.Antivirus | Where-Object { $_ })
        $sabe = $lista.Count -or $null -ne $d.TempoReal
        # o Defender passivo ou sem tempo real não protege, mesmo que apareça como ligado
        $defender = $null -ne $d.TempoReal -and $d.TempoReal -and "$($d.DefenderModo)" -notmatch 'Passive|EDR'
        $ativos = @($lista | Where-Object { $_.Ativo -and ($_.Nome -notmatch 'Defender' -or $null -eq $d.TempoReal -or $defender) })
        if (-not $lista.Count -and $defender) { $ativos = @(@{ Nome = 'Microsoft Defender'; Ativo = $true; Atualizado = $true }) }
        $fabricantes = @($ativos | ForEach-Object { Get-FabricanteAntivirus $_.Nome } | Sort-Object -Unique)
        $firewall = @($d.Firewall | Where-Object { $null -ne $_ })

        $graves = @(); $avisos = @()
        if ($sabe -and -not $ativos.Count) { $graves += 'Nenhum antivírus está protegendo o PC' }
        if ($firewall.Count -and $firewall -notcontains $true) { $graves += 'O firewall está desligado' }
        if ($defender -and $d.IdadeAssinatura -gt 7) { $avisos += "O antivírus está há $($d.IdadeAssinatura) dias sem atualizar" }
        if (@($ativos | Where-Object { $_.Nome -notmatch 'Defender' -and -not $_.Atualizado }).Count) { $avisos += 'O antivírus está desatualizado' }
        if ($fabricantes.Count -ge 2) { $avisos += 'Dois antivírus ativos ao mesmo tempo deixam o PC lento' }

        $problemas = @($graves) + @($avisos)
        $detalhe = ($lista | ForEach-Object { "$($_.Nome): $(if ($_.Ativo) { 'ligado' } else { 'desligado' })" }) -join "`n"
        if ($problemas.Count) {
            return New-Resultado -Id protecao -Estado $(if ($graves.Count) { 'urgente' } else { 'atencao' }) -Texto ($problemas -join '. ') -Detalhe $detalhe -Correcao abrirseguranca -Dados $d
        }
        if (-not $sabe -or -not $firewall.Count) { return New-Resultado -Id protecao -Estado naoverificado -Texto 'Não deu para conferir o antivírus e o firewall' -Motivo erro }
        New-Resultado -Id protecao -Estado certo -Texto 'Antivírus e firewall ligados' -Detalhe $detalhe -Dados $d
    }

    # ---------------- programas travando
    Add-Verificacao -Id travando -Nome 'Programas travando' -Icone warning_20_filled -Limite 15 -Coletar {
        @{ Falhas = @(foreach ($e in Get-Eventos -Max 500 -Filtro @{ LogName = 'Application'; ProviderName = 'Application Error'; Id = 1000; StartTime = (Get-Date).AddDays(-7) }) {
            @{ Programa = "$($e.Properties[0].Value)" -replace '^.*[\\/]'; Data = $e.TimeCreated }
        }) }
    } -Avaliar {
        param($d)
        $repetidos = @($d.Falhas | Where-Object { $_.Programa } | Group-Object { $_.Programa -replace '^.*[\\/]' } |
            Where-Object { $_.Count -ge 3 } | Sort-Object Count -Descending)
        if (-not $repetidos.Count) { return New-Resultado -Id travando -Estado certo -Texto 'Nenhum programa travando repetidamente' }
        $lista = @($repetidos | ForEach-Object { @{ Programa = $_.Name; Vezes = $_.Count } })
        $texto = "$($lista[0].Programa) travou $($lista[0].Vezes) vezes em 7 dias"
        if ($lista.Count -gt 1) { $texto += " (e mais $($lista.Count - 1))" }
        New-Resultado -Id travando -Estado atencao -Texto $texto -Dados @{ Programas = $lista } `
            -Detalhe (($lista | ForEach-Object { "$($_.Programa): $($_.Vezes) vezes" }) -join "`n")
    }

    # ---------------- equipamento
    # programas que abrem com o Windows e não foram desativados (mesmas fontes da tela Programas)
    function Get-QuantidadeInicializacao {
        $base = 'Software\Microsoft\Windows\CurrentVersion'
        $usuario = Get-ChaveUsuario
        $fontes = @(
            @("$usuario\$base\Run", "$usuario\$base\Explorer\StartupApproved\Run"),
            @("HKLM:\$base\Run", "HKLM:\$base\Explorer\StartupApproved\Run"),
            @("HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run", "HKLM:\$base\Explorer\StartupApproved\Run32")
        )
        $itens = @(foreach ($f in $fontes) {
            $k = Get-Item -LiteralPath $f[0] -ErrorAction SilentlyContinue
            if ($k) { foreach ($n in $k.GetValueNames()) { if ($n) { , @($n, $f[1]) } } }
        })
        $pasta = (Get-ItemProperty -LiteralPath "$usuario\$base\Explorer\Shell Folders" -ErrorAction SilentlyContinue).Startup
        foreach ($f in @(@($pasta, "$usuario\$base\Explorer\StartupApproved\StartupFolder"), @([Environment]::GetFolderPath('CommonStartup'), "HKLM:\$base\Explorer\StartupApproved\StartupFolder"))) {
            if ($f[0]) { $itens += @(Get-ChildItem -LiteralPath $f[0] -File -ErrorAction SilentlyContinue | Where-Object Name -ne 'desktop.ini' | ForEach-Object { , @($_.Name, $f[1]) }) }
        }
        @($itens | Where-Object {
            $v = (Get-ItemProperty -LiteralPath $_[1] -ErrorAction SilentlyContinue).($_[0])
            -not ($v -and $v.Length -gt 0 -and ($v[0] -band 1))
        }).Count
    }

    Add-Verificacao -Id equipamento -Nome 'Equipamento' -Icone ram_20_regular -Limite 15 -Coletar {
        $os = Get-CimInstance Win32_OperatingSystem
        $pentes = @(Get-CimInstance Win32_PhysicalMemory -ErrorAction SilentlyContinue | ForEach-Object {
            @{ GB = [math]::Round($_.Capacity / 1GB); Velocidade = [int]$_.Speed; Configurada = [int]$_.ConfiguredClockSpeed; Fabricante = "$($_.Manufacturer)".Trim() }
        })
        $disco = try {
            $n = (Get-Partition -DriveLetter $env:SystemDrive.TrimEnd(':') -ErrorAction Stop).DiskNumber
            switch (Get-ValorCim (Get-CimInstance -Namespace root\Microsoft\Windows\Storage -ClassName MSFT_PhysicalDisk -Filter "DeviceId='$n'") MediaType) { 3 { 'HDD' } 4 { 'SSD' } }
        } catch { $null }
        $bateria = $null
        if (Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue) {
            try {
                $cheia = (Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity | Select-Object -First 1).FullChargedCapacity
                $nova  = (Get-CimInstance -Namespace root\wmi -ClassName BatteryStaticData | Select-Object -First 1).DesignedCapacity
                if ($cheia -and $nova) { $bateria = [math]::Min(100, [int](100 * $cheia / $nova)) }
            } catch {}
        }
        $placas = @(Get-CimInstance Win32_VideoController | Where-Object { $_.Name -notmatch 'Remote|Virtual|Parsec|Mirage|DisplayLink|Meta ' })
        $placa = $placas | Sort-Object { if ($_.Name -match 'NVIDIA|Radeon|Arc') { 0 } else { 1 } } | Select-Object -First 1
        $dias = if ($placa.Name -match 'NVIDIA|Radeon|Arc' -and $placa.DriverDate) { [int]((Get-Date) - $placa.DriverDate).TotalDays }
        $hz = $null; $hzMax = $null
        $tela = $placas | Where-Object CurrentRefreshRate | Select-Object -First 1
        if ($tela) {
            $hz = [int]$tela.CurrentRefreshRate
            $filtro = "HorizontalResolution=$($tela.CurrentHorizontalResolution) AND VerticalResolution=$($tela.CurrentVerticalResolution)"
            $hzMax = [math]::Max($hz, [int](Get-CimInstance CIM_VideoControllerResolution -Filter $filtro -ErrorAction SilentlyContinue | Measure-Object RefreshRate -Maximum).Maximum)
        }
        @{
            MemoriaGB = [math]::Round($os.TotalVisibleMemorySize * 1KB / 1GB); Pentes = $pentes; DiscoSistema = $disco; BateriaPct = $bateria
            DriverVideoDias = $dias; VideoBasico = [bool]($placa.InfFilename -eq 'display.inf' -or $placa.Name -match 'Microsoft Basic')
            Hz = $hz; HzMax = $hzMax; Inicializacao = Get-QuantidadeInicializacao
        }
    } -Avaliar {
        param($d)
        # limites do Painel atual; "info" não conta como problema
        $itens = New-Object Collections.ArrayList
        function Somar($Id, $Estado, $Texto, $Tela) { [void]$itens.Add(@{ Id = $Id; Estado = $Estado; Texto = $Texto; Tela = $Tela }) }
        if ($d.DiscoSistema -eq 'HDD') { Somar hd atencao 'O Windows está num HD mecânico: um SSD deixa o PC bem mais rápido' $null }
        if ($d.MemoriaGB -and $d.MemoriaGB -lt 4) { Somar memoria atencao "Pouca memória: só $($d.MemoriaGB) GB" $null }
        elseif ($d.MemoriaGB -and $d.MemoriaGB -lt 8) { Somar memoria atencao "Memória no limite: $($d.MemoriaGB) GB" $null }
        if ($d.VideoBasico) { Somar video urgente 'A placa de vídeo está sem o driver do fabricante' jogos }
        elseif ($d.DriverVideoDias -gt 365) { Somar driver atencao 'Driver de vídeo com mais de 1 ano' jogos }
        if ($d.Hz -and $d.HzMax -gt $d.Hz) { Somar monitor atencao "O monitor está em $($d.Hz) Hz, mas aceita $($d.HzMax) Hz" jogos }
        if ($null -ne $d.BateriaPct -and $d.BateriaPct -lt 60) { Somar bateria atencao "A bateria segura só $($d.BateriaPct)% da carga original" $null }
        if ($d.Inicializacao -gt 8) { Somar inicializacao atencao "$($d.Inicializacao) programas abrem junto com o Windows" programas }
        $pentes = @($d.Pentes | Where-Object { $_ })
        $lentos = @($pentes | Where-Object { $_.Configurada -gt 0 -and $_.Configurada -lt $_.Velocidade })
        if ($lentos.Count) { Somar velocidade atencao "A memória roda a $($lentos[0].Configurada) MHz, abaixo dos $($lentos[0].Velocidade) MHz do pente" $null }
        if (@($pentes | ForEach-Object { $_.Velocidade } | Sort-Object -Unique).Count -gt 1 -or @($pentes | ForEach-Object { $_.Fabricante } | Where-Object { $_ -notmatch '^(Unknown|Undefined|0*)$' } | Sort-Object -Unique).Count -gt 1) {
            Somar pentes info 'Os pentes de memória são diferentes entre si' $null
        }

        $ordenados = @($itens | Where-Object { $_.Estado -eq 'urgente' }) + @($itens | Where-Object { $_.Estado -eq 'atencao' }) + @($itens | Where-Object { $_.Estado -eq 'info' })
        $problemas = @($ordenados | Where-Object { $_.Estado -ne 'info' })
        $estado = if (-not $problemas.Count) { 'certo' } else { $problemas[0].Estado }
        $texto = if (-not $problemas.Count) { 'Equipamento sem problemas' } else { $problemas[0].Texto }
        if ($problemas.Count -gt 1) { $texto += " (e mais $($problemas.Count - 1))" }
        New-Resultado -Id equipamento -Estado $estado -Texto $texto -Detalhe (($ordenados | ForEach-Object { $_.Texto }) -join "`n") -Dados @{ Itens = $ordenados }
    }

    # ---------------- atalhos por sintoma
    # ids ainda não registrados (lentidao, temperatura) são ignorados pelo Invoke-Verificacoes
    function Get-Sintomas {
        foreach ($s in @(
            @('seminternet', 'Sem internet', 'globe_20_regular',       @('internet', 'relogio')),
            @('semsom',      'Sem som',      'speaker_2_20_regular',   @('som', 'aparelhos')),
            @('naoimprime',  'Não imprime',  'print_20_regular',       @('impressora', 'internet')),
            @('naoatualiza', 'Não atualiza', 'arrow_sync_20_regular',  @('atualizacoes', 'espaco', 'internet', 'reinicio')),
            @('lento',       'PC lento',     'top_speed_20_regular',   @('lentidao', 'temperatura', 'disco', 'espaco', 'equipamento', 'reinicio', 'atualizacoes')),
            @('esquentando', 'Esquentando',  'temperature_20_regular', @('temperatura', 'lentidao'))
        )) { @{ Id = $s[0]; Nome = $s[1]; Icone = $s[2]; Verificacoes = $s[3] } }
    }
