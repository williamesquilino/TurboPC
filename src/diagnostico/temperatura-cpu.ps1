# [parte] Temperatura do processador: leitor opcional (PawnIO + LibreHardwareMonitor), só com permissão da pessoa
    # versões fixas, dos endereços oficiais, conferidas por SHA-256
    $Global:Leitor = @{
        Setup = @{ Nome = 'PawnIO_setup.exe'; Sha256 = '1F519A22E47187F70A1379A48CA604981C4FCF694F4E65B734AAA74A9FBA3032'
                   Url = 'https://github.com/namazso/PawnIO.Setup/releases/download/2.2.0/PawnIO_setup.exe' }
        Zip   = @{ Nome = 'LibreHardwareMonitor.zip'; Sha256 = '086D9F1B5A99E643EDC2CFAAAC16051685B551E4C5AC0B32A57C58C0E529C001'
                   Url = 'https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/releases/download/v0.9.6/LibreHardwareMonitor.zip' }
    }
    # Arquivos de Programas: só administrador grava, e o programa carrega a DLL com privilégio
    $Global:PastaLeitor = Join-Path $env:ProgramFiles 'TurboPC\leitor'
    $Global:TextoLeitor = 'Isto instala um leitor de sensores (o driver PawnIO e a biblioteca LibreHardwareMonitor) para ler a temperatura do processador. Dá para remover depois. Alguns anticheats de jogos podem bloquear o leitor ou o jogo.'

    # roda num PowerShell à parte: assim a DLL não fica presa no programa e dá para remover
    $Global:ScriptLeitor = @'
