# [parte] Verificações de internet, som, impressora, atualizações e relógio
    function Test-PcEmDominio { [bool](Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).PartOfDomain }

    # registro de quem está logado na tela (o técnico pode ter digitado a senha de admin dele)
    function Get-ChaveUsuario {
        $sessao = (Get-Process -Id $PID).SessionId
        $p = Get-CimInstance Win32_Process -Filter "Name='explorer.exe' AND SessionId=$sessao" -ErrorAction SilentlyContinue | Select-Object -First 1
        $sid = if ($p) { (Invoke-CimMethod -InputObject $p -MethodName GetOwnerSid -ErrorAction SilentlyContinue).Sid }
        if ($sid -and (Test-Path "Registry::HKEY_USERS\$sid")) { "Registry::HKEY_USERS\$sid" } else { 'HKCU:' }
    }

    # ---------------- internet
    $Global:AvisoTi = 'PC de empresa: esta configuração pode ser da TI.'

    # Adaptador virtual parado, ou ligado sem rota (Hyper-V, VirtualBox), não conta: vale a placa física ou uma VPN com rota
    function Get-EstadoRede([object[]]$Adaptadores) {
        $ligados = @($Adaptadores | Where-Object { $_.Ativo -and ($_.Fisico -or $_.Gateway) })
        $comIp = @($ligados | Where-Object { $_.Gateway -and @($_.Ips | Where-Object { $_ -and $_ -notmatch '^(169\.254\.|fe80:|127\.|0\.0\.0\.0)' }).Count })
        @{ Adaptador = $ligados.Count -gt 0; Ip = $comIp.Count -gt 0 }
    }

    function Get-Adaptadores {
        $fisicos = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | ForEach-Object { "$($_.InterfaceGuid)" })
        foreach ($i in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
            if ("$($i.NetworkInterfaceType)" -eq 'Loopback') { continue }
            $p = $i.GetIPProperties()
            @{
                Ativo   = "$($i.OperationalStatus)" -eq 'Up'
                Fisico  = $fisicos -contains $i.Id
                Gateway = @($p.GatewayAddresses | Where-Object { "$($_.Address)" -notin '0.0.0.0', '::' }).Count -gt 0
                Ips     = @($p.UnicastAddresses | ForEach-Object { "$($_.Address)" })
            }
        }
    }

    function Test-Dns([string]$Nome) {
        try {
            $a = [Net.Dns]::BeginGetHostAddresses($Nome, $null, $null)
            $a.AsyncWaitHandle.WaitOne(3000) -and @([Net.Dns]::EndGetHostAddresses($a)).Count -gt 0
        } catch { $false }
    }

    function Test-Porta([string]$Nome, [int]$Porta) {
        $c = New-Object Net.Sockets.TcpClient
        try {
            $a = $c.BeginConnect($Nome, $Porta, $null, $null)
            if (-not $a.AsyncWaitHandle.WaitOne(3000)) { return $false }
            $c.EndConnect($a)
            $true
        } catch { $false } finally { $c.Close() }
    }

    # a página de teste da Microsoft, pelo proxy do sistema: em rede com proxy o DNS e a porta direta podem falhar à toa
    function Test-PaginaInternet([string]$Endereco) {
        try {
            $pedido = [Net.HttpWebRequest]::Create($Endereco)
            $pedido.Timeout = 4000
            $pedido.Proxy = [Net.WebRequest]::GetSystemWebProxy()
            $pedido.Proxy.Credentials = [Net.CredentialCache]::DefaultCredentials
            $pedido.CachePolicy = New-Object Net.Cache.RequestCachePolicy ([Net.Cache.RequestCacheLevel]::NoCacheNoStore)
            $resposta = $pedido.GetResponse()
            try { (New-Object IO.StreamReader $resposta.GetResponseStream()).ReadToEnd() -match 'Microsoft Connect Test' } finally { $resposta.Close() }
        } catch { $false }
    }

    function Test-SaidaInternet([scriptblock]$Dns, [scriptblock]$Porta, [scriptblock]$Pagina) {
        $nome = [bool](& $Dns)
        $saida = $nome -and (& $Porta)
        if (-not $saida -and (& $Pagina)) { $nome = $true; $saida = $true }
        @{ Dns = $nome; Saida = $saida }
    }

    Add-Verificacao -Id internet -Nome 'Internet' -Icone globe_20_regular -Limite 15 -Coletar {
        $rede = Get-EstadoRede @(Get-Adaptadores)
        $teste = @{ Dns = $false; Saida = $false }
        if ($rede.Ip) {
            $teste = Test-SaidaInternet -Dns { Test-Dns 'www.msftconnecttest.com' } -Porta { Test-Porta 'www.msftconnecttest.com' 80 } `
                -Pagina { Test-PaginaInternet 'http://www.msftconnecttest.com/connecttest.txt' }
        }
        @{ Adaptador = $rede.Adaptador; Ip = $rede.Ip; Dns = $teste.Dns; Saida = $teste.Saida; Dominio = Test-PcEmDominio }
    } -Avaliar {
        param($d)
        $texto, $correcao =
            if (-not $d.Adaptador) { 'Nenhuma rede conectada', '' }
            elseif (-not $d.Ip)    { 'A rede está conectada, mas o PC não recebeu um endereço', 'netreset' }
            elseif (-not $d.Dns)   { 'O PC não consegue encontrar os endereços dos sites (DNS)', 'limpardns' }
            elseif (-not $d.Saida) { 'A rede está conectada, mas não chega na internet', 'netreset' }
        if (-not $texto) { return New-Resultado -Id internet -Estado certo -Texto 'Internet funcionando' -Dados $d }
        New-Resultado -Id internet -Estado $(if ($d.Dominio) { 'atencao' } else { 'urgente' }) -Texto $texto -Correcao $correcao -Dados $d `
            -Detalhe $(if ($d.Dominio) { $Global:AvisoTi })
    }

    # ---------------- som
    Add-Verificacao -Id som -Nome 'Som' -Icone speaker_2_20_regular -Limite 15 -Coletar {
        $servicos = @(foreach ($s in Get-Service -Name Audiosrv, AudioEndpointBuilder -ErrorAction SilentlyContinue) {
            @{ Nome = $s.Name; Rodando = "$($s.Status)" -eq 'Running'; Inicio = "$($s.StartType)" }
        })
        # saídas ligadas (DeviceState 1); lido do registro, que vale mesmo com o serviço parado
        $saidas = try {
            @(Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render' |
                Where-Object { ((Get-ItemProperty -LiteralPath $_.PSPath).DeviceState -band 0xF) -eq 1 }).Count
        } catch { $null }
        @{ Servicos = $servicos; Saidas = $saidas }
    } -Avaliar {
        param($d)
        $servicos = @($d.Servicos | Where-Object { $_ })
        if (-not $servicos.Count) { return New-Resultado -Id som -Estado naoverificado -Texto 'Não deu para ler os serviços de som' -Motivo erro }
        $parados = @($servicos | Where-Object { -not $_.Rodando })
        if ($parados.Count) {
            $texto = if (@($parados | Where-Object { $_.Inicio -eq 'Disabled' }).Count) { 'O som foi desligado no Windows (serviço desativado)' } else { 'O serviço de som está parado' }
            return New-Resultado -Id som -Estado atencao -Texto $texto -Detalhe (($parados | ForEach-Object { "$($_.Nome): parado, início $($_.Inicio)" }) -join "`n") -Correcao iniciarsom -Dados $d
        }
        if ($null -ne $d.Saidas -and $d.Saidas -eq 0) { return New-Resultado -Id som -Estado atencao -Texto 'Nenhuma saída de som ligada' -Dados $d }
        New-Resultado -Id som -Estado certo -Texto 'Som funcionando' -Dados $d
    }

    # ---------------- impressora
    function Test-ImpressoraFisica([string]$Nome, [string]$Driver, [string]$Porta) {
        -not ("$Nome|$Driver" -match '\bPDF\b|XPS|OneNote|\bFax\b' -or $Porta -match '^(PORTPROMPT|SHRFAX|nul):')
    }

    Add-Verificacao -Id impressora -Nome 'Impressora' -Icone print_20_regular -Limite 15 -Coletar {
        $rodando = "$((Get-Service -Name Spooler -ErrorAction SilentlyContinue).Status)" -eq 'Running'
        $lista = @(); $presos = 0
        if ($rodando) {
            $fisicas = @(Get-CimInstance Win32_Printer | Where-Object { Test-ImpressoraFisica $_.Name $_.DriverName $_.PortName })
            $lista = @(foreach ($p in $fisicas) {
                @{ Offline = [bool]$p.WorkOffline -or $p.DetectedErrorState -eq 9; Erro = @(4, 6, 7, 8, 10) -contains $p.DetectedErrorState }
            })
            if ($fisicas.Count) {
                $limite = (Get-Date).AddMinutes(-10)
                # 0x80 = já impresso (impressora configurada para guardar os documentos)
                $presos = @(Get-CimInstance Win32_PrintJob | Where-Object {
                    $_.TimeSubmitted -and $_.TimeSubmitted -lt $limite -and -not ($_.StatusMask -band 0x80) -and
                    @($fisicas.Name) -contains ($_.Name -replace ',\s*\d+$', '')
                }).Count
            }
        } else {
            # com o spooler parado o Windows não lista impressoras: vem do registro
            $lista = @(
                foreach ($k in Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Print\Printers' -ErrorAction SilentlyContinue) {
                    $p = Get-ItemProperty -LiteralPath $k.PSPath
                    if (Test-ImpressoraFisica $k.PSChildName $p.'Printer Driver' $p.Port) { @{ Offline = $false; Erro = $false } }
                }
                foreach ($k in Get-ChildItem "$(Get-ChaveUsuario)\Printers\Connections" -ErrorAction SilentlyContinue) { @{ Offline = $false; Erro = $false } }
            )
        }
        @{ Impressoras = $lista; SpoolerRodando = $rodando; TrabalhosPresos = $presos }
    } -Avaliar {
        param($d)
        $todas = @($d.Impressoras | Where-Object { $_ })
        if (-not $todas.Count) { return New-Resultado -Id impressora -Estado naoaplica -Texto 'Nenhuma impressora instalada' }
        if (-not $d.SpoolerRodando) { return New-Resultado -Id impressora -Estado atencao -Texto 'O serviço de impressão está parado' -Correcao printqueue -Dados $d }
        if ($d.TrabalhosPresos) {
            return New-Resultado -Id impressora -Estado atencao -Texto "Impressões presas na fila há mais de 10 minutos: $($d.TrabalhosPresos)" -Correcao printqueue -Dados $d
        }
        if (@($todas | Where-Object { $_.Erro }).Count) { return New-Resultado -Id impressora -Estado atencao -Texto 'A impressora está avisando um problema (papel, tinta ou tampa)' -Dados $d }
        if (@($todas | Where-Object { $_.Offline }).Count) { return New-Resultado -Id impressora -Estado atencao -Texto 'Há uma impressora desligada ou desconectada' -Dados $d }
        New-Resultado -Id impressora -Estado certo -Texto 'Impressora pronta' -Dados $d
    }

    # ---------------- atualizações
    # Eventos do Windows Update (19 = instalou, 20 = falhou): sobram só as falhas sem sucesso depois
    function Select-FalhasSemSucesso([object[]]$Eventos) {
        $sucesso = @{}
        foreach ($e in $Eventos) { if ($e.Id -eq 19 -and (-not $sucesso[$e.Pacote] -or $e.Data -gt $sucesso[$e.Pacote])) { $sucesso[$e.Pacote] = $e.Data } }
        foreach ($e in $Eventos) { if ($e.Id -eq 20 -and (-not $sucesso[$e.Pacote] -or $e.Data -gt $sucesso[$e.Pacote])) { @{ Codigo = $e.Codigo; Pacote = $e.Pacote } } }
    }

    # apps da Store aparecem no Windows Update com o código do produto na frente do nome
    $Global:PacoteDaLoja = '^[9X][A-Z0-9]{11}-'

    Add-Verificacao -Id atualizacoes -Nome 'Atualizações' -Icone arrow_sync_20_regular -Limite 15 -Coletar {
        $eventos = @(foreach ($e in Get-Eventos -Max 1000 -Filtro @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WindowsUpdateClient'; Id = 19, 20; StartTime = (Get-Date).AddDays(-30) }) {
            $campos = @{}
            foreach ($c in ([xml]$e.ToXml()).Event.EventData.Data) { $campos[$c.Name] = $c.'#text' }
            @{ Id = $e.Id; Data = $e.TimeCreated; Pacote = "$($campos.updateTitle)"; Codigo = $campos.errorCode }
        })
        $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
        @{ Falhas = @(Select-FalhasSemSucesso $eventos); Build = [int]$cv.CurrentBuildNumber; Dominio = Test-PcEmDominio }
    } -Avaliar {
        param($d)
        $falhas = @($d.Falhas | Where-Object { $_ })
        # falha de app da Store não é defeito do Windows Update: só aparece no detalhe
        $loja = @($falhas | Where-Object { $_.Pacote -match $Global:PacoteDaLoja } | Group-Object { $_.Pacote })
        $repetidas = @($falhas | Where-Object { $_.Pacote -notmatch $Global:PacoteDaLoja } | Group-Object { $_.Pacote } | Where-Object { $_.Count -ge 3 })
        $velho = $d.Build -gt 0 -and $d.Build -lt 22000
        $textos = @(); $detalhes = @()
        if ($repetidas.Count) {
            $textos += if ($repetidas.Count -eq 1) { "Uma atualização do Windows falhou $($repetidas[0].Count) vezes em 30 dias" } else { "$($repetidas.Count) atualizações do Windows falham repetidamente" }
            foreach ($g in $repetidas) { $detalhes += "$($g.Name): $($g.Count) falhas, código $($g.Group[-1].Codigo)" }
        }
        if ($velho) {
            $textos += 'O suporte gratuito do Windows 10 acabou'
            $detalhes += 'Sem o programa ESU (atualizações de segurança estendidas), o PC não recebe mais correções de segurança.'
        }
        foreach ($g in $loja) {
            $linha = "Aplicativo da Store $($g.Name -replace $Global:PacoteDaLoja): $($g.Count) falha(s), código $($g.Group[-1].Codigo)"
            if (@($g.Group | Where-Object { $_.Codigo -eq '0x80073d02' }).Count) { $linha += ' (estava aberto: feche o aplicativo e atualize pela Store)' }
            $detalhes += $linha
        }
        if (-not $textos.Count) { return New-Resultado -Id atualizacoes -Estado certo -Texto 'Nenhuma atualização do Windows falhando' -Detalhe ($detalhes -join "`n") -Dados $d }
        if ($d.Dominio) { $detalhes += 'PC de empresa: as atualizações podem ser controladas pela TI.' }
        New-Resultado -Id atualizacoes -Estado atencao -Texto ($textos -join '. ') -Detalhe ($detalhes -join "`n") -Dados $d `
            -Correcao $(if ($repetidas.Count) { 'wureset' })
    }

    # ---------------- relógio
    # Data é o cabeçalho Date do servidor, respondido mais ou menos no meio do pedido
    function Get-DiferencaRelogio([datetime]$Inicio, [datetime]$Fim, [string]$Data) {
        $servidor = [datetimeoffset]::Parse($Data, [Globalization.CultureInfo]::InvariantCulture).UtcDateTime
        $meio = $Inicio.ToUniversalTime().AddTicks([long](($Fim - $Inicio).Ticks / 2))
        [int][math]::Round(($meio - $servidor).TotalSeconds)
    }

    Add-Verificacao -Id relogio -Nome 'Relógio' -Icone history_20_regular -Limite 15 -Coletar {
        $diferenca = try {
            $pedido = [Net.HttpWebRequest]::Create('http://www.msftconnecttest.com/connecttest.txt')
            $pedido.Timeout = 5000
            $pedido.AllowAutoRedirect = $false
            $pedido.CachePolicy = New-Object Net.Cache.RequestCachePolicy ([Net.Cache.RequestCacheLevel]::NoCacheNoStore)
            $inicio = [datetime]::UtcNow
            $resposta = $pedido.GetResponse()
            $fim = [datetime]::UtcNow
            try { Get-DiferencaRelogio $inicio $fim $resposta.Headers['Date'] } finally { $resposta.Close() }
        } catch { $null }
        @{ DiferencaSegundos = $diferenca; Dominio = Test-PcEmDominio }
    } -Avaliar {
        param($d)
        if ($null -eq $d.DiferencaSegundos) { return New-Resultado -Id relogio -Estado naoverificado -Texto 'Não deu para comparar o relógio (sem resposta da internet)' -Motivo erro }
        $s = [math]::Abs($d.DiferencaSegundos)
        if ($s -lt 60) { return New-Resultado -Id relogio -Estado certo -Texto 'Relógio certo' -Dados $d }
        $quanto = if ($s -ge 7200) { "$([math]::Floor($s / 3600)) horas" } elseif ($s -ge 120) { "$([math]::Floor($s / 60)) minutos" } else { "$s segundos" }
        $detalhe = "Diferença: $($d.DiferencaSegundos) s em relação à internet."
        if ($d.Dominio) { $detalhe += "`n$($Global:AvisoTi)" }
        New-Resultado -Id relogio -Estado $(if ($s -ge 300) { 'urgente' } else { 'atencao' }) -Texto "O relógio do PC está errado em $quanto" -Detalhe $detalhe -Correcao timesync -Dados $d
    }
