# [parte] Lentidão e temperatura: medição (só leitura) e as duas verificações
    # diferença entre duas amostras de um contador; parado, ausente ou reiniciado é "não medido"
    function Get-Razao($Antes, $Depois, $BaseAntes, $BaseDepois) {
        if ($null -eq $Antes -or $null -eq $Depois -or $null -eq $BaseAntes -or $null -eq $BaseDepois) { return }
        $base = [double]$BaseDepois - [double]$BaseAntes
        $valor = [double]$Depois - [double]$Antes
        if ($base -le 0 -or $valor -lt 0) { return }
        $valor / $base
    }
    # contadores de 32 bits dão a volta e recomeçam do zero
    function Get-Volta($Antes, $Depois) { $d = [double]$Depois - [double]$Antes; if ($d -lt 0) { $d + 4294967296 } else { $d } }

    # Maior média de 20 s da resposta do disco, sem os 2 piores intervalos de cada janela (pico curto não conta).
    # Janela com menos da metade dos intervalos com leitura ou gravação não é medida.
    function Get-LatenciaSustentada([object[]]$Amostras, [int]$Intervalo) {
        $tamanho = [int][math]::Ceiling(20 / $Intervalo)
        $maior = $null
        for ($i = 0; $i + $tamanho -le $Amostras.Count; $i++) {
            $v = @($Amostras[$i..($i + $tamanho - 1)] | Where-Object { $null -ne $_ } | Sort-Object)
            if ($v.Count -lt $tamanho / 2) { continue }
            $v = @($v | Select-Object -First ($v.Count - [int][math]::Floor($tamanho * 0.2)))
            $media = ($v | Measure-Object -Average).Average
            if ($null -eq $maior -or $media -gt $maior) { $maior = $media }
        }
        $maior
    }

    function Get-GrupoProcesso([string]$Nome, [string[]]$Servicos) {
        $todos = @($Nome) + @($Servicos)
        $grupos = @{
            antivirus     = 'MsMpEng', 'NisSrv', 'MpDefenderCoreService', 'WinDefend', 'WdNisSvc', 'avp', 'AvastSvc', 'AVGSvc', 'ekrn', 'bdservicehost', 'vsserv', 'mcshield', 'ccSvcHst', 'NortonSvc', 'MBAMService', 'SophosFileScanner', 'coreServiceShell', 'PSANHost'
            windowsupdate = 'TiWorker', 'TrustedInstaller', 'MoUsoCoreWorker', 'wuauserv', 'UsoSvc', 'DoSvc', 'BITS'
            pesquisa      = 'SearchIndexer', 'SearchProtocolHost', 'SearchFilterHost', 'WSearch'
            telemetria    = 'CompatTelRunner', 'DeviceCensus', 'DiagTrack'
        }
        foreach ($g in 'antivirus', 'windowsupdate', 'pesquisa', 'telemetria') {
            if (@($todos | Where-Object { $grupos[$g] -contains $_ }).Count) { return $g }
        }
    }

    # Uso médio por programa entre a primeira e a última foto, somando por nome, grupo e serviços.
    # Sustentado: o que o programa manteve em pelo menos dois terços dos intervalos ($null com menos de três).
    # Cada foto: @{Tempo (100 ns); Processos=@(@{Id;Nome;Cpu;MemoriaMB})}; $Servicos: PID -> nomes dos serviços
    function Get-ProcessosSomados([object[]]$Fotos, [int]$Processadores, [hashtable]$Servicos) {
        $total = [double]($Fotos[-1].Tempo - $Fotos[0].Tempo) * $Processadores
        if ($total -le 0) { return }
        $intervalos = $Fotos.Count - 1
        $soma = @{}
        function Entrada($p) {
            $nome = $p.Nome -replace '#\d+$'
            $seus = @($Servicos[[int]$p.Id] | Where-Object { $_ } | Sort-Object)
            $grupo = Get-GrupoProcesso $nome $seus
            $chave = "$nome|$grupo|$($seus -join ',')"
            if (-not $soma[$chave]) { $soma[$chave] = @{ Nome = $nome; Grupo = $grupo; Servicos = $seus; Ids = @(); Cpu = 0.0; MemoriaMB = 0; Partes = (New-Object double[] $intervalos) } }
            $soma[$chave]
        }
        for ($i = 1; $i -le $intervalos; $i++) {
            $antes = @{}
            foreach ($p in $Fotos[$i - 1].Processos) { $antes[[int]$p.Id] = $p }
            $passou = [double]($Fotos[$i].Tempo - $Fotos[$i - 1].Tempo) * $Processadores
            foreach ($p in $Fotos[$i].Processos) {
                $a = $antes[[int]$p.Id]
                # quem não estava na foto anterior nasceu no meio: todo o tempo dele é deste intervalo
                $uso = if ($a -and ($a.Nome -replace '#\d+$') -eq ($p.Nome -replace '#\d+$')) { [double]$p.Cpu - [double]$a.Cpu } else { [double]$p.Cpu }
                if ($uso -gt 0) {
                    $e = Entrada $p
                    $e.Cpu += $uso
                    if ($passou -gt 0) { $e.Partes[$i - 1] += 100 * $uso / $passou }
                }
            }
        }
        foreach ($p in $Fotos[-1].Processos) { $e = Entrada $p; $e.MemoriaMB += $p.MemoriaMB; $e.Ids += [int]$p.Id }
        foreach ($e in $soma.Values) {
            $e.Cpu = [math]::Round(100 * $e.Cpu / $total, 1)
            $e.Sustentado = if ($intervalos -ge 3) { [math]::Round(@($e.Partes | Sort-Object -Descending)[[math]::Ceiling(2 * $intervalos / 3) - 1], 1) } else { $null }
            $e.Remove('Partes')
            $e
        }
    }

    # só a categoria: o caminho tem o nome da pessoa e não sai daqui
    function Get-OrigemDoPrograma([string]$Caminho) {
        if ($Caminho -match '\\Temp\\') { 'temporaria' } elseif ($Caminho -match '\\AppData\\') { 'appdata' }
    }

    function Read-Programa([int]$Id) {
        $p = Get-Process -Id $Id -ErrorAction SilentlyContinue
        if (-not $p) { return @{} }
        # sem admin o caminho de processo de outra conta vem vazio: fica sem conferir
        $caminho = $p.Path
        $assinatura = $null
        if (Get-OrigemDoPrograma $caminho) {
            $r = Invoke-ComLimite -Segundos 10 -Argumentos $caminho -Bloco { param($c) "$((Get-AuthenticodeSignature -LiteralPath $c).Status)" }
            if ($r.Respondeu) { $assinatura = @($r.Dados)[0] }
        }
        @{ Caminho = $caminho; Janela = $p.MainWindowHandle -ne [IntPtr]::Zero; Assinatura = $assinatura }
    }

    # janela, origem e assinatura, só de quem se manteve pesado
    function Add-DadosDoPrograma([object[]]$Processos, [scriptblock]$Ler = { param($id) Read-Programa $id }) {
        foreach ($e in $Processos) {
            if ($e.Sustentado -ge 20) {
                foreach ($id in $e.Ids) {
                    $d = & $Ler $id
                    if ($d.Janela) { $e.Janela = $true }
                    $origem = Get-OrigemDoPrograma $d.Caminho
                    # um sem assinatura basta: os outros do mesmo nome não o escondem
                    if (-not $origem -or $e.Assinado -eq $false) { continue }
                    $e.Origem = $origem
                    $e.Assinado = if ($d.Assinatura -eq 'Valid') { $true } elseif ($d.Assinatura -and $d.Assinatura -ne 'UnknownError') { $false } else { $null }
                }
            }
            $e
        }
    }

    # ---------------- WMI que não responde
    # Em PC lento o WMI às vezes trava: a consulta roda à parte, é abandonada no limite e o que já foi medido fica.
    $Global:LimiteWmi = 5
    function Invoke-ComLimite {
        param([scriptblock]$Bloco, [object[]]$Argumentos, [double]$Segundos)
        if (-not $Global:WmiSessao) { $Global:WmiSessao = [runspacefactory]::CreateRunspace(); $Global:WmiSessao.Open() }
        $ps = [powershell]::Create()
        $ps.Runspace = $Global:WmiSessao
        [void]$ps.AddScript($Bloco.ToString())
        foreach ($a in $Argumentos) { [void]$ps.AddArgument($a) }
        $h = $ps.BeginInvoke()
        if (-not $h.AsyncWaitHandle.WaitOne([int](1000 * $Segundos))) {
            # consulta presa não dá para interromper: larga a sessão junto com ela
            [void]$ps.BeginStop($null, $null)
            $Global:WmiSessao = $null
            return @{ Respondeu = $false }
        }
        $dados = try { $ps.EndInvoke($h) } catch { $null }
        $ps.Dispose()
        @{ Respondeu = $true; Dados = $dados }
    }

    function Close-SessaoWmi { if ($Global:WmiSessao) { $Global:WmiSessao.Dispose(); $Global:WmiSessao = $null } }

    # Depois da primeira consulta presa não se tenta mais o WMI. -Demorada: consulta que é lenta por natureza,
    # ganha mais tempo e não condena as outras se estourar.
    function Get-Wmi {
        param([scriptblock]$Consulta, [object[]]$Argumentos, [switch]$Demorada)
        if ($Global:WmiMudo) { return }
        $r = Invoke-ComLimite -Bloco $Consulta -Argumentos $Argumentos -Segundos $(if ($Demorada) { 2 * $Global:LimiteWmi } else { $Global:LimiteWmi })
        if (-not $r.Respondeu) { if (-not $Demorada) { $Global:WmiMudo = $true }; return }
        $r.Dados
    }

    function Get-Contador([string]$Classe, [string]$Campos, [string]$Onde) {
        Get-Wmi -Consulta { param($q) Get-CimInstance -Query $q -ErrorAction Stop } -Argumentos "SELECT $Campos FROM $Classe $Onde"
    }

    # programas sem WMI. Processo protegido não informa o tempo de processador e fica de fora.
    function Get-FotoSemWmi {
        @{
            Tempo     = [double][datetime]::UtcNow.Ticks
            Processos = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne 0 -and $_.Id -ne $PID } | ForEach-Object {
                $cpu = $_.TotalProcessorTime
                if ($null -ne $cpu) { @{ Id = $_.Id; Nome = $_.ProcessName; Cpu = [double]$cpu.Ticks; MemoriaMB = [int]($_.WorkingSet64 / 1MB) } }
            })
        }
    }

    # os rótulos SERVICE_NAME e PID do sc não são traduzidos
    function ConvertFrom-ScQueryex([string[]]$Linhas) {
        $servicos = @{}; $nome = $null
        foreach ($l in $Linhas) {
            if ($l -match '^SERVICE_NAME:\s*(.+?)\s*$') { $nome = $Matches[1] }
            elseif ($nome -and $l -match '^\s+PID\s*:\s*(\d+)') {
                $id = [int]$Matches[1]
                if ($id) { $servicos[$id] = @($servicos[$id] | Where-Object { $_ }) + $nome }
            }
        }
        $servicos
    }

    function Get-ServicosPorPid {
        $s = @{}
        foreach ($x in Get-Wmi -Consulta { Get-CimInstance Win32_Service -Filter 'ProcessId <> 0' -ErrorAction Stop } -Demorada) {
            $s[[int]$x.ProcessId] = @($s[[int]$x.ProcessId] | Where-Object { $_ }) + $x.Name
        }
        if (-not $s.Count) { try { $s = ConvertFrom-ScQueryex @(& "$env:SystemRoot\System32\sc.exe" queryex type= service bufsize= 262144) } catch {} }
        $s
    }

    # quanto demora uma gravação pequena que só termina quando chega no disco (o da pasta temporária)
    function Get-RespostaDisco {
        $arquivo = Join-Path $env:TEMP "turbopc-resposta-$([guid]::NewGuid().ToString('N')).tmp"
        try {
            $f = New-Object IO.FileStream($arquivo, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None, 4096,
                ([IO.FileOptions]::WriteThrough -bor [IO.FileOptions]::DeleteOnClose))
            try {
                $bloco = New-Object byte[] 4096
                $t = [Diagnostics.Stopwatch]::StartNew()
                $f.Write($bloco, 0, $bloco.Length)
                $f.Flush()
                $t.Elapsed.TotalMilliseconds
            } finally { $f.Dispose() }
        } catch {}
    }

    function Get-DiscoSemWmi([object[]]$Amostras, [int]$Intervalo) {
        $v = @($Amostras | Where-Object { $null -ne $_ })
        if (-not $v.Count) { return }
        $sustentado = Get-LatenciaSustentada $Amostras $Intervalo
        @{
            LeituraMs = $null; GravacaoMs = Get-Media $v
            SustentadoMs = if ($null -ne $sustentado) { [math]::Round($sustentado, 1) } else { $null }
            Fila = $null; Uso = $null; SemWmi = $true
        }
    }

    # os programas que mais aparecem nas falhas do WMI (evento 5858), só pelo nome e só os que ainda estão abertos
    function Get-ClientesWmi {
        $nomes = @{}
        foreach ($p in Get-Process -ErrorAction SilentlyContinue) { $nomes[[int]$p.Id] = $p.ProcessName }
        $total = @{}
        try {
            foreach ($e in Get-Eventos -Max 200 -Filtro @{ LogName = 'Microsoft-Windows-WMI-Activity/Operational'; Id = 5858; StartTime = (Get-Date).AddDays(-1) }) {
                $no = ([xml]$e.ToXml()).SelectSingleNode("//*[local-name()='ClientProcessId']")
                $id = [int]$no.InnerText
                if ($id -ne $PID -and $nomes[$id]) { $total[$nomes[$id]] = 1 + $total[$nomes[$id]] }
            }
        } catch {}
        $total.GetEnumerator() | Sort-Object { $_.Value } -Descending | Select-Object -First 3 |
            ForEach-Object { "$($_.Key) ($($_.Value) $(if ($_.Value -eq 1) { 'vez' } else { 'vezes' }))" }
    }

    function Get-Media($Valores) {
        $v = @($Valores | Where-Object { $null -ne $_ })
        if ($v.Count) { [math]::Round(($v | Measure-Object -Average).Average, 1) } else { $null }
    }
    # o valor do meio: diz o que foi sustentado, sem deixar uma rajada curta pesar
    function Get-Mediana($Valores) {
        $v = @($Valores | Where-Object { $null -ne $_ } | Sort-Object)
        if (-not $v.Count) { return }
        $meio = [int][math]::Floor($v.Count / 2)
        if ($v.Count % 2) { $v[$meio] } else { ($v[$meio - 1] + $v[$meio]) / 2 }
    }

    function Get-Amostra {
        @{
            Cpu    = Get-Contador Win32_PerfRawData_PerfOS_Processor 'Name,PercentProcessorTime,PercentDPCTime,PercentInterruptTime,Timestamp_Sys100NS' "WHERE Name='_Total'"
            Veloc  = Get-Contador Win32_PerfRawData_Counters_ProcessorInformation 'Name,PercentProcessorPerformance,PercentProcessorPerformance_Base,PerformanceLimitFlags,PercentPerformanceLimit' "WHERE Name='_Total'"
            # o contador formatado arredonda a resposta para zero: a conta é feita com o bruto
            Discos = Get-Contador Win32_PerfRawData_PerfDisk_PhysicalDisk 'Name,AvgDisksecPerRead,AvgDisksecPerRead_Base,AvgDisksecPerWrite,AvgDisksecPerWrite_Base,Frequency_PerfTime,PercentIdleTime,PercentIdleTime_Base,CurrentDiskQueueLength' "WHERE Name<>'_Total'"
            Mem    = Get-Contador Win32_PerfRawData_PerfOS_Memory 'AvailableMBytes,CommittedBytes,CommitLimit,PagesOutputPersec,Timestamp_PerfTime,Frequency_PerfTime' ''
        }
    }

    function Get-FotoProcessos {
        $lista = Get-Contador Win32_PerfRawData_PerfProc_Process 'Name,IDProcess,PercentProcessorTime,WorkingSetPrivate,Timestamp_Sys100NS' "WHERE IDProcess<>0 AND IDProcess<>$PID"
        if (-not $lista) { return }
        @{
            Tempo     = [double]$lista[0].Timestamp_Sys100NS
            Processos = @($lista | Where-Object { $_.Name -ne '_Total' } | ForEach-Object {
                @{ Id = $_.IDProcess; Nome = $_.Name; Cpu = [double]$_.PercentProcessorTime; MemoriaMB = [int]($_.WorkingSetPrivate / 1MB) }
            })
        }
    }

    # tela cheia (jogo ou apresentação), avisado pelo próprio Windows, sem olhar nome de janela
    function Test-TelaCheia {
        try {
            if (-not ('TurboPC.Tela' -as [type])) {
                Add-Type -Namespace TurboPC -Name Tela -MemberDefinition '[DllImport("shell32.dll")] public static extern int SHQueryUserNotificationState(out int estado);'
            }
            $estado = 0
            [void][TurboPC.Tela]::SHQueryUserNotificationState([ref]$estado)
            $estado -eq 2 -or $estado -eq 3
        } catch { $false }
    }

    $Global:PastasDeJogo = '(?i)\\(steamapps\\common|Epic Games|Riot Games|XboxGames|GOG Galaxy\\Games|[^\\]*minecraft[^\\]*)\\'
    # o nome sozinho não basta: programa de papel de parede também mora nessas pastas, mas quase não pesa.
    # O uso é do processador inteiro: num de 16 núcleos, um jogo pesado pode marcar só 4%.
    function Test-JogoNaLista([object[]]$Processos, [string[]]$DeJogos) {
        [bool]@($Processos | Where-Object { $DeJogos -contains $_.Nome -and $_.Cpu -ge 2 -and $_.MemoriaMB -ge 500 }).Count
    }

    function Test-JogoAberto([object[]]$Processos) {
        if (Test-TelaCheia) { return $true }
        $deJogos = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -match $Global:PastasDeJogo } | ForEach-Object { $_.ProcessName })
        Test-JogoNaLista -Processos $Processos -DeJogos $deJogos
    }

    function Get-EventosContados([object[]]$Filtros, [int]$Dias = 7) {
        $total = 0; $leu = $false
        foreach ($f in $Filtros) {
            try { $total += @(Get-Eventos -Max 100 -Filtro (@{ StartTime = (Get-Date).AddDays(-$Dias) } + $f)).Count; $leu = $true } catch {}
        }
        if ($leu) { $total }
    }

    # drivers que programas de medição e o antivírus reinstalam a cada vez que abrem
    $Global:ServicosPassageiros = '^(MpKsl|cpuz\d+)'

    # O que foi instalado ou atualizado nos últimos 7 dias. Só nomes de produto, nunca caminhos.
    function Get-Mudancas([string]$ChaveUsuario) {
        if (-not $ChaveUsuario) { $ChaveUsuario = Get-ChaveUsuario }
        $desde = (Get-Date).AddDays(-7)
        $campos = { param($e) $h = @{}; foreach ($c in ([xml]$e.ToXml()).Event.EventData.Data) { $h[$c.Name] = $c.'#text' }; $h }
        $lista = @(
            try {
                foreach ($e in Get-Eventos -Max 200 -Filtro @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WindowsUpdateClient'; Id = 19; StartTime = $desde }) {
                    $t = (& $campos $e).updateTitle
                    # definições do antivírus e apps da Store chegam todo dia e não explicam lentidão
                    if ($t -and $t -notmatch 'KB2267602|^[A-Z0-9]{12}-') { @{ Data = $e.TimeCreated; Tipo = 'atualizacao'; Nome = $t } }
                }
            } catch {}
            try {
                foreach ($e in Get-Eventos -Max 100 -Filtro @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-UserPnp'; Id = 20001; StartTime = $desde }) {
                    $n = (& $campos $e).DriverName
                    if ($n) { @{ Data = $e.TimeCreated; Tipo = 'driver'; Nome = $n -replace '^.*\\' } }
                }
            } catch {}
            try {
                foreach ($e in Get-Eventos -Max 200 -Filtro @{ LogName = 'System'; ProviderName = 'Service Control Manager'; Id = 7045; StartTime = $desde }) {
                    $n = (& $campos $e).ServiceName
                    if ($n -and $n -notmatch $Global:ServicosPassageiros) { @{ Data = $e.TimeCreated; Tipo = 'serviço'; Nome = $n -replace '^.*\\' } }
                }
            } catch {}
            $base = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
            foreach ($p in Get-ItemProperty "HKLM:\$base", "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*", "$ChaveUsuario\$base" -ErrorAction SilentlyContinue) {
                if (-not $p.DisplayName -or $p.SystemComponent -or $p.InstallDate -notmatch '^\d{8}$') { continue }
                $data = [datetime]::MinValue
                if ([datetime]::TryParseExact($p.InstallDate, 'yyyyMMdd', [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$data) -and $data -ge $desde.Date) {
                    @{ Data = $data; Tipo = 'programa'; Nome = $p.DisplayName }
                }
            }
        )
        # a mesma coisa registrada várias vezes conta uma, na data mais nova
        $vistos = @{}
        foreach ($m in $lista | Sort-Object { $_.Data } -Descending) { if (-not $vistos[$m.Nome]) { $vistos[$m.Nome] = 1; $m } }
    }

    function Get-Medicao {
        param([int]$Segundos = 60, [int]$Intervalo = 2, [scriptblock]$Progresso)
        $amostras = New-Object Collections.ArrayList
        $fotos = New-Object Collections.ArrayList
        $fotosSem = New-Object Collections.ArrayList
        $Global:WmiMudo = $false
        # perguntado já no começo: se o WMI travar no meio, o que não muda já foi lido
        # -Demorada: num PC lento a primeira consulta demora só para carregar, e isso não é WMI travado
        $os = Get-Wmi -Consulta { Get-CimInstance Win32_OperatingSystem -ErrorAction Stop } -Demorada
        # sem WMI, mede direto: a lista de programas vem do Get-Process e o disco de uma gravação de teste
        $amostrar = {
            $a = Get-Amostra
            if (-not $a.Discos) { $a.Teste = Get-RespostaDisco }
            [void]$amostras.Add($a)
        }
        $fotografar = {
            $f = Get-FotoProcessos
            if ($f) { [void]$fotos.Add($f) } else { [void]$fotosSem.Add((Get-FotoSemWmi)) }
        }
        # 10 leituras espalhadas pela medição, para a média valer com o PC em uso
        $leituraTemp = Start-LeituraTemperatura -Amostras 10 -IntervaloMs ($Segundos * 100)
        $relogio = [Diagnostics.Stopwatch]::StartNew()
        . $amostrar
        . $fotografar
        $proximaFoto = 10
        for ($n = 1; $n * $Intervalo -le $Segundos; $n++) {
            $espera = [int](1000 * ($n * $Intervalo - $relogio.Elapsed.TotalSeconds))
            if ($espera -gt 0) { Start-Sleep -Milliseconds $espera }
            . $amostrar
            # a lista de programas é a leitura mais cara: a cada 10 s basta para a média
            if ($n * $Intervalo -ge $proximaFoto -or ($n + 1) * $Intervalo -gt $Segundos) {
                . $fotografar
                $proximaFoto += 10
            }
            if ($Progresso) { $null = & $Progresso ([int](100 * $n * $Intervalo / $Segundos)) }
        }

        $uso = @(); $dpc = @(); $interrupcao = @(); $sobCarga = @(); $limites = @(); $motivo = $null
        $livre = @(); $comprometido = @(); $paginas = @()
        $discos = @{}
        for ($i = 1; $i -lt $amostras.Count; $i++) {
            $a = $amostras[$i - 1]; $b = $amostras[$i]
            $u = $null
            if ($a.Cpu -and $b.Cpu) {
                $ca = $a.Cpu[0]; $cb = $b.Cpu[0]
                $ocioso = Get-Razao $ca.PercentProcessorTime $cb.PercentProcessorTime $ca.Timestamp_Sys100NS $cb.Timestamp_Sys100NS
                if ($null -ne $ocioso) {
                    $u = [math]::Max(0, 100 * (1 - $ocioso)); $uso += $u
                    $dpc += 100 * (Get-Razao $ca.PercentDPCTime $cb.PercentDPCTime $ca.Timestamp_Sys100NS $cb.Timestamp_Sys100NS)
                    $interrupcao += 100 * (Get-Razao $ca.PercentInterruptTime $cb.PercentInterruptTime $ca.Timestamp_Sys100NS $cb.Timestamp_Sys100NS)
                }
            }
            # velocidade só interessa sob carga: parado, clock baixo é normal
            if ($a.Veloc -and $b.Veloc -and $u -ge 50) {
                $va = $a.Veloc[0]; $vb = $b.Veloc[0]
                $perf = Get-Razao $va.PercentProcessorPerformance $vb.PercentProcessorPerformance $va.PercentProcessorPerformance_Base $vb.PercentProcessorPerformance_Base
                if ($perf -gt 0) { $sobCarga += $perf }
                $limitado = [bool]$vb.PerformanceLimitFlags
                $limites += $limitado
                if ($limitado -and -not $motivo) { $motivo = 'flags 0x{0:X}' -f [long]$vb.PerformanceLimitFlags }
            }
            if ($a.Mem -and $b.Mem) {
                $ma = $a.Mem[0]; $mb = $b.Mem[0]
                if ($mb.AvailableMBytes) { $livre += [double]$mb.AvailableMBytes }
                if ($mb.CommitLimit) { $comprometido += 100 * $mb.CommittedBytes / $mb.CommitLimit }
                # nome diferente de $Segundos: o PowerShell não distingue maiúsculas e apagaria o parâmetro
                $passou = ([double]$mb.Timestamp_PerfTime - [double]$ma.Timestamp_PerfTime) / $mb.Frequency_PerfTime
                if ($passou -gt 0) { $paginas += (Get-Volta $ma.PagesOutputPersec $mb.PagesOutputPersec) / $passou }
            }
            foreach ($d in $b.Discos) {
                $x = $a.Discos | Where-Object { $_.Name -eq $d.Name }
                if (-not $x) { continue }
                if (-not $discos[$d.Name]) { $discos[$d.Name] = @{ Amostras = @(); Uso = @(); Fila = @(); Leitura = @(0, 0); Gravacao = @(0, 0) } }
                $s = $discos[$d.Name]
                $leituras = Get-Volta $x.AvgDisksecPerRead_Base $d.AvgDisksecPerRead_Base
                $gravacoes = Get-Volta $x.AvgDisksecPerWrite_Base $d.AvgDisksecPerWrite_Base
                $tl = (Get-Volta $x.AvgDisksecPerRead $d.AvgDisksecPerRead) / $d.Frequency_PerfTime * 1000
                $tg = (Get-Volta $x.AvgDisksecPerWrite $d.AvgDisksecPerWrite) / $d.Frequency_PerfTime * 1000
                $s.Leitura[0] += $tl; $s.Leitura[1] += $leituras
                $s.Gravacao[0] += $tg; $s.Gravacao[1] += $gravacoes
                $s.Amostras += , $(if ($leituras + $gravacoes -gt 0) { ($tl + $tg) / ($leituras + $gravacoes) } else { $null })
                $parado = Get-Razao $x.PercentIdleTime $d.PercentIdleTime $x.PercentIdleTime_Base $d.PercentIdleTime_Base
                if ($null -ne $parado) { $s.Uso += [math]::Max(0, 100 * (1 - $parado)) }
                $s.Fila += [double]$d.CurrentDiskQueueLength
            }
        }

        # vale o disco que mais demora
        $disco = $null
        $pior = $discos.Values | ForEach-Object { $_.Sustentado = Get-LatenciaSustentada $_.Amostras $Intervalo; $_ } |
            Sort-Object { if ($null -ne $_.Sustentado) { $_.Sustentado } else { -1 } }, { $_.Leitura[1] + $_.Gravacao[1] } -Descending | Select-Object -First 1
        if ($pior) {
            $disco = @{
                LeituraMs    = if ($pior.Leitura[1]) { [math]::Round($pior.Leitura[0] / $pior.Leitura[1], 1) } else { $null }
                GravacaoMs   = if ($pior.Gravacao[1]) { [math]::Round($pior.Gravacao[0] / $pior.Gravacao[1], 1) } else { $null }
                SustentadoMs = if ($null -ne $pior.Sustentado) { [math]::Round($pior.Sustentado, 1) } else { $null }
                Fila         = Get-Media $pior.Fila
                Uso          = Get-Media $pior.Uso
            }
        }

        # vale o que o WMI mediu; a gravação de teste entra se ele não mediu o suficiente
        if (-not $disco -or $null -eq $disco.SustentadoMs) {
            $semWmi = Get-DiscoSemWmi -Amostras @($amostras | Select-Object -Skip 1 | ForEach-Object { $_.Teste }) -Intervalo $Intervalo
            if ($semWmi -and (-not $disco -or $null -ne $semWmi.SustentadoMs)) { $disco = $semWmi }
        }

        # as duas listas de fotos não se misturam: nomes e relógios são diferentes
        $escolhidas = @(if ($fotos.Count -ge 2) { $fotos } else { $fotosSem })
        $processos = if ($escolhidas.Count -ge 2) { @(Get-ProcessosSomados -Fotos $escolhidas -Processadores ([Environment]::ProcessorCount) -Servicos (Get-ServicosPorPid) | Sort-Object { $_.Cpu } -Descending) } else { $null }
        if ($processos) { $processos = @(Add-DadosDoPrograma $processos) }

        $build = [int](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue).CurrentBuildNumber
        $tpm = $null; $kb = $null
        if ($build -ge 26100) {
            # a classe Win32_Tpm exige admin; o aparelho aparece para qualquer conta
            $aparelhos = @(Get-Wmi -Consulta { @(Get-CimInstance Win32_PnPEntity -Filter "PNPClass='SecurityDevices'" -ErrorAction Stop).Count } -Demorada)
            if ($aparelhos.Count) { $tpm = [bool]$aparelhos[0] }
            $kb = (@(Get-Wmi -Consulta { Get-CimInstance Win32_QuickFixEngineering -ErrorAction Stop } -Demorada).HotFixID -replace '\D' | Where-Object { $_ } | ForEach-Object { [long]$_ } | Measure-Object -Maximum).Maximum
        }
        # o @{} separa "nenhum antivírus listado" de "não deu para perguntar"
        $resposta = Get-Wmi -Consulta { @{ Lista = @(Get-CimInstance -Namespace root\SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction Stop) } } -Demorada
        $antivirus = if ($resposta) {
            @(@($resposta)[0].Lista | Where-Object { (Get-EstadoAntivirus $_.productState).Ativo } | ForEach-Object { Get-FabricanteAntivirus $_.displayName } | Sort-Object -Unique).Count
        } else { $null }
        $chave = Get-Wmi -Consulta ${function:Get-ChaveUsuario}
        if (-not $chave) { $chave = 'HKCU:' }
        $bitlocker = Get-EstadoBitLocker
        Close-SessaoWmi

        @{
            Segundos   = $Segundos
            Cpu        = if ($uso.Count) { @{ Media = Get-Media $uso; Pico = [math]::Round(($uso | Measure-Object -Maximum).Maximum, 1); Dpc = Get-Media $dpc; Interrupcao = Get-Media $interrupcao } } else { $null }
            Velocidade = @{
                SobCarga = Get-Media $sobCarga
                # sustentado: na maior parte do tempo sob carga, por pelo menos 10 s
                Limite   = if ($limites.Count * $Intervalo -ge 10) { @($limites | Where-Object { $_ }).Count -gt $limites.Count / 2 } else { $null }
                Motivo   = $motivo
            }
            Processos  = $processos
            Disco      = $disco
            Memoria    = if ($livre.Count) { @{ TotalMB = [int]($os.TotalVisibleMemorySize / 1KB); LivreMB = [int](Get-Media $livre); Comprometido = Get-Media $comprometido; PaginasSeg = Get-Mediana $paginas } } else { $null }
            Eventos    = @{
                Disco     = Get-EventosContados @(
                    @{ LogName = 'System'; ProviderName = 'disk'; Id = 7, 51, 52, 153 }, @{ LogName = 'System'; ProviderName = 'storahci'; Id = 129 },
                    @{ LogName = 'System'; ProviderName = 'stornvme'; Id = 129 }, @{ LogName = 'System'; ProviderName = 'Ntfs'; Id = 55 })
                LimiteCpu = Get-EventosContados @(@{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Processor-Power'; Id = 37 })
            }
            Mudancas   = @(Get-Mudancas "$chave")
            Temperatura = $(if ($leituraTemp) { ConvertTo-LeituraCpu @(Receive-LeituraTemperatura $leituraTemp 5000) })
            WmiMudo    = [bool]$Global:WmiMudo
            ClientesWmi = @(if ($Global:WmiMudo) { Get-ClientesWmi })
            Antivirus  = $antivirus
            Bitlocker  = $bitlocker
            EmJogo     = Test-JogoAberto $processos
            Build      = $build
            TemTpm     = $tpm
            KbMaisNovo = $kb
        }
    }

    Add-Verificacao -Id lentidao -Nome 'Por que está lento' -Icone top_speed_20_regular -Limite 90 -SobDemanda -Coletar {
        Get-Medicao -Segundos 60 -Intervalo 2
    } -Avaliar {
        param($d)
        if ($null -eq $d.Cpu -and $null -eq $d.Disco) { return New-Resultado -Id lentidao -Estado naoverificado -Texto 'Não deu para medir o PC' -Motivo erro }
        $causas = @(Get-CausasLentidao -Medicao $d)
        $faltou = @(
            if ($null -eq $d.Cpu) { 'processador' }
            if ($null -eq $d.Disco -or $null -eq $d.Disco.SustentadoMs) { 'disco' }
            if ($null -eq $d.Memoria) { 'memória' }
            if ($null -eq $d.Processos) { 'programas' }
            if ($d.Bitlocker -and -not $d.Bitlocker.Medido) { 'criptografia do disco' }
            if ($null -eq $d.Eventos -or $null -eq $d.Eventos.Disco) { 'registro do Windows' }
        )
        $detalhe = @($causas | ForEach-Object { "$($_.Texto) ($(if ($_.Confianca -eq 'provavel') { 'provável' } else { 'possível' })): $($_.Provas -join '; ')" })
        if ($faltou.Count) { $detalhe += "Não medido: $($faltou -join ', ')" }
        # programa em uso de propósito não é defeito: só se diz quem pesa
        $pesa = @(Get-Pesados $d.Processos | Where-Object { (Test-UsoDeProposito $_) -and -not (Test-Indesejado $_ $d.EmJogo) } | Select-Object -First 3)
        $quem = if ($pesa.Count) { "Quem mais pesa no processador: $(($pesa | ForEach-Object { "$($_.Nome) ($([math]::Round($_.Sustentado))%)" }) -join ', ')" }
        if ($quem) { $detalhe += $quem }
        $dados = @{ Causas = $causas; Medicao = $d; SemCausa = -not $causas.Count; QuemPesa = $pesa }
        if (-not $causas.Count) { return New-Resultado -Id lentidao -Estado certo -Texto $(if ($quem) { $quem } else { 'Não achamos a causa' }) -Detalhe ((@('Se ele não estava lento agora, meça de novo na hora em que estiver') + $detalhe) -join "`n") -Dados $dados }
        $primeira = $causas[0]
        $estado = if ($primeira.Id -eq 'disco' -and $primeira.Confianca -eq 'provavel') { 'urgente' } else { 'atencao' }
        $texto = if ($primeira.Confianca -eq 'provavel') { $primeira.Texto } else { "Pode ser: $($primeira.Texto)" }
        New-Resultado -Id lentidao -Estado $estado -Texto $texto -Detalhe ($detalhe -join "`n") -Dados $dados -Correcao $primeira.Correcao
    }

    # ---------------- temperatura (sem driver: o processador fica de fora)
    # uma linha por placa; conforme o driver vem "72" ou "71.30", sempre com ponto
    function ConvertFrom-TemperaturaNvidia([string]$Saida) {
        ($Saida -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^\d+(\.\d+)?$' } |
            ForEach-Object { [int][math]::Round([double]::Parse($_, [Globalization.CultureInfo]::InvariantCulture)) } | Measure-Object -Maximum).Maximum
    }
    function Get-TemperaturaNvidia {
        $exe = (Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
        if (-not $exe) { return }
        $info = New-Object Diagnostics.ProcessStartInfo $exe, '--query-gpu=temperature.gpu --format=csv,noheader,nounits'
        $info.UseShellExecute = $false; $info.CreateNoWindow = $true; $info.RedirectStandardOutput = $true
        $p = [Diagnostics.Process]::Start($info)
        try {
            if (-not $p.WaitForExit(3000)) { $p.Kill(); return }
            ConvertFrom-TemperaturaNvidia $p.StandardOutput.ReadToEnd()
        } finally { $p.Dispose() }
    }

    Add-Verificacao -Id temperatura -Nome 'Temperatura' -Icone temperature_20_regular -Limite 15 -Coletar {
        $discos = @(try {
            foreach ($d in Get-CimInstance -Namespace root\Microsoft\Windows\Storage -ClassName MSFT_PhysicalDisk -ErrorAction Stop) {
                # o contador de confiabilidade exige admin
                $t = try { ($d | Get-StorageReliabilityCounter -ErrorAction Stop).Temperature } catch { $null }
                @{ Tipo = switch (Get-ValorCim $d MediaType) { 3 { 'HDD' } 4 { 'SSD' } }; Temperatura = if ($t -gt 0) { [int]$t } else { $null } }
            }
        } catch {})
        $flags = (Get-Contador Win32_PerfRawData_Counters_ProcessorInformation 'Name,PerformanceLimitFlags' "WHERE Name='_Total'").PerformanceLimitFlags
        Close-SessaoWmi
        @{
            Processador = $(try { Get-TemperaturaCpu } catch { $null })
            Placa     = Get-TemperaturaNvidia
            Discos    = $discos
            LimiteCpu = @{ Flags = $flags; Eventos = Get-EventosContados @(@{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Processor-Power'; Id = 37 }) }
        }
    } -Avaliar {
        param($d)
        $lidos = @($d.Discos | Where-Object { $_ -and $null -ne $_.Temperatura })
        $cpu = if ($null -ne $d.Processador.Media) { $d.Processador }
        $dados = @{ Placa = $d.Placa; Discos = $lidos; LimiteCpu = $d.LimiteCpu; Processador = $cpu
                    PrecisaDriver = $(if ($d.Processador) { [bool]$d.Processador.PrecisaDriver } else { $true }) }
        if ($null -eq $d.Placa -and -not $lidos.Count -and -not $cpu) {
            return New-Resultado -Id temperatura -Estado naoverificado -Texto 'Não deu para ler a temperatura da placa de vídeo nem do disco' -Motivo erro -Dados $dados
        }
        $quente = @(); $muito = $d.Placa -ge 92
        if ($cpu) {
            $faixa = Get-FaixaCpu $cpu.Media $cpu.Limite
            if ($faixa -ne 'certo') { $quente += "Processador quente: $([math]::Round($cpu.Media)) °C" }
            if ($faixa -eq 'urgente') { $muito = $true }
        }
        if ($d.Placa -ge 85) { $quente += "Placa de vídeo quente: $($d.Placa) °C" }
        foreach ($x in $lidos) { if ($x.Tipo -eq 'SSD' -and $x.Temperatura -ge 70) { $quente += "SSD quente: $($x.Temperatura) °C" } }
        $leituras = @(
            if ($cpu) { "processador $([math]::Round($cpu.Media)) °C" }
            if ($null -ne $d.Placa) { "placa de vídeo $($d.Placa) °C" }
            foreach ($x in $lidos) { "disco $($x.Temperatura) °C" }
        )
        if ($quente.Count) {
            return New-Resultado -Id temperatura -Estado $(if ($muito) { 'urgente' } else { 'atencao' }) -Texto ($quente -join '. ') -Detalhe ($leituras -join ', ') -Dados $dados
        }
        New-Resultado -Id temperatura -Estado certo -Texto "Temperatura normal: $($leituras -join ', ')" -Dados $dados
    }