param([string]$Pasta, [int]$Amostras = 6, [int]$IntervaloMs = 500)
$ErrorActionPreference = 'Stop'
# só .NET aqui dentro: um comando pediria outra DLL a este mesmo resolvedor, sem fim
[AppDomain]::CurrentDomain.add_AssemblyResolve([ResolveEventHandler]{ param($s, $e) $f = $Pasta + '\' + $e.Name.Split(',')[0] + '.dll'; if ([IO.File]::Exists($f)) { [Reflection.Assembly]::LoadFrom($f) } })
[void][Reflection.Assembly]::LoadFrom((Join-Path $Pasta 'LibreHardwareMonitorLib.dll'))
$inv = [Globalization.CultureInfo]::InvariantCulture
$pc = New-Object LibreHardwareMonitor.Hardware.Computer
$pc.IsCpuEnabled = $true
try {
    $pc.Open()
    $cpu = @($pc.Hardware)[0]
    "N|$($cpu.Name)"
    for ($i = 0; $i -lt $Amostras; $i++) {
        Start-Sleep -Milliseconds $IntervaloMs
        $cpu.Update()
        $temps = @($cpu.Sensors | Where-Object { "$($_.SensorType)" -eq 'Temperature' -and $_.Value -gt 0 })
        $distancias = @($temps | Where-Object { $_.Name -like '*Distance to TjMax' })
        $temps = @($temps | Where-Object { $_.Name -notlike '*Distance to TjMax' })
        $principal = @(foreach ($nome in '*Tctl/Tdie*', 'CPU Package', 'Core Max') { $temps | Where-Object { $_.Name -like $nome } })[0]
        if (-not $principal) { $principal = $temps | Sort-Object Value -Descending | Select-Object -First 1 }
        if ($principal) { 'T|' + ([double]$principal.Value).ToString($inv) }
        # Intel: temperatura do núcleo mais a distância dá o limite do processador
        foreach ($d in $distancias) {
            $nucleo = $temps | Where-Object { $_.Name -eq ($d.Name -replace ' Distance to TjMax$') } | Select-Object -First 1
            if ($nucleo) { 'L|' + [math]::Round($nucleo.Value + $d.Value).ToString($inv); break }
        }
    }
} finally { $pc.Close() }
'@

    # ---------------- leitura
    function Test-PawnIO {
        $servico = Get-Service -Name PawnIO -ErrorAction SilentlyContinue
        # depois de removido o serviço fica parado até reiniciar: sozinho não conta
        [bool](($servico -and $servico.Status -eq 'Running') -or (Test-Path "$env:ProgramFiles\PawnIO"))
    }
    function Test-LeitorInstalado([string]$Pasta = $Global:PastaLeitor) {
        (Test-Path (Join-Path $Pasta 'LibreHardwareMonitorLib.dll')) -and (Test-Path (Join-Path $Pasta 'leitor.ps1')) -and (Test-PawnIO)
    }

    # devolve o processo lendo em segundo plano, ou $null sem o leitor
    function Start-LeituraTemperatura([int]$Amostras = 6, [int]$IntervaloMs = 500, [string]$Pasta = $Global:PastaLeitor) {
        if (-not (Test-LeitorInstalado $Pasta)) { return }
        try {
            $info = New-Object Diagnostics.ProcessStartInfo "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe",
                "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$Pasta\leitor.ps1`" -Pasta `"$Pasta`" -Amostras $Amostras -IntervaloMs $IntervaloMs"
            $info.UseShellExecute = $false; $info.CreateNoWindow = $true; $info.RedirectStandardOutput = $true
            $p = [Diagnostics.Process]::Start($info)
            @{ Processo = $p; Saida = $p.StandardOutput.ReadToEndAsync() }
        } catch {}
    }
    function Receive-LeituraTemperatura($Leitura, [int]$EsperaMs = 8000) {
        if (-not $Leitura) { return }
        try {
            if (-not $Leitura.Processo.WaitForExit($EsperaMs)) { $Leitura.Processo.Kill(); return }
            $Leitura.Saida.Result -split "`r?`n"
        } finally { $Leitura.Processo.Dispose() }
    }

    # limites publicados pela AMD; para Intel o próprio sensor informa
    function Get-LimiteCpu([string]$Nome) {
        switch -Regex ($Nome) {
            'Ryzen 5 5600X(?!3D)|Ryzen 5 5600G|Ryzen 7 5700G'                            { return 95 }
            'Ryzen 5 5600\b|Ryzen 7 (5700X3D|5700X|5800X3D|5800X)\b|Ryzen 9 (5900X|5950X)\b' { return 90 }
            'Ryzen (7 7800X3D|9 7900X3D|9 7950X3D)\b'                                    { return 89 }
            'Ryzen (5 7600X|7 7700X|9 7900X|9 7950X)\b'                                  { return 95 }
        }
    }

    # linhas "N|nome", "T|temperatura", "L|limite". Zero é não medido; com menos de 5 leituras não há média.
    function ConvertTo-LeituraCpu([string[]]$Linhas) {
        $inv = [Globalization.CultureInfo]::InvariantCulture
        $nome = $null; $limite = $null
        $valores = @(foreach ($l in $Linhas) {
            $tipo, $valor = "$l" -split '\|', 2
            $n = 0.0
            if ($tipo -eq 'N') { $nome = $valor }
            elseif ([double]::TryParse($valor, 'Float', $inv, [ref]$n)) {
                if ($tipo -eq 'T' -and $n -gt 0) { $n } elseif ($tipo -eq 'L' -and $n -gt 0) { $limite = [int]$n }
            }
        })
        $conhecido = Get-LimiteCpu $nome
        @{
            Nome = $nome; Amostras = $valores.Count; Limite = $(if ($conhecido) { $conhecido } else { $limite })
            Media = $(if ($valores.Count -ge 5) { [math]::Round(($valores | Measure-Object -Average).Average, 1) } else { $null })
            PrecisaDriver = $false
        }
    }

    function Get-TemperaturaCpu {
        param([scriptblock]$Instalado = { Test-LeitorInstalado },
              [scriptblock]$Ler = { Receive-LeituraTemperatura (Start-LeituraTemperatura) })
        if (-not (& $Instalado)) { return @{ Nome = $null; Amostras = 0; Limite = $null; Media = $null; PrecisaDriver = $true } }
        ConvertTo-LeituraCpu @(& $Ler)
    }

    # 85 é atenção; urgente é o limite do processador, ou 95 quando ele não é conhecido
    function Get-FaixaCpu([double]$Temperatura, $Limite) {
        $urgente = if ($Limite) { [double]$Limite } else { 95 }
        if ($Temperatura -ge $urgente) { 'urgente' } elseif ($Temperatura -ge [math]::Min(85, $urgente - 5)) { 'atencao' } else { 'certo' }
    }

    # ---------------- instalar e remover
    function Test-EhAdmin { ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }
    function Test-NomeAnticheat([string]$Nome) { $Nome -match '^(vgk|vgc|vgtray|FACEIT.*|EasyAntiCheat.*|BEService.*|BEDaisy|VALORANT.*)$' }
    # serviços, drivers e programas rodando; erro aqui impede a instalação
    function Get-AnticheatRodando {
        Add-Type -AssemblyName System.ServiceProcess
        $nomes = @([ServiceProcess.ServiceController]::GetServices() + [ServiceProcess.ServiceController]::GetDevices() |
            Where-Object { $_.Status -eq 'Running' } | ForEach-Object ServiceName) + @(Get-Process | ForEach-Object ProcessName)
        @($nomes | Where-Object { Test-NomeAnticheat $_ } | Sort-Object -Unique)
    }
    function Save-ArquivoOficial([string]$Url, [string]$Destino) {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        (New-Object Net.WebClient).DownloadFile($Url, $Destino)
    }
    function Invoke-Instalador([string]$Arquivo, [string]$Argumentos) {
        $p = Start-Process -FilePath $Arquivo -ArgumentList $Argumentos -PassThru -WindowStyle Hidden
        if (-not $p.WaitForExit(180000)) { return -1 }
        $p.ExitCode
    }

    function Install-LeitorTemperatura {
        param(
            [switch]$Confirmado,
            [string]$Pasta = $Global:PastaLeitor,
            [scriptblock]$Baixar = { param($url, $destino) Save-ArquivoOficial $url $destino },
            [scriptblock]$Executar = { param($arquivo, $argumentos) Invoke-Instalador $arquivo $argumentos },
            [scriptblock]$Hash = { param($arquivo) (Get-FileHash -LiteralPath $arquivo -Algorithm SHA256).Hash },
            [scriptblock]$Assinatura = { param($arquivo) "$((Get-AuthenticodeSignature -LiteralPath $arquivo).Status)" },
            [scriptblock]$PawnIOInstalado = { Test-PawnIO },
            [scriptblock]$Anticheat = { Get-AnticheatRodando },
            [scriptblock]$EhAdmin = { Test-EhAdmin }
        )
        function Dizer([bool]$ok, [string]$texto) { @{ Ok = $ok; Texto = $texto; PrecisaConfirmar = $false } }
        if (-not $Confirmado) { return @{ Ok = $false; Texto = $Global:TextoLeitor; PrecisaConfirmar = $true } }
        if (-not (& $EhAdmin)) { return Dizer $false 'Precisa abrir o TurboPC como administrador' }

        $marca = Join-Path $Pasta 'pawnio-do-turbopc.txt'
        $jaTinha = [bool](& $PawnIOInstalado)
        if ($jaTinha -and (Test-Path (Join-Path $Pasta 'LibreHardwareMonitorLib.dll')) -and (Test-Path (Join-Path $Pasta 'leitor.ps1'))) { return Dizer $true 'O leitor já está instalado' }
        try { $jogos = @(& $Anticheat) } catch { return Dizer $false 'Não deu para conferir se há anticheat rodando, então nada foi instalado' }
        if ($jogos.Count) { return Dizer $false "Há anticheat rodando ($($jogos -join ', ')). Feche o jogo e o anticheat, ou deixe sem o leitor" }

        $marcaJaExistia = Test-Path $marca
        $setup = Join-Path $Pasta $Global:Leitor.Setup.Nome
        $zip = Join-Path $Pasta $Global:Leitor.Zip.Nome
        try {
            [void][IO.Directory]::CreateDirectory($Pasta)
            $arquivos = @($Global:Leitor.Zip) + @(if (-not $jaTinha) { $Global:Leitor.Setup })
            foreach ($a in $arquivos) {
                $destino = Join-Path $Pasta $a.Nome
                $null = & $Baixar $a.Url $destino
                if ((& $Hash $destino) -ne $a.Sha256) { throw "o arquivo $($a.Nome) não confere com o original" }
            }
            if (-not $jaTinha -and (& $Assinatura $setup) -ne 'Valid') { throw 'a assinatura do instalador não é válida' }

            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $arquivo = [IO.Compression.ZipFile]::OpenRead($zip)
            try {
                # só as DLL da raiz do zip, pelo nome: nada sai da pasta
                foreach ($e in $arquivo.Entries | Where-Object { $_.FullName -eq $_.Name -and $_.Name -like '*.dll' }) {
                    [IO.Compression.ZipFileExtensions]::ExtractToFile($e, (Join-Path $Pasta $e.Name), $true)
                }
            } finally { $arquivo.Dispose() }
            [IO.File]::WriteAllText((Join-Path $Pasta 'leitor.ps1'), $Global:ScriptLeitor, (New-Object Text.UTF8Encoding $true))
            [IO.File]::Delete($zip)

            if (-not $jaTinha) {
                # a marca vem antes: se a instalação parar no meio, ainda dá para remover
                [IO.File]::WriteAllText($marca, 'instalado pelo TurboPC')
                $codigo = & $Executar $setup '-install -silent'
                if (0, 3010 -notcontains $codigo -or -not (& $PawnIOInstalado)) { throw "o instalador do PawnIO terminou com o código $codigo (se ele foi removido há pouco, reinicie o PC antes)" }
            }
            Dizer $true 'Leitor instalado'
        } catch {
            $erro = $_.Exception.Message
            # se o driver ficou instalado, a pasta fica para poder remover
            if (-not $marcaJaExistia -and ($jaTinha -or -not (& $PawnIOInstalado))) { Remove-Item -LiteralPath $Pasta -Recurse -Force -ErrorAction SilentlyContinue }
            Dizer $false "Não deu para instalar o leitor: $erro"
        }
    }

    function Uninstall-LeitorTemperatura {
        param(
            [string]$Pasta = $Global:PastaLeitor,
            [scriptblock]$Executar = { param($arquivo, $argumentos) Invoke-Instalador $arquivo $argumentos },
            [scriptblock]$Hash = { param($arquivo) (Get-FileHash -LiteralPath $arquivo -Algorithm SHA256).Hash },
            [scriptblock]$PawnIOInstalado = { Test-PawnIO },
            [scriptblock]$EhAdmin = { Test-EhAdmin }
        )
        function Dizer([bool]$ok, [string]$texto) { @{ Ok = $ok; Texto = $texto } }
        if (-not (& $EhAdmin)) { return Dizer $false 'Precisa abrir o TurboPC como administrador' }
        if (-not (Test-Path -LiteralPath $Pasta)) { return Dizer $true 'O leitor não está instalado' }

        $nosso = Test-Path (Join-Path $Pasta 'pawnio-do-turbopc.txt')
        if ($nosso -and (& $PawnIOInstalado)) {
            $setup = Join-Path $Pasta $Global:Leitor.Setup.Nome
            if (-not (Test-Path -LiteralPath $setup) -or (& $Hash $setup) -ne $Global:Leitor.Setup.Sha256) {
                return Dizer $false 'O instalador guardado não confere. Remova o PawnIO em Programas instalados'
            }
            $codigo = & $Executar $setup '-uninstall -silent'
            if (0, 3010 -notcontains $codigo) { return Dizer $false "Não deu para remover o PawnIO (código $codigo)" }
        }
        try { Remove-Item -LiteralPath $Pasta -Recurse -Force -ErrorAction Stop }
        catch { return Dizer $false 'Não deu para apagar a pasta do leitor. Feche o TurboPC e tente de novo' }
        if ($nosso) { Dizer $true 'Leitor removido. O serviço do PawnIO fica parado até o PC reiniciar' }
        else { Dizer $true 'Leitor removido. O PawnIO é de outro programa e continua instalado' }
    }
