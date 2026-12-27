# ARQUIVO GERADO pelo build.ps1 a partir da pasta src\. Não edite aqui: edite os arquivos em src\ e rode o build.
#Requires -Version 5.1
<#
    TurboPC - Otimizador para Windows 10/11
    Criado por William Silva Esquilino
    Feito para PCs antigos em ambiente corporativo: só aplica ajustes seguros,
    cria ponto de restauração antes e registra tudo em log.

    Uso:
      TurboPC.ps1                  -> abre a interface gráfica
      TurboPC.ps1 -Auto            -> executa o modo Recomendado sem interface (RMM/GPO)
      TurboPC.ps1 -Auto -Perfil Jogos   (Recomendado, Escritorio, Jogos, Maximo, Gpu)
      TurboPC.ps1 -Auto -Tasks temp,dns,visualfx
      TurboPC.ps1 -List            -> lista os IDs das tarefas
      TurboPC.ps1 -Verificar [-Saida relatorio.html]   -> só verifica e salva o relatório
                                      (sai com 0 = tudo certo, 1 = há problema, 2 = algo não verificado)
      -NoRestorePoint              -> não cria ponto de restauração
#>
param(
    [switch]$Auto,
    [string[]]$Tasks,
    [switch]$List,
    [switch]$NoRestorePoint,
    [switch]$NoPause,
    [switch]$Verificar,
    [string]$Saida,
    [ValidateSet('Recomendado','Escritorio','Jogos','Maximo','Gpu')][string]$Perfil = 'Recomendado'
)

$AppName    = 'TurboPC'
$AppAuthor  = 'William Silva Esquilino'
$AppVersion = '1.11.0'

# Quando compilado com ps2exe: um .exe com "Auto" no nome roda direto um modo (o nome do arquivo diz qual).
$ExePath    = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
$IsCompiled = $ExePath -notmatch '\\(powershell|pwsh|powershell_ise)\.exe$'
if ($IsCompiled -and [IO.Path]::GetFileNameWithoutExtension($ExePath) -match 'auto') {
    $Auto = $true
    $exeName = [IO.Path]::GetFileNameWithoutExtension($ExePath)
    $Perfil = if ($exeName -match 'jogo') { 'Jogos' } elseif ($exeName -match 'escrit') { 'Escritorio' } elseif ($exeName -match 'max') { 'Maximo' } else { 'Recomendado' }
}

# ---------------------------------------------------------------- elevação
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)

# -Verificar só lê: roda sem administrador, com o que der para ler
# $ModoLeituraSeNegar (a janela 2.0): quem nega a elevação segue só lendo, em vez de sair
$ModoLeitura = $false
if (-not $isAdmin -and -not $List -and -not $Verificar) {
    $argLine = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    if ($Auto)           { $argLine += ' -Auto' }
    if ($Tasks)          { $argLine += ' -Tasks ' + ($Tasks -join ',') }
    if ($NoRestorePoint) { $argLine += ' -NoRestorePoint' }
    if ($Perfil)         { $argLine += " -Perfil $Perfil" }
    if (-not $Auto)      { $argLine = '-WindowStyle Hidden ' + $argLine }
    try {
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argLine
    } catch {
        if ($ModoLeituraSeNegar) { $ModoLeitura = $true }
        else { Write-Host 'O TurboPC precisa ser executado como administrador.' -ForegroundColor Red }
    }
    if (-not $ModoLeitura) { exit }
}

$Global:TLogFile = $null
if (-not $Verificar -and -not $ModoLeitura) {
    $LogDir = Join-Path $env:ProgramData 'TurboPC\logs'
    if (-not (Test-Path $LogDir)) { New-Item -ItemType Directory -Path $LogDir -Force | Out-Null }
    $Global:TLogFile = Join-Path $LogDir ('TurboPC_{0}_{1}.log' -f $env:COMPUTERNAME, (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'))
}

# ---------------------------------------------------------------- biblioteca de tarefas
# Fica num scriptblock para poder ser carregada tanto na interface quanto na thread de execução.
$TaskLibrary = {

    $Global:TotalFreed = [int64]0

    # ---- consultas na carga, com limite de tempo
    # Num PC com o WMI parado, uma consulta CIM sem limite prende a carga. A primeira que estourar faz as outras nem
    # tentarem; aí valem as fontes sem CIM.
    $Global:CimMudo = $false
    function Invoke-CimComLimite {
        param([scriptblock]$Consulta, $Argumento, [double]$Segundos = 10)
        if ($Global:CimMudo) { return @{ Ok = $false } }
        if (-not $Global:CimSessao) { $Global:CimSessao = [runspacefactory]::CreateRunspace(); $Global:CimSessao.Open() }
        $ps = [powershell]::Create()
        $ps.Runspace = $Global:CimSessao
        [void]$ps.AddScript($Consulta.ToString()).AddArgument($Argumento)
        $h = $ps.BeginInvoke()
        if (-not $h.AsyncWaitHandle.WaitOne([int](1000 * $Segundos))) {
            [void]$ps.BeginStop($null, $null)
            $Global:CimSessao = $null
            $Global:CimMudo = $true
            return @{ Ok = $false }
        }
        try {
            $d = $ps.EndInvoke($h)
            @{ Ok = $true; Dados = $(if ($d.Count) { $d[0] }) }
        } catch { @{ Ok = $false } }
        finally { $ps.Dispose() }
    }

    # as mesmas respostas sem passar pelo WMI. Quem não sabe responder lança erro.
    function Add-TipoSemCim {
        if ('TurboPC.SemCim' -as [type]) { return }
        Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
namespace TurboPC {
    public static class SemCim {
        [DllImport("netapi32.dll", CharSet = CharSet.Unicode)] static extern int NetGetJoinInformation(string server, out IntPtr name, out int status);
        [DllImport("netapi32.dll")] static extern int NetApiBufferFree(IntPtr buffer);
        [DllImport("wtsapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool WTSQuerySessionInformationW(IntPtr server, int session, int info, out IntPtr buffer, out int bytes);
        [DllImport("wtsapi32.dll")] static extern void WTSFreeMemory(IntPtr buffer);
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct Tela {
            public int cb;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Nome;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Texto;
            public int Estado;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Id;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Chave;
        }
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplayDevicesW(string device, uint i, ref Tela tela, uint flags);
        public static int Juncao() {
            IntPtr nome; int estado;
            int erro = NetGetJoinInformation(null, out nome, out estado);
            if (erro != 0) throw new System.ComponentModel.Win32Exception(erro);
            NetApiBufferFree(nome);
            return estado;
        }
        public static string DaSessao(int sessao, int info) {
            IntPtr buffer; int bytes;
            if (!WTSQuerySessionInformationW(IntPtr.Zero, sessao, info, out buffer, out bytes)) throw new System.ComponentModel.Win32Exception();
            try { return Marshal.PtrToStringUni(buffer); } finally { WTSFreeMemory(buffer); }
        }
        public static string[] Placas() {
            List<string> nomes = new List<string>();
            Tela t = new Tela(); t.cb = Marshal.SizeOf(typeof(Tela));
            for (uint i = 0; EnumDisplayDevicesW(null, i, ref t, 0); i++) { if (!nomes.Contains(t.Texto)) nomes.Add(t.Texto); }
            return nomes.ToArray();
        }
    }
}
"@
    }
    function Get-FontesSemCim {
        @{
            Bateria = {
                Add-Type -AssemblyName System.Windows.Forms
                $s = [int][System.Windows.Forms.SystemInformation]::PowerStatus.BatteryChargeStatus
                if ($s -eq 255) { throw 'estado da bateria desconhecido' }
                -not ($s -band 128)
            }
            Video = { Add-TipoSemCim; [TurboPC.SemCim]::Placas() -join ' ' }
            Dominio = {
                Add-TipoSemCim
                $estado = [TurboPC.SemCim]::Juncao()
                if ($estado -eq 0) { throw 'junção desconhecida' }
                $estado -eq 3
            }
            # quem está na sessão em que o programa roda (a senha de admin do técnico não muda a sessão)
            Usuario = {
                Add-TipoSemCim
                $sessao = (Get-Process -Id $PID).SessionId
                $nome = [TurboPC.SemCim]::DaSessao($sessao, 5)
                if (-not $nome) {
                    if (Get-Process -Name explorer -ErrorAction SilentlyContinue) { throw 'há alguém logado em outra sessão' }
                    return
                }
                $completo = "$([TurboPC.SemCim]::DaSessao($sessao, 7))\$nome"
                $sid = (New-Object Security.Principal.NTAccount $completo).Translate([Security.Principal.SecurityIdentifier]).Value
                [pscustomobject]@{ Name = $completo; Sid = $sid }
            }
            Perfil = {
                param($sid)
                [Environment]::ExpandEnvironmentVariables((Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid" -ErrorAction Stop).ProfileImagePath)
            }
        }
    }

    # ---- usuário logado x conta que executa
    # Em PC de empresa o técnico digita a senha de admin dele: o app roda como o técnico, mas os ajustes "de usuário"
    # (HKCU) têm que ir para quem está logado na tela. Resolve-UserPath troca HKCU:\ pelo registro dessa pessoa.
    # Se não der para saber quem é, nenhum ajuste de usuário é feito.
    function Get-DadosDoPc {
        param(
            [scriptblock]$Cim = { param($consulta, $argumento) Invoke-CimComLimite $consulta $argumento },
            [hashtable]$SemCim = (Get-FontesSemCim),
            [scriptblock]$RegistroCarregado = { param($sid) Test-Path "Registry::HKEY_USERS\$sid" }
        )
        function Perguntar([scriptblock]$consulta, $argumento, [string]$fonte, $seNaoDer) {
            $r = & $Cim $consulta $argumento
            if ($r.Ok) { return $r.Dados }
            try { & $SemCim[$fonte] $argumento } catch { $seNaoDer }
        }
        $d = @{ SessionUser = $null; UserHive = $null; UsuarioDesconhecido = $false; TargetProfile = $env:USERPROFILE }
        # na dúvida, o lado cauteloso: notebook (não força energia) e domínio
        $d.IsLaptop = [bool](Perguntar { [bool](Get-CimInstance Win32_Battery -ErrorAction Stop) } $null Bateria $true)
        $placas = "$(Perguntar { (Get-CimInstance Win32_VideoController -ErrorAction Stop | ForEach-Object Name) -join ' ' } $null Video '')"
        $d.HasNvidia = $placas -match 'NVIDIA'
        $d.HasAmd = $placas -match 'AMD|Radeon'
        $d.IsDomain = [bool](Perguntar { [bool](Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).PartOfDomain } $null Dominio $true)

        $r = & $Cim {
            $console = (Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).UserName   # DOMINIO\usuario na tela
            $janelas = @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop)
            foreach ($p in $janelas) {
                $o = Invoke-CimMethod -InputObject $p -MethodName GetOwner -ErrorAction SilentlyContinue
                if (-not $o -or -not $o.User) { continue }
                $full = "$($o.Domain)\$($o.User)"
                if ($console -and $full -ne $console) { continue }
                $sid = (Invoke-CimMethod -InputObject $p -MethodName GetOwnerSid -ErrorAction SilentlyContinue).Sid
                if ($sid) { return @{ Usuario = [pscustomobject]@{ Name = $full; Sid = $sid }; HaAlguem = $true } }
            }
            @{ Usuario = $null; HaAlguem = [bool]($console -or $janelas.Count) }
        } $null
        if ($r.Ok -and $r.Dados.Usuario) { $d.SessionUser = $r.Dados.Usuario }
        elseif (-not ($r.Ok -and -not $r.Dados.HaAlguem)) {
            try {
                $d.SessionUser = & $SemCim.Usuario
                # o WMI viu alguém e a outra fonte não achou ninguém: não se sabe quem é
                if (-not $d.SessionUser -and $r.Ok) { $d.UsuarioDesconhecido = $true }
            } catch { $d.UsuarioDesconhecido = $true }
        }

        $sid = $d.SessionUser.Sid
        if ($sid -and $sid -ne [Security.Principal.WindowsIdentity]::GetCurrent().User.Value) {
            if (& $RegistroCarregado $sid) {
                $d.UserHive = $sid
                $perfil = Perguntar { param($s) (Get-CimInstance Win32_UserProfile -Filter "SID='$s'" -ErrorAction Stop).LocalPath } $sid Perfil $null
                if ($perfil) { $d.TargetProfile = $perfil }
            } else { $d.UsuarioDesconhecido = $true }
        }
        $d
    }

    $dadosDoPc = Get-DadosDoPc
    if ($Global:CimSessao) { $Global:CimSessao.Dispose(); $Global:CimSessao = $null }
    foreach ($nome in 'IsLaptop', 'HasNvidia', 'HasAmd', 'IsDomain', 'SessionUser', 'UserHive', 'UsuarioDesconhecido', 'TargetProfile') {
        Set-Variable -Name $nome -Value $dadosDoPc[$nome] -Scope Global
    }
    $Global:RunAs      = "$env:USERDOMAIN\$env:USERNAME"
    $Global:TargetUser = if ($Global:UsuarioDesconhecido) { 'usuário não identificado' } elseif ($Global:SessionUser) { $Global:SessionUser.Name } else { $Global:RunAs }

    $Global:SemUsuario = 'Não deu para saber quem está usando o PC, então nenhum ajuste de usuário é feito. Reinicie o PC e tente de novo.'
    # lugar que não existe: ler não acha nada e gravar não vai parar na conta de quem executa
    $Global:ChaveSemUsuario = 'Registry::HKEY_USERS\TurboPC-usuario-nao-identificado'
    function Test-TarefaDeUsuario($Tarefa) { "$($Tarefa.Action)" -match 'HKCU:|Resolve-UserPath' }

    function Resolve-UserPath([string]$Path) {
        if ($Global:UsuarioDesconhecido -and $Path -match '^HKCU:\\') { return "$($Global:ChaveSemUsuario)\$($Path.Substring(6))" }
        if (-not $Global:UserHive -or $Path -notmatch '^HKCU:\\') { return $Path }
        $rest = $Path.Substring(6)
        # HKCU\Software\Classes fica num arquivo separado do perfil (SID_Classes)
        if ($rest -match '^Software\\Classes(\\|$)') { return "Registry::HKEY_USERS\$($Global:UserHive)_Classes$($rest.Substring(16))" }
        "Registry::HKEY_USERS\$($Global:UserHive)\$rest"
    }

    function Write-TLog {
        param([string]$Message, [string]$Level = 'INFO')
        $line = '[{0}] {1,-4} {2}' -f (Get-Date -Format 'HH:mm:ss'), $Level, $Message
        if ($Global:TLogFile) { try { Add-Content -Path $Global:TLogFile -Value $line -Encoding UTF8 } catch {} }
        if ($Global:TQueue) {
            $Global:TQueue.Enqueue($line)
        } else {
            $color = switch ($Level) { 'OK' {'Green'} 'WARN' {'Yellow'} 'ERRO' {'Red'} 'STEP' {'Cyan'} default {'Gray'} }
            Write-Host $line -ForegroundColor $color
        }
    }

    # ---- desfazer: durante uma execução, cada mudança guarda antes o valor antigo em $Global:UndoItems
    function Add-UndoItem($Item, [string]$Key = '') {
        if ($null -eq $Global:UndoItems) { return }
        if ($Key) { if ($Global:UndoSeen.ContainsKey($Key)) { return }; $Global:UndoSeen[$Key] = 1 }
        [void]$Global:UndoItems.Add($Item)
    }
    function Add-UndoNote([string]$Text) {
        if ($null -ne $Global:UndoNotes -and $Global:UndoNotes -notcontains $Text) { [void]$Global:UndoNotes.Add($Text) }
    }

    function Set-Reg {
        param([string]$Path, [string]$Name, $Value, [string]$Type = 'DWord')
        $Path = Resolve-UserPath $Path
        if ($Path.StartsWith($Global:ChaveSemUsuario)) { throw $Global:SemUsuario }
        if ($null -ne $Global:UndoItems -and -not $Global:UndoSeen.ContainsKey("$Path|$Name")) {
            $vn = if ($Name -eq '(default)') { '' } else { $Name }
            $key = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
            # KX: a chave já existia? Se foi o TurboPC que criou, o desfazer apaga a chave inteira
            # S: o valor que o TurboPC gravou (o desfazer de política confere se ainda é ele)
            $rec = [ordered]@{ T = 'reg'; P = $Path; N = $Name; E = $false; KX = [bool]$key; S = $Value }
            if ($key -and ($key.GetValueNames() -contains $vn)) {
                $rec.E = $true
                $rec.K = "$($key.GetValueKind($vn))"
                $rec.V = $key.GetValue($vn, $null, 'DoNotExpandEnvironmentNames')
            }
            Add-UndoItem $rec "$Path|$Name"
        }
        try {
            if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
            New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force -ErrorAction Stop | Out-Null
        } catch {
            Write-TLog "  falha ao gravar $Path\$Name : $($_.Exception.Message)" 'WARN'
        }
    }

    function Set-Svc {
        param([string]$Name, [string]$Startup)
        $s = Get-Service -Name $Name -ErrorAction SilentlyContinue
        if (-not $s) { return }
        Add-UndoItem ([ordered]@{ T = 'svc'; N = $Name; S = "$($s.StartType)"; R = ($s.Status -eq 'Running') }) "svc|$Name"
        try {
            if ($Startup -eq 'Disabled' -and $s.Status -eq 'Running') { Stop-Service -Name $Name -Force -ErrorAction SilentlyContinue }
            Set-Service -Name $Name -StartupType $Startup -ErrorAction Stop
            Write-TLog "  serviço $Name -> $Startup"
        } catch {
            Write-TLog "  não foi possível alterar o serviço $Name ($($_.Exception.Message))" 'WARN'
        }
    }

    function Disable-TTask([string]$TaskPath, [string]$TaskName) {
        $st = Get-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction SilentlyContinue
        if (-not $st) { return }
        if ("$($st.State)" -ne 'Disabled') { Add-UndoItem ([ordered]@{ T = 'task'; P = $TaskPath; N = $TaskName }) "task|$TaskPath$TaskName" }
        $st | Disable-ScheduledTask -ErrorAction SilentlyContinue | Out-Null
    }

    function Save-PowerPlan {
        $g = [regex]::Match("$(powercfg /getactivescheme 2>$null)", '[0-9a-fA-F]{8}-[0-9a-fA-F-]{27}').Value
        if ($g) { Add-UndoItem ([ordered]@{ T = 'power'; G = $g }) 'power' }
    }

    function Get-ProfilePaths {
        Get-CimInstance Win32_UserProfile -ErrorAction SilentlyContinue |
            Where-Object { -not $_.Special -and $_.LocalPath -and (Test-Path $_.LocalPath) } |
            ForEach-Object { $_.LocalPath }
    }

    function Get-PathSize([string]$Path) {
        $s = (Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue |
              Measure-Object -Property Length -Sum).Sum
        if ($s) { [int64]$s } else { [int64]0 }
    }

    function Format-Size([int64]$Bytes) {
        if ($Bytes -ge 1GB) { '{0:N2} GB' -f ($Bytes / 1GB) }
        elseif ($Bytes -ge 1MB) { '{0:N1} MB' -f ($Bytes / 1MB) }
        else { '{0:N0} KB' -f ($Bytes / 1KB) }
    }

    # Apaga o conteúdo das pastas (ou os arquivos) informados; aceita curingas. Arquivos em uso são ignorados.
    function Clear-PathContents {
        param([string[]]$Paths)
        $freed = [int64]0
        foreach ($p in $Paths) {
            $items = Get-Item -Path $p -Force -ErrorAction SilentlyContinue |
                     Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) }
            foreach ($item in $items) {
                if ($item.PSIsContainer) {
                    $before = Get-PathSize $item.FullName
                    Get-ChildItem -LiteralPath $item.FullName -Force -ErrorAction SilentlyContinue |
                        Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } |
                        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
                    $after = Get-PathSize $item.FullName
                } else {
                    $before = [int64]$item.Length
                    Remove-Item -LiteralPath $item.FullName -Force -ErrorAction SilentlyContinue
                    $after = if (Test-Path -LiteralPath $item.FullName) { $before } else { 0 }
                }
                $freed += [math]::Max(0, $before - $after)
            }
        }
        $Global:TotalFreed += $freed
        return $freed
    }

    function Invoke-Exe([string]$File, [string]$Arguments) {
        Write-TLog "  executando: $File $Arguments"
        $p = Start-Process -FilePath $File -ArgumentList $Arguments -Wait -PassThru -WindowStyle Hidden
        return $p.ExitCode
    }

    function Find-Winget {
        $c = Get-Command winget.exe -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($c) { return $c.Source }
        # rodando como outro admin o alias pode não existir: usa o executável do pacote do Instalador de Aplicativo
        $pkg = Get-AppxPackage -Name Microsoft.DesktopAppInstaller -AllUsers -ErrorAction SilentlyContinue | Sort-Object Version -Descending | Select-Object -First 1
        if ($pkg -and (Test-Path "$($pkg.InstallLocation)\winget.exe")) { return "$($pkg.InstallLocation)\winget.exe" }
        $null
    }

    # NVIDIA Profile Inspector: grava as configurações do Painel de Controle NVIDIA direto no driver
    function Find-NvInspector {
        foreach ($root in "$env:ProgramFiles\WinGet\Packages", "$env:LOCALAPPDATA\Microsoft\WinGet\Packages") {
            $f = Get-ChildItem -Path $root -Filter nvidiaProfileInspector.exe -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($f) { return $f.FullName }
        }
        $null
    }

    # Executáveis de jogos instalados pela Steam e pela Epic
    function Get-GameExes {
        $dirs = @()
        $steam = (Get-ItemProperty (Resolve-UserPath 'HKCU:\Software\Valve\Steam') -ErrorAction SilentlyContinue).SteamPath
        if (-not $steam) { $steam = (Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' -ErrorAction SilentlyContinue).InstallPath }
        if ($steam -and (Test-Path "$steam\steamapps\libraryfolders.vdf")) {
            $libs = @($steam) + @(Select-String -Path "$steam\steamapps\libraryfolders.vdf" -Pattern '"path"\s+"(.+)"' | ForEach-Object { $_.Matches[0].Groups[1].Value -replace '\\\\', '\' })
            foreach ($l in ($libs | Sort-Object -Unique)) { $dirs += Get-ChildItem "$l\steamapps\common" -Directory -ErrorAction SilentlyContinue | ForEach-Object FullName }
        }
        $exes = @()
        foreach ($m in Get-ChildItem "$env:ProgramData\Epic\EpicGamesLauncher\Data\Manifests\*.item" -ErrorAction SilentlyContinue) {
            try {
                $j = Get-Content $m.FullName -Raw | ConvertFrom-Json
                if ($j.InstallLocation -and $j.LaunchExecutable) { $exes += Join-Path $j.InstallLocation $j.LaunchExecutable }
            } catch {}
        }
        $skip = 'unins|crash|report|redist|setup|install|vc_?redist|dxsetup|dotnet|helper|EasyAntiCheat|BEService|UnityCrashHandler|launcher_|update'
        foreach ($d in $dirs) {
            $exes += Get-ChildItem $d -Filter *.exe -Recurse -Depth 3 -ErrorAction SilentlyContinue |
                     Where-Object { $_.Name -notmatch $skip } | ForEach-Object FullName
        }
        @($exes | Where-Object { Test-Path $_ } | Sort-Object -Unique | Select-Object -First 400)
    }

    function New-TRestorePoint {
        Write-TLog '> Ponto de restauração' 'STEP'
        try {
            Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop
            # no máximo um por dia: cada ponto ocupa espaço e eles se acumulam (era o que enchia o 'Outros' do disco)
            $last = Get-ComputerRestorePoint -ErrorAction SilentlyContinue | ForEach-Object { $_.ConvertToDateTime($_.CreationTime) } | Sort-Object -Descending | Select-Object -First 1
            if ($last -and ((Get-Date) - $last).TotalHours -lt 24) {
                Write-TLog "  já existe um ponto de restauração de $($last.ToString('dd/MM HH:mm')): ele serve para voltar o PC, não precisa de outro hoje" 'OK'
                return
            }
            # versões antigas do TurboPC zeravam esse limite do Windows; volta ao padrão (um por dia)
            Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' -Name 'SystemRestorePointCreationFrequency' -ErrorAction SilentlyContinue
            Checkpoint-Computer -Description "TurboPC - antes da otimização" -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
            Write-TLog '  ponto de restauração criado' 'OK'
        } catch {
            Write-TLog "  não foi possível criar o ponto de restauração: $($_.Exception.Message)" 'WARN'
        }
    }

    $TTasks = @(
        # ======================= LIMPEZA =======================
        [pscustomobject]@{ Id='temp'; Cat='Limpeza'; Rec=$true; Warn=''
            Name='Arquivos temporários'
            Desc='Limpa a pasta Temp do Windows e de todos os usuários do PC. Arquivos em uso são ignorados.'
            Action={
                $paths = @("$env:windir\Temp")
                foreach ($p in Get-ProfilePaths) { $paths += "$p\AppData\Local\Temp" }
                $f = Clear-PathContents $paths
                Write-TLog "  liberado: $(Format-Size $f)" 'OK'
            } }

        [pscustomobject]@{ Id='wucache'; Cat='Limpeza'; Rec=$true; Warn=''
            Name='Cache do Windows Update'
            Desc='Apaga instaladores de atualizações já baixados e o cache de Otimização de Entrega. O Windows baixa de novo se precisar.'
            Action={
                foreach ($s in 'wuauserv','bits') { Stop-Service -Name $s -Force -ErrorAction SilentlyContinue }
                $f = Clear-PathContents @("$env:windir\SoftwareDistribution\Download")
                foreach ($s in 'bits','wuauserv') { Start-Service -Name $s -ErrorAction SilentlyContinue }
                try { Delete-DeliveryOptimizationCache -Force -ErrorAction Stop | Out-Null } catch {}
                Write-TLog "  liberado: $(Format-Size $f)" 'OK'
            } }

        [pscustomobject]@{ Id='browsercache'; Cat='Limpeza'; Rec=$true; Warn=''
            Name='Cache dos navegadores'
            Desc='Chrome, Edge, Brave e Firefox (todos os usuários). Apaga só o cache: senhas, favoritos, histórico e logins continuam.'
            Action={
                $paths = @()
                foreach ($p in Get-ProfilePaths) {
                    foreach ($b in 'Google\Chrome','Microsoft\Edge','BraveSoftware\Brave-Browser') {
                        $ud = "$p\AppData\Local\$b\User Data"
                        $paths += "$ud\*\Cache", "$ud\*\Code Cache", "$ud\*\GPUCache", "$ud\ShaderCache"
                    }
                    $paths += "$p\AppData\Local\Mozilla\Firefox\Profiles\*\cache2"
                }
                $f = Clear-PathContents $paths
                Write-TLog "  liberado: $(Format-Size $f)" 'OK'
            } }

        [pscustomobject]@{ Id='dumps'; Cat='Limpeza'; Rec=$true; Warn=''
            Name='Relatórios de erro e despejos de memória'
            Desc='Remove relatórios do Windows Error Reporting, minidumps e MEMORY.DMP de travamentos antigos.'
            Action={
                $paths = @("$env:windir\Minidump", "$env:windir\MEMORY.DMP", "$env:windir\LiveKernelReports\*.dmp",
                           "$env:ProgramData\Microsoft\Windows\WER\ReportArchive", "$env:ProgramData\Microsoft\Windows\WER\ReportQueue")
                foreach ($p in Get-ProfilePaths) {
                    $paths += "$p\AppData\Local\CrashDumps", "$p\AppData\Local\Microsoft\Windows\WER\ReportArchive"
                }
                $f = Clear-PathContents $paths
                Write-TLog "  liberado: $(Format-Size $f)" 'OK'
            } }

        [pscustomobject]@{ Id='dns'; Cat='Limpeza'; Rec=$true; Warn=''
            Name='Limpar cache de DNS'
            Desc='Resolve sites que não abrem ou abrem o endereço antigo depois de mudanças na rede.'
            Action={
                Clear-DnsClientCache -ErrorAction SilentlyContinue
                ipconfig /flushdns | Out-Null
                Write-TLog '  cache de DNS limpo' 'OK'
            } }

        [pscustomobject]@{ Id='recycle'; Cat='Limpeza'; Rec=$false; Warn='Apaga de vez o que está na Lixeira de TODOS os usuários.'
            Name='Esvaziar Lixeira'
            Desc='Esvazia a Lixeira da unidade do sistema.'
            Action={
                $f = Clear-PathContents @("$env:SystemDrive\`$Recycle.Bin\*")
                Clear-RecycleBin -Force -ErrorAction SilentlyContinue
                Write-TLog "  liberado: $(Format-Size $f)" 'OK'
            } }

        [pscustomobject]@{ Id='thumbcache'; Cat='Limpeza'; Rec=$true; Warn=''
            Name='Cache de miniaturas'
            Desc='Apaga as miniaturas de fotos e vídeos guardadas pelo Explorador. Ele recria só as que forem abertas de novo.'
            Action={
                $paths = @()
                foreach ($p in Get-ProfilePaths) { $paths += "$p\AppData\Local\Microsoft\Windows\Explorer\thumbcache_*.db" }
                $f = Clear-PathContents $paths
                Write-TLog "  liberado: $(Format-Size $f)" 'OK'
            } }

        [pscustomobject]@{ Id='appcache'; Cat='Limpeza'; Rec=$true; Warn=''
            Name='Cache de Teams, Discord, Slack, Spotify e Steam'
            Desc='Esses apps guardam GBs de cache que só crescem. Conversas, contas e configurações não são apagadas. Feche os apps antes.'
            Action={
                $paths = @()
                foreach ($p in Get-ProfilePaths) {
                    $r = "$p\AppData\Roaming"; $l = "$p\AppData\Local"
                    foreach ($app in "$r\Microsoft\Teams", "$r\discord", "$r\Slack", "$l\Steam\htmlcache",
                                     "$l\Packages\MSTeams_8wekyb3d8bbwe\LocalCache\Microsoft\MSTeams\EBWebView\*") {
                        $paths += "$app\Cache", "$app\Code Cache", "$app\GPUCache"
                    }
                    $paths += "$r\Microsoft\Teams\Service Worker\CacheStorage", "$l\Spotify\Data"
                }
                $f = Clear-PathContents $paths
                Write-TLog "  liberado: $(Format-Size $f)" 'OK'
            } }

        [pscustomobject]@{ Id='shadercache'; Cat='Limpeza'; Rec=$false
            Warn='Os jogos ficam com travadinhas nos primeiros minutos enquanto recriam o cache. Use depois de atualizar o driver de vídeo.'
            Name='Cache de shaders (DirectX, NVIDIA, AMD, Intel)'
            Desc='Resolve travadinhas e gráficos bugados que aparecem depois de trocar ou atualizar o driver de vídeo.'
            Action={
                $paths = @("$env:ProgramData\NVIDIA Corporation\NV_Cache")
                foreach ($p in Get-ProfilePaths) {
                    $l = "$p\AppData\Local"
                    $paths += "$l\D3DSCache", "$l\NVIDIA\DXCache", "$l\NVIDIA\GLCache", "$l\AMD\DxCache", "$l\AMD\DxcCache", "$l\AMD\GLCache", "$l\Intel\ShaderCache"
                }
                $f = Clear-PathContents $paths
                Write-TLog "  liberado: $(Format-Size $f)" 'OK'
            } }

        [pscustomobject]@{ Id='driverinstallers'; Cat='Limpeza'; Rec=$false; Warn=''
            Name='Instaladores de driver antigos'
            Desc='Esvazia as pastas C:\NVIDIA e C:\AMD, onde ficam os arquivos extraídos na instalação do driver de vídeo. O driver instalado não é afetado.'
            Action={
                $f = Clear-PathContents @("$env:SystemDrive\NVIDIA", "$env:SystemDrive\AMD")
                Write-TLog "  liberado: $(Format-Size $f)" 'OK'
            } }

        [pscustomobject]@{ Id='cleanmgr'; Cat='Limpeza'; Rec=$false
            Warn='Pode levar de 5 a 30 minutos. Apaga o Windows.old: depois não dá para voltar para a versão anterior do Windows.'
            Name='Limpeza de Disco completa do Windows'
            Desc='Roda a Limpeza de Disco do próprio Windows com todas as opções de sistema: instalações antigas do Windows, atualizações substituídas, logs de instalação e mais.'
            Action={
                $vc = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches'
                $skip = 'DownloadsFolder', 'Recycle Bin', 'BranchCache', 'Windows Defender'
                foreach ($k in Get-ChildItem $vc -ErrorAction SilentlyContinue) {
                    if ($skip -notcontains $k.PSChildName) { Set-Reg $k.PSPath 'StateFlags0777' 2 }
                }
                $free = { (Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'").FreeSpace }
                $before = & $free
                [void](Invoke-Exe "$env:windir\System32\cleanmgr.exe" '/sagerun:777')
                $f = [math]::Max([int64]0, [int64](& $free) - [int64]$before)
                $Global:TotalFreed += $f
                Write-TLog "  liberado: $(Format-Size $f)" 'OK'
            } }

        # ======================= DESEMPENHO =======================
        [pscustomobject]@{ Id='powerplan'; Cat='Desempenho'; Rec=(-not $Global:IsLaptop)
            Warn=$(if ($Global:IsLaptop) { 'Notebook detectado: gasta mais bateria. Indicado só para notebooks que ficam na tomada.' } else { '' })
            Name='Plano de energia Alto Desempenho'
            Desc='Impede que o processador fique "economizando" e travando o sistema. Faz bastante diferença em PCs fracos.'
            Action={
                Save-PowerPlan
                powercfg /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c 2>$null | Out-Null
                if ($LASTEXITCODE -eq 0) { Write-TLog '  plano Alto Desempenho ativado' 'OK'; return }
                $out = (powercfg /duplicatescheme 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c 2>$null) -join ' '
                if ($out -match '([0-9a-fA-F]{8}-[0-9a-fA-F-]{27})') {
                    powercfg /setactive $Matches[1] | Out-Null
                    Write-TLog '  plano Alto Desempenho criado e ativado' 'OK'
                } else {
                    Write-TLog '  este PC não permite trocar o plano de energia (Modern Standby)' 'WARN'
                }
            } }

        [pscustomobject]@{ Id='visualfx'; Cat='Desempenho'; Rec=$true; Warn=''
            Name='Efeitos visuais para desempenho'
            Desc='Desliga animações, sombras e transições, mas mantém as fontes suaves para não ficar feio. Vale após sair e entrar de novo.'
            Action={
                Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' 'VisualFXSetting' 3
                Set-Reg 'HKCU:\Control Panel\Desktop' 'UserPreferencesMask' ([byte[]](0x90,0x12,0x03,0x80,0x10,0x00,0x00,0x00)) 'Binary'
                Set-Reg 'HKCU:\Control Panel\Desktop' 'FontSmoothing' '2' 'String'
                Set-Reg 'HKCU:\Control Panel\Desktop' 'DragFullWindows' '0' 'String'
                Set-Reg 'HKCU:\Control Panel\Desktop\WindowMetrics' 'MinAnimate' '0' 'String'
                Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarAnimations' 0
                Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'ListviewShadow' 0
                Set-Reg 'HKCU:\Software\Microsoft\Windows\DWM' 'EnableAeroPeek' 0
                Write-TLog '  efeitos visuais ajustados' 'OK'
            } }

        [pscustomobject]@{ Id='transparency'; Cat='Desempenho'; Rec=$true; Warn=''
            Name='Desligar transparência'
            Desc='Remove o efeito de vidro da barra de tarefas e do menu Iniciar, que pesa em placas de vídeo integradas antigas.'
            Action={
                Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency' 0
                Write-TLog '  transparência desligada' 'OK'
            } }

        [pscustomobject]@{ Id='startupdelay'; Cat='Desempenho'; Rec=$true; Warn=''
            Name='Inicialização e menus mais rápidos'
            Desc='Tira o atraso artificial que o Windows coloca nos programas de inicialização e deixa os menus abrirem mais rápido.'
            Action={
                Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize' 'StartupDelayInMSec' 0
                Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize' 'WaitForIdleState' 0
                Set-Reg 'HKCU:\Control Panel\Desktop' 'MenuShowDelay' '100' 'String'
                Write-TLog '  atrasos removidos' 'OK'
            } }

        [pscustomobject]@{ Id='gamedvr'; Cat='Desempenho'; Rec=$true; Warn=''
            Name='Desativar Xbox Game Bar / gravação de jogos'
            Desc='Desliga a gravação em segundo plano do Game DVR, que consome CPU e disco à toa em PC de escritório.'
            Action={
                Set-Reg 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled' 0
                Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled' 0
                Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' 'AllowGameDVR' 0
                Write-TLog '  Game DVR desativado' 'OK'
            } }

        [pscustomobject]@{ Id='services'; Cat='Desempenho'; Rec=$true; Warn='Não use em PC de jogos: quebra o Game Pass, o app Xbox e o login Xbox de vários jogos.'
            Name='Desativar serviços inúteis no escritório'
            Desc='Serviços do Xbox, modo demonstração de loja, mapas offline e compartilhamento do Windows Media Player.'
            Action={
                foreach ($s in 'XblAuthManager','XblGameSave','XboxNetApiSvc','XboxGipSvc','RetailDemo','MapsBroker','WMPNetworkSvc') {
                    Set-Svc $s 'Disabled'
                }
                Write-TLog '  serviços ajustados' 'OK'
            } }

        [pscustomobject]@{ Id='suggestions'; Cat='Desempenho'; Rec=$true; Warn=''
            Name='Desligar dicas, sugestões e apps instalados sozinhos'
            Desc='Impede o Windows de instalar Candy Crush & cia., mostrar propaganda no menu Iniciar e ficar dando "dicas".'
            Action={
                $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
                foreach ($v in 'SilentInstalledAppsEnabled','SystemPaneSuggestionsEnabled','SoftLandingEnabled','PreInstalledAppsEnabled',
                               'OemPreInstalledAppsEnabled','SubscribedContent-338388Enabled','SubscribedContent-338389Enabled',
                               'SubscribedContent-353694Enabled','SubscribedContent-353696Enabled','SubscribedContent-310093Enabled',
                               'SubscribedContent-338387Enabled','RotatingLockScreenOverlayEnabled') {
                    Set-Reg $k $v 0
                }
                # "Vamos concluir a configuração do seu dispositivo" depois de atualizações
                Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement' 'ScoobeSystemSettingEnabled' 0
                Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableWindowsConsumerFeatures' 1
                Write-TLog '  sugestões desligadas' 'OK'
            } }

        [pscustomobject]@{ Id='bloat'; Cat='Desempenho'; Rec=$false
            Warn='Remove de todos os usuários. Não mexe em Calculadora, Fotos, Loja, Office, Teams nem Outlook. Não use em PC de jogos (remove o app Xbox).'
            Name='Remover apps inúteis pré-instalados'
            Desc='Xbox, Solitaire, Clipchamp, Notícias, Dicas, Hub de Comentários, Mixed Reality, Spotify, Disney+, jogos da King etc.'
            Action={
                $apps = 'Microsoft.BingNews','Microsoft.GamingApp','Microsoft.XboxApp','Microsoft.Xbox.TCUI','Microsoft.XboxGamingOverlay',
                        'Microsoft.XboxGameOverlay','Microsoft.XboxSpeechToTextOverlay','Microsoft.XboxIdentityProvider',
                        'Microsoft.MicrosoftSolitaireCollection','Microsoft.ZuneMusic','Microsoft.ZuneVideo','Microsoft.People',
                        'Microsoft.MixedReality.Portal','Microsoft.SkypeApp','Microsoft.GetHelp','Microsoft.Getstarted',
                        'Microsoft.WindowsFeedbackHub','Microsoft.549981C3F5F10','Clipchamp.Clipchamp','Microsoft.MicrosoftOfficeHub',
                        'MicrosoftCorporationII.MicrosoftFamily','Microsoft.3DBuilder','Microsoft.Microsoft3DViewer',
                        'king.com.*','SpotifyAB.SpotifyMusic','Disney.*','*.TikTok','*.Instagram','*.Facebook'
                $prov = @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue)
                foreach ($a in $apps) {
                    foreach ($p in @(Get-AppxPackage -AllUsers -Name $a -ErrorAction SilentlyContinue)) {
                        try { Remove-AppxPackage -Package $p.PackageFullName -AllUsers -ErrorAction Stop; Write-TLog "  removido: $($p.Name)" }
                        catch { Write-TLog "  não removido: $($p.Name)" 'WARN' }
                    }
                    foreach ($p in ($prov | Where-Object { $_.DisplayName -like $a })) {
                        try { Remove-AppxProvisionedPackage -Online -PackageName $p.PackageName -ErrorAction Stop | Out-Null } catch {}
                    }
                }
                Add-UndoNote 'Apps removidos não voltam sozinhos: se precisar de algum, instale de novo pela Microsoft Store.'
                Write-TLog '  remoção concluída' 'OK'
            } }

        [pscustomobject]@{ Id='backgroundapps'; Cat='Desempenho'; Rec=$false
            Warn='Pode atrasar notificações de apps da Loja (inclusive o novo Teams).'
            Name='Bloquear apps da Loja em segundo plano'
            Desc='Impede que apps da Microsoft Store fiquem rodando escondidos depois de fechados.'
            Action={
                Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' 'GlobalUserDisabled' 1
                Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' 'BackgroundAppGlobalToggle' 0
                Write-TLog '  apps em segundo plano bloqueados' 'OK'
            } }

        [pscustomobject]@{ Id='indexing'; Cat='Desempenho'; Rec=$false
            Warn='A pesquisa do Outlook e do Explorador fica bem mais lenta. Use só em PC com HDD que vive com disco a 100%.'
            Name='Desativar indexação da pesquisa'
            Desc='Desliga o serviço Windows Search, que fica lendo o disco o tempo todo.'
            Action={ Set-Svc 'WSearch' 'Disabled'; Write-TLog '  indexação desativada' 'OK' } }

        [pscustomobject]@{ Id='hibernate'; Cat='Desempenho'; Rec=$false
            Warn='Desliga a hibernação e a Inicialização Rápida. Em notebook, perde a opção Hibernar.'
            Name='Desativar hibernação'
            Desc='Apaga o hiberfil.sys e libera alguns GB no C: (o tamanho depende da RAM).'
            Action={
                if ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -ErrorAction SilentlyContinue).HibernateEnabled -eq 1) { Add-UndoItem ([ordered]@{ T = 'hib' }) 'hib' }
                powercfg /hibernate off | Out-Null
                Write-TLog '  hibernação desativada' 'OK'
            } }

        [pscustomobject]@{ Id='browserbg'; Cat='Desempenho'; Rec=$true; Warn='O Edge e o Chrome vão mostrar "Gerenciado pela sua organização". É normal, é assim que a configuração é aplicada.'
            Name='Navegadores não ficam abertos escondidos'
            Desc='Impede o Edge e o Chrome de continuarem rodando depois de fechados e de abrirem junto com o Windows (Inicialização Turbo). Economiza bastante RAM.'
            Action={
                # navegador que já tem política da empresa (bloqueio de sites, extensões...) fica como está: quem manda nele é a GPO
                $mine = 'StartupBoostEnabled', 'BackgroundModeEnabled'
                foreach ($br in @(@{ N = 'Edge'; P = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; V = $mine },
                                  @{ N = 'Chrome'; P = 'HKLM:\SOFTWARE\Policies\Google\Chrome'; V = @('BackgroundModeEnabled') })) {
                    $k = Get-Item -LiteralPath $br.P -ErrorAction SilentlyContinue
                    $other = @(if ($k) { @($k.GetValueNames() | Where-Object { $mine -notcontains $_ }) + @($k.GetSubKeyNames()) })
                    if ($other.Count) { Write-TLog "  $($br.N) já tem políticas da empresa: não foi alterado" 'WARN'; continue }
                    foreach ($v in $br.V) { Set-Reg $br.P $v 0 }
                    Write-TLog "  $($br.N) sem segundo plano" 'OK'
                }
            } }

        # ======================= PRIVACIDADE =======================
        [pscustomobject]@{ Id='telemetry'; Cat='Privacidade'; Rec=$true; Warn=''
            Name='Reduzir telemetria'
            Desc='Desliga o serviço de coleta de dados (DiagTrack) e tarefas agendadas que pesam no PC, como o Compatibility Appraiser.'
            Action={
                Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' 0
                Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection' 'AllowTelemetry' 0
                Set-Svc 'DiagTrack' 'Disabled'
                Set-Svc 'dmwappushservice' 'Disabled'
                $sched = @(
                    @('\Microsoft\Windows\Application Experience\', 'Microsoft Compatibility Appraiser'),
                    @('\Microsoft\Windows\Application Experience\', 'ProgramDataUpdater'),
                    @('\Microsoft\Windows\Customer Experience Improvement Program\', 'Consolidator'),
                    @('\Microsoft\Windows\Customer Experience Improvement Program\', 'UsbCeip'),
                    @('\Microsoft\Windows\DiskDiagnostic\', 'Microsoft-Windows-DiskDiagnosticDataCollector')
                )
                foreach ($t in $sched) { Disable-TTask $t[0] $t[1] }
                Write-TLog '  telemetria reduzida' 'OK'
            } }

        [pscustomobject]@{ Id='adsid'; Cat='Privacidade'; Rec=$true; Warn=''
            Name='Desativar ID de anúncios'
            Desc='Impede que apps usem um identificador para mostrar propaganda personalizada.'
            Action={
                Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' 'Enabled' 0
                Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo' 'DisabledByGroupPolicy' 1
                Write-TLog '  ID de anúncios desativado' 'OK'
            } }

        [pscustomobject]@{ Id='activity'; Cat='Privacidade'; Rec=$true; Warn=''
            Name='Desativar histórico de atividades'
            Desc='Para de registrar e enviar tudo o que é aberto no PC (linha do tempo).'
            Action={
                $k = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'
                Set-Reg $k 'EnableActivityFeed' 0
                Set-Reg $k 'PublishUserActivities' 0
                Set-Reg $k 'UploadUserActivities' 0
                Write-TLog '  histórico de atividades desativado' 'OK'
            } }

        [pscustomobject]@{ Id='websearch'; Cat='Privacidade'; Rec=$true; Warn=''
            Name='Tirar pesquisa do Bing do menu Iniciar'
            Desc='A pesquisa do Iniciar passa a procurar só no PC. Fica mais rápida e não manda o que é digitado para a internet.'
            Action={
                Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' 'BingSearchEnabled' 0
                Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' 'CortanaConsent' 0
                Set-Reg 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' 'DisableSearchBoxSuggestions' 1
                Write-TLog '  pesquisa web removida do Iniciar' 'OK'
            } }

        [pscustomobject]@{ Id='widgets'; Cat='Privacidade'; Rec=$true; Warn=''
            Name='Desativar Widgets / Notícias e Interesses'
            Desc='Remove o painel de notícias e clima da barra de tarefas, que fica carregando conteúdo da internet.'
            Action={
                Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' 'AllowNewsAndInterests' 0
                Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Feeds' 'EnableFeeds' 0
                Write-TLog '  widgets desativados' 'OK'
            } }

        [pscustomobject]@{ Id='copilot'; Cat='Privacidade'; Rec=$false; Warn=''
            Name='Desativar Copilot do Windows'
            Desc='Esconde o Copilot da barra de tarefas via política.'
            Action={
                Set-Reg 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot' 'TurnOffWindowsCopilot' 1
                Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot' 'TurnOffWindowsCopilot' 1
                Write-TLog '  Copilot desativado' 'OK'
            } }

        [pscustomobject]@{ Id='recall'; Cat='Privacidade'; Rec=$true; Warn=''
            Name='Desativar Recall'
            Desc='Impede o Windows 11 de tirar "fotos" da tela o tempo todo para a busca com IA. Só existe em PCs Copilot+, nos outros não muda nada.'
            Action={
                Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'DisableAIDataAnalysis' 1
                Set-Reg 'HKCU:\Software\Policies\Microsoft\Windows\WindowsAI' 'DisableAIDataAnalysis' 1
                Write-TLog '  Recall desativado' 'OK'
            } }

        [pscustomobject]@{ Id='cortana'; Cat='Privacidade'; Rec=$true; Warn=''
            Name='Desativar Cortana'
            Desc='Desliga a assistente no Windows 10, que fica carregada na memória sem ninguém usar.'
            Action={
                Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search' 'AllowCortana' 0
                Write-TLog '  Cortana desativada' 'OK'
            } }

        [pscustomobject]@{ Id='feedback'; Cat='Privacidade'; Rec=$true; Warn=''
            Name='Sem pedidos de feedback e "experiências personalizadas"'
            Desc='Para os pop-ups pedindo avaliação do Windows e o uso dos dados de diagnóstico para mostrar dicas e propaganda.'
            Action={
                Set-Reg 'HKCU:\Software\Microsoft\Siuf\Rules' 'NumberOfSIUFInPeriod' 0
                Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'DoNotShowFeedbackNotifications' 1
                Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy' 'TailoredExperiencesWithDiagnosticDataEnabled' 0
                Set-Reg 'HKCU:\Software\Policies\Microsoft\Windows\CloudContent' 'DisableTailoredExperiencesWithDiagnosticData' 1
                Write-TLog '  feedback e experiências personalizadas desligados' 'OK'
            } }

        # ======================= JOGOS =======================
        [pscustomobject]@{ Id='gamemode'; Cat='Jogos'; Rec=$false; Warn=''
            Name='Ligar o Modo de Jogo'
            Desc='O Windows prioriza o jogo aberto e segura atualizações e notificações enquanto você joga. Reduz travadinhas.'
            Action={
                Set-Reg 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled' 1
                Set-Reg 'HKCU:\Software\Microsoft\GameBar' 'AllowAutoGameMode' 1
                Write-TLog '  Modo de Jogo ligado' 'OK'
            } }

        [pscustomobject]@{ Id='hags'; Cat='Jogos'; Rec=$false; Warn='Em alguns jogos competitivos (como o Valorant) pode baixar o FPS. Ligue só se for usar o DLSS Frame Generation (RTX 4000 ou mais nova). Vale após reiniciar.'
            Name='Agendamento de GPU acelerado por hardware'
            Desc='A própria placa de vídeo gerencia sua memória. Menos latência e às vezes alguns FPS a mais; necessário para o DLSS Frame Generation.'
            Action={
                Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode' 2
                Write-TLog '  agendamento de GPU ativado (reinicie)' 'OK'
            } }

        [pscustomobject]@{ Id='gamepriority'; Cat='Jogos'; Rec=$false; Warn=''
            Name='Prioridade de CPU e GPU para jogos'
            Desc='Ajusta o agendador multimídia do Windows para dar mais prioridade a jogos do que a tarefas de fundo.'
            Action={
                $mm = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
                Set-Reg $mm 'SystemResponsiveness' 10
                Set-Reg "$mm\Tasks\Games" 'GPU Priority' 8
                Set-Reg "$mm\Tasks\Games" 'Priority' 6
                Set-Reg "$mm\Tasks\Games" 'Scheduling Category' 'High' 'String'
                Set-Reg "$mm\Tasks\Games" 'SFIO Priority' 'High' 'String'
                Write-TLog '  prioridades ajustadas' 'OK'
            } }

        [pscustomobject]@{ Id='mouseaccel'; Cat='Jogos'; Rec=$false; Warn='O mouse vai parecer diferente no Windows nos primeiros minutos.'
            Name='Desligar aceleração do mouse'
            Desc='Desliga a "precisão aprimorada do ponteiro": o mesmo movimento da mão sempre gira a mesma distância. Melhora a mira em jogos de tiro.'
            Action={
                Set-Reg 'HKCU:\Control Panel\Mouse' 'MouseSpeed' '0' 'String'
                Set-Reg 'HKCU:\Control Panel\Mouse' 'MouseThreshold1' '0' 'String'
                Set-Reg 'HKCU:\Control Panel\Mouse' 'MouseThreshold2' '0' 'String'
                Write-TLog '  aceleração do mouse desligada (vale no próximo login)' 'OK'
            } }

        [pscustomobject]@{ Id='deliveryp2p'; Cat='Jogos'; Rec=$false; Warn='Em empresas que usam compartilhamento de atualizações na rede local, deixe desligado.'
            Name='Não enviar atualizações para outros PCs'
            Desc='Impede que o Windows use sua internet para enviar atualizações para outros computadores. Evita picos de ping no meio do jogo.'
            Action={
                Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' 'DODownloadMode' 0
                Write-TLog '  compartilhamento P2P de atualizações desligado' 'OK'
            } }

        [pscustomobject]@{ Id='stickykeys'; Cat='Jogos'; Rec=$false; Warn=''
            Name='Sem a janela de Teclas de Aderência'
            Desc='Apertar Shift 5 vezes (comum em jogos) não abre mais o aviso de Teclas de Aderência e minimiza o jogo. A acessibilidade continua disponível nas Configurações.'
            Action={
                Set-Reg 'HKCU:\Control Panel\Accessibility\StickyKeys' 'Flags' '506' 'String'
                Set-Reg 'HKCU:\Control Panel\Accessibility\Keyboard Response' 'Flags' '122' 'String'
                Set-Reg 'HKCU:\Control Panel\Accessibility\ToggleKeys' 'Flags' '58' 'String'
                Write-TLog '  atalhos de acessibilidade desligados' 'OK'
            } }

        [pscustomobject]@{ Id='ultimate'; Cat='Jogos'; Rec=$false
            Warn='Só para PC de mesa. Consome mais energia mesmo parado; em notebook acaba com a bateria.'
            Name='Plano de energia Desempenho Máximo'
            Desc='Plano escondido do Windows que tira até as micro-economias de energia do processador. Um passo além do Alto Desempenho.'
            Action={
                $guid = $null
                foreach ($line in (powercfg /list)) {
                    if ($line -match '([0-9a-fA-F]{8}-[0-9a-fA-F-]{27}).*(Ultimate|Máximo|Maximo)') { $guid = $Matches[1] }
                }
                if (-not $guid) {
                    $out = (powercfg /duplicatescheme e9a42b02-d5df-448d-aa00-03f14749eb61 2>$null) -join ' '
                    if ($out -match '([0-9a-fA-F]{8}-[0-9a-fA-F-]{27})') { $guid = $Matches[1] }
                }
                if ($guid) { Save-PowerPlan; powercfg /setactive $guid | Out-Null; Write-TLog '  plano Desempenho Máximo ativado' 'OK' }
                else { Write-TLog '  este PC não permite o plano Desempenho Máximo' 'WARN' }
            } }

        [pscustomobject]@{ Id='powerthrottle'; Cat='Jogos'; Rec=$false; Warn='Em notebook, gasta mais bateria.'
            Name='Desligar limitação de energia de processos'
            Desc='O Windows 10/11 "freia" programas que ele acha que estão em segundo plano. Às vezes freia o jogo, o Discord ou o OBS junto.'
            Action={
                Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling' 'PowerThrottlingOff' 1
                Write-TLog '  limitação de energia desligada (reinicie)' 'OK'
            } }

        [pscustomobject]@{ Id='nvidiadrv'; Cat='Jogos'; Rec=$false
            Warn=$(if ($Global:HasNvidia) { 'Para desfazer: Painel de Controle NVIDIA > Gerenciar as configurações 3D > Restaurar. Precisa de internet na primeira vez.' } else { 'Nenhuma placa NVIDIA neste PC: este item não faz nada aqui.' })
            Name='Otimizar driver NVIDIA'
            Desc='Muda as configurações globais do Painel de Controle NVIDIA só no que não tem efeito colateral: placa sempre em velocidade máxima durante o jogo, filtragem de textura em desempenho e o monitor na taxa mais alta. Não mexe em baixa latência nem no cache (use o NVIDIA Reflex dentro do jogo).'
            Action={
                if (-not $Global:HasNvidia) { Write-TLog '  nenhuma placa NVIDIA encontrada' 'WARN'; return }
                $npi = Find-NvInspector
                if (-not $npi) {
                    $wg = Find-Winget
                    if (-not $wg) { Write-TLog '  precisa do winget para baixar o NVIDIA Profile Inspector (veja Programas > Instalar)' 'WARN'; return }
                    Write-TLog '  baixando o NVIDIA Profile Inspector pelo winget...'
                    $base = 'install --id Orbmu2k.nvidiaProfileInspector -e --source winget --silent --accept-package-agreements --accept-source-agreements'
                    $c = Invoke-Exe $wg "$base --scope machine --disable-interactivity"
                    if (-not (Find-NvInspector)) { $c = Invoke-Exe $wg $base }
                    $npi = Find-NvInspector
                    if (-not $npi) { Write-TLog "  não foi possível baixar o NVIDIA Profile Inspector (código $c)" 'ERRO'; return }
                }
                # ID e valor de cada configuração, conforme a lista do próprio Profile Inspector.
                # Só o que nunca baixa FPS. Ficam de fora de propósito: modo de baixa latência (em jogo que depende do processador,
                # como Valorant e CS2, derruba o FPS; o NVIDIA Reflex do jogo faz isso melhor) e tamanho do cache de shaders
                # (mudar pode descartar o cache e fazer os jogos recompilarem tudo).
                $settings = @(
                    @('Power Management - Mode: Prefer maximum performance', 0x1057EB71, 1),
                    @('Texture Filtering - Quality: High performance',        0x00CE2691, 20),
                    @('Prefered Refreshrate: Highest available',              0x0064B541, 1)
                )
                $xmlSettings = foreach ($s in $settings) {
                    "<ProfileSetting><SettingNameInfo>$($s[0])</SettingNameInfo><SettingID>$([uint32]$s[1])</SettingID><SettingValue>$([uint32]$s[2])</SettingValue><ValueType>Dword</ValueType></ProfileSetting>"
                }
                $nip = Join-Path $env:TEMP 'TurboPC_NVIDIA.nip'
                $xml = '<?xml version="1.0" encoding="utf-8"?><ArrayOfProfile xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">' +
                       "<Profile><ProfileName>Base Profile</ProfileName><Executeables /><Settings>$($xmlSettings -join '')</Settings></Profile></ArrayOfProfile>"
                [IO.File]::WriteAllText($nip, $xml, (New-Object Text.UTF8Encoding $true))
                Write-TLog "  aplicando $($settings.Count) configurações no perfil global do driver"
                $p = Start-Process -FilePath $npi -ArgumentList "`"$nip`" -silentImport -mergeImport" -PassThru -WindowStyle Hidden
                if (-not $p.WaitForExit(90000)) { try { $p.Kill() } catch {}; Write-TLog '  o Profile Inspector não respondeu' 'ERRO'; return }
                foreach ($s in $settings) { Write-TLog "    $($s[0])" }
                Add-UndoNote 'Driver NVIDIA: para voltar ao padrão, abra o Painel de Controle NVIDIA > Gerenciar as configurações 3D > Restaurar.'
                Set-Svc 'NvTelemetryContainer' 'Disabled'
                Write-TLog '  driver NVIDIA otimizado' 'OK'
            } }

        [pscustomobject]@{ Id='amddrv'; Cat='Jogos'; Rec=$false
            Warn=$(if ($Global:HasAmd) { 'A AMD não documenta essas chaves. O backup fica em C:\ProgramData\TurboPC\backup (dois cliques no .reg desfaz). Para o resto, ligue o HYPR-RX no AMD Software.' } else { 'Nenhuma placa AMD neste PC: este item não faz nada aqui.' })
            Name='Otimizar driver AMD Radeon'
            Desc='Deixa o cache de shaders do driver sempre ligado, o que reduz as travadinhas quando o jogo carrega efeitos novos. Depois, aperte Alt+R e ligue o HYPR-RX (Anti-Lag + Radeon Boost), o modo de desempenho oficial da AMD.'
            Action={
                if (-not $Global:HasAmd) { Write-TLog '  nenhuma placa AMD encontrada' 'WARN'; return }
                $cls = 'SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
                $bk = "$env:ProgramData\TurboPC\backup"
                New-Item -ItemType Directory -Path $bk -Force | Out-Null
                $n = 0
                foreach ($k in Get-ChildItem "HKLM:\$cls" -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' }) {
                    $p = Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue
                    if ("$($p.ProviderName) $($p.DriverDesc)" -notmatch 'AMD|ATI|Advanced Micro|Radeon') { continue }
                    if (-not (Test-Path "$($k.PSPath)\UMD")) { continue }
                    $file = "$bk\AMD_UMD_$($k.PSChildName)_$(Get-Date -Format 'yyyy-MM-dd_HH-mm').reg"
                    [void](Invoke-Exe "$env:windir\System32\reg.exe" "export `"HKLM\$cls\$($k.PSChildName)\UMD`" `"$file`" /y")
                    # texto em UTF-16 dentro de um valor binário: "2" = sempre ligado ("1" = otimizado pela AMD)
                    Set-Reg "$($k.PSPath)\UMD" 'ShaderCache' ([byte[]](0x32, 0x00)) 'Binary'
                    Write-TLog "  $($p.DriverDesc): cache de shaders sempre ligado (backup em $file)"
                    $n++
                }
                if ($n) { Write-TLog '  driver AMD ajustado (vale depois de reiniciar)' 'OK' } else { Write-TLog '  não encontrei as configurações do driver AMD' 'WARN' }
            } }

        [pscustomobject]@{ Id='gpupref'; Cat='Jogos'; Rec=$false; Warn=''
            Name='Jogos sempre na placa de vídeo dedicada'
            Desc='Marca os jogos da Steam e da Epic como "Alto desempenho" nas configurações de gráficos do Windows (em notebook, impede o jogo de rodar no vídeo integrado) e liga as otimizações para jogos em janela do Windows 11.'
            Action={
                $k = Resolve-UserPath 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
                $cur = [string](Get-ItemProperty $k -Name DirectXUserGlobalSettings -ErrorAction SilentlyContinue).DirectXUserGlobalSettings
                $opts = [ordered]@{}
                foreach ($kv in ($cur -split ';' | Where-Object { $_ -match '=' })) { $a = $kv -split '=', 2; $opts[$a[0]] = $a[1] }
                $opts['SwapEffectUpgradeEnable'] = '1'
                Set-Reg $k 'DirectXUserGlobalSettings' ((($opts.Keys | ForEach-Object { "$_=$($opts[$_])" }) -join ';') + ';') 'String'
                $games = Get-GameExes
                foreach ($g in $games) { Set-Reg $k $g 'GpuPreference=2;' 'String' }
                Write-TLog "  $($games.Count) executável(is) de jogos marcados como Alto desempenho" 'OK'
            } }

        # ======================= AJUSTES =======================
        [pscustomobject]@{ Id='fileext'; Cat='Ajustes'; Rec=$true; Warn=''
            Name='Mostrar extensões dos arquivos'
            Desc='Mostra o ".pdf", ".exe" no nome. Ajuda a não cair em vírus do tipo "nota_fiscal.pdf.exe" que chega por e-mail.'
            Action={
                Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'HideFileExt' 0
                Write-TLog '  extensões visíveis' 'OK'
            } }

        [pscustomobject]@{ Id='numlock'; Cat='Ajustes'; Rec=$true; Warn=''
            Name='Num Lock ligado ao iniciar'
            Desc='O teclado numérico já vem ligado na tela de senha e depois do login. Acaba com o "minha senha não entra".'
            Action={
                Set-Reg 'Registry::HKEY_USERS\.DEFAULT\Control Panel\Keyboard' 'InitialKeyboardIndicators' '2' 'String'
                Set-Reg 'HKCU:\Control Panel\Keyboard' 'InitialKeyboardIndicators' '2' 'String'
                Write-TLog '  Num Lock ligado na inicialização' 'OK'
            } }

        [pscustomobject]@{ Id='thispc'; Cat='Ajustes'; Rec=$false; Warn=''
            Name='Explorador abre em "Este Computador"'
            Desc='Abre mostrando os discos e pastas em vez de "Acesso rápido" / "Início".'
            Action={
                Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'LaunchTo' 1
                Write-TLog '  Explorador abre em Este Computador' 'OK'
            } }

        [pscustomobject]@{ Id='classicmenu'; Cat='Ajustes'; Rec=$false; Warn='Só Windows 11. Vale depois de reiniciar ou sair e entrar.'
            Name='Menu de clique direito completo (Windows 11)'
            Desc='Volta o menu do botão direito do Windows 10, sem precisar clicar em "Mostrar mais opções".'
            Action={
                Set-Reg 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32' '(default)' '' 'String'
                Write-TLog '  menu clássico ativado' 'OK'
            } }

        [pscustomobject]@{ Id='taskbarleft'; Cat='Ajustes'; Rec=$false; Warn='Só Windows 11.'
            Name='Botão Iniciar à esquerda (Windows 11)'
            Desc='Alinha a barra de tarefas à esquerda, como no Windows 10. Usuários acostumados agradecem.'
            Action={
                Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarAl' 0
                Write-TLog '  barra de tarefas à esquerda' 'OK'
            } }

        [pscustomobject]@{ Id='endtask'; Cat='Ajustes'; Rec=$false; Warn='Só Windows 11 (23H2 ou mais novo).'
            Name='"Finalizar tarefa" na barra de tarefas'
            Desc='Clique direito num programa travado na barra de tarefas > Finalizar tarefa, sem abrir o Gerenciador de Tarefas.'
            Action={
                Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced\TaskbarDeveloperSettings' 'TaskbarEndTask' 1
                Write-TLog '  Finalizar tarefa habilitado' 'OK'
            } }

        # ======================= REPARO =======================
        [pscustomobject]@{ Id='optimizedisk'; Cat='Reparo'; Rec=$false
            Warn='Em HD antigo a desfragmentação pode levar mais de uma hora.'
            Name='Otimizar disco (TRIM / desfragmentar)'
            Desc='Detecta sozinho: faz TRIM se for SSD e desfragmenta se for HD mecânico.'
            Action={
                $letter = $env:SystemDrive.TrimEnd(':')
                Optimize-Volume -DriveLetter $letter -ErrorAction Stop
                Write-TLog "  unidade $letter`: otimizada" 'OK'
            } }

        [pscustomobject]@{ Id='sfc'; Cat='Reparo'; Rec=$false; Warn='Leva de 10 a 30 minutos.'
            Name='Verificar arquivos do sistema (SFC)'
            Desc='Procura e corrige arquivos do Windows corrompidos. Bom para PC com erros estranhos ou tela azul.'
            Action={
                $inicio = Get-Date
                $c = Invoke-Exe "$env:windir\System32\sfc.exe" '/scannow'
                Write-ResultadoReparo (Get-ResultadoSfc $c (Get-LinhasSr -Inicio $inicio))
            } }

        [pscustomobject]@{ Id='dism'; Cat='Reparo'; Rec=$false; Warn='Precisa de internet e pode levar de 15 a 40 minutos.'
            Name='Reparar imagem do Windows (DISM)'
            Desc='Conserta a base que o SFC usa. Rode antes do SFC quando o SFC não conseguir corrigir.'
            Action={
                $inicio = Get-Date
                $c = Invoke-Exe "$env:windir\System32\dism.exe" '/Online /Cleanup-Image /RestoreHealth'
                Write-ResultadoReparo (Get-ResultadoDism $c (Get-LinhasDism -Inicio $inicio))
            } }

        [pscustomobject]@{ Id='componentcleanup'; Cat='Reparo'; Rec=$false; Warn='Pode levar de 5 a 20 minutos.'
            Name='Limpar componentes antigos do Windows (WinSxS)'
            Desc='Remove versões antigas de atualizações já instaladas. Costuma liberar alguns GB.'
            Action={
                $c = Invoke-Exe "$env:windir\System32\dism.exe" '/Online /Cleanup-Image /StartComponentCleanup'
                if ($c -in 0, 3010) { Write-TLog '  limpeza de componentes concluída' 'OK' } else { Write-TLog "  DISM terminou com código $c" 'ERRO' }
            } }

        [pscustomobject]@{ Id='chkdsk'; Cat='Reparo'; Rec=$false; Warn=''
            Name='Verificar erros no disco'
            Desc='Analisa o sistema de arquivos do C: sem precisar reiniciar (chkdsk /scan).'
            Action={
                $c = Invoke-Exe "$env:windir\System32\chkdsk.exe" "$env:SystemDrive /scan"
                if ($c -eq 0) { Write-TLog '  nenhum erro encontrado no disco' 'OK' } else { Write-TLog "  chkdsk encontrou problemas (código $c). Rode 'chkdsk C: /f' e reinicie." 'ERRO' }
            } }

        [pscustomobject]@{ Id='netreset'; Cat='Reparo'; Rec=$false
            Warn='Precisa reiniciar. Configurações de IP fixo e VPN podem precisar ser refeitas.'
            Name='Resetar rede (Winsock / TCP-IP)'
            Desc='Para quando a internet "está conectada" mas nada abre.'
            Action={
                Add-UndoNote 'Reset de rede não tem como desfazer (IP fixo e VPN podem precisar ser configurados de novo).'
                $r = Reset-Rede
                ipconfig /flushdns | Out-Null
                Write-ResultadoReparo $r
            } }

        [pscustomobject]@{ Id='wureset'; Cat='Reparo'; Rec=$false; Warn='O próximo Windows Update demora mais, porque ele reconstrói o histórico.'
            Name='Consertar o Windows Update'
            Desc='Para quando as atualizações ficam travadas em 0% ou falham sempre. Recria as pastas SoftwareDistribution e catroot2 (as antigas ficam com ".old").'
            Action={
                Write-ResultadoReparo (Reset-WindowsUpdate)
            } }

        [pscustomobject]@{ Id='printqueue'; Cat='Reparo'; Rec=$false; Warn='Cancela todas as impressões que estão na fila.'
            Name='Destravar fila de impressão'
            Desc='Para quando um documento trava a fila e nada mais imprime. Reinicia o Spooler e limpa os trabalhos presos.'
            Action={
                Write-ResultadoReparo (Clear-FilaImpressao)
            } }

        [pscustomobject]@{ Id='timesync'; Cat='Reparo'; Rec=$false; Warn=''
            Name='Acertar o relógio'
            Desc='Sincroniza a hora com a internet ou com o servidor da empresa. Hora errada causa erro de certificado em sites e sistemas.'
            Action={
                if ((Get-Service w32time -ErrorAction SilentlyContinue).StartType -eq 'Disabled') { Set-Svc 'w32time' 'Manual' }
                Start-Service -Name w32time -ErrorAction SilentlyContinue
                $c = Invoke-Exe "$env:windir\System32\w32tm.exe" '/resync /force'
                if ($c -eq 0) { Write-TLog '  relógio sincronizado' 'OK' } else { Write-TLog "  w32tm terminou com código $c" 'ERRO' }
            } }

        [pscustomobject]@{ Id='audiostart'; Cat='Reparo'; Rec=$false; Warn=''
            Name='Iniciar o serviço de som'
            Desc='Para quando o PC fica sem som porque o serviço de áudio do Windows parou ou foi desligado.'
            Action={
                Write-ResultadoReparo (Start-ServicosAudio)
            } }

        [pscustomobject]@{ Id='iconcache'; Cat='Reparo'; Rec=$false; Warn='Vale depois de reiniciar.'
            Name='Reconstruir cache de ícones'
            Desc='Corrige ícones em branco, trocados ou que não atualizam na área de trabalho e no Explorador.'
            Action={
                $paths = @()
                foreach ($p in Get-ProfilePaths) { $paths += "$p\AppData\Local\IconCache.db", "$p\AppData\Local\Microsoft\Windows\Explorer\iconcache_*.db" }
                [void](Clear-PathContents $paths)
                [void](Invoke-Exe "$env:windir\System32\ie4uinit.exe" '-show')
                Write-TLog '  cache de ícones marcado para reconstrução' 'OK'
            } }
    )

    # ---- reparos que só dizem OK depois de conferir
    # A decisão fica nestas funções, com os comandos injetáveis, para os testes não tocarem no Windows.
    # Situacao detalha o que aconteceu, para a correção escolher o que dizer; Nivel é o do log
    function New-ResultadoReparo([bool]$Ok, [string]$Mensagem, [string]$Situacao, [string]$Nivel) {
        if (-not $Nivel) { $Nivel = if ($Ok) { 'OK' } else { 'ERRO' } }
        [pscustomobject]@{ Ok = $Ok; Mensagem = $Mensagem; Situacao = $Situacao; Nivel = $Nivel }
    }

    function Write-ResultadoReparo($Resultado) {
        $Global:TResultadoReparo = $Resultado
        Write-TLog "  $($Resultado.Mensagem)" $Resultado.Nivel
    }

    # Linhas do CBS.log que casam com $Padrao, escritas desde $Inicio; o log é em inglês em qualquer idioma do Windows.
    # Não devolve nada se não der para ler tudo. Durante o reparo o CBS.log pode virar CbsPersist_<data>.log.
    # -Continuacao aceita linhas sem data (blocos de várias linhas), que valem a hora da última linha datada.
    function Get-LinhasCbs {
        param([Parameter(Mandatory)][datetime]$Inicio, [Parameter(Mandatory)][string]$Padrao,
              [string]$Pasta = "$env:windir\Logs\CBS", [switch]$Continuacao)
        try {
            # o log marca a hora sem os milissegundos
            $desde = $Inicio.AddTicks(-($Inicio.Ticks % [TimeSpan]::TicksPerSecond))
            $trocados = @(Get-ChildItem -LiteralPath $Pasta -Filter 'CbsPersist_*' -ErrorAction Stop |
                Where-Object { $_.LastWriteTime -ge $desde } | Sort-Object Name)
            # parte que já foi compactada não dá para ler: melhor não afirmar nada
            foreach ($cab in $trocados | Where-Object Extension -eq '.cab') {
                if (@($trocados.Name) -notcontains "$($cab.BaseName).log") { return }
            }
            $arquivos = @($trocados | Where-Object Extension -eq '.log' | ForEach-Object FullName) + (Join-Path $Pasta 'CBS.log')
            $linhas = New-Object Collections.ArrayList
            $data = New-Object Text.RegularExpressions.Regex '^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d),', 'Compiled'
            $hora = $null
            foreach ($a in $arquivos) {
                $fluxo = New-Object IO.FileStream $a, 'Open', 'Read', 'ReadWrite, Delete'
                $leitor = New-Object IO.StreamReader $fluxo
                try {
                    while ($null -ne ($l = $leitor.ReadLine())) {
                        $m = $data.Match($l)
                        if ($m.Success) { $hora = $m.Groups[1].Value }
                        if ($l -notmatch $Padrao -or -not ($m.Success -or ($Continuacao -and $hora))) { continue }
                        $quando = [datetime]::ParseExact($hora, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)
                        if ($quando -ge $desde) { [void]$linhas.Add($l) }
                    }
                } finally { $leitor.Dispose() }
            }
            $linhas
        } catch { Write-TLog "  não deu para ler o CBS.log ($($_.Exception.Message))" 'WARN' }
    }

    function Get-LinhasSr {
        param([Parameter(Mandatory)][datetime]$Inicio, [string]$Pasta = "$env:windir\Logs\CBS")
        Get-LinhasCbs -Inicio $Inicio -Pasta $Pasta -Padrao '\[SR\]'
    }

    # totais do resumo que o RestoreHealth grava no CBS.log
    function Get-LinhasDism {
        param([Parameter(Mandatory)][datetime]$Inicio, [string]$Pasta = "$env:windir\Logs\CBS")
        Get-LinhasCbs -Inicio $Inicio -Pasta $Pasta -Padrao 'Total (Detected|Repaired) Corruption' -Continuacao
    }

    # 3010 = terminou e pede reinício. Com 0, o que ele achou e consertou está no resumo do CBS.log.
    function Get-ResultadoDism($Codigo, [string[]]$Linhas) {
        if ($null -eq $Codigo -or $Codigo -notin 0, 3010) { return New-ResultadoReparo $false "DISM terminou com código $Codigo" naoconsertou }
        # vale o último resumo, e só completo
        $achados = $null; $consertados = $null
        foreach ($l in $Linhas) {
            if ($l -match 'Total Detected Corruption:\s*(\d+)') { $achados = [int]$Matches[1]; $consertados = $null }
            elseif ($l -match 'Total Repaired Corruption:\s*(\d+)') { $consertados = [int]$Matches[1] }
        }
        $sabe = $null -ne $achados -and $null -ne $consertados
        $reinicie = if ($Codigo -eq 3010) { ' Reinicie o PC.' }
        if ($sabe -and $consertados -lt $achados) {
            New-ResultadoReparo $false "DISM não consertou tudo: $achados problema(s) achado(s), $consertados consertado(s).$reinicie" naoconsertou
        }
        elseif ($Codigo -eq 3010) { New-ResultadoReparo $true 'DISM terminou e pede para reiniciar o PC' consertou }
        elseif (-not $sabe) { New-ResultadoReparo $true 'DISM terminou sem erro, mas não deu para confirmar se havia algo danificado' semconfirmar WARN }
        elseif ($achados) { New-ResultadoReparo $true 'DISM consertou a imagem do Windows (reinicie o PC)' consertou }
        else { New-ResultadoReparo $true 'A imagem do Windows está íntegra' intacto }
    }

    # nome do arquivo citado numa linha [SR], sem o caminho
    function Get-ArquivoSr([string]$Trecho, [switch]$Ultimo) {
        $aspas = [regex]::Matches($Trecho, '"([^"]+)"|''([^'']+)''')
        if ($aspas.Count) {
            $m = $aspas[$(if ($Ultimo) { $aspas.Count - 1 } else { 0 })]
            $nome = $m.Groups[1].Value + $m.Groups[2].Value
        } elseif ($Trecho -match 'file\s+(.+?)(\s+(from|by|of)\s|$)') { $nome = $Matches[1] }
        else { return }
        ($nome -split '\\')[-1]
    }

    # O código de saída do sfc.exe não é documentado: quem diz o que aconteceu é o CBS.log
    function Get-ResultadoSfc($Codigo, [string[]]$Linhas) {
        $onde = 'Detalhes em C:\Windows\Logs\CBS\CBS.log'
        if ($null -eq $Codigo -or $Codigo -ne 0) { return New-ResultadoReparo $false "SFC não conseguiu concluir (código $Codigo). $onde" }
        $sr = @($Linhas | Where-Object { $_ -match '\[SR\]' })
        if (-not $sr.Count) { return New-ResultadoReparo $false "não deu para confirmar o resultado do SFC. $onde" semconfirmar }
        $pendentes = @{}
        $consertos = 0
        foreach ($l in $sr) {
            $texto = ($l -split '\[SR\]\s*', 2)[1]
            if ($texto -match '^(Cannot repair member file|Could not reproject corrupted file)') {
                $nome = Get-ArquivoSr $texto
                if (-not $nome) { $nome = $texto }
                $pendentes[$nome] = $true
            } elseif ($texto -match '^(Repairing|Repaired)\b' -and $texto -notmatch '^Repairing \d+ components') {
                $consertos++
                $nome = Get-ArquivoSr $texto -Ultimo
                if ($nome) { $pendentes.Remove($nome) }
            }
        }
        if ($pendentes.Count) { New-ResultadoReparo $false "SFC achou arquivos danificados e não conseguiu consertar. $onde" naoconsertou }
        elseif ($consertos) { New-ResultadoReparo $true 'SFC consertou arquivos do Windows (reinicie o PC)' consertou }
        else { New-ResultadoReparo $true 'Os arquivos do Windows estão íntegros' intacto }
    }

    # O "int ip reset" costuma devolver 1 por causa de uma chave protegida, mas aplica o resto
    function Reset-Rede {
        param([scriptblock]$Rodar = { param($a) Invoke-Exe "$env:windir\System32\netsh.exe" $a })
        $winsock = & $Rodar 'winsock reset'
        $ip = & $Rodar 'int ip reset'
        if ($winsock -ne 0) {
            $resto = if ($ip -eq 0) { '; o resto foi aplicado, é necessário reiniciar o PC' } else { " e o int ip também não (código $ip)" }
            New-ResultadoReparo $false "o winsock não foi resetado (código $winsock)$resto"
        }
        elseif ($ip -ne 0) { New-ResultadoReparo $true 'rede refeita em parte; reinicie e verifique de novo' parcial WARN }
        else { New-ResultadoReparo $true 'pilha de rede resetada (reinicie o PC)' }
    }

    # Renomeia cada pasta para ".old". A cópia antiga só é apagada depois que a nova existe.
    function Reset-WindowsUpdate {
        param(
            [string[]]$Pastas = @("$env:windir\SoftwareDistribution", "$env:windir\System32\catroot2"),
            [scriptblock]$Parar = { param($s) Stop-Service -Name $s -Force -ErrorAction SilentlyContinue },
            [scriptblock]$Iniciar = { param($s)
                Start-Service -Name $s -ErrorAction SilentlyContinue
                (Get-Service -Name $s -ErrorAction SilentlyContinue).Status -eq 'Running' },
            [scriptblock]$Estado = { param($s)
                $servico = Get-Service -Name $s -ErrorAction SilentlyContinue
                @{ Rodando = $servico.Status -eq 'Running'; Desativado = $servico.StartType -eq 'Disabled' } }
        )
        $svcs = 'wuauserv', 'bits', 'cryptsvc', 'msiserver'
        $antes = @{}
        foreach ($s in $svcs) {
            try { $antes[$s] = & $Estado $s }
            catch { return New-ResultadoReparo $false "não deu para ler o serviço $s; nada foi alterado" }
            if ($antes[$s].Desativado) { return New-ResultadoReparo $false "o Windows Update está desativado (serviço $s); nada foi alterado" }
        }
        $falhas = @()
        $trocadas = 0
        try {
            foreach ($s in $svcs) { $null = & $Parar $s }
            foreach ($d in $Pastas) {
                try {
                    if (-not (Test-Path -LiteralPath $d)) { continue }
                    $leaf = Split-Path $d -Leaf
                    $aparte = $null
                    if (Test-Path -LiteralPath "$d.old") {
                        $aparte = "$d.old-" + [guid]::NewGuid().ToString('N').Substring(0, 8)
                        Rename-Item -LiteralPath "$d.old" -NewName (Split-Path $aparte -Leaf) -ErrorAction Stop
                    }
                    try { Rename-Item -LiteralPath $d -NewName "$leaf.old" -ErrorAction Stop }
                    catch {
                        if ($aparte) { Rename-Item -LiteralPath $aparte -NewName "$leaf.old" -ErrorAction SilentlyContinue }
                        throw
                    }
                    if ($aparte) { Remove-Item -LiteralPath $aparte -Recurse -Force -ErrorAction SilentlyContinue }
                    $trocadas++
                    Write-TLog "  $d recriada"
                } catch { $falhas += "não foi possível renomear $d ($($_.Exception.Message))" }
            }
        } catch {
            $falhas += $_.Exception.Message
        } finally {
            foreach ($s in $svcs) {
                $voltou = try { [bool](& $Iniciar $s) } catch { $false }
                # o que já estava parado pode ficar assim: o Windows liga quando precisa
                if (-not $voltou -and $antes[$s].Rodando) { $falhas += "o serviço $s não voltou" }
            }
        }
        if ($falhas) {
            $resumo = if ($trocadas) { 'Windows Update foi refeito só em parte' } else { 'Windows Update não foi resetado' }
            New-ResultadoReparo $false "${resumo}: $($falhas -join '; ')"
        }
        else { New-ResultadoReparo $true 'Windows Update resetado' }
    }

    function Clear-FilaImpressao {
        param(
            [string]$Pasta = "$env:windir\System32\spool\PRINTERS",
            [scriptblock]$Parar = { param($s) Stop-Service -Name $s -Force -ErrorAction SilentlyContinue },
            [scriptblock]$Iniciar = { param($s)
                Start-Service -Name $s -ErrorAction SilentlyContinue
                (Get-Service -Name $s -ErrorAction SilentlyContinue).Status -eq 'Running' }
        )
        $falhas = @()
        try {
            $null = & $Parar 'Spooler'
            [void](Clear-PathContents @($Pasta))
            # conferido com o serviço parado: depois de religado podem chegar impressões novas
            $presos = @(Get-ChildItem -LiteralPath $Pasta -Force -ErrorAction Stop).Count
            if ($presos) { $falhas += "$presos arquivo(s) continuam na fila" }
        } catch {
            $falhas += "não deu para limpar a fila ($($_.Exception.Message))"
        } finally {
            $voltou = try { [bool](& $Iniciar 'Spooler') } catch { $false }
            if (-not $voltou) { $falhas += 'o serviço de impressão não voltou' }
        }
        if ($falhas) { New-ResultadoReparo $false ($falhas -join '; ') }
        else { New-ResultadoReparo $true 'fila de impressão limpa' }
    }

    function Start-ServicosAudio {
        param([scriptblock]$Iniciar = { param($s)
            if ((Get-Service -Name $s -ErrorAction SilentlyContinue).StartType -eq 'Disabled') { Set-Svc $s 'Automatic' }
            Start-Service -Name $s -ErrorAction SilentlyContinue
            (Get-Service -Name $s -ErrorAction SilentlyContinue).Status -eq 'Running' })
        $parados = @(foreach ($s in 'AudioEndpointBuilder', 'Audiosrv') {
            $rodando = try { [bool](& $Iniciar $s) } catch { $false }
            if (-not $rodando) { $s }
        })
        if ($parados) { New-ResultadoReparo $false "serviço de som não iniciou: $($parados -join ', ')" }
        else { New-ResultadoReparo $true 'serviço de som rodando' }
    }
    # Rec = perfil Escritório; Game = perfil Jogos (nunca inclui o que mexe no Xbox)
    $GameIds = 'temp','wucache','browsercache','dumps','dns','thumbcache','appcache',
               'powerplan','startupdelay','gamedvr','suggestions','browserbg',
               'telemetry','adsid','activity','websearch','widgets','recall','cortana','feedback',
               'gamemode','mouseaccel','deliveryp2p','stickykeys','gpupref'
    if ($Global:HasNvidia) { $GameIds += 'nvidiadrv' }
    if ($Global:HasAmd)    { $GameIds += 'amddrv' }
    # ajustes de energia que gastam bateria: em notebook nunca entram sozinhos, só como extra
    $EnergyIds = 'powerplan', 'ultimate', 'powerthrottle'
    if ($Global:IsLaptop) { $GameIds = @($GameIds | Where-Object { $EnergyIds -notcontains $_ }) }
    foreach ($t in $TTasks) { $t | Add-Member -NotePropertyName Game -NotePropertyValue ($GameIds -contains $t.Id) }

    # o que o botão "Otimizar placa de vídeo" aplica
    $Global:GpuIds = @('gpupref') + @($(if ($Global:HasNvidia) { 'nvidiadrv' })) + @($(if ($Global:HasAmd) { 'amddrv' }))

    # Modos: o que cada um aplica (Ids) e o que oferece desligado na revisão (Extras)
    $Global:Modes = [ordered]@{
        # só o que melhora sem tirar nada que a pessoa use ou veja
        Recomendado = @{
            Ids    = @('temp','wucache','browsercache','dumps','dns','thumbcache','startupdelay','suggestions',
                       'telemetry','adsid','activity','websearch','widgets','recall','cortana','feedback','fileext','numlock','powerplan')
            Extras = @('appcache','gamedvr','browserbg','visualfx','transparency','cleanmgr','recycle')
        }
        Escritorio = @{
            Ids    = @($TTasks | Where-Object Rec | ForEach-Object Id)
            Extras = @('cleanmgr','recycle','bloat','backgroundapps','hibernate','copilot','thispc','classicmenu','taskbarleft','endtask')
        }
        Jogos = @{
            Ids    = @($GameIds)
            Extras = @('hags','gamepriority','ultimate','powerthrottle','shadercache','visualfx','transparency','cleanmgr','recycle','hibernate','copilot')
        }
        Maximo = @{
            Ids    = @($GameIds) + @('visualfx','transparency','backgroundapps','ultimate','powerthrottle')
            Extras = @('hags','gamepriority','hibernate','cleanmgr','shadercache','copilot','indexing','recycle')
        }
        Gpu = @{
            Ids    = @($Global:GpuIds)
            Extras = @('hags','gamemode','shadercache','ultimate','powerthrottle')
        }
    }
    if ($Global:IsLaptop) {
        foreach ($name in @($Global:Modes.Keys)) {
            $m = $Global:Modes[$name]
            # o Alto Desempenho vira opção em todos os modos (exceto Placa de vídeo), para notebook que vive na tomada
            $plan = if ($name -ne 'Gpu') { 'powerplan' }
            $m.Extras = @($m.Extras) + @($m.Ids | Where-Object { $EnergyIds -contains $_ }) + @($plan) | Where-Object { $_ } | Select-Object -Unique
            $m.Ids    = @($m.Ids | Where-Object { $EnergyIds -notcontains $_ })
        }
    }

    # PC no domínio: política de navegador e atualizações entre PCs costumam ser da TI da empresa (GPO, WSUS, cache de rede)
    if ($Global:IsDomain) {
        $DomainIds = 'browserbg', 'deliveryp2p'
        foreach ($name in @($Global:Modes.Keys)) {
            $m = $Global:Modes[$name]
            $m.Extras = @($m.Extras) + @($m.Ids | Where-Object { $DomainIds -contains $_ }) | Select-Object -Unique
            $m.Ids    = @($m.Ids | Where-Object { $DomainIds -notcontains $_ })
        }
    }

    # na ordem das abas, sem repetidos e sem o que não existe
    function Get-ProfileIds([string]$Name) {
        $ids = $Global:Modes[$Name].Ids
        $TTasks | Where-Object { $ids -contains $_.Id } | ForEach-Object Id
    }
    function Get-ModeExtras([string]$Name) {
        $ids = $Global:Modes[$Name].Ids; $ex = $Global:Modes[$Name].Extras
        $TTasks | Where-Object { $ex -contains $_.Id -and $ids -notcontains $_.Id } | ForEach-Object Id
    }

    # A definição do que cada tarefa grava é a própria Action: para ler, ela roda com as funções de gravação
    # trocadas por anotadores. Nenhuma lista à parte, e aplicar continua exatamente como antes.

    $Global:BuildWindows = [Environment]::OSVersion.Version.Build
    $Global:ChaveCategorias = 'Desempenho', 'Privacidade', 'Jogos', 'Ajustes'
    # sem o valor gravado, o Windows já se comporta como o ajuste: ausência não prova "desligado"
    $Global:PadraoJaLigado = @('gamemode')

    # Só roda simulada a Action que usa apenas estes comandos (leituras, ou gravações que a simulação troca).
    # Qualquer outra coisa (apagar, .NET, programa externo, arquivo) deixa a tarefa sem leitura: nunca se executa no escuro.
    function Test-AcaoSimulavel($Tarefa) {
        $comandos = 'Set-Reg', 'Set-Svc', 'Disable-TTask', 'Save-PowerPlan', 'Add-UndoItem', 'Add-UndoNote', 'Write-TLog', 'powercfg', 'Invoke-Exe', 'New-Item',
                    'Get-GameExes', 'Resolve-UserPath', 'Get-Item', 'Get-ItemProperty', 'Get-ChildItem', 'Test-Path', 'Join-Path', 'Get-Date', 'Where-Object', 'ForEach-Object', 'Out-Null'
        $ast = $Tarefa.Action.Ast
        foreach ($c in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true)) {
            $nome = $c.GetCommandName()
            if (-not $nome -or $comandos -notcontains $nome) { return $false }
        }
        foreach ($m in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.InvokeMemberExpressionAst] }, $true)) {
            if ('GetValueNames', 'GetSubKeyNames', 'ContainsKey' -notcontains "$($m.Member)") { return $false }
        }
        foreach ($r in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FileRedirectionAst] }, $true)) {
            if ($r.Location.Extent.Text -ne '$null') { return $false }
        }
        $true
    }

    # O que a tarefa gravaria: @{T='reg';P;N;S} | @{T='svc';N;S} | @{T='task';P;N} | @{T='power';G} | @{T='hib'}
    function Get-EscritasDaTarefa($Tarefa) {
        if (-not (Test-AcaoSimulavel $Tarefa)) { throw "A tarefa $($Tarefa.Id) não pode ser simulada" }
        $escritas = New-Object Collections.ArrayList
        # estas funções valem só daqui para dentro (a Action as enxerga no lugar das de verdade)
        function Set-Reg { param([string]$Path, [string]$Name, $Value, [string]$Type = 'DWord') [void]$escritas.Add(@{ T = 'reg'; P = (Resolve-UserPath $Path); N = $Name; S = $Value }) }
        function Set-Svc { param([string]$Name, [string]$Startup) [void]$escritas.Add(@{ T = 'svc'; N = $Name; S = $Startup }) }
        function Disable-TTask([string]$TaskPath, [string]$TaskName) { [void]$escritas.Add(@{ T = 'task'; P = $TaskPath; N = $TaskName }) }
        function Save-PowerPlan {}
        function Add-UndoItem {}
        function Add-UndoNote {}
        function Write-TLog {}
        function New-Item {}
        function Invoke-Exe { 0 }
        function Get-GameExes {}
        function powercfg {
            switch ("$($args[0])") {
                '/setactive'       { [void]$escritas.Add(@{ T = 'power'; G = "$($args[1])".ToLower() }) }
                '/hibernate'       { [void]$escritas.Add(@{ T = 'hib' }) }
                '/list'            { & "$env:windir\System32\powercfg.exe" /list }
                # só leitura: finge que o plano criado é o próprio modelo
                '/duplicatescheme' { "$($args[1])" }
            }
        }
        $LASTEXITCODE = 0
        $null = & $Tarefa.Action
        $escritas.ToArray()
    }

    # ---------------- leitura do Windows
    # $a: um item de escrita. Devolve @{Existe;Valor} (energia: também Planos e Politica). Falha de leitura lança erro.
    function Read-Ajuste($a) {
        function Abrir([string]$Caminho) {
            $c = $Caminho -replace '^.*Registry::', '' -replace '^HKCU:', 'HKEY_CURRENT_USER' -replace '^HKLM:', 'HKEY_LOCAL_MACHINE'
            $raiz, $resto = $c -split '\\', 2
            $base = switch ($raiz) {
                'HKEY_CURRENT_USER'  { [Microsoft.Win32.Registry]::CurrentUser }
                'HKEY_LOCAL_MACHINE' { [Microsoft.Win32.Registry]::LocalMachine }
                'HKEY_USERS'         { [Microsoft.Win32.Registry]::Users }
                default              { throw "Raiz de registro desconhecida: $raiz" }
            }
            $base.OpenSubKey($resto)
        }
        function Valor([string]$Caminho, [string]$Nome) {
            $k = Abrir $Caminho
            if (-not $k) { return @{ Existe = $false } }
            try {
                if ($k.GetValueNames() -notcontains $Nome) { return @{ Existe = $false } }
                @{ Existe = $true; Valor = $k.GetValue($Nome, $null, 'DoNotExpandEnvironmentNames') }
            } finally { $k.Close() }
        }
        $energia = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power'
        switch ($a.T) {
            'reg'  { Valor $a.P $(if ($a.N -eq '(default)') { '' } else { $a.N }) }
            'svc'  { Valor "HKLM:\SYSTEM\CurrentControlSet\Services\$($a.N)" 'Start' }
            'hib'  { Valor $energia 'HibernateEnabled' }
            'power' {
                $r = Valor "$energia\User\PowerSchemes" 'ActivePowerScheme'
                $k = Abrir "$energia\User\PowerSchemes"
                if ($k) { $r.Planos = @($k.GetSubKeyNames()); $k.Close() }
                $r.Politica = (Valor 'HKLM:\SOFTWARE\Policies\Microsoft\Power\PowerSettings' 'ActivePowerScheme').Existe
                $r
            }
            'task' {
                # o Get-ScheduledTask leva mais de 1 s só para carregar
                if (-not $Global:Agendador) { $Global:Agendador = New-Object -ComObject Schedule.Service; $Global:Agendador.Connect() }
                try { @{ Existe = $true; Valor = [bool]$Global:Agendador.GetFolder($a.P.TrimEnd('\')).GetTask($a.N).Enabled } }
                catch {
                    $e = $_.Exception
                    while ($e) { if ((0x80070002, 0x80070003) -contains $e.HResult) { return @{ Existe = $false } }; $e = $e.InnerException }
                    throw
                }
            }
        }
    }

    function Get-ChaveEscrita($e) {
        switch ($e.T) { 'reg' { "reg|$($e.P)|$($e.N)" } 'svc' { "svc|$($e.N)" } 'task' { "task|$($e.P)$($e.N)" } default { $e.T } }
    }

    # o que o TurboPC já gravou no registro, para não confundir com política da empresa
    function Get-GravadosPeloTurbo {
        $meus = @{}
        foreach ($r in Get-UndoRuns) { foreach ($i in @($r.Items)) { if ($i.T -eq 'reg') { $meus["$($i.P)|$($i.N)"] = $true } } }
        $meus
    }

    # Estado completo de uma tarefa; Atuais são as escritas que hoje estão no Windows
    function Get-EstadoDetalhado([string]$Id, [scriptblock]$Ler, [hashtable]$Meus) {
        $r = @{ Id = $Id; Estado = 'desconhecido'; Bloqueado = $false; Motivo = $null; Atuais = @() }
        function Dizer($estado, $motivo) { $r.Estado = $estado; $r.Motivo = $motivo; $r }

        $t = $TTasks | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
        if (-not $t) { return Dizer desconhecido 'Tarefa desconhecida' }
        if ($Global:ChaveCategorias -notcontains $t.Cat) { return Dizer naoaplica 'É uma ação, não uma chave' }
        if ($t.Warn -match '^Só Windows 11' -and $Global:BuildWindows -lt 22000) { return Dizer naoaplica 'Só existe no Windows 11' }
        if ($Id -eq 'nvidiadrv' -and -not $Global:HasNvidia) { return Dizer naoaplica 'Nenhuma placa NVIDIA neste PC' }
        if ($Id -eq 'amddrv' -and -not $Global:HasAmd) { return Dizer naoaplica 'Nenhuma placa AMD neste PC' }
        if ($Global:UsuarioDesconhecido -and (Test-TarefaDeUsuario $t)) { return Dizer desconhecido 'Não deu para saber quem está usando o PC' }
        if (-not (Test-AcaoSimulavel $t)) {
            if ($t.Action.Ast.Find({ param($n) $n -is [Management.Automation.Language.CommandAst] -and "$($n.GetCommandName())" -like 'Remove-*' }, $true)) {
                return Dizer naoaplica 'Remove programas: é uma ação, não uma chave'
            }
            return Dizer desconhecido 'O ajuste é gravado por outro programa e não dá para ler de volta'
        }

        $certas = 0; $erradas = 0; $atuais = @(); $duvida = $null; $ausentes = 0
        try {
            $escritas = Get-EscritasDaTarefa $t
            foreach ($e in $escritas) {
                $v = & $Ler $e
                $aplicada = $false
                # serviço ou tarefa que este Windows não tem não conta
                if (-not $v.Existe -and ($e.T -eq 'svc' -or $e.T -eq 'task')) { continue }
                switch ($e.T) {
                    'reg' {
                        $aplicada = $v.Existe -and (@($v.Valor) -join ',') -ceq (@($e.S) -join ',')
                        if (-not $v.Existe) { $ausentes++ }
                        if ($e.P -match '\\Policies\\' -and $v.Existe -and $Global:IsDomain -and -not $Meus["$($e.P)|$($e.N)"]) {
                            $r.Bloqueado = $true; $r.Motivo = 'Controlado pela política da empresa'
                        }
                    }
                    'svc'  { $aplicada = $v.Valor -eq 4 }
                    'task' { $aplicada = -not $v.Valor }
                    'hib'  { if (-not $v.Existe) { $duvida = 'O Windows não informa se a hibernação está ligada' }; $aplicada = $v.Existe -and $v.Valor -eq 0 }
                    'power' {
                        if (-not $v.Existe) { $duvida = 'Não deu para ler o plano de energia' }
                        $ativo = "$($v.Valor)".ToLower()
                        $aplicada = $ativo -eq $e.G
                        # equilibrado e economia com certeza não são o plano; uma cópia de plano não dá para reconhecer
                        if (-not $aplicada -and @($v.Planos) -notcontains $e.G -and '381b4222-f694-41f0-9685-ff5bb260df2e', 'a1841308-3541-4fab-bc81-f71556f20b4a' -notcontains $ativo) {
                            $duvida = 'O plano em uso é uma cópia: não dá para saber de qual'
                        }
                        if ($v.Politica) { $r.Bloqueado = $true; $r.Motivo = 'Plano de energia definido pela empresa' }
                    }
                }
                if ($aplicada) { $certas++; $atuais += $e } else { $erradas++ }
            }
        } catch {
            return Dizer desconhecido 'Não deu para ler este ajuste'
        }
        $r.Atuais = $atuais

        # a lista de jogos é varredura de disco: não entra na leitura rápida
        if ($Id -eq 'gpupref' -and -not $erradas) { return Dizer desconhecido 'Não dá para conferir todos os jogos sem varrer o disco' }
        if (-not ($certas + $erradas)) {
            if ($Id -eq 'browserbg') { $r.Bloqueado = $true; return Dizer naoaplica 'Os navegadores têm políticas próprias: o TurboPC não mexe' }
            if ($Id -eq 'amddrv') { return Dizer desconhecido 'Não achei as configurações do driver AMD' }
            return Dizer naoaplica 'Este Windows não tem o que o ajuste muda'
        }
        if ($duvida) { return Dizer desconhecido $duvida }
        if ($Global:PadraoJaLigado -contains $Id -and $ausentes -eq $erradas -and -not $certas) { return Dizer desconhecido 'Sem valor gravado, vale o padrão do Windows' }
        $r.Estado = if (-not $erradas) { 'ligado' } elseif (-not $certas) { 'desligado' } else { 'parcial' }
        $r
    }

    # Devolve, na ordem pedida, @{Id;Estado;Bloqueado;Motivo}. Estado: ligado, desligado, parcial, desconhecido ou naoaplica.
    function Get-EstadoTarefa {
        param([Parameter(Mandatory)][string[]]$Ids, [scriptblock]$Ler = { param($a) Read-Ajuste $a })
        $meus = if ($Global:IsDomain) { Get-GravadosPeloTurbo } else { @{} }
        foreach ($id in $Ids) {
            $r = Get-EstadoDetalhado $id $Ler $meus
            @{ Id = $r.Id; Estado = $r.Estado; Bloqueado = $r.Bloqueado; Motivo = $r.Motivo }
        }
    }

    # ---------------- ligar e desligar
    function Get-ItemRegistrado($i) { switch ($i.T) { 'reg' { "reg|$($i.P)|$($i.N)" } 'svc' { "svc|$($i.N)" } 'task' { "task|$($i.P)$($i.N)" } default { $i.T } } }

    # Do registro de desfazer, um item por coisa que a tarefa gravou e que continua como ele deixou.
    # Vale a mudança de verdade mais recente: registro em que já estava assim antes não tem para onde voltar.
    function Get-ItensParaVoltar([object[]]$Atuais, [scriptblock]$Ler, [string]$Id) {
        $alvos = @{}
        foreach ($e in $Atuais) { $alvos[(Get-ChaveEscrita $e)] = $e }
        $vistos = @{}
        foreach ($rec in Get-UndoRuns) {
            if ($rec.Undone) { continue }
            foreach ($i in @($rec.Items)) {
                $k = Get-ItemRegistrado $i
                if ($i.Voltou -or $vistos[$k]) { continue }
                $e = $alvos[$k]
                # os jogos marcados não estão na leitura rápida: valem se ainda têm o valor gravado
                if (-not $e -and $Id -eq 'gpupref' -and $i.T -eq 'reg' -and $i.P -like '*\UserGpuPreferences' -and $i.S -eq 'GpuPreference=2;') {
                    if ((& $Ler $i).Valor -eq $i.S) { $e = $i }
                }
                if (-not $e) { continue }
                $mudou = switch ($i.T) {
                    'reg'   { -not ($i.E -and (@($i.V) -join ',') -ceq (@($i.S) -join ',')) }
                    'svc'   { $i.S -ne 'Disabled' }
                    'power' { "$($i.G)" -ne $e.G }
                    default { $true }
                }
                if (-not $mudou) { continue }
                $vistos[$k] = $true
                [pscustomobject]@{ Item = $i; Arquivo = $rec.File }
            }
        }
    }

    # reaproveita o desfazer do Histórico, só com os itens desta chave
    function Undo-Itens([object[]]$Itens, [string]$Rotulo) {
        $arquivo = Join-Path $env:TEMP "turbopc-chave-$PID.json"
        try {
            [ordered]@{ Date = (Get-Date).ToString('s'); Label = $Rotulo; User = $Global:RunAs; Target = $Global:TargetUser; Version = 1; Tasks = @($Rotulo); Items = @($Itens); Notes = @(); Undone = $null } |
                ConvertTo-Json -Depth 6 | Set-Content -Path $arquivo -Encoding UTF8
            Undo-TRun -File $arquivo
        } finally { Remove-Item -LiteralPath $arquivo -Force -ErrorAction SilentlyContinue }
    }

    # marca no histórico o que já voltou, para não usar o mesmo valor de novo
    function Set-ItensVoltados([object[]]$Voltados) {
        foreach ($grupo in $Voltados | Group-Object Arquivo) {
            $rec = Get-Content -LiteralPath $grupo.Name -Raw -Encoding UTF8 | ConvertFrom-Json
            $chaves = @($grupo.Group | ForEach-Object { Get-ItemRegistrado $_.Item })
            foreach ($i in @($rec.Items)) {
                if ($chaves -contains (Get-ItemRegistrado $i)) { $i | Add-Member -NotePropertyName Voltou -NotePropertyValue (Get-Date).ToString('s') -Force }
            }
            $rec | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $grupo.Name -Encoding UTF8
        }
    }

    # Liga ou desliga uma chave e relê. Resultado: mudou, jaestava, parcial, naomudou, naocomprovado, semvolta, bloqueado ou naoaplica.
    # Só diz "mudou" quando a leitura comprova. $Executar recebe ($id, $ligar, $itens).
    function Set-Chave {
        param([Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][bool]$Ligar, [scriptblock]$Executar,
              [scriptblock]$Ler = { param($a) Read-Ajuste $a })
        $nome = ($TTasks | Where-Object { $_.Id -eq $Id } | Select-Object -First 1).Name
        if (-not $Executar) {
            $Executar = { param($id, $ligar, $itens)
                if ($ligar) { Invoke-TTasks -Ids $id -Label "Chave: $nome" -PassThru -Historico } else { Undo-Itens $itens "Chave desligada: $nome" } }
        }
        function Fim($resultado, $estado, $texto) { @{ Id = $Id; Resultado = $resultado; Estado = $estado; Texto = $texto } }

        $meus = if ($Global:IsDomain) { Get-GravadosPeloTurbo } else { @{} }
        $antes = Get-EstadoDetalhado $Id $Ler $meus
        if ($antes.Bloqueado) { return Fim bloqueado $antes.Estado $antes.Motivo }
        if ($antes.Estado -eq 'naoaplica') { return Fim naoaplica naoaplica $antes.Motivo }
        $querido = if ($Ligar) { 'ligado' } else { 'desligado' }
        if ($antes.Estado -eq $querido) { return Fim jaestava $querido "Já estava $querido" }

        $voltar = @()
        if (-not $Ligar) {
            $voltar = @(Get-ItensParaVoltar $antes.Atuais $Ler $Id)
            if (-not $voltar.Count) { return Fim semvolta $antes.Estado 'O TurboPC não tem registro de ter mudado isto neste PC: não dá para voltar por aqui' }
        }
        $falha = $null
        try {
            $saida = @(& $Executar $Id $Ligar @($voltar | ForEach-Object { $_.Item }))
            $feito = $saida | Where-Object { $_.Id -eq $Id } | Select-Object -Last 1
            if ($Ligar -and (-not $feito -or -not $feito.Ok)) { $falha = if ($feito.Mensagem) { $feito.Mensagem } else { 'o ajuste não terminou' } }
        } catch { $falha = $_.Exception.Message }

        $depois = Get-EstadoDetalhado $Id $Ler $meus
        if ($falha) { return Fim naomudou $depois.Estado "Não deu certo: $falha" }
        if (-not $Ligar -and @('desligado', 'parcial') -contains $depois.Estado) { Set-ItensVoltados $voltar }
        switch ($depois.Estado) {
            $querido       { Fim mudou $querido "Agora está $querido" }
            'parcial'      { Fim parcial parcial $(if ($Ligar) { 'Só uma parte do ajuste foi aplicada' } else { 'Só uma parte pôde voltar: o resto não tem registro' }) }
            'desconhecido' { Fim naocomprovado desconhecido "Foi aplicado, mas não dá para conferir: $($depois.Motivo)" }
            default        { Fim naomudou $depois.Estado 'O Windows continua como antes' }
        }
    }
    $Global:UndoDir = Join-Path $env:ProgramData 'TurboPC\desfazer'

    # -PassThru devolve @{Id;Ok;Mensagem;Situacao} por tarefa; sem ele nada sai, para -Auto não imprimir objetos.
    # -Historico grava a execução mesmo quando não há nada para desfazer (correções).
    function Invoke-TTasks {
        param([string[]]$Ids, [switch]$RestorePoint, [scriptblock]$OnProgress, [string]$Label = 'Otimização',
              [switch]$PassThru, [switch]$Historico)
        $sel   = @($TTasks | Where-Object { $Ids -contains $_.Id })
        $total = [math]::Max(1, $sel.Count + [int][bool]$RestorePoint)
        $i = 0
        $feitas = @()
        # enquanto roda, o log também anota a última mensagem de sucesso e de erro da tarefa atual
        $tlogNota = @{}
        $tlogOriginal = ${function:Write-TLog}
        function Write-TLog {
            param([string]$Message, [string]$Level = 'INFO')
            if ($Level -in 'OK', 'ERRO') { $tlogNota[$Level] = $Message.Trim() }
            & $tlogOriginal $Message $Level
        }
        $Global:TotalFreed = [int64]0
        $Global:UndoItems = New-Object Collections.ArrayList
        $Global:UndoNotes = New-Object Collections.ArrayList
        $Global:UndoSeen  = @{}
        Write-TLog "==== $Label | $env:COMPUTERNAME | $($sel.Count) tarefa(s) | executado por $Global:RunAs ====" 'STEP'
        if ($Global:UserHive) { Write-TLog "  ajustes de usuário vão para quem está logado: $Global:TargetUser" }
        elseif ($Global:UsuarioDesconhecido) { Write-TLog "  $Global:SemUsuario" 'WARN' }
        elseif (-not $Global:SessionUser) { Write-TLog '  ninguém logado na tela: ajustes de usuário vão para a conta que executou' 'WARN' }

        if ($RestorePoint) {
            if ($OnProgress) { $null = & $OnProgress 0 'Criando ponto de restauração...' }
            New-TRestorePoint
            $i++
        }
        foreach ($t in $sel) {
            if ($OnProgress) { $null = & $OnProgress ([int](100 * $i / $total)) $t.Name }
            $tlogNota.Clear()
            $Global:TResultadoReparo = $null
            Write-TLog "> $($t.Name)" 'STEP'
            $sw = [Diagnostics.Stopwatch]::StartNew()
            try {
                if ($Global:UsuarioDesconhecido -and (Test-TarefaDeUsuario $t)) { throw $Global:SemUsuario }
                & $t.Action | Out-Null
                Write-TLog ('  concluído em {0:N1}s' -f $sw.Elapsed.TotalSeconds)
            } catch {
                Write-TLog "  falhou: $($_.Exception.Message)" 'ERRO'
                $tlogNota.ERRO = $_.Exception.Message
            }
            $ok = -not $tlogNota.ContainsKey('ERRO')
            $mensagem = if ($Global:TResultadoReparo) { $Global:TResultadoReparo.Mensagem } elseif ($ok) { $tlogNota.OK } else { $tlogNota.ERRO }
            $feitas += [pscustomobject]@{ Id = $t.Id; Ok = $ok; Mensagem = $mensagem; Situacao = $Global:TResultadoReparo.Situacao }
            $i++
        }
        if (@($sel | Where-Object Cat -eq 'Limpeza').Count) { Add-UndoNote 'Arquivos apagados na limpeza não voltam (eram temporários e cache, o Windows recria o que precisar).' }
        if ($Historico -and -not ($Global:UndoItems.Count + $Global:UndoNotes.Count)) { Add-UndoNote 'Este reparo não tem o que desfazer.' }
        if ($Global:UndoItems.Count -or $Global:UndoNotes.Count) {
            try {
                New-Item -ItemType Directory -Path $Global:UndoDir -Force | Out-Null
                $file = Join-Path $Global:UndoDir ('{0}.json' -f (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'))
                [ordered]@{
                    Date = (Get-Date).ToString('s'); Label = $Label; User = $Global:RunAs; Target = $Global:TargetUser; Version = 1
                    Tasks = @($sel | ForEach-Object Name); Items = @($Global:UndoItems); Notes = @($Global:UndoNotes); Undone = $null
                } | ConvertTo-Json -Depth 6 | Set-Content -Path $file -Encoding UTF8
                Write-TLog "  $($Global:UndoItems.Count) alteração(ões) guardada(s): dá para desfazer em Histórico" 'OK'
            } catch { Write-TLog "  não foi possível salvar o desfazer: $($_.Exception.Message)" 'WARN' }
        }
        $Global:UndoItems = $null
        if ($OnProgress) { $null = & $OnProgress 100 'Concluído' }
        Write-TLog "==== Fim. Espaço liberado: $(Format-Size $Global:TotalFreed). Reinicie o PC para aplicar tudo. ====" 'STEP'
        if ($PassThru) { $feitas }
    }

    function Get-UndoRuns {
        Get-ChildItem -Path $Global:UndoDir -Filter *.json -ErrorAction SilentlyContinue | Sort-Object Name -Descending | ForEach-Object {
            try { $r = Get-Content $_.FullName -Raw -Encoding UTF8 | ConvertFrom-Json; $r | Add-Member -NotePropertyName File -NotePropertyValue $_.FullName -Force; $r } catch {}
        }
    }

    # Volta cada valor guardado, do último para o primeiro
    function Undo-TRun {
        param([string]$File, [scriptblock]$OnProgress)
        $rec = Get-Content $File -Raw -Encoding UTF8 | ConvertFrom-Json
        $items = @($rec.Items)
        [array]::Reverse($items)
        # HKCU aqui seria o de quem executa: melhor não desfazer nada e o registro continua valendo
        if ($Global:UsuarioDesconhecido -and @($items | Where-Object { $_.T -eq 'reg' -and $_.P -match '^HKCU:' }).Count) {
            Write-TLog $Global:SemUsuario 'ERRO'
            return
        }
        # ajustes de usuário de outra pessoa só voltam com ela logada (o registro dela precisa estar carregado)
        $away = @($items | Where-Object { $_.T -eq 'reg' -and $_.P -match '^Registry::HKEY_USERS\\(S-[\d-]+)' -and -not (Test-Path "Registry::HKEY_USERS\$($Matches[1])") })
        if ($away) { Write-TLog "  $($away.Count) ajuste(s) de usuário são de $($rec.Target), que não está logado agora: entre com esse usuário e desfaça de novo para voltar esses também" 'WARN' }
        Write-TLog "==== Desfazendo: $($rec.Label) de $(([datetime]$rec.Date).ToString('dd/MM/yyyy HH:mm')) ($($items.Count) alterações) ====" 'STEP'
        $ok = 0; $fail = 0; $i = 0
        foreach ($it in $items) {
            $i++
            if ($OnProgress) { & $OnProgress ([int](100 * $i / [math]::Max(1, $items.Count))) "Desfazendo $i de $($items.Count)" }
            try {
                # política (GPO) que mudou depois do TurboPC: a empresa mexeu nela, então fica como a empresa deixou
                if ($it.T -eq 'reg' -and $it.P -match '\\Policies\\' -and $it.PSObject.Properties.Name -contains 'S') {
                    $cur = (Get-ItemProperty -LiteralPath $it.P -Name $it.N -ErrorAction SilentlyContinue).($it.N)
                    if ($null -eq $cur -or (@($cur) -join ',') -ne (@($it.S) -join ',')) {
                        Write-TLog "  $($it.N) em $($it.P -replace '^Registry::', '') foi mudado depois (provavelmente pela GPO): mantido como está"
                        $ok++; continue
                    }
                }
                switch ($it.T) {
                    'reg' {
                        if ($it.E) {
                            $val = switch ($it.K) {
                                'Binary'      { [byte[]]@($it.V) }
                                'DWord'       { [int]$it.V }
                                'QWord'       { [long]$it.V }
                                'MultiString' { [string[]]@($it.V) }
                                default       { [string]$it.V }
                            }
                            if (-not (Test-Path -LiteralPath $it.P)) { New-Item -Path $it.P -Force | Out-Null }
                            New-ItemProperty -LiteralPath $it.P -Name $it.N -Value $val -PropertyType $it.K -Force -ErrorAction Stop | Out-Null
                        } elseif (Test-Path -LiteralPath $it.P) {
                            $k = Get-Item -LiteralPath $it.P
                            if ($it.PSObject.Properties.Name -contains 'KX' -and -not $it.KX -and $k.SubKeyCount -eq 0 -and $k.ValueCount -le 1) {
                                # chave criada pelo TurboPC e sem mais nada dentro: sai inteira (ex.: menu de clique direito clássico)
                                Remove-Item -LiteralPath $it.P -Force -ErrorAction Stop
                            } else {
                                # pelo .NET porque o Remove-ItemProperty não apaga o valor "(padrão)" de uma chave
                                $hives = @{ HKEY_LOCAL_MACHINE = [Microsoft.Win32.Registry]::LocalMachine; HKEY_USERS = [Microsoft.Win32.Registry]::Users; HKEY_CURRENT_USER = [Microsoft.Win32.Registry]::CurrentUser }
                                $full = $k.Name   # ex.: HKEY_USERS\S-1-5-...\Software\...
                                $root, $sub = $full -split '\\', 2
                                $w = $hives[$root].OpenSubKey($sub, $true)
                                if ($w) { $w.DeleteValue($(if ($it.N -eq '(default)') { '' } else { $it.N }), $false); $w.Close() }
                            }
                        }
                    }
                    'svc' {
                        if ('Automatic', 'Manual', 'Disabled' -contains $it.S) { Set-Service -Name $it.N -StartupType $it.S -ErrorAction Stop }
                        if ($it.R) { Start-Service -Name $it.N -ErrorAction SilentlyContinue }
                        Write-TLog "  serviço $($it.N) -> $($it.S)"
                    }
                    'task'  { Enable-ScheduledTask -TaskPath $it.P -TaskName $it.N -ErrorAction Stop | Out-Null; Write-TLog "  tarefa $($it.N) religada" }
                    'power' { powercfg /setactive $it.G | Out-Null; Write-TLog '  plano de energia anterior restaurado' }
                    'hib'   { powercfg /hibernate on | Out-Null; Write-TLog '  hibernação religada' }
                }
                $ok++
            } catch {
                $fail++
                Write-TLog "  não deu para desfazer $($it.T) $($it.P) $($it.N): $($_.Exception.Message)" 'WARN'
            }
        }
        foreach ($n in @($rec.Notes)) { if ($n) { Write-TLog "  atenção: $n" 'WARN' } }
        $rec.Undone = (Get-Date).ToString('s')
        $rec.PSObject.Properties.Remove('File')
        $rec | ConvertTo-Json -Depth 6 | Set-Content -Path $File -Encoding UTF8
        Write-TLog "==== Desfeito: $ok alteração(ões) revertida(s), $fail com problema. Reinicie o PC. ====" 'STEP'
    }
}

. $TaskLibrary

# ---------------------------------------------------------------- motor de verificação
# Como a biblioteca de tarefas, fica num scriptblock para carregar também nas threads das verificações.
# Nada aqui altera o PC.
$DiagLibrary = {
    # texto deste scriptblock: cada thread de verificação carrega o motor a partir dele
    $Global:DiagTexto = $MyInvocation.MyCommand.ScriptBlock.ToString()
    $Global:Verificacoes = New-Object Collections.ArrayList

    function New-Resultado {
        param(
            [Parameter(Mandatory)][string]$Id,
            [Parameter(Mandatory)][ValidateSet('certo', 'atencao', 'urgente', 'naoverificado', 'naoaplica')][string]$Estado,
            [Parameter(Mandatory)][string]$Texto,
            [string]$Detalhe, [hashtable]$Dados, [string]$Correcao, [string]$Motivo
        )
        [pscustomobject]@{ Id = $Id; Estado = $Estado; Texto = $Texto; Detalhe = $Detalhe; Dados = $Dados; Correcao = $Correcao; Motivo = $Motivo }
    }

    # Coletar lê o Windows e devolve uma hashtable; Avaliar só faz conta com ela e devolve um resultado.
    # Coletar roda em outra thread: não enxerga variáveis de quem registrou.
    function Add-Verificacao {
        param(
            [Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][string]$Nome, [Parameter(Mandatory)][string]$Icone,
            [Parameter(Mandatory)][int]$Limite, [Parameter(Mandatory)][scriptblock]$Coletar, [Parameter(Mandatory)][scriptblock]$Avaliar,
            [switch]$SobDemanda
        )
        foreach ($v in @($Global:Verificacoes | Where-Object { $_.Id -eq $Id })) { $Global:Verificacoes.Remove($v) }
        [void]$Global:Verificacoes.Add([pscustomobject]@{
            Id = $Id; Nome = $Nome; Icone = $Icone; Limite = $Limite; SobDemanda = [bool]$SobDemanda; Coletar = $Coletar; Avaliar = $Avaliar
        })
    }

    # "Não verificado" nunca conta como certo; "não se aplica" não atrapalha
    function Get-Resumo {
        param([object[]]$Resultados)
        $por = @{}
        foreach ($e in 'urgente', 'atencao', 'naoverificado', 'certo', 'naoaplica') { $por[$e] = @($Resultados | Where-Object { $_.Estado -eq $e }) }
        @{
            Urgentes       = $por.urgente
            Atencoes       = $por.atencao
            NaoVerificados = $por.naoverificado
            Certos         = $por.certo
            TudoCerto      = $por.certo.Count -gt 0 -and -not ($por.urgente.Count + $por.atencao.Count + $por.naoverificado.Count)
            Ordenados      = @($por.urgente) + @($por.atencao) + @($por.naoverificado) + @($por.certo) + @($por.naoaplica)
        }
    }

    # Registro sem nenhum evento é resultado normal; o Get-WinEvent trata como erro
    function Get-Eventos {
        param([Parameter(Mandatory)][hashtable]$Filtro, [int]$Max = 50)
        try { Get-WinEvent -FilterHashtable $Filtro -MaxEvents $Max -ErrorAction Stop }
        catch { if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*') { throw } }
    }

    # pelo tipo e código do erro, nunca pelo texto traduzido do Windows
    function Get-MotivoErro($Erro) {
        if ($Erro.CategoryInfo.Category -eq 'PermissionDenied') { return 'permissao' }
        $e = $Erro.Exception
        while ($e) {
            if ($e -is [UnauthorizedAccessException] -or $e -is [Security.SecurityException] -or
                (0x80070005, 0x80041003) -contains $e.HResult -or "$($e.NativeErrorCode)" -match '^(AccessDenied|5)$') { return 'permissao' }
            $e = $e.InnerException
        }
        'erro'
    }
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
    # quem a pessoa abre para usar: pesar é o esperado, não é defeito
    $Global:ProgramasDeUso = 'chrome', 'msedge', 'msedgewebview2', 'firefox', 'opera', 'brave', 'vivaldi',
        'Adobe Premiere Pro', 'AfterFX', 'Photoshop', 'Resolve', 'ffmpeg', 'HandBrake', 'obs64', 'kdenlive', 'CapCut', 'blender',
        'devenv', 'Code', 'MSBuild', 'VBCSCompiler', 'cl', 'link', 'dotnet', 'node', 'python', 'java', 'javac', 'gradle', 'cargo', 'rustc', 'gcc', 'cc1plus'
    function Test-UsoDeProposito($Processo) { [bool]($Processo.Janela -or $Global:ProgramasDeUso -contains $Processo.Nome) }
    # processo que a análise não pode chamar de defeito nem de outra coisa: só o que se manteve pesado
    function Get-Pesados([object[]]$Processos) {
        @($Processos | Where-Object { $_ -and $_.Sustentado -ge 20 } | Sort-Object { $_.Sustentado } -Descending)
    }
    function Test-Indesejado($Processo, [bool]$EmJogo) {
        [bool]($Processo.Origem -and $Processo.Assinado -eq $false -and $Processo.Sustentado -ge 20 -and -not ($EmJogo -and $Processo.Janela))
    }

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
            if ($m.Disco.SemWmi) { $provas += 'medido por gravação de teste, porque o WMI não respondeu' }
            if ($null -ne $m.Disco.Uso) { $provas += "disco ocupado $([math]::Round($m.Disco.Uso))% do tempo" }
            if ($m.Eventos.Disco -gt 0) { $provas += "$($m.Eventos.Disco) erro(s) de disco no registro em 7 dias" }
            Somar disco $confianca 'O disco está demorando a responder' $provas @(
                'Faça backup dos arquivos importantes antes de qualquer coisa', 'Veja a saúde do disco em Reparar', 'Procure erros no disco (chkdsk /scan)') $null
        }

        $bl = $m.Bitlocker
        if ($bl.Conversao) {
            Somar criptografia provavel "O BitLocker está $($bl.Conversao) o disco agora" "$($bl.Porcentagem)% do disco criptografado neste momento" @(
                'Deixe o PC ligado e na tomada até terminar: a lentidão passa sozinha', $Global:AvisoBitLocker) $null
        }

        $pesados = @(Get-Pesados $processos)
        $indesejados = @($pesados | Where-Object { Test-Indesejado $_ $m.EmJogo })
        foreach ($p in $indesejados | Select-Object -First 3) {
            $onde = if ($p.Origem -eq 'temporaria') { 'de uma pasta temporária' } else { 'da pasta AppData' }
            Somar indesejado possivel "$($p.Nome) é um possível programa indesejado" @(
                "$($p.Nome): $([math]::Round($p.Sustentado))% do processador, sustentado", 'não tem assinatura digital válida', "roda $onde") @(
                'Faça uma verificação completa com o antivírus', 'Se você conhece e instalou esse programa, pode ignorar o aviso') abrirseguranca
        }

        # uso alto sem jogo: um culpado, ou o quanto não dá para ver. Sem intervalos medidos não se acusa ninguém
        if (-not $m.EmJogo -and @($processos | Where-Object { $null -ne $_.Sustentado }).Count) {
            $candidatos = @($pesados | Where-Object { $_.Grupo -notin 'antivirus', 'windowsupdate' -and -not (Test-Indesejado $_ $false) })
            $culpado = $candidatos | Where-Object { -not (Test-UsoDeProposito $_) } | Select-Object -First 1
            $total = $m.Cpu.Media
            $visivel = CpuDe { $true }
            $oculto = if ($null -ne $total) { [math]::Max(0, [math]::Round($total - $visivel)) } else { 0 }
            if ($culpado) {
                $servicos = @($culpado.Servicos | Where-Object { $_ }) -join ', '
                $texto = if ($culpado.Nome -ne 'svchost') { "O programa $($culpado.Nome) está ocupando o processador" }
                         elseif ($servicos) { "Serviços do Windows estão ocupando o processador: $servicos" }
                         else { 'Um serviço do Windows (svchost) está ocupando o processador' }
                $provas = @("$($culpado.Nome): $([math]::Round($culpado.Sustentado))% do processador, sustentado, sem jogo aberto")
                if ($oculto -ge 20) { $provas += "uso total $([math]::Round($total))%, com $oculto% não identificados" }
                $confianca = if ($culpado.Sustentado -ge 50) { 'provavel' } else { 'possivel' }
                Somar programa $confianca $texto $provas @('Reinicie o PC', 'Se voltar depois de reiniciar, atualize ou desinstale o programa') reiniciar
            }
            elseif ($total -ge 50 -and ($oculto -ge 50 -or -not $pesados.Count)) {
                $texto = if ($oculto -ge 20) { 'O processador está ocupado e não dá para ver por quem' } else { 'O uso do processador está dividido entre muitos programas' }
                Somar programa possivel $texto "uso total $([math]::Round($total))%; programas visíveis somam $([math]::Round($visivel))%; $oculto% não identificados" @(
                    'Reinicie o PC', 'Se voltar, abra o Gerenciador de Tarefas como administrador e veja a aba Detalhes') reiniciar
            }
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
            # média de várias leituras; sozinha só aponta quando chega no limite do processador
            $t = $m.Temperatura
            $faixa = if ($null -ne $t.Media) { Get-FaixaCpu $t.Media $t.Limite } else { 'certo' }
            $confianca = if ($lento -or $v.Limite) { 'provavel' } elseif ($m.Eventos.LimiteCpu -gt 0 -or $faixa -eq 'urgente') { 'possivel' }
            if ($confianca) {
                $provas = @("processador com $([math]::Round($m.Cpu.Media))% de uso")
                if ($faixa -ne 'certo') { $provas += "processador a $([math]::Round($t.Media)) °C em média$(if ($t.Limite) { " (limite $($t.Limite) °C)" })" }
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
            $passos = @('A Microsoft orienta ativar o TPM 2.0 nas configurações da BIOS'; if ($bl.Estado -eq 'ligado') { $Global:AvisoBitLocker })
            Somar conhecido possivel 'Problema conhecido desta versão do Windows em PC sem TPM' @("serviços do Windows usando $([math]::Round($svchost))% do processador", 'TPM não encontrado') $passos $null
        }

        if ($m.WmiMudo) {
            $c = New-CausaWmi -Falharam @() -Clientes $m.ClientesWmi
            Somar $c.Id $c.Confianca $c.Texto $c.Provas $c.Sugestoes $c.Correcao
        }

        @($causas | Where-Object { $_.Confianca -eq 'provavel' }) + @($causas | Where-Object { $_.Confianca -eq 'possivel' })
    }

    # sugerir apagar ou resetar o repositório do WMI de cara pode estragar o PC: começa por reiniciar
    function New-CausaWmi([string[]]$Falharam, [string[]]$Clientes) {
        $provas = @(
            if ($Falharam) { "não responderam a tempo: $($Falharam -join ', ')" } else { 'uma consulta ao WMI ficou sem resposta durante a medição' }
            if ($Clientes) { "programas que mais aparecem nas falhas do WMI: $($Clientes -join ', ')" }
        )
        @{ Id = 'wmi'; Confianca = 'possivel'; Texto = 'Uma parte do Windows (WMI) não está respondendo'; Provas = $provas; Correcao = 'reiniciar'
           Sugestoes = @('Reinicie o PC', 'Se voltar depois de reiniciar, atualize ou desinstale o programa que mais aparece nas provas') }
    }

    # Várias verificações que dependem do WMI estourando o tempo já são um achado. Função sobre os resultados
    # prontos: serve a qualquer tela. Chamar de novo não repete o achado.
    function Add-AchadoWmi {
        param([object[]]$Resultados, [scriptblock]$LerClientes = { Get-ClientesWmi })
        if (@($Resultados | Where-Object { $_.Id -eq 'wmi' }).Count) { return $Resultados }
        $dependem = 'lentidao', 'temperatura', 'internet', 'impressora', 'disco', 'protecao', 'equipamento'
        $lentidao = $Resultados | Where-Object { $_.Id -eq 'lentidao' -and $_.Dados.Medicao } | Select-Object -First 1
        $jaTem = @($lentidao.Dados.Causas | Where-Object { $_.Id -eq 'wmi' })
        $falhas = @($Resultados | Where-Object { $dependem -contains $_.Id -and (($_.Motivo -eq 'tempo') -or ($_.Id -eq 'lentidao' -and $_.Dados.Medicao.WmiMudo)) })
        if ($falhas.Count -lt 3) { return $Resultados }
        $nomes = @($falhas | ForEach-Object { $id = $_.Id; $v = $Global:Verificacoes | Where-Object { $_.Id -eq $id } | Select-Object -First 1; if ($v) { $v.Nome } else { $id } })
        $clientes = @(if ($jaTem.Count) { $lentidao.Dados.Medicao.ClientesWmi } else { & $LerClientes })
        $causa = New-CausaWmi -Falharam $nomes -Clientes $clientes
        $frase = "$($causa.Texto) (possível): $($causa.Provas -join '; ')"

        if (-not $lentidao) {
            return @($Resultados) + (New-Resultado -Id wmi -Estado atencao -Texto $causa.Texto -Correcao $causa.Correcao -Detalhe ((@($frase) + $causa.Sugestoes) -join "`n"))
        }
        if ($jaTem.Count) { $jaTem[0].Provas = $causa.Provas; return $Resultados }
        $lentidao.Dados.Causas = @($lentidao.Dados.Causas | Where-Object { $_ }) + $causa
        $lentidao.Detalhe = (@($lentidao.Detalhe, $frase) | Where-Object { $_ }) -join "`n"
        if ($lentidao.Dados.SemCausa) {
            $lentidao.Dados.SemCausa = $false; $lentidao.Estado = 'atencao'; $lentidao.Texto = "Pode ser: $($causa.Texto)"; $lentidao.Correcao = $causa.Correcao
        }
        $Resultados
    }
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
    # roda dentro da thread de cada verificação
    $Global:DiagTrabalho = {
        param($Motor, $Coletar)
        $ErrorActionPreference = 'Stop'
        try {
            . ([scriptblock]::Create($Motor))
            $dados = @(& ([scriptblock]::Create($Coletar))) | Where-Object { $_ -is [Collections.IDictionary] } | Select-Object -Last 1
            if ($null -eq $dados) { throw 'a coleta não devolveu dados' }
            @{ Dados = $dados }
        } catch {
            @{ Motivo = Get-MotivoErro $_; Erro = $_.Exception.Message }
        }
    }.ToString()

    function New-NaoVerificado([string]$Id, [string]$Motivo, [string]$Detalhe) {
        $texto = switch ($Motivo) {
            'tempo'     { 'Demorou demais para responder' }
            'permissao' { 'Sem permissão para verificar' }
            'cancelado' { 'Verificação cancelada' }
            default     { 'Não deu para verificar' }
        }
        New-Resultado -Id $Id -Estado naoverificado -Texto $texto -Motivo $Motivo -Detalhe $Detalhe
    }

    # o limite geral é de 60 s, mas nunca corta uma verificação demorada pedida de propósito (a lentidão leva 1 minuto)
    function Get-LimiteGeral([object[]]$Selecionadas) { [math]::Max(60, [int]($Selecionadas | ForEach-Object { $_.Limite } | Measure-Object -Maximum).Maximum + 15) }

    # Devolve um resultado por verificação, na ordem do registro. $Controle.Cancelar = $true interrompe.
    # $AoMudar recebe ($id, $fase, $resultado), com fase 'inicio' ou 'fim', na thread de quem chamou.
    function Invoke-Verificacoes {
        param([string[]]$Ids, [int]$LimiteGeral, [int]$Paralelo = 4, [hashtable]$Controle, [scriptblock]$AoMudar)
        $sel = @($Global:Verificacoes | Where-Object { if ($Ids) { $Ids -contains $_.Id } else { -not $_.SobDemanda } })
        if (-not $sel.Count) { return }
        if (-not $LimiteGeral) { $LimiteGeral = Get-LimiteGeral $sel }

        $feitos = @{}
        $fila   = New-Object Collections.Queue
        foreach ($v in $sel) { $fila.Enqueue($v) }
        $ativos = New-Object Collections.ArrayList
        $presos = 0
        $avisar = {
            param($id, $fase, $resultado)
            if ($AoMudar) { try { $null = & $AoMudar $id $fase $resultado } catch { Write-Warning "AoMudar: $($_.Exception.Message)" } }
        }
        $fechar = { param($id, $resultado) $feitos[$id] = $resultado; & $avisar $id 'fim' $resultado }
        # consulta presa não dá para interromper: pede para parar e segue sem esperar
        $largar = { param($a, $motivo) [void]$a.Ps.BeginStop($null, $null); $ativos.Remove($a); & $fechar $a.V.Id (New-NaoVerificado $a.V.Id $motivo) }

        # o pool tem vaga para todas, senão uma consulta presa seguraria a fila; o $Paralelo é controlado no laço
        $pool = [runspacefactory]::CreateRunspacePool(1, $sel.Count)
        $pool.Open()
        $relogio = [Diagnostics.Stopwatch]::StartNew()
        try {
            while ($fila.Count -or $ativos.Count) {
                # primeiro colhe o que já terminou, para não perder nada no cancelamento
                foreach ($a in @($ativos | Where-Object { $_.Handle.IsCompleted })) {
                    $ativos.Remove($a)
                    try {
                        $saida = @($a.Ps.EndInvoke($a.Handle))[-1]
                        if ($saida.Motivo) { $r = New-NaoVerificado $a.V.Id $saida.Motivo $saida.Erro }
                        else {
                            $r = @(& $a.V.Avaliar $saida.Dados)[-1]
                            if (-not $r.Estado) { throw 'a avaliação não devolveu resultado' }
                        }
                    } catch { $r = New-NaoVerificado $a.V.Id 'erro' $_.Exception.Message }
                    $a.Ps.Dispose()
                    & $fechar $a.V.Id $r
                }

                $parar = if ($Controle -and $Controle.Cancelar) { 'cancelado' } elseif ($relogio.Elapsed.TotalSeconds -ge $LimiteGeral) { 'tempo' }
                if ($parar) {
                    foreach ($a in @($ativos)) { $presos++; & $largar $a $parar }
                    while ($fila.Count) { $v = $fila.Dequeue(); & $fechar $v.Id (New-NaoVerificado $v.Id $parar) }
                    break
                }
                foreach ($a in @($ativos | Where-Object { $_.Relogio.Elapsed.TotalSeconds -ge $_.V.Limite })) { $presos++; & $largar $a 'tempo' }

                while ($fila.Count -and $ativos.Count -lt $Paralelo -and -not ($Controle -and $Controle.Cancelar)) {
                    $v = $fila.Dequeue()
                    & $avisar $v.Id 'inicio' $null
                    $ps = [powershell]::Create()
                    $ps.RunspacePool = $pool
                    [void]$ps.AddScript($Global:DiagTrabalho).AddArgument($Global:DiagTexto).AddArgument($v.Coletar.ToString())
                    [void]$ativos.Add([pscustomobject]@{ V = $v; Ps = $ps; Handle = $ps.BeginInvoke(); Relogio = [Diagnostics.Stopwatch]::StartNew() })
                }
                if ($ativos.Count) { Start-Sleep -Milliseconds 30 }
            }
        } finally {
            # fechar esperando travaria junto com a consulta presa
            if ($presos -or $ativos.Count) { [void]$pool.BeginClose($null, $null) } else { $pool.Dispose() }
        }
        foreach ($v in $sel) { $feitos[$v.Id] }
    }
}

. $DiagLibrary
# ---------------------------------------------------------------- correções
# Precisa da biblioteca de tarefas e do motor já carregados. Fica num scriptblock para carregar também em outra thread.
# "Resolvido" só sai quando um novo teste comprova. O SFC não tem novo teste: nunca diz "resolvido".
$CorrecaoLibrary = {
    function New-Correcao {
        param([string]$Id, [string]$Nome, [string]$Demora, [string]$Depois, [string]$Tarefa, [string]$Verificacao,
              [switch]$Confirmar, [string]$Aviso, [string]$Proximo, [switch]$DaEmpresa)
        if ($DaEmpresa -and $Global:IsDomain) { $Aviso = "$Aviso Em PC de empresa, essa configuração pode ser controlada pela TI.".Trim() }
        [pscustomobject]@{
            Id = $Id; Nome = $Nome; Confirmar = [bool]$Confirmar; Aviso = $Aviso; Demora = $Demora
            Tipo = $(if ($Tarefa) { 'tarefa' } else { 'abrir' }); Tarefa = $Tarefa; Verificacao = $Verificacao
            Depois = $Depois; Proximo = $Proximo
        }
    }

    $Global:Correcoes = @(
        New-Correcao -Id limpardns -Nome 'Limpar o cache de DNS' -Demora 'poucos segundos' -Tarefa dns -Verificacao internet -Depois testar `
            -DaEmpresa -Proximo 'Reinicie o roteador e o computador e verifique de novo'
        New-Correcao -Id netreset -Nome 'Resetar a rede' -Demora 'menos de 1 minuto, mais o reinício' -Tarefa netreset -Verificacao internet -Depois reiniciar `
            -Confirmar -DaEmpresa -Aviso 'Precisa reiniciar. IP fixo e VPN podem precisar ser configurados de novo.' `
            -Proximo 'Reinicie o computador e verifique de novo'
        New-Correcao -Id iniciarsom -Nome 'Iniciar o serviço de som' -Demora 'poucos segundos' -Tarefa audiostart -Verificacao som -Depois testar `
            -Proximo 'Reinicie o computador e confira a saída de som escolhida'
        New-Correcao -Id printqueue -Nome 'Destravar a fila de impressão' -Demora 'menos de 1 minuto' -Tarefa printqueue -Verificacao impressora -Depois testar `
            -Confirmar -Aviso 'Cancela todas as impressões que estão na fila.' `
            -Proximo 'Confira se a impressora está ligada e conectada'
        New-Correcao -Id wureset -Nome 'Consertar o Windows Update' -Demora 'alguns minutos' -Tarefa wureset -Verificacao atualizacoes -Depois faltatestar `
            -Confirmar -DaEmpresa -Aviso 'O próximo Windows Update demora mais, porque ele reconstrói o histórico.' `
            -Proximo 'Reinicie o computador e tente de novo'
        New-Correcao -Id timesync -Nome 'Acertar o relógio' -Demora 'poucos segundos' -Tarefa timesync -Verificacao relogio -Depois testar `
            -Confirmar:([bool]$Global:IsDomain) -DaEmpresa -Proximo 'Confira a data, a hora e o fuso nas Configurações do Windows'
        New-Correcao -Id sfc -Nome 'Verificar arquivos do Windows' -Demora '10 a 30 minutos' -Tarefa sfc -Depois sfc `
            -Confirmar -Aviso 'Leva de 10 a 30 minutos. Não desligue o computador.' `
            -Proximo 'Rode o reparo da imagem do Windows (DISM) e depois o SFC de novo'
        New-Correcao -Id limpar -Nome 'Liberar espaço' -Demora 'você escolhe o que limpar' -Depois aberto
        New-Correcao -Id reiniciar -Nome 'Reiniciar o computador' -Demora 'alguns minutos' -Depois aberto `
            -Confirmar -Aviso 'Salve o que estiver aberto antes de reiniciar.'
        New-Correcao -Id abrirseguranca -Nome 'Abrir a Segurança do Windows' -Demora 'poucos segundos' -Depois aberto
    )

    # Quem chama é que pede a confirmação (Confirmar e Aviso). As correções de abrir não executam nada aqui.
    # $Executar recebe ($tarefa, $nome) e devolve @{Id;Ok;Mensagem;Situacao}; $Verificar recebe o id da verificação.
    function Invoke-Correcao {
        param(
            [Parameter(Mandatory)][string]$Id,
            [scriptblock]$Executar = { param($tarefa, $nome) Invoke-TTasks -Ids $tarefa -Label "Correção: $nome" -PassThru -Historico },
            [scriptblock]$Verificar = { param($verificacao) Invoke-Verificacoes -Ids $verificacao }
        )
        $c = $Global:Correcoes | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
        if (-not $c) { throw "Correção desconhecida: $Id" }
        $fim = { param($resultado, $texto, $proximo) [pscustomobject]@{ Id = $c.Id; Resultado = $resultado; Texto = $texto; Proximo = $proximo } }

        if ($c.Tipo -eq 'abrir') { return & $fim aberto $c.Nome $null }

        # sem a confirmação de que a tarefa deu certo, não é sucesso nem vale testar
        try { $feito = @(& $Executar $c.Tarefa $c.Nome) | Where-Object { $_.Id -eq $c.Tarefa } | Select-Object -Last 1 }
        catch { $feito = @{ Ok = $false; Mensagem = $_.Exception.Message } }
        if (-not $feito -or -not $feito.Ok) {
            $porque = if ($feito.Mensagem) { $feito.Mensagem } else { 'o reparo não terminou' }
            return & $fim naoresolveu "Não resolveu: $porque" $c.Proximo
        }

        switch ($c.Depois) {
            'reiniciar'   {
                $texto = if ($feito.Situacao -eq 'parcial') { $feito.Mensagem } else { 'Aplicado. Falta reiniciar o computador' }
                return & $fim reiniciar $texto $c.Proximo
            }
            'faltatestar' { return & $fim faltatestar 'Aplicado, falta testar' 'Procurar atualizações' }
            'sfc'         {
                switch ($feito.Situacao) {
                    'consertou' { return & $fim reiniciar 'Arquivos do Windows consertados. Falta reiniciar o computador' 'Reinicie o computador' }
                    'intacto'   { return & $fim faltatestar 'Os arquivos do Windows estão íntegros' 'Se a tela azul voltar, a causa é outra: veja memória, temperatura e drivers' }
                    default     { return & $fim faltatestar 'Aplicado, falta testar' 'Verifique de novo' }
                }
            }
        }

        try { $teste = @(& $Verificar $c.Verificacao) | Where-Object { $_.Id -eq $c.Verificacao } | Select-Object -Last 1 }
        catch { $teste = $null }
        switch ($teste.Estado) {
            'certo' { & $fim resolvido "Resolvido: $($teste.Texto)" $null }
            { $_ -in 'atencao', 'urgente' } { & $fim naoresolveu "Não resolveu: $($teste.Texto)" $c.Proximo }
            default { & $fim faltatestar 'Aplicado, falta testar' 'Verifique de novo' }
        }
    }
}

. $CorrecaoLibrary
# ---------------------------------------------------------------- reparo completo
# Precisa da biblioteca de tarefas e do motor já carregados. As etapas são injetáveis para os testes.
$ReparoLibrary = {
    $Global:EtapasReparo = [ordered]@{
        saude  = 'Saúde do disco'
        ponto  = 'Ponto de restauração'
        chkdsk = 'Verificação do disco (chkdsk)'
        dism   = 'Imagem do Windows (DISM)'
        sfc    = 'Arquivos do sistema (SFC)'
    }

    # saude devolve o resultado da verificação "disco"; as demais devolvem @{Ok;Mensagem;Situacao;Reiniciar}
    function Get-EtapasPadrao {
        @{
            saude  = { Invoke-Verificacoes -Ids disco }
            ponto  = {
                New-TRestorePoint
                # a função só registra no log: confere se existe um ponto das últimas 24 h
                $ultimo = Get-ComputerRestorePoint -ErrorAction SilentlyContinue |
                    ForEach-Object { $_.ConvertToDateTime($_.CreationTime) } | Sort-Object -Descending | Select-Object -First 1
                @{ Ok = [bool]($ultimo -and ((Get-Date) - $ultimo).TotalHours -lt 24); Mensagem = 'não foi possível criar o ponto de restauração' }
            }
            chkdsk = { Invoke-TTasks -Ids chkdsk -PassThru -Label 'Reparo completo: chkdsk' }
            dism   = { Invoke-TTasks -Ids dism -PassThru -Label 'Reparo completo: DISM' }
            sfc    = { Invoke-TTasks -Ids sfc -PassThru -Label 'Reparo completo: SFC' }
            # não é etapa: só decide se o aviso da chave de recuperação entra no fim
            bitlocker = { Get-EstadoBitLocker; Close-SessaoWmi }
        }
    }

    # $Controle.Parar = $true interrompe entre etapas, nunca no meio de uma.
    # $AoMudar recebe ($id, $fase, $etapa), com fase 'inicio' ou 'fim'.
    function Invoke-ReparoCompleto {
        param([hashtable]$Etapas, [hashtable]$Controle, [scriptblock]$AoMudar)
        if (-not $Etapas) { $Etapas = Get-EtapasPadrao }
        # ou todas simuladas, ou todas de verdade: nunca completa um conjunto parcial com o reparo real
        $faltam = @($Global:EtapasReparo.Keys | Where-Object { -not $Etapas[$_] })
        if ($faltam) { throw "Etapas sem ação: $($faltam -join ', ')" }

        $feitas = New-Object Collections.ArrayList
        $avisar = {
            param($id, $fase, $etapa)
            if ($AoMudar) { try { $null = & $AoMudar $id $fase $etapa } catch { Write-Warning "AoMudar: $($_.Exception.Message)" } }
        }
        $discoRuim = $false; $parado = $false; $reiniciar = $false; $avisoSaude = $false; $dismSemConfirmar = $false

        foreach ($id in $Global:EtapasReparo.Keys) {
            if (-not $discoRuim -and $Controle -and $Controle.Parar) { $parado = $true }
            $etapa = @{ Id = $id; Estado = 'pulado'; Texto = 'Não foi feito'; Minutos = 0 }
            if (-not $discoRuim -and -not $parado) {
                & $avisar $id 'inicio' $null
                $relogio = [Diagnostics.Stopwatch]::StartNew()
                try { $r = @(& $Etapas[$id]) | Where-Object { $_.Estado -or $null -ne $_.Ok } | Select-Object -Last 1 }
                catch { $r = @{ Ok = $false; Mensagem = $_.Exception.Message } }
                $etapa.Minutos = [math]::Round($relogio.Elapsed.TotalMinutes, 1)

                if ($id -eq 'saude') {
                    if ($r.Estado -eq 'urgente') { $discoRuim = $true; $etapa.Estado = 'falhou'; $etapa.Texto = $r.Texto }
                    elseif ($r.Estado -in 'certo', 'atencao') { $etapa.Estado = 'feito'; $etapa.Texto = $r.Texto }
                    else { $avisoSaude = $true; $etapa.Texto = 'Não deu para conferir a saúde do disco' }
                }
                elseif ($id -eq 'sfc') {
                    # sem a confirmação do CBS.log não é sucesso
                    if ($r.Ok -and $r.Situacao -eq 'consertou') {
                        $etapa.Estado = 'consertou'
                        if ($false -ne $r.Reiniciar) { $reiniciar = $true }
                    }
                    elseif ($r.Ok -and $r.Situacao -eq 'intacto') { $etapa.Estado = 'feito' }
                    else { $etapa.Estado = 'falhou' }
                    $etapa.Texto = if ($r.Mensagem) { $r.Mensagem } else { 'não deu para confirmar o resultado do SFC' }
                }
                elseif ($id -eq 'dism' -and $r.Ok) {
                    $etapa.Texto = if ($r.Mensagem) { $r.Mensagem } else { 'Concluído' }
                    if ($r.Situacao -eq 'consertou') { $etapa.Estado = 'consertou'; $reiniciar = $true }
                    else {
                        $etapa.Estado = 'feito'
                        if ($r.Situacao -ne 'intacto') { $dismSemConfirmar = $true }
                    }
                }
                elseif ($r.Ok) { $etapa.Estado = 'feito'; $etapa.Texto = 'Concluído' }
                else { $etapa.Estado = 'falhou'; $etapa.Texto = if ($r.Mensagem) { $r.Mensagem } else { 'não terminou' } }
            }
            [void]$feitas.Add($etapa)
            & $avisar $id 'fim' $etapa
        }

        $estado = @{}
        foreach ($e in $feitas) { $estado[$e.Id] = $e.Estado }
        $consertou = $estado.sfc -eq 'consertou'
        $proximo = @()
        $resultado =
            if ($discoRuim) {
                $proximo += 'Faça backup dos arquivos agora e leve o PC a um técnico. Nenhum reparo foi feito.'
                'discoruim'
            } elseif ($parado) {
                $proximo += 'Rode o reparo de novo para fazer as etapas que faltaram.'
                'interrompido'
            } elseif ('falhou' -in $estado.chkdsk, $estado.dism, $estado.sfc) {
                if ($estado.chkdsk -eq 'falhou') { $proximo += "Abra o Prompt como administrador, rode 'chkdsk C: /f' e reinicie o PC." }
                if ($estado.dism -eq 'falhou') { $proximo += 'Confira a internet e rode o reparo de novo.' }
                elseif ($estado.sfc -eq 'falhou') { $proximo += 'Reinicie o PC e rode o reparo de novo.' }
                if ($consertou) { $proximo += 'Reinicie o PC: o SFC consertou parte dos arquivos.' }
                'naoconsertou'
            } elseif ($reiniciar) {
                $proximo += 'Reinicie o PC para terminar o conserto.'
                'reiniciar'
            } elseif ($dismSemConfirmar) {
                # sem saber o que o DISM fez não dá para dizer "nada errado"
                $proximo += 'Não deu para confirmar o resultado do DISM: veja o CBS.log ou rode o reparo de novo.'
                'naoconsertou'
            } elseif ($consertou) { 'consertado' }
            else {
                $proximo += 'Se o problema continuar, a causa é outra: veja memória, temperatura e drivers.'
                'nadaerrado'
            }
        if ($avisoSaude) { $proximo += 'Não deu para conferir a saúde do disco: faça backup por garantia.' }
        if ($Etapas.bitlocker) {
            $bl = try { @(& $Etapas.bitlocker) | Select-Object -Last 1 } catch {}
            if ($bl.Estado -eq 'ligado') { $proximo += $Global:AvisoBitLocker }
        }
        @{ Resultado = $resultado; Etapas = @($feitas); Proximo = ($proximo -join ' ') }
    }
}

. $ReparoLibrary
# ---------------------------------------------------------------- relatório do diagnóstico
$RelatorioLibrary = {
    # 1 (há problema) vence 2 (algo não verificado); sem nenhum resultado também é 2
    function Get-CodigoSaida([object[]]$Resultados) {
        $estados = @($Resultados | ForEach-Object { $_.Estado })
        if ($estados -contains 'urgente' -or $estados -contains 'atencao') { 1 }
        elseif (-not $estados.Count -or $estados -contains 'naoverificado') { 2 }
        else { 0 }
    }

    # O relatório é entregue a outras pessoas: sai sem pasta de usuário, caminho de rede, conta e nome do PC
    function Remove-DadoPessoal([string]$Texto) {
        $t = $Texto -replace '(?i)[A-Z]:\\(Users|Usuários|Documents and Settings)\\[^\\\r\n"'']+', '%USERPROFILE%'
        $t = $t -replace '\\\\[^\\\s"'']+(\\[^\\\s"'']+)+', '\\(rede)'
        foreach ($conta in "$env:USERDOMAIN\$env:USERNAME", "$env:COMPUTERNAME\$env:USERNAME") { $t = $t -replace [regex]::Escape($conta), '(conta)' }
        if ($env:COMPUTERNAME) { $t = $t -replace "(?i)\b$([regex]::Escape($env:COMPUTERNAME))\b", '(este PC)' }
        $t
    }

    function ConvertTo-TextoHtml($Valor) { [Net.WebUtility]::HtmlEncode((Remove-DadoPessoal "$Valor")) }

    # causas com o que fazer, e os números medidos: servem ao técnico mesmo quando nenhuma causa aparece
    function Get-HtmlLentidao([Collections.IDictionary]$Dados) {
        $m = $Dados.Medicao
        $h = New-Object Text.StringBuilder
        foreach ($c in $Dados.Causas) {
            $certeza = if ($c.Confianca -eq 'provavel') { 'provável' } else { 'possível' }
            $passos = ($c.Sugestoes | ForEach-Object { "<div>$(ConvertTo-TextoHtml $_)</div>" }) -join ''
            [void]$h.Append("<h2>O que fazer: $(ConvertTo-TextoHtml $c.Texto) ($certeza)</h2>$passos")
        }
        $n = { param($v, $u) if ($null -eq $v) { 'não medido' } else { "$v$u" } }
        $linhas = [ordered]@{
            'Processador'            = "média $(& $n $m.Cpu.Media '%'), pico $(& $n $m.Cpu.Pico '%')"
            'Velocidade sob carga'   = if ($null -eq $m.Velocidade.SobCarga) { 'não medida (só com o processador acima de 50%)' } else { "$($m.Velocidade.SobCarga)% da base" }
            'Drivers e interrupções' = "$(& $n $m.Cpu.Dpc '%') e $(& $n $m.Cpu.Interrupcao '%')"
            'Resposta do disco'      = "leitura $(& $n $m.Disco.LeituraMs ' ms'), gravação $(& $n $m.Disco.GravacaoMs ' ms'), sustentada $(& $n $m.Disco.SustentadoMs ' ms')"
            'Disco ocupado'          = & $n $m.Disco.Uso '%'
            'Memória livre'          = "$(& $n $m.Memoria.LivreMB ' MB') de $(& $n $m.Memoria.TotalMB ' MB')"
            'Erros de disco (7 dias)' = & $n $m.Eventos.Disco ''
            'Avisos de processador limitado (7 dias)' = & $n $m.Eventos.LimiteCpu ''
            'Antivírus ativos'       = & $n $m.Antivirus ''
        }
        [void]$h.Append("<h2>Medição de $($m.Segundos) segundos</h2><table>")
        foreach ($k in $linhas.Keys) { [void]$h.Append("<tr><th>$(ConvertTo-TextoHtml $k)</th><td>$(ConvertTo-TextoHtml $linhas[$k])</td></tr>") }
        [void]$h.Append('</table>')
        if ($m.Processos) {
            [void]$h.Append('<h2>Programas que mais pesaram</h2><table><tr><th>Programa</th><th>Processador</th><th>Memória</th></tr>')
            $porCpu = @($m.Processos | Sort-Object { $_.Cpu } -Descending | Select-Object -First 10)
            $porMemoria = @($m.Processos | Sort-Object { $_.MemoriaMB } -Descending | Select-Object -First 5 | Where-Object { $porCpu -notcontains $_ })
            foreach ($p in $porCpu + $porMemoria) {
                $extra = @(@($p.Servicos | Where-Object { $_ }) + @($p.Grupo | Where-Object { $_ })) -join ', '
                $nomeP = if ($extra) { "$($p.Nome) ($extra)" } else { $p.Nome }
                [void]$h.Append("<tr><td>$(ConvertTo-TextoHtml $nomeP)</td><td>$($p.Cpu)%</td><td>$($p.MemoriaMB) MB</td></tr>")
            }
            [void]$h.Append('</table>')
        }
        $mudancas = @($m.Mudancas | Where-Object { $_ } | Select-Object -First 15)
        if ($mudancas.Count) {
            [void]$h.Append('<h2>O que mudou nos últimos 7 dias</h2><table>')
            foreach ($x in $mudancas) { [void]$h.Append("<tr><td>$($x.Data.ToString('dd/MM', [Globalization.CultureInfo]::InvariantCulture))</td><td>$(ConvertTo-TextoHtml $x.Tipo)</td><td>$(ConvertTo-TextoHtml $x.Nome)</td></tr>") }
            [void]$h.Append('</table>')
        }
        $h.ToString()
    }

    function New-RelatorioHtml {
        param([object[]]$Resultados, [object[]]$Antes, [object[]]$Correcoes,
              [Collections.IDictionary]$Reparo, [Collections.IDictionary]$Pc)

        $estados = @{ urgente = 'Urgente'; atencao = 'Atenção'; naoverificado = 'Não verificado'; certo = 'Certo'; naoaplica = 'Não se aplica' }
        $motivos = @{ tempo = 'demorou demais para responder'; permissao = 'sem permissão (rode como administrador)'; cancelado = 'verificação cancelada'; erro = 'erro na leitura' }
        $nome = {
            param($id)
            $v = $Global:Verificacoes | Where-Object { $_.Id -eq $id } | Select-Object -First 1
            if ($v) { $v.Nome } elseif ($id -eq 'wmi') { 'Windows (WMI)' } else { $id }
        }
        $item = {
            param($r)
            $extra = ''
            if ($r.Estado -eq 'naoverificado') {
                $porque = $motivos["$($r.Motivo)"]
                if (-not $porque) { $porque = 'erro na leitura' }
                $extra += "<div class='d'>Motivo: $(ConvertTo-TextoHtml $porque)</div>"
            }
            if ($r.Detalhe) { $extra += "<div class='d'>$((ConvertTo-TextoHtml $r.Detalhe) -replace '(&#13;)?(&#10;|\r?\n)', '<br>')</div>" }
            # não achar a causa não é o mesmo que estar tudo certo
            $rotulo = if ($r.Dados.SemCausa) { 'Sem resposta' } else { $estados[$r.Estado] }
            $classe = if ($r.Dados.SemCausa) { 'naoverificado' } else { $r.Estado }
            "<li class='$classe'><span class='e'>$rotulo</span><div><b>$(ConvertTo-TextoHtml (& $nome $r.Id))</b><div>$(ConvertTo-TextoHtml $r.Texto)</div>$extra</div></li>"
        }

        $Resultados = @(Add-AchadoWmi -Resultados $Resultados)
        $corpo = New-Object Text.StringBuilder
        $resumo = Get-Resumo $Resultados
        $frase = if ($resumo.TudoCerto) { 'Tudo certo' } else {
            @(
                if ($resumo.Urgentes.Count) { "Urgente: $($resumo.Urgentes.Count)" }
                if ($resumo.Atencoes.Count) { "Atenção: $($resumo.Atencoes.Count)" }
                if ($resumo.NaoVerificados.Count) { "Não verificado: $($resumo.NaoVerificados.Count)" }
                "Certo: $($resumo.Certos.Count)"
            ) -join ' · '
        }
        [void]$corpo.Append("<p class='resumo'>$(ConvertTo-TextoHtml $frase)</p>")

        # quem pediu a medição quer ver a resposta primeiro
        $lentidao = $Resultados | Where-Object { $_.Id -eq 'lentidao' -and $_.Dados.Medicao } | Select-Object -First 1
        if ($lentidao) { [void]$corpo.Append("<h2>Por que está lento</h2><ul>$(& $item $lentidao)</ul>$(Get-HtmlLentidao $lentidao.Dados)") }

        if ($Pc.Count) {
            [void]$corpo.Append('<h2>Este computador</h2><table>')
            foreach ($k in $Pc.Keys) { [void]$corpo.Append("<tr><th>$(ConvertTo-TextoHtml $k)</th><td>$(ConvertTo-TextoHtml $Pc[$k])</td></tr>") }
            [void]$corpo.Append('</table>')
        }

        foreach ($grupo in @(
            @('Problemas encontrados', @('urgente', 'atencao')), @('Não verificado', @('naoverificado')),
            @('Sem problema', @('certo')), @('Não se aplica', @('naoaplica')))) {
            $lista = @($resumo.Ordenados | Where-Object { $grupo[1] -contains $_.Estado -and -not ($lentidao -and $_.Id -eq 'lentidao') })
            if ($lista.Count) { [void]$corpo.Append("<h2>$($grupo[0])</h2><ul>$(($lista | ForEach-Object { & $item $_ }) -join '')</ul>") }
        }

        if ($Antes) {
            [void]$corpo.Append('<h2>Antes e depois</h2><table><tr><th>Verificação</th><th>Antes</th><th>Depois</th></tr>')
            foreach ($a in $Antes) {
                $d = $Resultados | Where-Object { $_.Id -eq $a.Id } | Select-Object -First 1
                $depois = if ($d) { "$($estados[$d.Estado]): $($d.Texto)" } else { 'não verificado de novo' }
                [void]$corpo.Append("<tr><td>$(ConvertTo-TextoHtml (& $nome $a.Id))</td><td>$(ConvertTo-TextoHtml "$($estados[$a.Estado]): $($a.Texto)")</td><td>$(ConvertTo-TextoHtml $depois)</td></tr>")
            }
            [void]$corpo.Append('</table>')
        }

        if ($Correcoes) {
            $saiu = @{ resolvido = 'Resolvido'; naoresolveu = 'Não resolveu'; reiniciar = 'Falta reiniciar'; faltatestar = 'Aplicado, falta testar'; aberto = 'Aberto' }
            [void]$corpo.Append('<h2>Correções aplicadas</h2><table><tr><th>Correção</th><th>Resultado</th><th>O que aconteceu</th><th>Próximo passo</th></tr>')
            foreach ($c in $Correcoes) {
                $cat = $Global:Correcoes | Where-Object { $_.Id -eq $c.Id } | Select-Object -First 1
                $titulo = if ($cat) { $cat.Nome } else { $c.Id }
                [void]$corpo.Append("<tr><td>$(ConvertTo-TextoHtml $titulo)</td><td>$(ConvertTo-TextoHtml $saiu["$($c.Resultado)"])</td><td>$(ConvertTo-TextoHtml $c.Texto)</td><td>$(ConvertTo-TextoHtml $c.Proximo)</td></tr>")
            }
            [void]$corpo.Append('</table>')
        }

        if ($Reparo) {
            $fim = @{ nadaerrado = 'Nada errado'; consertado = 'Consertado'; naoconsertou = 'Não consertou'; reiniciar = 'Falta reiniciar'; interrompido = 'Interrompido'; discoruim = 'Disco com problema' }
            $passo = @{ feito = 'Feito'; consertou = 'Consertou'; falhou = 'Falhou'; pulado = 'Pulado' }
            [void]$corpo.Append("<h2>Reparo completo</h2><p class='resumo'>$(ConvertTo-TextoHtml $fim["$($Reparo.Resultado)"])</p><p>$(ConvertTo-TextoHtml $Reparo.Proximo)</p>")
            [void]$corpo.Append('<table><tr><th>Etapa</th><th>Situação</th><th>Detalhe</th><th>Minutos</th></tr>')
            foreach ($e in $Reparo.Etapas) {
                $titulo = if ($Global:EtapasReparo -and $Global:EtapasReparo.Contains("$($e.Id)")) { $Global:EtapasReparo["$($e.Id)"] } else { $e.Id }
                [void]$corpo.Append("<tr><td>$(ConvertTo-TextoHtml $titulo)</td><td>$(ConvertTo-TextoHtml $passo["$($e.Estado)"])</td><td>$(ConvertTo-TextoHtml $e.Texto)</td><td>$(ConvertTo-TextoHtml $e.Minutos)</td></tr>")
            }
            [void]$corpo.Append('</table>')
        }

        @"
<!doctype html>
<html lang="pt-br"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Relatório TurboPC</title>
<style>
body{font-family:'Segoe UI',Arial,sans-serif;background:#FAFAFA;color:#1B1B1B;margin:0;padding:32px;font-size:14px}
main{max-width:860px;margin:auto} h1{margin:0;font-size:26px} h2{font-size:16px;margin:28px 0 10px}
.sub,.d{color:#5D5D5D} .d{font-size:12px;margin-top:4px;overflow-wrap:anywhere} .resumo{font-size:18px;font-weight:600;color:#005FB8}
ul{list-style:none;padding:0;margin:0} li{display:flex;gap:14px;background:#FFFFFF;border:1px solid #E8E8E8;border-radius:12px;padding:12px 16px;margin-bottom:8px;break-inside:avoid}
.e{flex:0 0 110px;font-weight:600} .urgente .e{color:#C42B1C} .atencao .e{color:#9D5D00} .certo .e{color:#0F7B0F} .naoverificado .e,.naoaplica .e{color:#5D5D5D}
table{width:100%;border-collapse:collapse;background:#FFFFFF} th,td{border:1px solid #E8E8E8;padding:8px 12px;text-align:left;vertical-align:top} tr{break-inside:avoid}
@media print{body{background:#FFFFFF;padding:0}}
</style></head><body><main>
<h1>Relatório TurboPC</h1>
<div class="sub">Gerado em $(Get-Date -Format 'dd/MM/yyyy HH:mm') pelo TurboPC $(ConvertTo-TextoHtml $AppVersion)</div>
$($corpo.ToString())
</main></body></html>
"@
    }

    # só leitura; o que não der para ler fica de fora. Com WMI preso o relatório sai assim mesmo, sem esta tabela.
    function Get-PcRelatorio {
        $pc = [ordered]@{}
        $Global:WmiMudo = $false
        $so = Get-Wmi -Consulta { Get-CimInstance Win32_OperatingSystem -ErrorAction Stop }
        if ($so) { $pc['Windows'] = "$($so.Caption) (build $($so.BuildNumber))" }
        $cpu = Get-Wmi -Consulta { Get-CimInstance Win32_Processor -ErrorAction Stop } | Select-Object -First 1
        if ($cpu) { $pc['Processador'] = "$($cpu.Name)".Trim() }
        if ($so) { $pc['Memória'] = "$([math]::Round($so.TotalVisibleMemorySize * 1KB / 1GB)) GB" }
        $video = @(Get-Wmi -Consulta { Get-CimInstance Win32_VideoController -ErrorAction Stop } | ForEach-Object { $_.Name }) -join ', '
        if ($video) { $pc['Vídeo'] = $video }
        Close-SessaoWmi
        $pc
    }

    # -Verificar: só lê o PC, grava o relatório e devolve o código de saída
    function Invoke-ModoVerificar([string]$Saida) {
        Write-Host 'Verificando o computador (nada é alterado)...'
        $resultados = @(Add-AchadoWmi -Resultados @(Invoke-Verificacoes))
        foreach ($r in (Get-Resumo $resultados).Ordenados) { Write-Host ('  {0,-14} {1}' -f $r.Estado, $r.Texto) }
        $codigo = Get-CodigoSaida $resultados
        $html = New-RelatorioHtml -Resultados $resultados -Pc (Get-PcRelatorio)

        $nomeArquivo = 'Relatorio_TurboPC_{0}.html' -f (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss')
        $destinos = if ($Saida) { @($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Saida)) }
                    else { (Join-Path $env:ProgramData "TurboPC\relatorios\$nomeArquivo"), (Join-Path $env:TEMP $nomeArquivo) }
        $salvo = $false
        foreach ($d in $destinos) {
            try {
                [void][IO.Directory]::CreateDirectory((Split-Path $d -Parent))
                [IO.File]::WriteAllText($d, $html, (New-Object Text.UTF8Encoding $true))
                Write-Host "Relatório salvo em $d"
                $salvo = $true
                break
            } catch { Write-Host "Não deu para salvar em $d ($($_.Exception.Message))" -ForegroundColor Yellow }
        }
        # sem relatório não dá para dizer que está tudo certo
        if (-not $salvo -and $codigo -eq 0) { $codigo = 2 }
        $codigo
    }
}

. $RelatorioLibrary
# ---------------------------------------------------------------- modo linha de comando
if ($List) {
    $modeCol = @{ n = 'Modos'; e = { $id = $_.Id; ($Global:Modes.Keys | Where-Object { $Global:Modes[$_].Ids -contains $id }) -join ',' } }
    $TTasks | Format-Table @{n='ID';e={$_.Id}}, @{n='Categoria';e={$_.Cat}}, $modeCol, Name -AutoSize
    exit
}

if ($Verificar) {
    # uma falha inesperada nunca pode sair como "tudo certo"
    try { exit (Invoke-ModoVerificar $Saida) }
    catch { Write-Host "A verificação falhou: $($_.Exception.Message)" -ForegroundColor Red; exit 2 }
}

if ($Auto) {
    $ids = if ($Tasks) { $Tasks | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } }
           else { Write-Host "Perfil: $Perfil" -ForegroundColor Cyan; Get-ProfileIds $Perfil }
    Invoke-TTasks -Ids $ids -RestorePoint:(-not $NoRestorePoint) -Label $(if ($Tasks) { 'Automático (tarefas escolhidas)' } else { "Automático: $Perfil" })
    Write-Host "Log salvo em $Global:TLogFile"
    if ($IsCompiled -and -not $NoPause) { Read-Host 'Pressione Enter para fechar' | Out-Null }
    exit
}

# ---------------------------------------------------------------- dados das telas
# Carrega em outra thread depois de $TaskLibrary e do motor ($Global:DiagTexto): . ([scriptblock]::Create($Global:DadosTexto))
# Ler nunca altera o PC; toda gravação entra por parâmetro e pode ser trocada em teste.
$DadosLibrary = {
    $Global:DadosTexto = $MyInvocation.MyCommand.ScriptBlock.ToString()

# Categoria ; Nome ; ID no winget ; pacote no Chocolatey ; como aparece em Programas instalados (regex) ; descrição
$AppCatalog = @'
Navegadores;Google Chrome;Google.Chrome;googlechrome;^Google Chrome$;O navegador mais usado.
Navegadores;Mozilla Firefox;Mozilla.Firefox;firefox;^Mozilla Firefox;Leve e focado em privacidade.
Navegadores;Brave;Brave.Brave;brave;^Brave;Chrome com bloqueador de anúncios embutido.
Navegadores;Opera GX;Opera.OperaGX;opera-gx;^Opera GX;Navegador "gamer" com limite de RAM e CPU.
Escritório;LibreOffice;TheDocumentFoundation.LibreOffice;libreoffice-fresh;^LibreOffice;Pacote Office gratuito: Writer, Calc e Impress.
Escritório;ONLYOFFICE;ONLYOFFICE.DesktopEditors;onlyoffice;^ONLYOFFICE;Office gratuito com visual parecido com o da Microsoft.
Escritório;Adobe Acrobat Reader;Adobe.Acrobat.Reader.64-bit;adobereader;^Adobe Acrobat;Leitor de PDF oficial, com assinatura digital.
Escritório;SumatraPDF;SumatraPDF.SumatraPDF;sumatrapdf;^SumatraPDF;Leitor de PDF levíssimo, ideal para PC fraco.
Escritório;PDF24 Creator;geeksoftwareGmbH.PDF24Creator;pdf24;^PDF24;Juntar, dividir, comprimir e converter PDFs.
Escritório;Notepad++;Notepad++.Notepad++;notepadplusplus;^Notepad\+\+;Bloco de notas avançado.
Comunicação;Zoom;Zoom.Zoom;zoom;^Zoom;Reuniões por vídeo.
Comunicação;Microsoft Teams;Microsoft.Teams;;^Microsoft Teams;Chat e reuniões da Microsoft.
Comunicação;WhatsApp;9NKSQGP7F2NH;;^WhatsApp;App oficial para PC (pela Microsoft Store).
Comunicação;Telegram;Telegram.TelegramDesktop;telegram;^Telegram Desktop;Mensagens e grupos.
Comunicação;Discord;Discord.Discord;discord;^Discord$;Voz e chat para grupos e jogos.
Comunicação;Slack;SlackTechnologies.Slack;slack;^Slack;Chat para equipes.
Acesso remoto;AnyDesk;AnyDesk.AnyDesk;anydesk;^AnyDesk;Suporte remoto rápido.
Acesso remoto;TeamViewer;TeamViewer.TeamViewer;teamviewer;^TeamViewer;Suporte remoto mais conhecido.
Utilitários;7-Zip;7zip.7zip;7zip;^7-Zip;Abre .zip, .rar e .7z. Gratuito.
Utilitários;WinRAR;RARLab.WinRAR;winrar;^WinRAR;Compactador clássico.
Utilitários;PowerToys;Microsoft.PowerToys;powertoys;^PowerToys;Ferramentas extras da Microsoft: redimensionar imagens, texto de prints e mais.
Utilitários;Everything;voidtools.Everything;everything;^Everything;Acha qualquer arquivo do PC na hora.
Utilitários;ShareX;ShareX.ShareX;sharex;^ShareX;Prints e gravação de tela.
Utilitários;Greenshot;Greenshot.Greenshot;greenshot;^Greenshot;Prints com setas e marcações, bem simples.
Mídia;VLC;VideoLAN.VLC;vlc;^VLC media player;Toca qualquer vídeo ou música.
Mídia;K-Lite Codec Pack;CodecGuide.K-LiteCodecPack.Standard;k-litecodecpack-standard;^K-Lite;Codecs e o Media Player Classic.
Mídia;OBS Studio;OBSProject.OBSStudio;obs-studio;^OBS Studio;Gravar a tela e fazer lives.
Mídia;Audacity;Audacity.Audacity;audacity;^Audacity;Editor de áudio.
Mídia;Paint.NET;dotPDN.PaintDotNet;paint.net;^paint\.net;Editor de imagens simples e leve.
Jogos;Steam;Valve.Steam;steam;^Steam$;Loja e biblioteca de jogos da Valve.
Jogos;Epic Games Launcher;EpicGames.EpicGamesLauncher;epicgameslauncher;^Epic Games Launcher;Loja da Epic (Fortnite e jogos grátis toda semana).
Jogos;EA app;ElectronicArts.EADesktop;ea-app;^EA app;Jogos da EA (EA FC, Battlefield, The Sims).
Jogos;Ubisoft Connect;Ubisoft.Connect;ubisoft-connect;^Ubisoft Connect;Jogos da Ubisoft.
Jogos;GOG Galaxy;GOG.Galaxy;goggalaxy;^GOG GALAXY;Jogos sem DRM da GOG.
Jogos;Battle.net;Blizzard.BattleNet;;^Battle\.net;Jogos da Blizzard e Call of Duty.
Jogos;MSI Afterburner;Guru3D.Afterburner;msiafterburner;^MSI Afterburner;Mostra FPS e temperatura dentro do jogo.
Componentes;Visual C++ 2015-2022 (64 bits);Microsoft.VCRedist.2015+.x64;vcredist140;Visual C\+\+ (v14 Redistributable|20(15|17|19|22)).*x64;Quase todo jogo e programa precisa. Resolve erros de "MSVCP140.dll".
Componentes;Visual C++ 2015-2022 (32 bits);Microsoft.VCRedist.2015+.x86;vcredist140;Visual C\+\+ (v14 Redistributable|20(15|17|19|22)).*x86;Versão 32 bits, necessária para jogos e programas antigos.
Componentes;DirectX (pacote completo);Microsoft.DirectX;directx;;Bibliotecas antigas do DirectX 9/10/11. Resolve erros de "d3dx9_43.dll".
Componentes;.NET Desktop Runtime 8;Microsoft.DotNet.DesktopRuntime.8;dotnet-8.0-desktopruntime;Windows Desktop Runtime - 8\.;Necessário para vários programas novos.
Componentes;Java (Temurin 21);EclipseAdoptium.Temurin.21.JRE;temurin21jre;Temurin.*21;Para sistemas e programas que pedem Java.
Diagnóstico;CPU-Z;CPUID.CPU-Z;cpu-z;CPU-Z;Mostra o processador, a placa-mãe e a memória do PC.
Diagnóstico;HWiNFO;REALiX.HWiNFO;hwinfo;^HWiNFO;Temperaturas e sensores de tudo.
Diagnóstico;CrystalDiskInfo;CrystalDewWorld.CrystalDiskInfo;crystaldiskinfo;^CrystalDiskInfo;Saúde do HD/SSD.
Diagnóstico;CrystalDiskMark;CrystalDewWorld.CrystalDiskMark;crystaldiskmark;^CrystalDiskMark;Testa a velocidade do disco.
Diagnóstico;WizTree;AntibodySoftware.WizTree;wiztree;^WizTree;Mostra o que está ocupando espaço no disco.
Diagnóstico;Malwarebytes;Malwarebytes.Malwarebytes;malwarebytes;^Malwarebytes;Segunda opinião contra vírus e adware.
Diagnóstico;BCUninstaller;Klocman.BulkCrapUninstaller;bulk-crap-uninstaller;^BCUninstaller;Desinstala vários programas de uma vez, com restos.
Desenvolvimento;Visual Studio Code;Microsoft.VisualStudioCode;vscode;^Microsoft Visual Studio Code;Editor de código.
Desenvolvimento;Git;Git.Git;git;^Git$;Controle de versão.
Desenvolvimento;Python 3.12;Python.Python.3.12;python312;^Python 3\.12;Linguagem Python.
Desenvolvimento;Node.js LTS;OpenJS.NodeJS.LTS;nodejs-lts;^Node\.js;JavaScript fora do navegador.
'@ -split "`r?`n" | Where-Object { $_.Trim() } | ForEach-Object -Begin { $i = 0 } -Process {
    $f = $_ -split ';'
    $i++
    [pscustomobject]@{
        Id = "app$i"; Cat = $f[0]; Name = $f[1]; Winget = $f[2]; Choco = $f[3]; Match = $f[4]; Desc = $f[5]
        Source = if ($f[2] -match '^9[A-Z0-9]{11}$') { 'msstore' } else { 'winget' }
    }
}

    # programas que abrem com o Windows
    function Get-StartupEntries {
        $base = 'Software\Microsoft\Windows\CurrentVersion'
        # "do usuário" é de quem está logado na tela, mesmo se o app roda com a senha de admin do técnico
        $userLabel = "Usuário $(($Global:TargetUser -split '\\')[-1])"
        $userStartup = if ($Global:UsuarioDesconhecido) { $null } elseif ($Global:UserHive) { "$($Global:TargetProfile)\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup" } else { [Environment]::GetFolderPath('Startup') }
        $sources = @(
            @{ Run=(Resolve-UserPath "HKCU:\$base\Run"); Approved=(Resolve-UserPath "HKCU:\$base\Explorer\StartupApproved\Run"); Scope=$userLabel },
            @{ Run="HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run";             Approved="HKLM:\$base\Explorer\StartupApproved\Run";   Scope='Todos os usuários' },
            @{ Run="HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run"; Approved="HKLM:\$base\Explorer\StartupApproved\Run32"; Scope='Todos os usuários' }
        )
        $list = @()
        foreach ($s in $sources) {
            $key = Get-Item -Path $s.Run -ErrorAction SilentlyContinue
            if (-not $key) { continue }
            foreach ($name in $key.GetValueNames()) {
                if (-not $name) { continue }
                $list += [pscustomobject]@{ Name=$name; Command=[string]$key.GetValue($name); Approved=$s.Approved; Scope=$s.Scope; Enabled=$true }
            }
        }
        $folders = @(
            @{ Path=$userStartup; Approved=(Resolve-UserPath "HKCU:\$base\Explorer\StartupApproved\StartupFolder"); Scope=$userLabel },
            @{ Path=[Environment]::GetFolderPath('CommonStartup'); Approved="HKLM:\$base\Explorer\StartupApproved\StartupFolder"; Scope='Todos os usuários' }
        )
        foreach ($f in $folders) {
            if (-not $f.Path -or -not (Test-Path $f.Path)) { continue }
            foreach ($file in Get-ChildItem -Path $f.Path -File -ErrorAction SilentlyContinue | Where-Object Name -ne 'desktop.ini') {
                $list += [pscustomobject]@{ Name=$file.Name; Command=$file.FullName; Approved=$f.Approved; Scope="$($f.Scope) (pasta)"; Enabled=$true }
            }
        }
        foreach ($e in $list) {
            $v = (Get-ItemProperty -Path $e.Approved -Name $e.Name -ErrorAction SilentlyContinue).($e.Name)
            if ($v -and $v.Length -gt 0 -and ($v[0] -band 1)) { $e.Enabled = $false }
        }
        return $list
    }

    function Set-StartupEntry($Entry, [bool]$Enabled) {
        if ("$($Entry.Approved)".StartsWith($Global:ChaveSemUsuario)) { throw $Global:SemUsuario }
        if (-not (Test-Path $Entry.Approved)) { New-Item -Path $Entry.Approved -Force | Out-Null }
        $bytes = if ($Enabled) { [byte[]](2,0,0,0,0,0,0,0,0,0,0,0) }
                 else { [byte[]](@(3,0,0,0) + [BitConverter]::GetBytes((Get-Date).ToFileTime())) }
        New-ItemProperty -Path $Entry.Approved -Name $Entry.Name -Value $bytes -PropertyType Binary -Force | Out-Null
    }

    # processos do Windows que nunca se oferece para encerrar
    $ProtectedProcs = 'system','idle','registry','smss','csrss','wininit','winlogon','services','lsass','lsaiso','svchost','dwm',
                      'fontdrvhost','memory compression','msmpeng','nissrv','securityhealthservice','sihost','ctfmon','explorer','audiodg',
                      [Diagnostics.Process]::GetCurrentProcess().ProcessName.ToLower()

    function Get-LinkDoDriver([string]$Nome) {
        switch -Regex ($Nome) {
            'NVIDIA'            { 'https://www.nvidia.com/pt-br/drivers/' }
            'AMD|Radeon'        { 'https://www.amd.com/pt/support/download/drivers.html' }
            'Intel'             { 'https://www.intel.com.br/content/www/br/pt/support/detect.html' }
        }
    }

    function Format-TamanhoDados([double]$Bytes) {
        $br = [Globalization.CultureInfo]::GetCultureInfo('pt-BR')
        if ($Bytes -ge 1GB) { [string]::Format($br, '{0:0.#} GB', $Bytes / 1GB) }
        else { [string]::Format($br, '{0:0} MB', [math]::Max(1, $Bytes / 1MB)) }
    }

    # Área de Trabalho de quem está logado (pode estar no OneDrive); sem outro usuário, a da conta atual
    function Get-UserDesktop {
        if (-not $Global:UserHive) { return [Environment]::GetFolderPath('Desktop') }
        $key = Get-Item (Resolve-UserPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders') -ErrorAction SilentlyContinue
        $raw = if ($key) { [string]$key.GetValue('Desktop', $null, 'DoNotExpandEnvironmentNames') }
        $path = if ($raw) { $raw -replace '%USERPROFILE%', $Global:TargetProfile } else { "$($Global:TargetProfile)\Desktop" }
        if (Test-Path -LiteralPath $path) { $path } else { "$($Global:TargetProfile)\Desktop" }
    }
    # Os lugares saem da própria Action: ela roda com a remoção trocada por um anotador, então não há segunda lista.
    # Só roda Action que passa no filtro abaixo; o resto sai como "não medido".
    $Global:ComandosDeLimpeza = 'Clear-PathContents', 'Get-ProfilePaths', 'Write-TLog', 'Format-Size', 'Stop-Service', 'Start-Service',
        'Delete-DeliveryOptimizationCache', 'Clear-DnsClientCache', 'ipconfig', 'Clear-RecycleBin', 'Out-Null'

    function Test-LimpezaSimulavel($Tarefa) {
        $proibido = $Tarefa.Action.Ast.Find({
            param($n)
            ($n -is [Management.Automation.Language.CommandAst] -and $Global:ComandosDeLimpeza -notcontains $n.GetCommandName()) -or
            $n -is [Management.Automation.Language.InvokeMemberExpressionAst] -or
            $n -is [Management.Automation.Language.FileRedirectionAst] -or
            ($n -is [Management.Automation.Language.AssignmentStatementAst] -and -not (
                $n.Left -is [Management.Automation.Language.VariableExpressionAst] -and $n.Left.VariablePath.IsUnqualified))
        }, $true)
        -not $proibido
    }

    function Get-LugaresDaTarefa {
        param($Tarefa, [string[]]$Perfis)
        $r = @{ Simulavel = (Test-LimpezaSimulavel $Tarefa); Caminhos = @(); PediuPerfis = $false; Ressalvas = @() }
        if (-not $r.Simulavel) { return $r }
        $anotado = @{ Caminhos = (New-Object Collections.ArrayList); Ressalvas = (New-Object Collections.ArrayList); Perfis = $false }
        function Clear-PathContents([string[]]$Paths) { foreach ($p in $Paths) { if ($p -and -not $anotado.Caminhos.Contains($p)) { [void]$anotado.Caminhos.Add($p) } }; [long]0 }
        function Get-ProfilePaths { $anotado.Perfis = $true; $Perfis }
        function Delete-DeliveryOptimizationCache { [void]$anotado.Ressalvas.Add('o cache de Otimização de Entrega, que também é apagado, não entra na conta') }
        function Clear-RecycleBin { [void]$anotado.Ressalvas.Add('as lixeiras dos outros discos também são esvaziadas e não entram na conta') }
        function Write-TLog { }
        function Format-Size { }
        function Stop-Service { }
        function Start-Service { }
        function Clear-DnsClientCache { }
        function ipconfig { }
        $null = & $Tarefa.Action
        $r.Caminhos = @($anotado.Caminhos); $r.Ressalvas = @($anotado.Ressalvas); $r.PediuPerfis = $anotado.Perfis
        $r
    }

    # Mesma regra do Clear-PathContents (curingas, atalhos de pasta de fora), só somando. Atalhos nunca são seguidos.
    function Measure-Lugares {
        param([string[]]$Caminhos, [hashtable]$Controle)
        $bytes = [long]0; $negado = $false
        $atalho = [IO.FileAttributes]::ReparsePoint
        $pilha = New-Object Collections.Stack
        foreach ($c in $Caminhos) {
            $erros = $null
            $itens = @(Get-Item -Path $c -Force -ErrorAction SilentlyContinue -ErrorVariable erros)
            if (@($erros | Where-Object { $_.CategoryInfo.Category -eq 'PermissionDenied' -or $_.Exception -is [UnauthorizedAccessException] }).Count) { $negado = $true }
            foreach ($i in $itens) {
                if ($i.Attributes -band $atalho) { continue }
                if ($i.PSIsContainer) { $pilha.Push([IO.DirectoryInfo]$i.FullName) } else { $bytes += $i.Length }
            }
        }
        while ($pilha.Count) {
            if ($Controle.Cancelar) { break }
            $pasta = $pilha.Pop()
            try {
                foreach ($f in $pasta.EnumerateFileSystemInfos()) {
                    if ($f.Attributes -band $atalho) { continue }
                    if ($f -is [IO.DirectoryInfo]) { $pilha.Push($f) } else { $bytes += $f.Length }
                }
            } catch [IO.DirectoryNotFoundException] {
            } catch { $negado = $true }
        }
        @{ Bytes = $bytes; Negado = $negado }
    }

    # nome curto e ícone da tela
    function Get-ApresentacaoLimpeza([string]$Id) {
        $t = @{
            temp = 'Temporários', 'document_20_regular'; wucache = 'Atualizações antigas', 'arrow_sync_20_regular'
            browsercache = 'Navegadores', 'globe_20_regular'; appcache = 'Cache dos apps', 'apps_20_regular'
            thumbcache = 'Miniaturas', 'image_20_regular'; dumps = 'Relatórios de erro', 'document_error_20_regular'
            dns = 'Cache de DNS', 'plug_connected_20_regular'; recycle = 'Lixeira', 'bin_recycle_20_regular'
            shadercache = 'Shaders dos jogos', 'games_20_regular'; driverinstallers = 'Instaladores de driver', 'developer_board_20_regular'
            cleanmgr = 'Limpeza do Windows', 'broom_20_regular'; componentcleanup = 'Componentes antigos', 'window_20_regular'
        }
        $t[$Id]
    }

    # Um item por tarefa de limpeza. Tamanho $null é "não medido" (com Motivo); Parcial é "pelo menos isto".
    # $Progresso recebe (percentual, nome); $Controle.Cancelar = $true deixa o resto como não medido.
    function Get-ItensLimpeza {
        param([object[]]$Tarefas, [string[]]$Perfis, [scriptblock]$Progresso, [hashtable]$Controle)
        if (-not $Tarefas) { $Tarefas = @($TTasks | Where-Object { $_.Cat -eq 'Limpeza' -or $_.Id -eq 'componentcleanup' }) }
        if (-not $PSBoundParameters.ContainsKey('Perfis')) {
            $Global:WmiMudo = $false
            $Perfis = @(Get-Wmi -Consulta ${function:Get-ProfilePaths} -Demorada)
            Close-SessaoWmi
        }
        $Perfis = @($Perfis | Where-Object { $_ })
        # sem administrador, a pasta de outro usuário fica fechada e o curinga nem reclama
        $perfilFechado = $false
        foreach ($p in $Perfis) {
            try { [void][IO.Directory]::GetDirectories("$p\AppData") }
            catch [UnauthorizedAccessException] { $perfilFechado = $true }
            catch {}
        }

        $n = 0
        foreach ($t in $Tarefas) {
            $tela = Get-ApresentacaoLimpeza $t.Id
            $item = @{
                Id = $t.Id; Nome = $(if ($tela) { $tela[0] } else { $t.Name }); Icone = $(if ($tela) { $tela[1] } else { 'broom_20_regular' })
                Descricao = $t.Desc; Aviso = $t.Warn; Marcado = [bool]$t.Rec
                Tamanho = $null; Medido = $false; Parcial = $false; Motivo = $null
            }
            if ($Progresso -and -not $Controle.Cancelar) { $null = & $Progresso ([int](100 * $n / $Tarefas.Count)) $item.Nome }
            $n++
            if ($Controle.Cancelar) { $item.Motivo = 'cancelado'; $item; continue }
            try {
                $l = Get-LugaresDaTarefa -Tarefa $t -Perfis $Perfis
                if (-not $l.Simulavel) { $item.Motivo = 'o Windows decide o que apagar: não dá para medir antes' }
                elseif ($l.PediuPerfis -and -not $Perfis.Count) { $item.Motivo = 'não deu para saber quais usuários existem neste PC' }
                elseif (-not $l.Caminhos.Count) { $item.Motivo = 'não libera espaço em disco' }
                else {
                    $m = Measure-Lugares -Caminhos $l.Caminhos -Controle $Controle
                    $fechado = $m.Negado -or ($l.PediuPerfis -and $perfilFechado)
                    if ($Controle.Cancelar) { $item.Motivo = 'cancelado' }
                    elseif ($fechado -and -not $m.Bytes) { $item.Motivo = 'precisa de administrador para medir' }
                    else {
                        $item.Tamanho = [long]$m.Bytes; $item.Medido = $true
                        $ressalvas = @($l.Ressalvas) + @(if ($fechado) { 'há pastas que só dá para medir como administrador' })
                        if ($ressalvas.Count) { $item.Parcial = $true; $item.Motivo = $ressalvas -join '; ' }
                    }
                }
            } catch { $item.Motivo = 'não deu para medir' }
            $item
        }
        if ($Progresso -and -not $Controle.Cancelar) { $null = & $Progresso 100 '' }
    }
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
    function Get-EntradasDesinstalacao {
        $u = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
        Get-ItemProperty "HKLM:\$u", "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*", (Resolve-UserPath "HKCU:\$u") -ErrorAction SilentlyContinue |
            Where-Object DisplayName
    }

    # Só diz como desinstalar; quem executa é a tela, depois de confirmar.
    function Get-ProgramasInstalados {
        param([object[]]$Entradas = @(Get-EntradasDesinstalacao))
        $vistos = @{}
        @(foreach ($e in $Entradas) {
            if (-not $e.DisplayName -or $e.SystemComponent -or $e.ParentKeyName -or $e.DisplayName -match 'Update for|Hotfix|Security Update|Steam App \d') { continue }
            if (-not ($e.UninstallString -or $e.QuietUninstallString) -or $vistos.ContainsKey($e.DisplayName)) { continue }
            $vistos[$e.DisplayName] = 1
            $bytes = if ($e.EstimatedSize) { [long]$e.EstimatedSize * 1KB } else { $null }
            @{
                Nome = $e.DisplayName; Marca = $null; Bytes = $bytes
                Tamanho = $(if ($bytes) { Format-TamanhoDados $bytes } else { $null })
                Icone = "$($e.DisplayIcon)"
                Desinstalar = @{
                    Comando = "$($e.UninstallString)"; Silencioso = "$($e.QuietUninstallString)"; Chave = "$($e.PSChildName)"
                    Msi = [bool]($e.WindowsInstaller -eq 1); DoUsuario = "$($e.PSPath)" -match 'HKEY_USERS|HKEY_CURRENT_USER'
                }
            }
        }) | Sort-Object { $_.Nome }
    }

    function Get-CatalogoDeProgramas {
        param([string[]]$Instalados)
        if (-not $PSBoundParameters.ContainsKey('Instalados')) { $Instalados = @(Get-EntradasDesinstalacao | ForEach-Object DisplayName) }
        foreach ($a in $AppCatalog) {
            @{ Id = $a.Id; Nome = $a.Name; Dica = $a.Desc; Categoria = $a.Cat; Winget = $a.Winget; Choco = $a.Choco; Source = $a.Source; Marca = $null; Marcado = $false
               Instalado = [bool]($a.Match -and @($Instalados -match $a.Match).Count) }
        }
    }

    # memória somada por programa; nada do Windows, de serviço ou sem caminho legível é oferecido para encerrar
    function Get-ProgramasEmUso {
        param([object[]]$Processos = @(Get-Process -ErrorAction SilentlyContinue), [int]$Maximo = 15)
        $sessao = (Get-Process -Id $PID).SessionId
        $windows = "$env:windir\*"
        $soma = @{}
        foreach ($p in $Processos) {
            if ($p.Id -eq 0 -or $p.Id -eq $PID) { continue }
            $nome = $p.ProcessName
            if (-not $soma[$nome]) { $soma[$nome] = @{ Processo = $nome; Bytes = [long]0; Caminho = $null; Descricao = $null; Encerravel = $true } }
            $s = $soma[$nome]
            $s.Bytes += [long]$p.WorkingSet64
            $caminho = $p.Path
            if (-not $caminho -or $caminho -like $windows -or $p.SessionId -ne $sessao -or $p.SessionId -eq 0 -or
                $ProtectedProcs -contains $nome.ToLower() -or (Get-GrupoProcesso $nome @()) -eq 'antivirus') { $s.Encerravel = $false }
            if (-not $s.Caminho -and $caminho) { $s.Caminho = $caminho; $s.Amostra = $p }
        }
        foreach ($s in $soma.Values | Sort-Object { $_.Bytes } -Descending | Select-Object -First $Maximo) {
            # a descrição do arquivo custa caro: só para os que vão para a tela
            $descricao = "$($s.Amostra.Description)".Trim()
            @{ Nome = $(if ($descricao) { $descricao } else { $s.Processo }); Processo = $s.Processo; Marca = $null; Caminho = $s.Caminho
               Bytes = $s.Bytes; Memoria = Format-TamanhoDados $s.Bytes; Encerravel = $s.Encerravel }
        }
    }

    function Get-ProgramasDeInicializacao {
        param([scriptblock]$Ler = { Get-StartupEntries })
        @(& $Ler | Where-Object { $_ } | ForEach-Object {
            @{ Nome = $_.Name -replace '\.(lnk|url|bat|cmd|exe)$'; Marca = $null; Ligado = [bool]$_.Enabled; Escopo = $_.Scope; Comando = $_.Command; Entrada = $_ }
        }) | Sort-Object { $_.Nome }
    }

    # só diz que mudou se a releitura mostrar
    function Set-Inicializacao {
        param([Parameter(Mandatory)]$Item, [Parameter(Mandatory)][bool]$Ligar,
              [scriptblock]$Gravar = { param($entrada, $ligar) Set-StartupEntry $entrada $ligar }, [scriptblock]$Ler = { Get-StartupEntries })
        $falha = $null
        try { $ErrorActionPreference = 'Stop'; $null = & $Gravar $Item.Entrada $Ligar } catch { $falha = $_.Exception.Message }
        $ErrorActionPreference = 'Continue'
        $agora = try { & $Ler | Where-Object { $_.Name -eq $Item.Entrada.Name -and $_.Approved -eq $Item.Entrada.Approved } | Select-Object -First 1 } catch { $null }
        if (-not $agora) { return @{ Resultado = 'naocomprovado'; Ligado = [bool]$Item.Ligado; Texto = 'Não deu para conferir se mudou' } }
        $ligado = [bool]$agora.Enabled
        if ($ligado -eq $Ligar) { return @{ Resultado = 'mudou'; Ligado = $ligado; Texto = $(if ($ligado) { 'Vai abrir com o Windows' } else { 'Não abre mais com o Windows' }) } }
        @{ Resultado = 'naomudou'; Ligado = $ligado; Texto = "Não mudou$(if ($falha) { ": $falha" } else { ' (pode precisar de administrador)' })" }
    }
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
}

. $DadosLibrary
# ---------------------------------------------------------------- interface
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$Xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="TurboPC - Otimizador para Windows  |  por William Silva Esquilino" Width="1240" Height="820" MinWidth="1120" MinHeight="700"
        WindowStartupLocation="CenterScreen" Background="#0E1117" FontFamily="Segoe UI" Foreground="#E6E8EE">
  <Window.Resources>
    <Style x:Key="H1" TargetType="TextBlock">
      <Setter Property="FontSize" Value="26"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Foreground" Value="#F4F5F9"/>
    </Style>
    <Style x:Key="Sub" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Foreground" Value="#8A91A3"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
      <Setter Property="Margin" Value="0,4,0,0"/>
    </Style>
    <Style x:Key="CardBox" TargetType="Border">
      <Setter Property="Background" Value="#171B24"/>
      <Setter Property="BorderBrush" Value="#232836"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="14"/>
      <Setter Property="Padding" Value="18,16"/>
      <Setter Property="Margin" Value="0,0,14,14"/>
    </Style>
    <Style x:Key="CardTitle" TargetType="TextBlock">
      <Setter Property="FontSize" Value="11"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Foreground" Value="#7C849A"/>
    </Style>
    <Style x:Key="CardValue" TargetType="TextBlock">
      <Setter Property="FontSize" Value="19"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Foreground" Value="#F4F5F9"/>
      <Setter Property="Margin" Value="0,6,0,2"/>
      <Setter Property="TextTrimming" Value="CharacterEllipsis"/>
    </Style>
    <Style x:Key="CardSub" TargetType="TextBlock">
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Foreground" Value="#8A91A3"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
    </Style>
    <Style x:Key="Bar" TargetType="ProgressBar">
      <Setter Property="Height" Value="6"/>
      <Setter Property="Margin" Value="0,10,0,0"/>
      <Setter Property="Foreground" Value="#7C5CFF"/>
      <Setter Property="Background" Value="#262B37"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Maximum" Value="100"/>
    </Style>
    <Style x:Key="Btn" TargetType="Button">
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="Background" Value="#7C5CFF"/>
      <Setter Property="Padding" Value="18,10"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="9" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Opacity" Value="0.85"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="BtnGhost" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Background" Value="#232838"/>
      <Setter Property="Foreground" Value="#D5D9E3"/>
    </Style>
    <Style x:Key="Toggle" TargetType="CheckBox">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Grid Background="Transparent">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="*"/>
              </Grid.ColumnDefinitions>
              <Border x:Name="Track" Width="42" Height="24" CornerRadius="12" Background="#2A3040" VerticalAlignment="Top" Margin="0,1,14,0">
                <Ellipse x:Name="Knob" Width="18" Height="18" Fill="#8A91A3" HorizontalAlignment="Left" Margin="3,0"/>
              </Border>
              <ContentPresenter Grid.Column="1" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Track" Property="Background" Value="#7C5CFF"/>
                <Setter TargetName="Knob" Property="Fill" Value="White"/>
                <Setter TargetName="Knob" Property="HorizontalAlignment" Value="Right"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="ToggleRight" TargetType="CheckBox">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Grid Background="Transparent">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>
              <ContentPresenter VerticalAlignment="Center"/>
              <Border x:Name="Track" Grid.Column="1" Width="42" Height="24" CornerRadius="12" Background="#2A3040" VerticalAlignment="Center" Margin="16,0,0,0">
                <Ellipse x:Name="Knob" Width="18" Height="18" Fill="#8A91A3" HorizontalAlignment="Left" Margin="3,0"/>
              </Border>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Track" Property="Background" Value="#7C5CFF"/>
                <Setter TargetName="Knob" Property="Fill" Value="White"/>
                <Setter TargetName="Knob" Property="HorizontalAlignment" Value="Right"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="CardIcon" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Foreground" Value="#8B7CFF"/>
      <Setter Property="Margin" Value="0,1,8,0"/>
    </Style>
    <Style x:Key="SectionIcon" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/>
      <Setter Property="FontSize" Value="15"/>
      <Setter Property="Foreground" Value="#8B7CFF"/>
      <Setter Property="Margin" Value="0,3,10,0"/>
    </Style>
    <Style x:Key="Section" TargetType="TextBlock">
      <Setter Property="FontSize" Value="17"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Foreground" Value="#F4F5F9"/>
    </Style>
    <Style x:Key="Chip" TargetType="TabItem">
      <Setter Property="Foreground" Value="#AEB4C2"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TabItem">
            <Border x:Name="Bd" Margin="0,0,8,8" Padding="14,8" CornerRadius="9" Background="#171B24" BorderBrush="#232836" BorderThickness="1">
              <ContentPresenter ContentSource="Header"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="#1E2333"/></Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#7C5CFF"/>
                <Setter TargetName="Bd" Property="BorderBrush" Value="#7C5CFF"/>
                <Setter Property="Foreground" Value="White"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="ChipTabs" TargetType="TabControl">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TabControl">
            <DockPanel>
              <WrapPanel DockPanel.Dock="Top" IsItemsHost="True" Margin="0,0,0,10"/>
              <ContentPresenter ContentSource="SelectedContent"/>
            </DockPanel>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="ModeCard" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,12,12"/>
      <Setter Property="BorderBrush" Value="#232836"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="#171B24" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1.5" CornerRadius="14" Padding="16,16,16,14">
              <ContentPresenter HorizontalAlignment="Stretch" VerticalAlignment="Stretch"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#1C2130"/>
                <Setter TargetName="Bd" Property="BorderBrush" Value="#7C5CFF"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <ControlTemplate x:Key="ThumbTpl" TargetType="Thumb">
      <Border Background="#2E3445" CornerRadius="4"/>
    </ControlTemplate>
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="8"/>
      <Setter Property="MinWidth" Value="8"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Track x:Name="PART_Track" IsDirectionReversed="True">
              <Track.Thumb><Thumb Template="{StaticResource ThumbTpl}"/></Track.Thumb>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Width" Value="Auto"/>
          <Setter Property="MinWidth" Value="0"/>
          <Setter Property="Height" Value="8"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="ScrollBar">
                <Track x:Name="PART_Track">
                  <Track.Thumb><Thumb Template="{StaticResource ThumbTpl}"/></Track.Thumb>
                </Track>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="TabItem">
      <Setter Property="Foreground" Value="#AEB4C2"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TabItem">
            <Border x:Name="Bd" Margin="12,2" Padding="16,11" CornerRadius="10" Background="Transparent">
              <ContentPresenter ContentSource="Header"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="#1B2030"/></Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#272050"/>
                <Setter Property="Foreground" Value="White"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="TabControl">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TabControl">
            <Grid>
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="232"/>
                <ColumnDefinition Width="*"/>
              </Grid.ColumnDefinitions>
              <Border Background="#12151D" BorderBrush="#1F2430" BorderThickness="0,0,1,0">
                <DockPanel>
                  <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="24,26,10,28">
                    <Border Width="40" Height="40" CornerRadius="11">
                      <Border.Background>
                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                          <GradientStop Color="#7C5CFF" Offset="0"/>
                          <GradientStop Color="#22D3EE" Offset="1"/>
                        </LinearGradientBrush>
                      </Border.Background>
                      <TextBlock Text="&#xE945;" FontFamily="Segoe MDL2 Assets" FontSize="19" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                    </Border>
                    <StackPanel Margin="12,0,0,0" VerticalAlignment="Center">
                      <TextBlock Text="TurboPC" FontSize="19" FontWeight="Bold" Foreground="White"/>
                      <TextBlock Text="Otimizador Windows 10/11" FontSize="11" Foreground="#7C849A"/>
                    </StackPanel>
                  </StackPanel>
                  <StackPanel DockPanel.Dock="Bottom" Margin="28,0,16,18">
                    <TextBlock Text="Criado por" FontSize="10.5" Foreground="#555C6E"/>
                    <TextBlock Text="William Silva Esquilino" FontSize="12" FontWeight="SemiBold" Foreground="#9AA1B4" TextWrapping="Wrap" Margin="0,1,0,6"/>
                    <TextBlock x:Name="VersionText" Text="v__VERSAO__" FontSize="11" Foreground="#555C6E"/>
                    <Button x:Name="BtnUpdate" Style="{StaticResource BtnGhost}" HorizontalAlignment="Left" Margin="0,8,0,0" Padding="10,5" FontSize="11.5">
                      <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE895;" FontFamily="Segoe MDL2 Assets" Margin="0,2,6,0"/><TextBlock x:Name="TxtUpdate" Text="Procurar atualização"/></StackPanel>
                    </Button>
                  </StackPanel>
                  <StackPanel IsItemsHost="True"/>
                </DockPanel>
              </Border>
              <ContentPresenter Grid.Column="1" ContentSource="SelectedContent" Margin="30,26,30,12"/>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Grid>
    <Grid.RowDefinitions>
      <RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>

    <TabControl x:Name="Tabs">

      <!-- ===================== PAINEL ===================== -->
      <TabItem x:Name="TabHome">
        <TabItem.Header>
          <StackPanel Orientation="Horizontal">
            <TextBlock Text="&#xE80F;" FontFamily="Segoe MDL2 Assets" FontSize="15" Margin="0,2,14,0"/>
            <TextBlock Text="Painel" FontSize="14"/>
          </StackPanel>
        </TabItem.Header>
        <ScrollViewer VerticalScrollBarVisibility="Auto">
          <StackPanel Margin="0,0,14,0">
            <TextBlock Text="Visão geral" Style="{StaticResource H1}"/>
            <TextBlock x:Name="TxtHost" Style="{StaticResource Sub}" Margin="0,4,0,20" Text="Carregando informações do computador..."/>

            <Grid Margin="0,0,-14,0">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="230"/>
                <ColumnDefinition Width="*"/>
              </Grid.ColumnDefinitions>
              <Border Style="{StaticResource CardBox}">
                <StackPanel HorizontalAlignment="Center">
                  <StackPanel Orientation="Horizontal" HorizontalAlignment="Center"><TextBlock Text="&#xE95E;" Style="{StaticResource CardIcon}"/><TextBlock Text="SAÚDE DO PC" Style="{StaticResource CardTitle}"/></StackPanel>
                  <Grid Width="132" Height="132" Margin="0,14,0,4">
                    <Ellipse Stroke="#262B37" StrokeThickness="11"/>
                    <Ellipse x:Name="ScoreRing" Stroke="#4ADE80" StrokeThickness="11" StrokeDashArray="0 1000" StrokeDashCap="Round" RenderTransformOrigin="0.5,0.5">
                      <Ellipse.RenderTransform><RotateTransform Angle="-90"/></Ellipse.RenderTransform>
                    </Ellipse>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock x:Name="ScoreText" Text="-" FontSize="40" FontWeight="Bold" HorizontalAlignment="Center" Foreground="White"/>
                      <TextBlock x:Name="ScoreLabel" FontSize="12.5" FontWeight="SemiBold" HorizontalAlignment="Center" Foreground="#8A91A3"/>
                    </StackPanel>
                  </Grid>
                </StackPanel>
              </Border>
              <Border Grid.Column="1" Style="{StaticResource CardBox}">
                <StackPanel>
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE9D9;" Style="{StaticResource CardIcon}"/><TextBlock Text="DIAGNÓSTICO" Style="{StaticResource CardTitle}"/></StackPanel>
                  <StackPanel x:Name="PanelDiag" Margin="0,10,0,0"/>
                </StackPanel>
              </Border>
            </Grid>

            <Border Background="#171B24" BorderBrush="#232836" BorderThickness="1" CornerRadius="14" Padding="18,16" Margin="0,4,0,12">
              <DockPanel>
                <Button x:Name="BtnSlow" DockPanel.Dock="Right" Style="{StaticResource Btn}" VerticalAlignment="Center" Padding="18,11" Margin="16,0,0,0">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="15" Margin="0,1,9,0"/><TextBlock Text="Descobrir"/></StackPanel>
                </Button>
                <StackPanel VerticalAlignment="Center">
                  <TextBlock Text="Por que o PC está lento?" FontSize="15" FontWeight="SemiBold" Foreground="#F4F5F9"/>
                  <TextBlock x:Name="SlowInfo" Text="Mede disco, processador, memória e programas por 1 minuto e abre um relatório com a causa mais provável. Não muda nada no PC." FontSize="12.5" Foreground="#8A91A3" TextWrapping="Wrap" Margin="0,3,0,0"/>
                </StackPanel>
              </DockPanel>
            </Border>

            <StackPanel Orientation="Horizontal" Margin="2,4,0,4"><TextBlock Text="&#xE945;" Style="{StaticResource SectionIcon}"/><TextBlock Text="Modos de otimização" Style="{StaticResource Section}"/></StackPanel>
            <TextBlock Text="Escolha um. Antes de aplicar, você vê em palavras simples o que vai acontecer." Style="{StaticResource Sub}" Margin="2,0,0,12"/>
            <Border Background="#141821" BorderBrush="#232836" BorderThickness="1" CornerRadius="12" Padding="16,12" Margin="0,0,0,12">
              <DockPanel>
                <Border x:Name="PcPowerPill" DockPanel.Dock="Right" CornerRadius="8" Padding="10,5" VerticalAlignment="Center" Background="#163326" Margin="12,0,0,0">
                  <StackPanel Orientation="Horizontal">
                    <TextBlock x:Name="PcPowerIcon" Text="&#xE83E;" FontFamily="Segoe MDL2 Assets" FontSize="13" Foreground="#4ADE80" Margin="0,1,7,0"/>
                    <TextBlock x:Name="PcPowerText" Text="-" FontSize="12.5" FontWeight="SemiBold" Foreground="#4ADE80"/>
                  </StackPanel>
                </Border>
                <Border Width="42" Height="42" CornerRadius="11" Background="#262050" VerticalAlignment="Center" Margin="0,0,14,0">
                  <TextBlock x:Name="PcIcon" Text="&#xE977;" FontFamily="Segoe MDL2 Assets" FontSize="19" Foreground="#A99BFF" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                </Border>
                <StackPanel VerticalAlignment="Center">
                  <TextBlock x:Name="PcTitle" Text="Identificando o computador..." FontSize="14" FontWeight="SemiBold" Foreground="#F1F3F8"/>
                  <TextBlock x:Name="PcDetail" FontSize="12.5" Foreground="#8A91A3" TextWrapping="Wrap" Margin="0,3,0,0"/>
                  <StackPanel Orientation="Horizontal" Margin="0,7,0,0">
                    <TextBlock x:Name="PcUsage" FontSize="12.5" FontWeight="SemiBold" Foreground="#A99BFF" VerticalAlignment="Center"/>
                    <Button x:Name="BtnUsage" Content="Mudar" Style="{StaticResource BtnGhost}" Padding="10,3" FontSize="11.5" Margin="10,0,0,0"/>
                  </StackPanel>
                </StackPanel>
              </DockPanel>
            </Border>
            <UniformGrid x:Name="PanelModes" Columns="4" Margin="0,0,-12,0"/>
            <WrapPanel Margin="0,0,0,6">
              <Button x:Name="BtnDriver" Style="{StaticResource BtnGhost}" Padding="16,10" Margin="0,0,8,8" Visibility="Collapsed">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE896;" FontFamily="Segoe MDL2 Assets" Margin="0,2,8,0"/><TextBlock Text="Baixar driver de vídeo"/></StackPanel>
              </Button>
              <Button x:Name="BtnReport" Style="{StaticResource BtnGhost}" Padding="16,10" Margin="0,0,8,8">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8A5;" FontFamily="Segoe MDL2 Assets" Margin="0,2,8,0"/><TextBlock Text="Exportar relatório"/></StackPanel>
              </Button>
              <Button x:Name="BtnUndo" Style="{StaticResource BtnGhost}" Padding="16,10" Margin="0,0,8,8">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE7A7;" FontFamily="Segoe MDL2 Assets" Margin="0,2,8,0"/><TextBlock Text="Desfazer otimização"/></StackPanel>
              </Button>
              <Button x:Name="BtnRefresh" Style="{StaticResource BtnGhost}" Padding="16,10" Margin="0,0,8,8">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE72C;" FontFamily="Segoe MDL2 Assets" Margin="0,2,8,0"/><TextBlock Text="Atualizar informações"/></StackPanel>
              </Button>
            </WrapPanel>
            <Border Background="#171B24" BorderBrush="#232836" BorderThickness="1" CornerRadius="14" Padding="18,16" Margin="0,4,0,8">
              <DockPanel>
                <Button x:Name="BtnFps" DockPanel.Dock="Right" Style="{StaticResource Btn}" Background="#0EA5E9" VerticalAlignment="Center" Padding="18,11" Margin="16,0,0,0">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE7FC;" FontFamily="Segoe MDL2 Assets" FontSize="15" Margin="0,1,9,0"/><TextBlock Text="Medir FPS"/></StackPanel>
                </Button>
                <Border Width="42" Height="42" CornerRadius="11" Background="#2638BDF8" VerticalAlignment="Top" Margin="0,0,14,0">
                  <TextBlock Text="&#xE9D2;" FontFamily="Segoe MDL2 Assets" FontSize="19" Foreground="#38BDF8" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                </Border>
                <StackPanel VerticalAlignment="Center">
                  <TextBlock Text="Teste de FPS" FontSize="15" FontWeight="SemiBold" Foreground="#F4F5F9"/>
                  <TextBlock x:Name="FpsInfo" Text="Mede o FPS de um jogo em 30 segundos. Meça antes e depois de otimizar: se piorar, o TurboPC mostra e oferece desfazer." FontSize="12.5" Foreground="#8A91A3" TextWrapping="Wrap" Margin="0,3,0,0"/>
                  <StackPanel x:Name="FpsResult"/>
                </StackPanel>
              </DockPanel>
            </Border>
            <TextBlock x:Name="TxtFreed" Style="{StaticResource Sub}" Margin="0"/>

            <StackPanel Orientation="Horizontal" Margin="2,4,0,12">
              <TextBlock Text="&#xE9D2;" Style="{StaticResource SectionIcon}"/>
              <TextBlock Text="Agora" Style="{StaticResource Section}"/>
              <Border CornerRadius="8" Background="#163326" Padding="8,2" Margin="12,2,0,0" VerticalAlignment="Center">
                <StackPanel Orientation="Horizontal">
                  <Ellipse Width="7" Height="7" Fill="#4ADE80" VerticalAlignment="Center" Margin="0,0,6,0"/>
                  <TextBlock Text="ao vivo" FontSize="11" FontWeight="SemiBold" Foreground="#4ADE80"/>
                </StackPanel>
              </Border>
            </StackPanel>
            <UniformGrid Columns="4" Margin="0,0,-14,0">
<!--GAUGES-->
            </UniformGrid>
            <Grid Margin="0,0,-14,0">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="2*"/>
                <ColumnDefinition Width="*"/>
              </Grid.ColumnDefinitions>
              <Border Style="{StaticResource CardBox}">
                <DockPanel>
                  <Grid DockPanel.Dock="Top">
                    <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE839;" Style="{StaticResource CardIcon}" Foreground="#4ADE80"/><TextBlock Text="INTERNET" Style="{StaticResource CardTitle}"/></StackPanel>
                    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                      <Ellipse Width="8" Height="8" Fill="#4ADE80" VerticalAlignment="Center" Margin="0,0,6,0"/>
                      <TextBlock Text="Recebendo" FontSize="12" Foreground="#8A91A3" Margin="0,0,6,0"/>
                      <TextBlock x:Name="MonNet" Text="-" FontSize="12.5" FontWeight="SemiBold" Foreground="#F1F3F8" Margin="0,0,18,0"/>
                      <Ellipse Width="8" Height="8" Fill="#60A5FA" VerticalAlignment="Center" Margin="0,0,6,0"/>
                      <TextBlock Text="Enviando" FontSize="12" Foreground="#8A91A3" Margin="0,0,6,0"/>
                      <TextBlock x:Name="MonNetSub" Text="-" FontSize="12.5" FontWeight="SemiBold" Foreground="#F1F3F8"/>
                    </StackPanel>
                  </Grid>
                  <TextBlock x:Name="MonNetPeak" DockPanel.Dock="Top" Style="{StaticResource CardSub}" Margin="0,6,0,0"/>
                  <Canvas x:Name="ChartNet" Height="150" Margin="0,12,0,0" ClipToBounds="True"/>
                </DockPanel>
              </Border>
              <Border Grid.Column="1" Style="{StaticResource CardBox}">
                <StackPanel>
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xEDA2;" Style="{StaticResource CardIcon}"/><TextBlock Text="ARMAZENAMENTO" Style="{StaticResource CardTitle}"/></StackPanel>
                  <Grid Width="118" Height="118" Margin="0,12,0,10" HorizontalAlignment="Center">
                    <Ellipse Stroke="#232838" StrokeThickness="12"/>
                    <Ellipse x:Name="DiskRing" Stroke="#7C5CFF" StrokeThickness="12" StrokeDashArray="0 1000" StrokeDashCap="Round" RenderTransformOrigin="0.5,0.5">
                      <Ellipse.RenderTransform><RotateTransform Angle="-90"/></Ellipse.RenderTransform>
                    </Ellipse>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock x:Name="DiskPct" Text="-" FontSize="24" FontWeight="Bold" Foreground="White" HorizontalAlignment="Center"/>
                      <TextBlock Text="ocupado" FontSize="11" Foreground="#8A91A3" HorizontalAlignment="Center"/>
                    </StackPanel>
                  </Grid>
                  <StackPanel x:Name="PanelDrives"/>
                </StackPanel>
              </Border>
            </Grid>

            <StackPanel Orientation="Horizontal" Margin="2,10,0,12"><TextBlock Text="&#xE770;" Style="{StaticResource SectionIcon}"/><TextBlock Text="Este computador" Style="{StaticResource Section}"/></StackPanel>
            <UniformGrid Columns="3" Margin="0,0,-14,0">
              <Border Style="{StaticResource CardBox}">
                <StackPanel>
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE770;" Style="{StaticResource CardIcon}"/><TextBlock Text="SISTEMA" Style="{StaticResource CardTitle}"/></StackPanel>
                  <TextBlock x:Name="InfoOS" Style="{StaticResource CardValue}" Text="-"/>
                  <TextBlock x:Name="InfoOSSub" Style="{StaticResource CardSub}"/>
                </StackPanel>
              </Border>
              <Border Style="{StaticResource CardBox}">
                <StackPanel>
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE945;" Style="{StaticResource CardIcon}"/><TextBlock Text="PROCESSADOR" Style="{StaticResource CardTitle}"/></StackPanel>
                  <TextBlock x:Name="InfoCPU" Style="{StaticResource CardValue}" Text="-"/>
                  <TextBlock x:Name="InfoCPUSub" Style="{StaticResource CardSub}"/>
                </StackPanel>
              </Border>
              <Border Style="{StaticResource CardBox}">
                <StackPanel>
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE964;" Style="{StaticResource CardIcon}"/><TextBlock Text="MEMÓRIA RAM" Style="{StaticResource CardTitle}"/></StackPanel>
                  <TextBlock x:Name="InfoRAM" Style="{StaticResource CardValue}" Text="-"/>
                  <TextBlock x:Name="InfoRAMSub" Style="{StaticResource CardSub}"/>
                  <ProgressBar x:Name="BarRAM" Style="{StaticResource Bar}"/>
                </StackPanel>
              </Border>
              <Border Style="{StaticResource CardBox}">
                <StackPanel>
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8B7;" Style="{StaticResource CardIcon}"/><TextBlock Text="ESPAÇO NO C:" Style="{StaticResource CardTitle}"/></StackPanel>
                  <TextBlock x:Name="InfoDisk" Style="{StaticResource CardValue}" Text="-"/>
                  <TextBlock x:Name="InfoDiskSub" Style="{StaticResource CardSub}"/>
                  <ProgressBar x:Name="BarDisk" Style="{StaticResource Bar}"/>
                </StackPanel>
              </Border>
              <Border Style="{StaticResource CardBox}">
                <StackPanel>
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xEDA2;" Style="{StaticResource CardIcon}"/><TextBlock Text="TIPO DE DISCO" Style="{StaticResource CardTitle}"/></StackPanel>
                  <TextBlock x:Name="InfoMedia" Style="{StaticResource CardValue}" Text="-"/>
                  <TextBlock x:Name="InfoMediaSub" Style="{StaticResource CardSub}"/>
                </StackPanel>
              </Border>
              <Border Style="{StaticResource CardBox}">
                <StackPanel>
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE823;" Style="{StaticResource CardIcon}"/><TextBlock Text="LIGADO HÁ" Style="{StaticResource CardTitle}"/></StackPanel>
                  <TextBlock x:Name="InfoUptime" Style="{StaticResource CardValue}" Text="-"/>
                  <TextBlock x:Name="InfoUptimeSub" Style="{StaticResource CardSub}"/>
                </StackPanel>
              </Border>
              <Border Style="{StaticResource CardBox}">
                <StackPanel>
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE7F4;" Style="{StaticResource CardIcon}"/><TextBlock Text="PLACA DE VÍDEO" Style="{StaticResource CardTitle}"/></StackPanel>
                  <TextBlock x:Name="InfoGPU" Style="{StaticResource CardValue}" Text="-"/>
                  <TextBlock x:Name="InfoGPUSub" Style="{StaticResource CardSub}"/>
                </StackPanel>
              </Border>
              <Border Style="{StaticResource CardBox}">
                <StackPanel>
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE895;" Style="{StaticResource CardIcon}"/><TextBlock Text="DRIVER DE VÍDEO" Style="{StaticResource CardTitle}"/></StackPanel>
                  <TextBlock x:Name="InfoDrv" Style="{StaticResource CardValue}" Text="-"/>
                  <TextBlock x:Name="InfoDrvSub" Style="{StaticResource CardSub}"/>
                </StackPanel>
              </Border>
              <Border Style="{StaticResource CardBox}">
                <StackPanel>
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE7F8;" Style="{StaticResource CardIcon}"/><TextBlock Text="MONITOR" Style="{StaticResource CardTitle}"/></StackPanel>
                  <TextBlock x:Name="InfoMon" Style="{StaticResource CardValue}" Text="-"/>
                  <TextBlock x:Name="InfoMonSub" Style="{StaticResource CardSub}"/>
                </StackPanel>
              </Border>
            </UniformGrid>

            <Border Style="{StaticResource CardBox}" Margin="0,0,0,14">
              <DockPanel>
                <Grid DockPanel.Dock="Top" Margin="0,0,0,10">
                  <StackPanel VerticalAlignment="Center">
                    <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE9F9;" Style="{StaticResource CardIcon}"/><TextBlock Text="PROGRAMAS QUE MAIS PESAM AGORA" Style="{StaticResource CardTitle}"/></StackPanel>
                    <TextBlock Text="Programas com várias janelas ou abas (Chrome, Teams) aparecem somados." Style="{StaticResource CardSub}" Margin="0,3,0,0"/>
                  </StackPanel>
                  <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
                    <Button x:Name="BtnSortCpu" Content="Por CPU" Style="{StaticResource BtnGhost}" Padding="12,7" Margin="0,0,6,0"/>
                    <Button x:Name="BtnSortRam" Content="Por memória" Style="{StaticResource BtnGhost}" Padding="12,7" Margin="0,0,14,0"/>
                    <Button x:Name="BtnKill" Style="{StaticResource Btn}" Background="#B4374A" Padding="14,7">
                      <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE711;" FontFamily="Segoe MDL2 Assets" Margin="0,2,8,0"/><TextBlock Text="Encerrar programa"/></StackPanel>
                    </Button>
                  </StackPanel>
                </Grid>
                <Grid DockPanel.Dock="Top" Margin="12,0,12,6">
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="90"/>
                    <ColumnDefinition Width="110"/>
                    <ColumnDefinition Width="80"/>
                  </Grid.ColumnDefinitions>
                  <TextBlock Text="Programa" Foreground="#6F778A" FontSize="11.5"/>
                  <TextBlock Grid.Column="1" Text="CPU" Foreground="#6F778A" FontSize="11.5" HorizontalAlignment="Right"/>
                  <TextBlock Grid.Column="2" Text="Memória" Foreground="#6F778A" FontSize="11.5" HorizontalAlignment="Right"/>
                  <TextBlock Grid.Column="3" Text="Processos" Foreground="#6F778A" FontSize="11.5" HorizontalAlignment="Right"/>
                </Grid>
                <ListBox x:Name="ProcList" Background="Transparent" BorderThickness="0" Height="330"
                         ScrollViewer.HorizontalScrollBarVisibility="Disabled" HorizontalContentAlignment="Stretch">
                  <ListBox.ItemContainerStyle>
                    <Style TargetType="ListBoxItem">
                      <Setter Property="Template">
                        <Setter.Value>
                          <ControlTemplate TargetType="ListBoxItem">
                            <Border x:Name="Bd" Background="Transparent" CornerRadius="8" Padding="12,7">
                              <ContentPresenter/>
                            </Border>
                            <ControlTemplate.Triggers>
                              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="#1B2030"/></Trigger>
                              <Trigger Property="IsSelected" Value="True"><Setter TargetName="Bd" Property="Background" Value="#272050"/></Trigger>
                            </ControlTemplate.Triggers>
                          </ControlTemplate>
                        </Setter.Value>
                      </Setter>
                    </Style>
                  </ListBox.ItemContainerStyle>
                </ListBox>
              </DockPanel>
            </Border>
          </StackPanel>
        </ScrollViewer>
      </TabItem>

      <!-- ===================== ESPAÇO ===================== -->
      <TabItem x:Name="TabSpace">
        <TabItem.Header>
          <StackPanel Orientation="Horizontal">
            <TextBlock Text="&#xEDA2;" FontFamily="Segoe MDL2 Assets" FontSize="15" Margin="0,2,14,0"/>
            <TextBlock Text="Espaço" FontSize="14"/>
          </StackPanel>
        </TabItem.Header>
        <ScrollViewer x:Name="SpaceScroll" VerticalScrollBarVisibility="Auto">
          <StackPanel Margin="0,0,14,0">
            <Grid Margin="0,0,0,18">
              <StackPanel Margin="0,0,330,0">
                <TextBlock Text="Espaço em disco" Style="{StaticResource H1}"/>
                <TextBlock Text="O que está ocupando o seu disco e o que dá para apagar com segurança. Nada é apagado sem você confirmar." Style="{StaticResource Sub}"/>
              </StackPanel>
              <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Top">
                <WrapPanel x:Name="PanelDriveBtns" VerticalAlignment="Center"/>
                <Button x:Name="BtnSpaceScan" Style="{StaticResource BtnGhost}" Margin="8,0,0,0">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE72C;" FontFamily="Segoe MDL2 Assets" Margin="0,2,8,0"/><TextBlock Text="Analisar de novo"/></StackPanel>
                </Button>
              </StackPanel>
            </Grid>

            <Border Style="{StaticResource CardBox}" Margin="0,0,0,18">
              <Grid>
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="170"/>
                  <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>
                <Grid Width="136" Height="136" HorizontalAlignment="Left">
                  <Ellipse Stroke="#232838" StrokeThickness="13"/>
                  <Ellipse x:Name="SpaceRing" Stroke="#7C5CFF" StrokeThickness="13" StrokeDashArray="0 1000" StrokeDashCap="Round" RenderTransformOrigin="0.5,0.5">
                    <Ellipse.RenderTransform><RotateTransform Angle="-90"/></Ellipse.RenderTransform>
                  </Ellipse>
                  <StackPanel VerticalAlignment="Center">
                    <TextBlock x:Name="SpaceFree" Text="-" FontSize="25" FontWeight="Bold" Foreground="White" HorizontalAlignment="Center"/>
                    <TextBlock Text="livres" FontSize="12" Foreground="#8A91A3" HorizontalAlignment="Center"/>
                  </StackPanel>
                </Grid>
                <StackPanel Grid.Column="1" VerticalAlignment="Center">
                  <TextBlock x:Name="SpaceTitle" Text="Analisando o disco..." FontSize="17" FontWeight="SemiBold" Foreground="#F4F5F9"/>
                  <TextBlock x:Name="SpaceStatus" FontSize="12.5" Foreground="#8A91A3" Margin="0,4,0,12" TextWrapping="Wrap"/>
                  <ProgressBar x:Name="SpaceProgress" Height="6" Maximum="100" Foreground="#7C5CFF" Background="#262B37" BorderThickness="0" Margin="0,0,0,12"/>
                  <Border CornerRadius="7" ClipToBounds="True" Height="16" Background="#232838">
                    <Grid x:Name="SpaceBar"/>
                  </Border>
                  <WrapPanel x:Name="SpaceLegend" Margin="0,12,0,0"/>
                </StackPanel>
              </Grid>
            </Border>

            <DockPanel Margin="2,0,0,4">
              <Button x:Name="BtnFreeSafe" DockPanel.Dock="Right" Style="{StaticResource Btn}" Visibility="Collapsed">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE74D;" FontFamily="Segoe MDL2 Assets" Margin="0,2,8,0"/><TextBlock x:Name="TxtFreeSafe" Text="Liberar o que é seguro"/></StackPanel>
              </Button>
              <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE74D;" Style="{StaticResource SectionIcon}"/><TextBlock Text="Dá para liberar agora" Style="{StaticResource Section}"/></StackPanel>
            </DockPanel>
            <TextBlock Text="Lixo que o Windows e os programas deixam para trás. Os de cima são seguros; os outros têm um aviso." Style="{StaticResource Sub}" Margin="2,0,0,12"/>
            <UniformGrid x:Name="PanelJunk" Columns="3" Margin="0,0,-12,8"/>
            <StackPanel x:Name="SecHidden" Visibility="Collapsed">
              <StackPanel Orientation="Horizontal" Margin="2,12,0,4"><TextBlock Text="&#xE721;" Style="{StaticResource SectionIcon}"/><TextBlock Text="Coisas escondidas que ocupam muito" Style="{StaticResource Section}"/></StackPanel>
              <TextBlock Text="Não aparecem como programa instalado, mas costumam ser o que mais enche o disco. Cada uma explica o que é e o que dá para fazer." Style="{StaticResource Sub}" Margin="2,0,0,12"/>
              <StackPanel x:Name="PanelHidden" Margin="0,0,0,8"/>
            </StackPanel>

            <StackPanel Orientation="Horizontal" Margin="2,12,0,4"><TextBlock Text="&#xE8A5;" Style="{StaticResource SectionIcon}"/><TextBlock Text="Arquivos grandes" Style="{StaticResource Section}"/></StackPanel>
            <TextBlock Text="Arquivos de 500 MB ou mais nas suas pastas. Veja se ainda precisa deles: o que você apagar vai para a Lixeira (dá para recuperar)." Style="{StaticResource Sub}" Margin="2,0,0,12"/>
            <StackPanel x:Name="PanelBigFiles" Margin="0,0,0,8"/>

            <StackPanel Orientation="Horizontal" Margin="2,12,0,4"><TextBlock Text="&#xE71D;" Style="{StaticResource SectionIcon}"/><TextBlock Text="Programas e jogos que mais ocupam" Style="{StaticResource Section}"/></StackPanel>
            <TextBlock Text="Desinstalar remove o programa por completo, pelo desinstalador do próprio fabricante (ou pela Steam, no caso dos jogos dela)." Style="{StaticResource Sub}" Margin="2,0,0,12"/>
            <StackPanel x:Name="PanelBigApps" Margin="0,0,0,8"/>

            <DockPanel Margin="2,12,0,4">
              <Button x:Name="BtnFolderUp" DockPanel.Dock="Right" Style="{StaticResource BtnGhost}" Padding="12,7" Visibility="Collapsed">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE72B;" FontFamily="Segoe MDL2 Assets" Margin="0,2,8,0"/><TextBlock Text="Voltar"/></StackPanel>
              </Button>
              <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8B7;" Style="{StaticResource SectionIcon}"/><TextBlock Text="Pastas que mais ocupam" Style="{StaticResource Section}"/></StackPanel>
            </DockPanel>
            <TextBlock x:Name="TxtFolderPath" Style="{StaticResource Sub}" Margin="2,0,0,12" Text="Clique numa pasta para ver o que tem dentro."/>
            <StackPanel x:Name="PanelFolders" Margin="0,0,0,14"/>
          </StackPanel>
        </ScrollViewer>
      </TabItem>

      <!-- ===================== OTIMIZAR ===================== -->
      <TabItem x:Name="TabOpt">
        <TabItem.Header>
          <StackPanel Orientation="Horizontal">
            <TextBlock Text="&#xEC4A;" FontFamily="Segoe MDL2 Assets" FontSize="15" Margin="0,2,14,0"/>
            <TextBlock Text="Personalizar" FontSize="14"/>
          </StackPanel>
        </TabItem.Header>
        <DockPanel>
          <StackPanel DockPanel.Dock="Top" Margin="0,0,0,16">
            <TextBlock Text="Personalizar" Style="{StaticResource H1}"/>
            <TextBlock Text="Para quem quer escolher item por item. Se não sabe o que escolher, use os modos do Painel: eles já fazem a escolha certa." Style="{StaticResource Sub}"/>
          </StackPanel>
          <TabControl x:Name="SubOpt" Style="{StaticResource ChipTabs}">
<!--OPTCHIPS-->
          </TabControl>
        </DockPanel>
      </TabItem>

      <!-- ===================== PROGRAMAS ===================== -->
      <TabItem x:Name="TabProg">
        <TabItem.Header>
          <StackPanel Orientation="Horizontal">
            <TextBlock Text="&#xE71D;" FontFamily="Segoe MDL2 Assets" FontSize="15" Margin="0,2,14,0"/>
            <TextBlock Text="Programas" FontSize="14"/>
          </StackPanel>
        </TabItem.Header>
        <DockPanel>
          <StackPanel DockPanel.Dock="Top" Margin="0,0,0,16">
            <TextBlock Text="Programas" Style="{StaticResource H1}"/>
            <TextBlock Text="Instale vários programas de uma vez e escolha o que abre junto com o Windows." Style="{StaticResource Sub}"/>
          </StackPanel>
          <TabControl x:Name="SubProg" Style="{StaticResource ChipTabs}">
            <TabItem Style="{StaticResource Chip}">
              <TabItem.Header>
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE896;" FontFamily="Segoe MDL2 Assets" FontSize="13" Margin="0,2,8,0"/><TextBlock Text="Instalar programas" FontSize="13"/></StackPanel>
              </TabItem.Header>
              <DockPanel>
                <Border DockPanel.Dock="Top" Style="{StaticResource CardBox}" Margin="0,0,0,12" Padding="16,12">
                  <DockPanel>
                    <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
                      <Button x:Name="BtnInstallChoco" Content="Instalar Chocolatey" Style="{StaticResource BtnGhost}" Padding="14,8" Margin="0,0,8,0"/>
                      <Button x:Name="BtnGetWinget" Content="Instalar winget" Style="{StaticResource BtnGhost}" Padding="14,8" Margin="0,0,8,0" Visibility="Collapsed"/>
                      <Button x:Name="BtnUpgradeAll" Style="{StaticResource BtnGhost}" Padding="14,8">
                        <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE895;" FontFamily="Segoe MDL2 Assets" Margin="0,2,8,0"/><TextBlock Text="Atualizar todos os programas do PC"/></StackPanel>
                      </Button>
                    </StackPanel>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock x:Name="TxtWinget" FontSize="13" Foreground="#D5D9E3"/>
                      <TextBlock x:Name="TxtChoco" FontSize="13" Foreground="#D5D9E3" Margin="0,3,0,0"/>
                    </StackPanel>
                  </DockPanel>
                </Border>
                <Grid DockPanel.Dock="Top" Margin="0,0,0,12">
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="320"/>
                    <ColumnDefinition Width="*"/>
                  </Grid.ColumnDefinitions>
                  <Border Background="#171B24" BorderBrush="#2A3040" BorderThickness="1" CornerRadius="9">
                    <Grid>
                      <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" Foreground="#5F6679" FontSize="13" Margin="12,10,0,0" IsHitTestVisible="False"/>
                      <TextBlock x:Name="TxtAppHint" Text="Pesquisar programa..." Foreground="#5F6679" FontSize="13" Margin="34,9,0,9" IsHitTestVisible="False"/>
                      <TextBox x:Name="TxtAppSearch" Background="Transparent" BorderThickness="0" Foreground="#E6E8EE" CaretBrush="White" FontSize="13" Padding="31,8,10,8"/>
                    </Grid>
                  </Border>
                  <CheckBox x:Name="ChkChoco" Grid.Column="1" Style="{StaticResource Toggle}" IsChecked="True" VerticalAlignment="Center" Margin="20,0,0,0">
                    <TextBlock Text="Usar o Chocolatey se o winget falhar" Foreground="#C9CFDB" FontSize="12.5"/>
                  </CheckBox>
                </Grid>
                <Border DockPanel.Dock="Bottom" Margin="0,12,0,0">
                  <DockPanel>
                    <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
                      <Button x:Name="BtnAppsNone" Content="Limpar seleção" Style="{StaticResource BtnGhost}" Margin="0,0,8,0"/>
                      <Button x:Name="BtnUninstall" Style="{StaticResource BtnGhost}" Margin="0,0,8,0">
                        <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE74D;" FontFamily="Segoe MDL2 Assets" Margin="0,2,8,0"/><TextBlock Text="Desinstalar marcados"/></StackPanel>
                      </Button>
                      <Button x:Name="BtnInstall" Style="{StaticResource Btn}">
                        <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE896;" FontFamily="Segoe MDL2 Assets" Margin="0,2,8,0"/><TextBlock Text="Instalar marcados"/></StackPanel>
                      </Button>
                    </StackPanel>
                    <TextBlock x:Name="TxtAppSel" VerticalAlignment="Center" Foreground="#8A91A3" FontSize="12.5" Text="Nenhum programa marcado."/>
                  </DockPanel>
                </Border>
                <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="PanelApps" Margin="0,0,14,0"/></ScrollViewer>
              </DockPanel>
            </TabItem>
            <TabItem Style="{StaticResource Chip}">
              <TabItem.Header>
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE7E8;" FontFamily="Segoe MDL2 Assets" FontSize="13" Margin="0,2,8,0"/><TextBlock Text="Inicialização" FontSize="13"/></StackPanel>
              </TabItem.Header>
              <DockPanel>
                <Grid DockPanel.Dock="Top" Margin="0,0,0,14">
                  <TextBlock Text="Programas que abrem junto com o Windows. Desligue o que não for necessário: é o mesmo que fazer pelo Gerenciador de Tarefas, dá para religar depois." Style="{StaticResource Sub}" Margin="0,0,320,0" VerticalAlignment="Center"/>
                  <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Top">
                    <Button x:Name="BtnReloadStartup" Content="Recarregar" Style="{StaticResource BtnGhost}" Margin="0,0,8,0"/>
                    <Button x:Name="BtnSaveStartup" Content="Salvar alterações" Style="{StaticResource Btn}"/>
                  </StackPanel>
                </Grid>
                <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="PanelStartup" Margin="0,0,14,0"/></ScrollViewer>
              </DockPanel>
            </TabItem>
          </TabControl>
        </DockPanel>
      </TabItem>

      <!-- ===================== HISTÓRICO ===================== -->
      <TabItem x:Name="TabLog">
        <TabItem.Header>
          <StackPanel Orientation="Horizontal">
            <TextBlock Text="&#xE81C;" FontFamily="Segoe MDL2 Assets" FontSize="15" Margin="0,2,14,0"/>
            <TextBlock Text="Histórico" FontSize="14"/>
          </StackPanel>
        </TabItem.Header>
        <DockPanel>
          <Grid DockPanel.Dock="Top" Margin="0,0,0,16">
            <StackPanel Margin="0,0,620,0">
              <TextBlock Text="Histórico" Style="{StaticResource H1}"/>
              <TextBlock Text="Tudo o que o TurboPC mudou neste PC. Se algo ficou diferente do que você queria, clique em Desfazer: as configurações voltam a ser o que eram antes." Style="{StaticResource Sub}"/>
            </StackPanel>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Top">
              <Button x:Name="BtnRestore" Style="{StaticResource BtnGhost}" Margin="0,0,8,0">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE710;" FontFamily="Segoe MDL2 Assets" Margin="0,2,8,0"/><TextBlock Text="Criar ponto de restauração"/></StackPanel>
              </Button>
              <Button x:Name="BtnSysRestore" Style="{StaticResource BtnGhost}" Margin="0,0,8,0">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE777;" FontFamily="Segoe MDL2 Assets" Margin="0,2,8,0"/><TextBlock Text="Restauração do sistema"/></StackPanel>
              </Button>
              <Button x:Name="BtnOpenLogs" Style="{StaticResource BtnGhost}">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8B7;" FontFamily="Segoe MDL2 Assets" Margin="0,2,8,0"/><TextBlock Text="Pasta de logs"/></StackPanel>
              </Button>
            </StackPanel>
          </Grid>
          <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="2,0,0,10"><TextBlock Text="&#xE7A7;" Style="{StaticResource SectionIcon}"/><TextBlock Text="Otimizações feitas" Style="{StaticResource Section}"/></StackPanel>
          <ScrollViewer DockPanel.Dock="Top" MaxHeight="300" VerticalScrollBarVisibility="Auto" Margin="0,0,0,16"><StackPanel x:Name="PanelHistory" Margin="0,0,14,0"/></ScrollViewer>
          <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="2,0,0,4"><TextBlock Text="&#xE9D9;" Style="{StaticResource SectionIcon}"/><TextBlock Text="Registro desta sessão" Style="{StaticResource Section}"/></StackPanel>
          <TextBlock x:Name="TxtLogPath" DockPanel.Dock="Top" Style="{StaticResource Sub}" Margin="2,0,0,10"/>
          <Border Background="#0A0C11" BorderBrush="#232836" BorderThickness="1" CornerRadius="12" Padding="4">
            <TextBox x:Name="LogBox" IsReadOnly="True" Background="Transparent" BorderThickness="0" Foreground="#C9D1E0"
                     FontFamily="Consolas" FontSize="12.5" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" Padding="10"/>
          </Border>
        </DockPanel>
      </TabItem>
    </TabControl>

    <!-- ===================== RODAPÉ ===================== -->
    <Border Grid.Row="1" Background="#12151D" BorderBrush="#1F2430" BorderThickness="0,1,0,0" Padding="24,14">
      <Grid>
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>
        <StackPanel VerticalAlignment="Center" Margin="0,0,24,0">
          <DockPanel>
            <TextBlock x:Name="TxtSelCount" DockPanel.Dock="Right" Foreground="#8A91A3" FontSize="12"/>
            <TextBlock x:Name="StatusText" Text="Pronto." Foreground="#C9CFDB" FontSize="13" TextTrimming="CharacterEllipsis"/>
          </DockPanel>
          <ProgressBar x:Name="Progress" Style="{StaticResource Bar}" Margin="0,8,0,0"/>
        </StackPanel>
        <StackPanel x:Name="FooterTasks" Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
          <CheckBox x:Name="ChkRestore" Style="{StaticResource Toggle}" IsChecked="True" VerticalAlignment="Center" Margin="0,0,20,0">
            <TextBlock Text="Ponto de restauração antes" Foreground="#C9CFDB" FontSize="12.5"/>
          </CheckBox>
          <Button x:Name="BtnRec" Content="Marcar Escritório" Style="{StaticResource BtnGhost}" Margin="0,0,8,0"/>
          <Button x:Name="BtnRecGame" Content="Marcar Jogos" Style="{StaticResource BtnGhost}" Margin="0,0,8,0"/>
          <Button x:Name="BtnNone" Content="Limpar seleção" Style="{StaticResource BtnGhost}" Margin="0,0,8,0"/>
          <Button x:Name="BtnRun" Content="Executar selecionados" Style="{StaticResource Btn}"/>
        </StackPanel>
      </Grid>
    </Border>
  </Grid>
</Window>
'@

# categorias da aba Otimizar: nome, ícone (Segoe MDL2), cor e descrição
$Categories = @(
    [pscustomobject]@{ Name = 'Limpeza';     Glyph = 'E74D'; Color = '#22D3EE'; Desc = 'Remove arquivos inúteis e libera espaço. Não apaga documentos, senhas nem favoritos.' }
    [pscustomobject]@{ Name = 'Desempenho';  Glyph = 'E945'; Color = '#A78BFA'; Desc = 'Deixa o Windows mais leve em hardware antigo. Os marcados com Escritório são seguros para qualquer PC da empresa.' }
    [pscustomobject]@{ Name = 'Jogos';       Glyph = 'E7FC'; Color = '#38BDF8'; Desc = 'Menos travadinhas, menos latência e mais FPS, incluindo as configurações do driver da placa de vídeo.' }
    [pscustomobject]@{ Name = 'Privacidade'; Glyph = 'E72E'; Color = '#4ADE80'; Desc = 'Menos coleta de dados e menos coisa rodando escondida. Não mexe no Windows Update nem no antivírus.' }
    [pscustomobject]@{ Name = 'Ajustes';     Glyph = 'E713'; Color = '#F5A524'; Desc = 'Pequenas mudanças que evitam chamados no suporte e deixam o Windows mais prático.' }
    [pscustomobject]@{ Name = 'Reparo';      Glyph = 'E90F'; Color = '#F472B6'; Desc = 'Ferramentas do próprio Windows para corrigir problemas. Algumas demoram; deixe o PC na tomada.' }
)
$chips = foreach ($c in $Categories) {
@"
            <TabItem Style="{StaticResource Chip}">
              <TabItem.Header>
                <StackPanel Orientation="Horizontal">
                  <TextBlock Text="&#x$($c.Glyph);" FontFamily="Segoe MDL2 Assets" FontSize="13" Margin="0,2,8,0"/>
                  <TextBlock Text="$($c.Name)" FontSize="13"/>
                  <TextBlock x:Name="Cnt$($c.Name)" FontSize="11.5" Margin="8,1,0,0" Opacity="0.65"/>
                </StackPanel>
              </TabItem.Header>
              <DockPanel>
                <Grid DockPanel.Dock="Top" Margin="0,0,0,14">
                  <TextBlock Text="$($c.Desc)" Style="{StaticResource Sub}" Margin="0,0,150,0" VerticalAlignment="Center"/>
                  <Button x:Name="All$($c.Name)" Tag="$($c.Name)" Content="Marcar todos" Style="{StaticResource BtnGhost}" HorizontalAlignment="Right" VerticalAlignment="Center" Padding="14,8"/>
                </Grid>
                <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="Panel$($c.Name)" Margin="0,0,14,0"/></ScrollViewer>
              </DockPanel>
            </TabItem>
"@
}
$Xaml = $Xaml.Replace('<!--OPTCHIPS-->', ($chips -join "`r`n"))

# medidores do bloco "Agora": chave, ícone, título e cor do gráfico
$GaugeDefs = @(
    [pscustomobject]@{ Key = 'Cpu';  Glyph = 'E945'; Title = 'PROCESSADOR';    Color = '#8B7CFF' }
    [pscustomobject]@{ Key = 'Ram';  Glyph = 'E964'; Title = 'MEMÓRIA RAM';    Color = '#22D3EE' }
    [pscustomobject]@{ Key = 'Gpu';  Glyph = 'E7F4'; Title = 'PLACA DE VÍDEO'; Color = '#F472B6' }
    [pscustomobject]@{ Key = 'Disk'; Glyph = 'EDA2'; Title = 'DISCO';          Color = '#F5A524' }
)
$gauges = foreach ($g in $GaugeDefs) {
@"
              <Border Style="{StaticResource CardBox}">
                <StackPanel>
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#x$($g.Glyph);" Style="{StaticResource CardIcon}" Foreground="$($g.Color)"/><TextBlock Text="$($g.Title)" Style="{StaticResource CardTitle}"/></StackPanel>
                  <Grid Width="150" Height="124" Margin="0,8,0,0" HorizontalAlignment="Center">
                    <Path x:Name="Gauge$($g.Key)Track" Stroke="#232838" StrokeThickness="11" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                    <Path x:Name="Gauge$($g.Key)Arc" Stroke="#4ADE80" StrokeThickness="11" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                    <StackPanel VerticalAlignment="Center" Margin="0,4,0,0">
                      <TextBlock x:Name="Mon$($g.Key)" Text="-" FontSize="30" FontWeight="Bold" Foreground="White" HorizontalAlignment="Center"/>
                      <TextBlock x:Name="Mon$($g.Key)State" FontSize="12" FontWeight="SemiBold" Foreground="#8A91A3" HorizontalAlignment="Center"/>
                    </StackPanel>
                  </Grid>
                  <TextBlock x:Name="Mon$($g.Key)Sub" Style="{StaticResource CardSub}" HorizontalAlignment="Center" TextAlignment="Center" TextWrapping="NoWrap" TextTrimming="CharacterEllipsis"/>
                  <Canvas x:Name="Chart$($g.Key)" Height="46" Margin="0,12,0,0" ClipToBounds="True"/>
                </StackPanel>
              </Border>
"@
}
$Xaml = $Xaml.Replace('<!--GAUGES-->', ($gauges -join "`r`n"))

# ícone de cada otimização
$TaskIcons = @{
    temp='E74D'; wucache='E777'; browsercache='E774'; dumps='E7BA'; dns='E839'; recycle='E107'; thumbcache='E91B'; appcache='E8BD'; shadercache='E7F4'; cleanmgr='EDA2'
    powerplan='E945'; visualfx='E790'; transparency='E890'; startupdelay='E916'; gamedvr='E714'; services='E713'; suggestions='E789'; bloat='E71D'
    backgroundapps='E7C4'; indexing='E721'; hibernate='E708'; browserbg='E774'
    telemetry='E9D9'; adsid='E8EC'; activity='E81C'; websearch='E721'; widgets='E909'; copilot='E8BD'; recall='E722'; cortana='E720'; feedback='E939'
    gamemode='E7FC'; hags='E7F4'; gamepriority='E8CB'; mouseaccel='E962'; deliveryp2p='E898'; stickykeys='E765'; ultimate='E945'; powerthrottle='EC4A'
    nvidiadrv='E7F4'; amddrv='E7F4'; gpupref='E7F4'
    fileext='E8A5'; numlock='E765'; thispc='E80F'; classicmenu='E700'; taskbarleft='E8E4'; endtask='E711'
    optimizedisk='EDA2'; sfc='E73E'; dism='E90F'; componentcleanup='E74D'; chkdsk='EDA2'; netreset='E839'; wureset='E777'; printqueue='E749'; timesync='E823'; iconcache='E91B'
}
$AppIcons = @{ 'Navegadores'='E774'; 'Escritório'='E8A5'; 'Comunicação'='E8BD'; 'Acesso remoto'='E7F4'; 'Utilitários'='E713'; 'Mídia'='E714'
               'Jogos'='E7FC'; 'Componentes'='E8F1'; 'Diagnóstico'='E9D9'; 'Desenvolvimento'='E943' }

# a versão vai direto no XAML: aparece certa desde o primeiro instante
$Xaml = $Xaml.Replace('__VERSAO__', $AppVersion)
$window = [Windows.Markup.XamlReader]::Parse($Xaml)
$ui = @{}
foreach ($m in [regex]::Matches($Xaml, 'x:Name="(\w+)"')) {
    $n = $m.Groups[1].Value
    $el = $window.FindName($n)
    if ($el) { $ui[$n] = $el }
}
$ui.TxtLogPath.Text = "Log desta sessão: $Global:TLogFile"

$sync = [hashtable]::Synchronized(@{
    Queue    = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
    Progress = 0
    Current  = ''
    Running  = $false
    Done     = $false
    Freed    = [int64]0
    Mode     = 'tasks'
    AppOk    = 0
    AppFail  = 0
    Mon      = $null
    MonSeq   = 0
    MonActive = $false
    Procs    = $null
    ProcCount = 0
    ProcSort = 'cpu'
    Quit     = $false
    DiskBusy = $false
    DiskDone = $false
    DiskStatus = ''
    DiskProgress = 0
    DiskResult = $null
    FolderResult = $null
    FpsBusy  = $false
    FpsDone  = $false
    FpsStatus = ''
    FpsResult = $null
    FpsError = $null
    SlowBusy = $false
    SlowDone = $false
    SlowStatus = ''
    SlowText = $null
    SlowHtml = $null
    SlowError = $null
    UpdateBusy = $false
    UpdateDone = $false
    UpdateInfo = $null
    UpdateError = $null
})
$Global:TQueue = $sync.Queue
$script:SessionFreed = [int64]0
$script:CheckMap = @{}
$script:StartupBoxes = @()

function Esc([string]$s) { [Security.SecurityElement]::Escape(($s -replace '[\x00-\x08\x0B\x0C\x0E-\x1F]', '')) }

function Show-Msg([string]$Text, [string]$Buttons = 'OK', [string]$Icon = 'Information') {
    [Windows.MessageBox]::Show($window, $Text, $AppName, $Buttons, $Icon)
}

# ---------------------------------------------------------------- cartões de tarefa
function New-TaskCard($t) {
    $pill = ''
    if ($Global:Modes.Recomendado.Ids -contains $t.Id) {
        $pill += '<Border Background="#163326" CornerRadius="6" Padding="7,1" Margin="10,0,0,0" VerticalAlignment="Center"><TextBlock Text="Recomendado" FontSize="10.5" Foreground="#4ADE80" FontWeight="SemiBold"/></Border>'
    } elseif ($t.Rec) {
        $pill += '<Border Background="#272050" CornerRadius="6" Padding="7,1" Margin="10,0,0,0" VerticalAlignment="Center"><TextBlock Text="Escritório" FontSize="10.5" Foreground="#A99BFF" FontWeight="SemiBold"/></Border>'
    }
    if ($t.Game) {
        $pill += '<Border Background="#0C2E44" CornerRadius="6" Padding="7,1" Margin="6,0,0,0" VerticalAlignment="Center"><TextBlock Text="Jogos" FontSize="10.5" Foreground="#38BDF8" FontWeight="SemiBold"/></Border>'
    }
    $warn = if ($t.Warn) {
        "<TextBlock Text=""&#x26A0;  $(Esc $t.Warn)"" Foreground=""#F5A524"" FontSize=""12"" TextWrapping=""Wrap"" Margin=""0,5,0,0""/>"
    } else { '' }
    $cat = $Categories | Where-Object Name -eq $t.Cat
    $glyph = if ($TaskIcons[$t.Id]) { $TaskIcons[$t.Id] } else { $cat.Glyph }
    $card = [Windows.Markup.XamlReader]::Parse((New-IconCardXaml $glyph $cat.Color (Esc $t.Name) $pill (Esc $t.Desc) $warn))
    $card.Child.Style = $window.FindResource('ToggleRight')
    return $card
}

# Cartão com ícone à esquerda, textos no meio e o interruptor à direita (usado nas otimizações e nos programas)
function New-IconCardXaml([string]$Glyph, [string]$Color, [string]$Title, [string]$Pills, [string]$Desc, [string]$Extra = '', [string]$Margin = '0,0,0,8') {
    $tint = '#26' + $Color.TrimStart('#')
    @"
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Background="#171B24" BorderBrush="#232836" BorderThickness="1" CornerRadius="12" Padding="14,12" Margin="$Margin">
  <CheckBox>
    <DockPanel>
      <Border DockPanel.Dock="Left" Width="38" Height="38" CornerRadius="10" Background="$tint" VerticalAlignment="Top" Margin="0,0,14,0">
        <TextBlock Text="&#x$Glyph;" FontFamily="Segoe MDL2 Assets" FontSize="17" Foreground="$Color" HorizontalAlignment="Center" VerticalAlignment="Center"/>
      </Border>
      <StackPanel VerticalAlignment="Center">
        <StackPanel Orientation="Horizontal">
          <TextBlock Text="$Title" FontSize="14" FontWeight="SemiBold" Foreground="#F1F3F8" TextTrimming="CharacterEllipsis"/>$Pills
        </StackPanel>
        <TextBlock Text="$Desc" Foreground="#8A91A3" FontSize="12.3" TextWrapping="Wrap" Margin="0,3,0,0"/>$Extra
      </StackPanel>
    </DockPanel>
  </CheckBox>
</Border>
"@
}

function Update-SelCount {
    $n = @($script:CheckMap.Values | Where-Object { $_.IsChecked }).Count
    $ui.TxtSelCount.Text = "$n selecionada(s)"
    foreach ($c in $Categories) {
        $ts = @($TTasks | Where-Object Cat -eq $c.Name)
        $on = @($ts | Where-Object { $script:CheckMap[$_.Id].IsChecked }).Count
        $ui["Cnt$($c.Name)"].Text = "$on/$($ts.Count)"
    }
}

foreach ($t in $TTasks) {
    $card = New-TaskCard $t
    $cb = $card.Child
    $cb.IsChecked = ($Global:Modes.Recomendado.Ids -contains $t.Id)
    $cb.Add_Checked({ Update-SelCount })
    $cb.Add_Unchecked({ Update-SelCount })
    $script:CheckMap[$t.Id] = $cb
    [void]$ui["Panel$($t.Cat)"].Children.Add($card)
}
Update-SelCount

function Get-SelectedIds { $TTasks | Where-Object { $script:CheckMap[$_.Id].IsChecked } | ForEach-Object { $_.Id } }

function Set-Profile([string]$Name) {
    $ids = @(Get-ProfileIds $Name)
    foreach ($t in $TTasks) { $script:CheckMap[$t.Id].IsChecked = ($ids -contains $t.Id) }
}

# ---------------------------------------------------------------- modos
# ---------------------------------------------------------------- uso do PC (detecção + preferências)
# Tudo é lido no próprio PC e fica em C:\ProgramData\TurboPC\preferencias.json. Nada vai para a internet.
$Global:PrefFile = Join-Path $env:ProgramData 'TurboPC\preferencias.json'
$script:SavedAnswers = @{}
$script:UsageKind = $null

# Jogos em que o FPS depende do processador (FPS altíssimo): neles nada que possa segurar quadros é aplicado
$CompetitiveGames = 'VALORANT', 'Counter-Strike', 'Fortnite', 'League of Legends', 'Rocket League', 'Apex Legends', 'Overwatch',
                    'Dota 2', 'Rainbow Six', 'PUBG', 'Call of Duty', 'Marvel Rivals', 'THE FINALS', 'Deadlock', 'Rust', 'Escape from Tarkov'
$NotGames = 'Wallpaper Engine|Steamworks|Redistributable|SteamVR|Soundtrack|Dedicated Server|Proton|Steam Linux|SDK|Benchmark|Tool'

$UsageKinds = [ordered]@{
    Trabalho    = [pscustomobject]@{ Label = 'Trabalho';          Mode = 'Escritorio';  Glyph = 'E821'; Color = '#A78BFA'; Desc = 'Office, navegador, sistemas da empresa e reuniões.' }
    Competitivo = [pscustomobject]@{ Label = 'Jogos competitivos'; Mode = 'Jogos';       Glyph = 'E7FC'; Color = '#38BDF8'; Desc = 'Valorant, CS2, Fortnite, LoL: FPS alto e resposta rápida.' }
    Pesado      = [pscustomobject]@{ Label = 'Jogos pesados';      Mode = 'Jogos';       Glyph = 'E7F4'; Color = '#F472B6'; Desc = 'Jogos com gráfico bonito: GTA, Cyberpunk, Forza, Call of Duty campanha.' }
    Misto       = [pscustomobject]@{ Label = 'Um pouco de tudo';   Mode = 'Recomendado'; Glyph = 'E80F'; Color = '#4ADE80'; Desc = 'Trabalho, estudo, internet e um jogo de vez em quando.' }
}

function ConvertFrom-Rot13([string]$s) {
    -join ($s.ToCharArray() | ForEach-Object {
        $c = [int]$_
        if ($c -ge 65 -and $c -le 90) { [char](65 + ($c - 52) % 26) } elseif ($c -ge 97 -and $c -le 122) { [char](97 + ($c - 84) % 26) } else { $_ }
    })
}

# Nomes dos jogos instalados (Steam, Epic, Riot e lista de programas instalados)
function Get-InstalledGames {
    $names = @()
    $steam = (Get-ItemProperty (Resolve-UserPath 'HKCU:\Software\Valve\Steam') -ErrorAction SilentlyContinue).SteamPath
    if (-not $steam) { $steam = (Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' -ErrorAction SilentlyContinue).InstallPath }
    if ($steam -and (Test-Path "$steam\steamapps")) {
        $libs = @($steam) + @(Select-String -Path "$steam\steamapps\libraryfolders.vdf" -Pattern '"path"\s+"(.+)"' -ErrorAction SilentlyContinue |
                               ForEach-Object { $_.Matches[0].Groups[1].Value -replace '\\\\', '\' })
        foreach ($l in ($libs | Sort-Object -Unique)) {
            foreach ($m in Get-ChildItem "$l\steamapps\appmanifest_*.acf" -ErrorAction SilentlyContinue) {
                $hit = Select-String -Path $m.FullName -Pattern '"name"\s+"(.+)"' -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($hit) { $names += $hit.Matches[0].Groups[1].Value }
            }
        }
    }
    foreach ($m in Get-ChildItem "$env:ProgramData\Epic\EpicGamesLauncher\Data\Manifests\*.item" -ErrorAction SilentlyContinue) {
        try { $names += (Get-Content $m.FullName -Raw | ConvertFrom-Json).DisplayName } catch {}
    }
    foreach ($d in 'C:\Riot Games\VALORANT', 'C:\Riot Games\League of Legends') { if (Test-Path $d) { $names += Split-Path $d -Leaf } }
    $installed = Get-InstalledNames
    foreach ($g in $CompetitiveGames) { $names += @($installed | Where-Object { $_ -like "$g*" }) }
    @($names | Where-Object { $_ -and $_ -notmatch $NotGames } | Sort-Object -Unique)
}

# "microsoft.office.winword.exe.15" -> "Word"
function Get-FriendlyApp([string]$Name) {
    $map = [ordered]@{ winword = 'Word'; excel = 'Excel'; powerpnt = 'PowerPoint'; outlook = 'Outlook'; onenote = 'OneNote'; teams = 'Teams'
                       acro = 'Acrobat'; zoom = 'Zoom'; slack = 'Slack'; mstsc = 'Área de Trabalho Remota'; anydesk = 'AnyDesk'; sapgui = 'SAP'
                       'libreoffice|soffice' = 'LibreOffice'; steam = 'Steam'; riot = 'Riot Client'; valorant = 'VALORANT'; leagueclient = 'League of Legends'
                       epicgames = 'Epic Games'; 'battle\.net' = 'Battle.net'; eadesktop = 'EA app'; 'upc\.exe|ubisoft' = 'Ubisoft Connect'
                       discord = 'Discord'; obs64 = 'OBS'; cs2 = 'Counter-Strike 2'; fortnite = 'Fortnite'; gog = 'GOG Galaxy' }
    foreach ($k in $map.Keys) { if ($Name -match $k) { return $map[$k] } }
    $Name -replace '\.exe$', ''
}

# Quantas vezes cada tipo de programa foi aberto (contador do próprio Windows, da conta atual)
function Get-AppUsage {
    $work = 'winword|excel|powerpnt|outlook|onenote|teams|acrord32|acrobat|zoom|slack|mstsc|sapgui|anydesk|libreoffice|soffice'
    $game = 'steam|riotclient|valorant|leagueclient|epicgames|battle\.net|eadesktop|upc\.exe|ubisoft|discord|obs64|cs2|fortnite|gog'
    $r = [pscustomobject]@{ Work = 0; Game = 0; WorkApps = @(); GameApps = @() }
    # o contador de quem está logado na tela (não o do técnico que digitou a senha de admin)
    $key = Get-Item (Resolve-UserPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\UserAssist\{CEBFF5CD-ACE2-4F4F-9178-9926F41749EA}\Count') -ErrorAction SilentlyContinue
    if (-not $key) { return $r }
    foreach ($n in $key.GetValueNames()) {
        $d = $key.GetValue($n)
        if ($d -isnot [byte[]] -or $d.Length -lt 16) { continue }
        $name = [IO.Path]::GetFileName((ConvertFrom-Rot13 $n)).ToLower()
        $count = [BitConverter]::ToInt32($d, 4)
        if ($count -le 0) { continue }
        if ($name -match $work)     { $r.Work += $count; $r.WorkApps += Get-FriendlyApp $name }
        elseif ($name -match $game) { $r.Game += $count; $r.GameApps += Get-FriendlyApp $name }
    }
    $r.WorkApps = @($r.WorkApps | Sort-Object -Unique); $r.GameApps = @($r.GameApps | Sort-Object -Unique)
    $r
}

# Junta tudo e dá um palpite: Trabalho, Competitivo, Pesado ou Misto
function Get-UsageGuess {
    $games = @(Get-InstalledGames)
    $comp  = @($games | Where-Object { $n = $_; @($CompetitiveGames | Where-Object { $n -like "$_*" }).Count })
    $heavy = @($games | Where-Object { $comp -notcontains $_ })
    $apps  = Get-AppUsage
    $office = @(Get-InstalledNames | Where-Object { $_ -match '^Microsoft (Office|365)|^LibreOffice' }).Count -gt 0
    $kind = if ($comp.Count -or $heavy.Count) {
                if ($apps.Work -ge 30 -and $apps.Work -gt 2 * $apps.Game) { 'Misto' } elseif ($comp.Count) { 'Competitivo' } else { 'Pesado' }
            } elseif ($apps.Work -ge 10 -or $office) { 'Trabalho' } else { 'Misto' }
    $why = @()
    if ($comp.Count)  { $why += "jogos competitivos: $(($comp | Select-Object -First 3) -join ', ')" }
    if ($heavy.Count) { $why += "outros jogos: $(($heavy | Select-Object -First 3) -join ', ')" }
    if ($apps.WorkApps.Count) { $why += "programas de trabalho: $(($apps.WorkApps | Select-Object -First 3) -join ', ')" }
    if (-not $why) { $why += 'nenhum jogo nem programa de trabalho em destaque' }
    [pscustomobject]@{ Kind = $kind; Competitive = $comp; Heavy = $heavy; Apps = $apps; Why = ($why -join '  ·  ') }
}

function Get-Prefs {
    try { if (Test-Path $Global:PrefFile) { return Get-Content $Global:PrefFile -Raw -Encoding UTF8 | ConvertFrom-Json } } catch {}
    $null
}

function Save-Prefs {
    try {
        New-Item -ItemType Directory -Path (Split-Path $Global:PrefFile) -Force | Out-Null
        [ordered]@{ Kind = $script:UsageKind; Date = (Get-Date).ToString('s'); Answers = $script:SavedAnswers } |
            ConvertTo-Json -Depth 5 | Set-Content -Path $Global:PrefFile -Encoding UTF8
    } catch {}
}

# Respostas salvas da tela de cada modo: @{ Jogos = @{ gpu = $true; ... } }
function Get-SavedAnswers($Prefs) {
    $h = @{}
    if ($Prefs -and $Prefs.Answers) {
        foreach ($p in $Prefs.Answers.PSObject.Properties) {
            $inner = @{}; foreach ($q in $p.Value.PSObject.Properties) { $inner[$q.Name] = [bool]$q.Value }
            $h[$p.Name] = $inner
        }
    }
    $h
}

# "Para que você usa este PC?" com o palpite já destacado. Devolve a chave escolhida ou $null.
function Show-UsageQuestion {
    $g = $script:UsageGuess
    $x = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Para que você usa este PC? - TurboPC" Width="760" SizeToContent="Height" WindowStartupLocation="CenterOwner"
        Background="#0E1117" FontFamily="Segoe UI" Foreground="#E6E8EE" ShowInTaskbar="False" ResizeMode="NoResize">
  <StackPanel Margin="30,26,30,26">
    <TextBlock Text="Para que você usa este PC?" FontSize="24" FontWeight="SemiBold" Foreground="#F4F5F9"/>
    <TextBlock Text="Assim o TurboPC indica o modo certo e nunca aplica algo que atrapalhe o seu uso. Dá para mudar depois no Painel." FontSize="13" Foreground="#8A91A3" TextWrapping="Wrap" Margin="0,5,0,14"/>
    <Border Background="#141821" BorderBrush="#232836" BorderThickness="1" CornerRadius="10" Padding="12,9" Margin="0,0,0,16">
      <DockPanel>
        <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="13" Foreground="#A99BFF" Margin="0,2,10,0"/>
        <TextBlock FontSize="12.5" Foreground="#C9CFDB" TextWrapping="Wrap"><Run Text="O que encontramos: " FontWeight="SemiBold"/><Run Text="$(Esc $g.Why)"/></TextBlock>
      </DockPanel>
    </Border>
    <UniformGrid x:Name="UqGrid" Columns="2" Margin="0,0,-12,0"/>
  </StackPanel>
</Window>
"@
    $w = [Windows.Markup.XamlReader]::Parse($x)
    $w.Owner = $window
    $w.Resources = $window.Resources
    $grid = $w.FindName('UqGrid')
    $script:UqResult = $null
    $script:UqWin = $w
    foreach ($k in $UsageKinds.Keys) {
        $u = $UsageKinds[$k]
        $tint = '#26' + $u.Color.TrimStart('#')
        $badge = if ($k -eq $g.Kind) { '<Border DockPanel.Dock="Right" Background="#163326" CornerRadius="7" Padding="8,2" VerticalAlignment="Top"><TextBlock Text="Achamos que é este" FontSize="10.5" FontWeight="SemiBold" Foreground="#4ADE80"/></Border>' } else { '' }
        $c = @"
<DockPanel xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation">
  <DockPanel DockPanel.Dock="Top">
    $badge
    <Border Width="42" Height="42" CornerRadius="11" Background="$tint" HorizontalAlignment="Left">
      <TextBlock Text="&#x$($u.Glyph);" FontFamily="Segoe MDL2 Assets" FontSize="19" Foreground="$($u.Color)" HorizontalAlignment="Center" VerticalAlignment="Center"/>
    </Border>
  </DockPanel>
  <StackPanel Margin="0,12,0,0">
    <TextBlock Text="$(Esc $u.Label)" FontSize="16" FontWeight="SemiBold" Foreground="#F4F5F9"/>
    <TextBlock Text="$(Esc $u.Desc)" FontSize="12.5" Foreground="#8A91A3" TextWrapping="Wrap" Margin="0,4,0,0"/>
  </StackPanel>
</DockPanel>
"@
        $b = New-Object Windows.Controls.Button
        $b.Style = $window.FindResource('ModeCard')
        $b.Content = [Windows.Markup.XamlReader]::Parse($c)
        $b.HorizontalContentAlignment = 'Stretch'
        $b.Tag = $k
        if ($k -eq $g.Kind) { $b.BorderBrush = '#2F6B4C' }
        $b.Add_Click({ param($s) $script:UqResult = $s.Tag; $script:UqWin.Close() })
        [void]$grid.Children.Add($b)
    }
    [void]$w.ShowDialog()
    $script:UqResult
}

# Lê preferências, detecta o uso e, se ainda não perguntou, pergunta
# $Guess vem pronto da leitura em segundo plano; se não vier, calcula aqui
function Initialize-Usage([switch]$Ask, $Guess) {
    if ($Guess) { $script:UsageGuess = $Guess } elseif (-not $script:UsageGuess) { $script:UsageGuess = Get-UsageGuess }
    $prefs = Get-Prefs
    $script:SavedAnswers = Get-SavedAnswers $prefs
    $script:UsageKind = if ($prefs -and $prefs.Kind -and $UsageKinds.Contains([string]$prefs.Kind)) { [string]$prefs.Kind } else { $null }
    if (-not $script:UsageKind -or $Ask) {
        $pick = Show-UsageQuestion
        if ($pick) { $script:UsageKind = $pick; Save-Prefs }
        elseif (-not $script:UsageKind) { $script:UsageKind = $script:UsageGuess.Kind }
    }
    Update-UsageUi
}

function Update-UsageUi {
    $u = $UsageKinds[$script:UsageKind]
    $found = @($script:UsageGuess.Competitive) + @($script:UsageGuess.Heavy) | Select-Object -First 3
    $ui.PcUsage.Text = "Uso: $($u.Label)" + $(if ($found) { "  ·  jogos encontrados: $($found -join ', ')" } else { '' })
    Build-ModeCards
    foreach ($b in $script:ModeButtons) { $b.Add_Click({ param($s) Invoke-Mode $s.Tag }) }
}

# Perguntas simples (sim/não) que aparecem dentro dos modos. Cada uma liga ou desliga um grupo de ajustes.
$gpuBrand = if ($Global:HasNvidia) { 'NVIDIA' } elseif ($Global:HasAmd) { 'AMD' } else { '' }
$Questions = @{
    gpu = [pscustomobject]@{
        Glyph = 'E7F4'; Color = '#10B981'; Ids = @($Global:GpuIds)
        Title = if ($gpuBrand) { "Otimizar a placa de vídeo $gpuBrand" } else { 'Otimizar para a placa de vídeo' }
        Desc  = if ($Global:HasNvidia) { 'Ajusta o driver para jogos: placa sempre em velocidade máxima durante o jogo, texturas no modo desempenho e o monitor na taxa mais alta. Só o que não tem efeito colateral.' }
                elseif ($Global:HasAmd) { 'Liga o cache de shaders do driver (menos travadinhas) e faz os jogos da Steam e da Epic usarem sempre a placa de vídeo dedicada.' }
                else { 'Faz os jogos da Steam e da Epic usarem sempre a placa de vídeo dedicada (importante em notebook com vídeo integrado).' }
        Graphics = if ($Global:HasNvidia) { 'Ficam praticamente iguais. Resolução, sombras e efeitos não mudam. Só a filtragem de texturas vai para o modo desempenho: texturas bem ao longe podem ficar um pouquinho menos nítidas, difícil de notar.' }
                   else { 'Não mudam nada. Só o jeito como a placa trabalha.' }
    }
    power = [pscustomobject]@{
        Glyph = 'E945'; Color = '#F5A524'
        Ids   = if ($Global:IsLaptop) { @('powerplan', 'ultimate', 'powerthrottle') } else { @('ultimate', 'powerthrottle') }
        Title = if ($Global:IsLaptop) { 'Energia no máximo (notebook)' } else { 'Energia no máximo' }
        Desc  = if ($Global:IsLaptop) { 'Só vale a pena se o notebook vive na tomada: na bateria ela acaba bem mais rápido e ele esquenta mais.' }
                else { 'Tira até as pequenas economias de energia do processador. Ganho pequeno, e o PC gasta um pouco mais de luz.' }
        Graphics = ''
    }
    mouse = [pscustomobject]@{
        Glyph = 'E962'; Color = '#38BDF8'; Ids = @('mouseaccel'); Graphics = ''
        Title = 'Mira mais precisa (mouse sem aceleração)'
        Desc  = 'O mesmo movimento da mão sempre gira a mesma distância na tela. Nos primeiros minutos o mouse vai parecer diferente.'
    }
    visual = [pscustomobject]@{
        Glyph = 'E790'; Color = '#A78BFA'; Ids = @('visualfx', 'transparency'); Graphics = ''
        Title = 'Visual do Windows mais leve'
        Desc  = 'Desliga animações, sombras e transparência. PC antigo fica mais ágil; o Windows fica com uma cara mais simples (as letras continuam bonitas).'
    }
    bloat = [pscustomobject]@{
        Glyph = 'E71D'; Color = '#F472B6'; Ids = @('bloat'); Graphics = ''
        Title = 'Remover apps que vêm de fábrica'
        Desc  = 'Paciência, Notícias, Clipchamp, Xbox, jogos da King e parecidos. Calculadora, Fotos, Office, Teams e Outlook ficam. Para ter algum de volta, instale pela Microsoft Store.'
    }
    hags = [pscustomobject]@{
        Glyph = 'E7F4'; Color = '#F472B6'; Ids = @('hags')
        Title = 'Agendamento de GPU (DLSS Frame Generation)'
        Desc  = 'Necessário para o DLSS Frame Generation das RTX 4000/5000, que pode quase dobrar o FPS em jogos pesados. Vale depois de reiniciar.'
        Graphics = 'Não mudam. Mas em jogos competitivos, como o Valorant, ele pode baixar o FPS: por isso só vem ligado quando o PC é de jogos pesados.'
    }
    deep = [pscustomobject]@{
        Glyph = 'E74D'; Color = '#22D3EE'; Ids = @('cleanmgr'); Graphics = ''
        Title = 'Limpeza profunda do Windows'
        Desc  = 'Apaga instalações antigas do Windows e atualizações velhas. Pode liberar vários GB, mas demora até 30 minutos e depois não dá para voltar para a versão anterior do Windows.'
    }
}

$energyNote = @()
if ($Global:IsLaptop) { $energyNote = @(, @('Notebook: a energia não é mexida, para não gastar bateria.', 'info')) }
$browserNote = @('Edge e Chrome passam a mostrar "Gerenciado pela sua organização". É só o aviso de que a configuração foi aplicada.', 'info')
$ModeInfo = @(
    [pscustomobject]@{ Key = 'Recomendado'; Title = 'Recomendado'; For = 'Para qualquer PC'; Glyph = 'E73E'; Color = '#4ADE80'; Badge = 'Mais indicado'
        Desc = 'Os ajustes mais simples e seguros. Mais rápido sem mudar nada que você use ou veja.'
        Bullets = @('Liga e abre os programas mais rápido', 'Apaga lixo e arquivos temporários, liberando espaço', 'Menos coisa rodando escondida e menos propaganda no Windows') +
                  @($(if (-not $Global:IsLaptop) { 'Processador sempre pronto (plano de energia Alto desempenho)' }))
        Changes = @(, @('Nada que você note: aparência, arquivos e programas ficam iguais.', 'ok')) + $energyNote
        Questions = @(, @('deep', $false)) }
    [pscustomobject]@{ Key = 'Escritorio'; Title = 'Escritório'; For = 'Para PC de trabalho'; Glyph = 'E821'; Color = '#A78BFA'; Badge = ''
        Desc = 'Tudo do Recomendado e um Windows mais leve para PC antigo de empresa.'
        Bullets = @('Tudo do Recomendado', 'Desliga serviços de jogos (Xbox) e o que pesa em PC antigo', 'Mostra a extensão dos arquivos (.pdf, .exe), o que ajuda a não cair em vírus', 'Num Lock já ligado na tela de senha')
        Changes = @(@('Xbox e Game Pass param de funcionar: não use em PC que joga.', 'warn'), $browserNote) + $energyNote
        Questions = @(@('visual', $true), @('bloat', $false), @('deep', $false)) }
    [pscustomobject]@{ Key = 'Jogos'; Title = 'Jogos'; For = 'Para PC de jogos'; Glyph = 'E7FC'; Color = '#38BDF8'; Badge = ''
        Desc = 'Mais FPS e menos travadinhas, com a otimização da placa de vídeo inclusa.'
        Bullets = @('Tudo do Recomendado', 'O Modo de Jogo do Windows fica ligado: ele segura atualizações e notificações enquanto você joga', 'Menos interrupções no meio do jogo (sem gravação em segundo plano e sem atualizações enviadas para outros PCs)', 'Apertar Shift 5 vezes não minimiza mais o jogo')
        Changes = @(@('A aparência do Windows fica igual. Xbox e Game Pass continuam funcionando.', 'ok'), @('Em jogo competitivo (Valorant, CS2, Fortnite), ligue o NVIDIA Reflex no próprio jogo: é o que mais reduz o atraso, sem perder FPS.', 'info'), $browserNote) + $energyNote
        Questions = @(@('gpu', $true), @('mouse', $true), @('power', $false)) }
    [pscustomobject]@{ Key = 'Maximo'; Title = 'Máximo'; For = 'Para PC muito fraco'; Glyph = 'E945'; Color = '#F472B6'; Badge = ''
        Desc = 'Tudo do Jogos e o Windows no modo mais leve possível. Para quando cada gota conta.'
        Bullets = @('Tudo do modo Jogos', 'Windows no visual mais leve', 'Apps da Loja não ficam rodando escondidos depois de fechados')
        Changes = @(@('Notificações de apps da Loja, como o novo Teams, podem chegar atrasadas.', 'warn'), @('Xbox e Game Pass continuam funcionando.', 'ok')) + $energyNote
        Questions = @(@('gpu', $true), @('visual', $true), @('power', (-not $Global:IsLaptop)), @('mouse', $true), @('deep', $false)) }
)

# Ajustes finais de um modo a partir das respostas: o pacote do modo, trocando o que as perguntas controlam
function Get-WizardIds([string]$Key, [hashtable]$Answers, [object[]]$QList) {
    if (-not $QList) { $QList = @(($ModeInfo | Where-Object Key -eq $Key).Questions) }
    $qIds = @($QList | ForEach-Object { $Questions[$_[0]].Ids })
    $on   = @($QList | Where-Object { $Answers[$_[0]] } | ForEach-Object { $Questions[$_[0]].Ids })
    $base = @(Get-ProfileIds $Key | Where-Object { $qIds -notcontains $_ })
    @($TTasks | Where-Object { $base -contains $_.Id -or $on -contains $_.Id } | ForEach-Object Id)
}

function Build-ModeCards {
    $ui.PanelModes.Children.Clear()
    $script:ModeButtons = @()
    foreach ($m in $ModeInfo) {
        $defaults = @{}; foreach ($q in $m.Questions) { $defaults[$q[0]] = $q[1] }
        $n = @(Get-WizardIds $m.Key $defaults).Count
        $tint = '#26' + $m.Color.TrimStart('#')
        # selo no modo que combina com o uso do PC (sem uso definido, no Recomendado)
        $pick = if ($script:UsageKind) { $UsageKinds[$script:UsageKind].Mode -eq $m.Key } else { [bool]$m.Badge }
        $badgeText = if ($script:UsageKind) { 'Indicado para este PC' } else { $m.Badge }
        $badge = if ($pick) { "<Border DockPanel.Dock=""Right"" Background=""#163326"" CornerRadius=""7"" Padding=""8,2"" VerticalAlignment=""Top""><TextBlock Text=""$badgeText"" FontSize=""10.5"" FontWeight=""SemiBold"" Foreground=""#4ADE80""/></Border>" } else { '' }
        $x = @"
<DockPanel xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" LastChildFill="True">
  <DockPanel DockPanel.Dock="Top">
    $badge
    <Border Width="44" Height="44" CornerRadius="12" Background="$tint" HorizontalAlignment="Left">
      <TextBlock Text="&#x$($m.Glyph);" FontFamily="Segoe MDL2 Assets" FontSize="20" Foreground="$($m.Color)" HorizontalAlignment="Center" VerticalAlignment="Center"/>
    </Border>
  </DockPanel>
  <StackPanel DockPanel.Dock="Bottom" Orientation="Horizontal" Margin="0,14,0,0">
    <TextBlock Text="Ver o que muda" FontSize="12.5" FontWeight="SemiBold" Foreground="$($m.Color)"/>
    <TextBlock Text="&#xE72A;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="$($m.Color)" Margin="8,3,0,0"/>
  </StackPanel>
  <StackPanel Margin="0,14,0,0">
    <TextBlock Text="$(Esc $m.For.ToUpper())" FontSize="10.5" FontWeight="SemiBold" Foreground="$($m.Color)"/>
    <TextBlock Text="$(Esc $m.Title)" FontSize="17" FontWeight="SemiBold" Foreground="#F4F5F9" Margin="0,3,0,0"/>
    <TextBlock Text="$(Esc $m.Desc)" FontSize="12.5" Foreground="#8A91A3" TextWrapping="Wrap" Margin="0,5,0,0"/>
  </StackPanel>
</DockPanel>
"@
        $btn = New-Object Windows.Controls.Button
        $btn.Style = $window.FindResource('ModeCard')
        $btn.Content = [Windows.Markup.XamlReader]::Parse($x)
        $btn.HorizontalContentAlignment = 'Stretch'
        $btn.Tag = $m.Key
        $btn.ToolTip = "$n ajustes"
        if ($pick) { $btn.BorderBrush = '#2F6B4C' }
        [void]$ui.PanelModes.Children.Add($btn)
        $script:ModeButtons += $btn
    }
}

# Tela do modo: o que vai acontecer, o que muda, poucas perguntas e um botão. A lista técnica fica em "Ver detalhes técnicos".
function Show-ModeWizard([string]$Key) {
    $m = $ModeInfo | Where-Object Key -eq $Key
    $tint = '#26' + $m.Color.TrimStart('#')
    $bullets = foreach ($b in ($m.Bullets | Where-Object { $_ })) {
        "<DockPanel Margin=""0,0,0,9""><TextBlock Text=""&#xE73E;"" FontFamily=""Segoe MDL2 Assets"" FontSize=""13"" Foreground=""#4ADE80"" Margin=""0,2,12,0""/><TextBlock Text=""$(Esc $b)"" FontSize=""13.5"" Foreground=""#E6E8EE"" TextWrapping=""Wrap""/></DockPanel>"
    }
    # o que foi detectado e escolhido muda os avisos e as perguntas
    $g = $script:UsageGuess
    $comp = @($g.Competitive); $games = @($comp) + @($g.Heavy)
    $changeList = @($m.Changes)
    if ($comp.Count -and ('Jogos', 'Maximo' -contains $Key)) {
        $changeList = @(, @("Encontramos jogos competitivos ($(($comp | Select-Object -First 3) -join ', ')): nada que possa baixar o FPS neles é aplicado.", 'ok')) + $changeList
    }
    if ('Jogos', 'Maximo' -contains $Key) {
        $changeList += , @('Quer ter certeza de que melhorou? Use o Teste de FPS do Painel antes e depois de otimizar, no mesmo lugar do jogo.', 'info')
    }
    if ($games.Count -and $Key -eq 'Escritorio') {
        $changeList = @(, @("Encontramos jogos neste PC ($(($games | Select-Object -First 3) -join ', ')). Para quem joga, use Recomendado ou Jogos.", 'warn')) + $changeList
    }
    $qList = @($m.Questions | ForEach-Object { , @($_[0], $_[1]) })
    $gpuName = "$($ui.InfoGPU.Text)"
    if (('Jogos', 'Maximo' -contains $Key) -and $gpuName -match 'RTX\s*(40|50)\d\d') {
        # Frame Generation só nas RTX 4000/5000; vem ligado só em PC de jogos pesados sem jogo competitivo
        $qList += , @('hags', ($script:UsageKind -eq 'Pesado' -and -not $comp.Count))
    }
    $saved = $script:SavedAnswers[$Key]
    if ($saved) { foreach ($q in $qList) { if ($saved.ContainsKey($q[0])) { $q[1] = $saved[$q[0]] } } }
    $script:WzQList = $qList
    $changes = foreach ($c in $changeList) {
        $glyph, $color = switch ($c[1]) { 'ok' { 'E73E', '#4ADE80' } 'warn' { 'E7BA', '#F5A524' } default { 'E946', '#60A5FA' } }
        "<DockPanel Margin=""0,0,0,9""><TextBlock Text=""&#x$glyph;"" FontFamily=""Segoe MDL2 Assets"" FontSize=""13"" Foreground=""$color"" Margin=""0,2,12,0""/><TextBlock Text=""$(Esc $c[0])"" FontSize=""13.5"" Foreground=""#E6E8EE"" TextWrapping=""Wrap""/></DockPanel>"
    }
    $x = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="$(Esc $m.Title) - TurboPC" Width="760" Height="780" MinWidth="620" MinHeight="520" WindowStartupLocation="CenterOwner"
        Background="#0E1117" FontFamily="Segoe UI" Foreground="#E6E8EE" ShowInTaskbar="False">
  <DockPanel Margin="30,26,30,22">
    <DockPanel DockPanel.Dock="Top" Margin="0,0,0,20">
      <Border Width="56" Height="56" CornerRadius="15" Background="$tint">
        <TextBlock Text="&#x$($m.Glyph);" FontFamily="Segoe MDL2 Assets" FontSize="25" Foreground="$($m.Color)" HorizontalAlignment="Center" VerticalAlignment="Center"/>
      </Border>
      <StackPanel Margin="16,0,0,0" VerticalAlignment="Center">
        <TextBlock Text="$(Esc $m.For.ToUpper())" FontSize="11" FontWeight="SemiBold" Foreground="$($m.Color)"/>
        <TextBlock Text="$(Esc $m.Title)" FontSize="25" FontWeight="SemiBold" Foreground="#F4F5F9"/>
      </StackPanel>
    </DockPanel>
    <Border DockPanel.Dock="Bottom" BorderBrush="#1F2430" BorderThickness="0,1,0,0" Padding="0,16,0,0" Margin="0,14,0,0">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="WzCancel" Content="Cancelar" IsCancel="True" Margin="0,0,10,0" Padding="18,12"/>
          <Button x:Name="WzGo" IsDefault="True" Padding="26,9">
            <StackPanel>
              <TextBlock Text="Otimizar agora" FontSize="15" HorizontalAlignment="Center"/>
              <TextBlock x:Name="WzCount" FontSize="11.5" FontWeight="Normal" Opacity="0.85" HorizontalAlignment="Center"/>
            </StackPanel>
          </Button>
        </StackPanel>
        <StackPanel VerticalAlignment="Center">
          <CheckBox x:Name="WzRestore"><TextBlock Text="Criar ponto de restauração antes" Foreground="#C9CFDB" FontSize="12.5"/></CheckBox>
          <Button x:Name="WzDetails" HorizontalAlignment="Left" Margin="0,8,0,0" Padding="0" Background="Transparent" Foreground="#A99BFF" FontWeight="Normal" FontSize="12.5">
            <StackPanel Orientation="Horizontal"><TextBlock Text="Ver detalhes técnicos"/><TextBlock Text="&#xE72A;" FontFamily="Segoe MDL2 Assets" FontSize="10" Margin="6,3,0,0"/></StackPanel>
          </Button>
        </StackPanel>
      </DockPanel>
    </Border>
    <ScrollViewer VerticalScrollBarVisibility="Auto">
      <StackPanel Margin="0,0,14,0">
        <Border Background="#171B24" BorderBrush="#232836" BorderThickness="1" CornerRadius="14" Padding="18,16,18,8" Margin="0,0,0,12">
          <StackPanel>
            <TextBlock Text="O QUE VAI ACONTECER" FontSize="11" FontWeight="SemiBold" Foreground="#7C849A" Margin="0,0,0,12"/>
            $($bullets -join "`n")
          </StackPanel>
        </Border>
        <Border Background="#171B24" BorderBrush="#232836" BorderThickness="1" CornerRadius="14" Padding="18,16,18,8" Margin="0,0,0,20">
          <StackPanel>
            <TextBlock Text="O QUE MUDA PARA VOCÊ" FontSize="11" FontWeight="SemiBold" Foreground="#7C849A" Margin="0,0,0,12"/>
            $($changes -join "`n")
          </StackPanel>
        </Border>
        <TextBlock Text="Suas escolhas" FontSize="17" FontWeight="SemiBold" Foreground="#F4F5F9"/>
        <TextBlock Text="Já deixamos ligado o mais indicado para este PC. Mude só se quiser." FontSize="12.5" Foreground="#8A91A3" Margin="0,3,0,12"/>
        <StackPanel x:Name="WzQuestions"/>
        <DockPanel Margin="2,8,0,4">
          <TextBlock Text="&#xE823;" FontFamily="Segoe MDL2 Assets" FontSize="13" Foreground="#8A91A3" Margin="0,2,10,0"/>
          <TextBlock x:Name="WzTime" FontSize="12.5" Foreground="#8A91A3" TextWrapping="Wrap"/>
        </DockPanel>
      </StackPanel>
    </ScrollViewer>
  </DockPanel>
</Window>
"@
    $wz = [Windows.Markup.XamlReader]::Parse($x)
    $wz.Owner = $window
    $wz.Resources = $window.Resources
    $wz.FindName('WzGo').Style = $window.FindResource('Btn')
    $wz.FindName('WzCancel').Style = $window.FindResource('BtnGhost')
    $wz.FindName('WzRestore').Style = $window.FindResource('Toggle')
    $wz.FindName('WzRestore').IsChecked = $ui.ChkRestore.IsChecked
    $details = $wz.FindName('WzDetails')
    $details.Style = $window.FindResource('BtnGhost')
    $details.Background = 'Transparent'; $details.Foreground = '#A99BFF'; $details.Padding = '0'
    $script:WzKey = $Key
    $script:WzBoxes = [ordered]@{}
    $script:WzWin = $wz

    $qPanel = $wz.FindName('WzQuestions')
    foreach ($q in $qList) {
        $def = $Questions[$q[0]]
        $extra = if ($def.Graphics) {
            "<Border Background=""#0F2A36"" CornerRadius=""8"" Padding=""11,8"" Margin=""0,9,0,0""><TextBlock TextWrapping=""Wrap"" FontSize=""12.3"" Foreground=""#BAE6FD""><Run Text=""E os gráficos? "" FontWeight=""SemiBold""/><Run Text=""$(Esc $def.Graphics)""/></TextBlock></Border>"
        } else { '' }
        $card = [Windows.Markup.XamlReader]::Parse((New-IconCardXaml $def.Glyph $def.Color (Esc $def.Title) '' (Esc $def.Desc) $extra '0,0,0,10'))
        $card.Child.Style = $window.FindResource('ToggleRight')
        $card.Child.IsChecked = [bool]$q[1]
        $card.Child.Add_Checked({ Update-Wizard })
        $card.Child.Add_Unchecked({ Update-Wizard })
        $script:WzBoxes[$q[0]] = $card.Child
        [void]$qPanel.Children.Add($card)
    }
    Update-Wizard

    $script:WzResult = $null
    $wz.FindName('WzGo').Add_Click({
        $ans = Get-WizardAnswers
        $script:WzResult = @{ Ids = @(Get-WizardIds $script:WzKey $ans $script:WzQList); Restore = [bool]$script:WzWin.FindName('WzRestore').IsChecked }
        $script:SavedAnswers[$script:WzKey] = $ans
        Save-Prefs
        $script:WzWin.Close()
    })
    $details.Add_Click({
        # lista técnica completa; o que ficou de fora (extras e perguntas desligadas) aparece desligado no final
        $ids = @(Get-WizardIds $script:WzKey (Get-WizardAnswers) $script:WzQList)
        $mm = $ModeInfo | Where-Object Key -eq $script:WzKey
        $offQ = @($script:WzQList | ForEach-Object { $Questions[$_[0]].Ids })
        $extras = @(@(Get-ModeExtras $script:WzKey) + $offQ | Where-Object { $ids -notcontains $_ } | Select-Object -Unique)
        $ui.ChkRestore.IsChecked = $script:WzWin.FindName('WzRestore').IsChecked
        $r = Show-Review $mm.Title 'Lista técnica de tudo o que será aplicado. Ligue ou desligue item por item.' $ids $extras
        if ($r) { $script:WzResult = $r; $script:WzWin.Close() }
    })
    [void]$wz.ShowDialog()
    if ($script:WzResult) { $ui.ChkRestore.IsChecked = $script:WzResult.Restore }
    return $script:WzResult
}

function Get-WizardAnswers {
    $a = @{}
    foreach ($k in $script:WzBoxes.Keys) { $a[$k] = [bool]$script:WzBoxes[$k].IsChecked }
    $a
}

function Update-Wizard {
    $ans = Get-WizardAnswers
    $ids = @(Get-WizardIds $script:WzKey $ans $script:WzQList)
    $script:WzWin.FindName('WzCount').Text = "$($ids.Count) ajustes  ·  dá para desfazer depois"
    $time = if ($ids -contains 'cleanmgr') { 'Leva até 30 minutos por causa da limpeza profunda. Pode continuar usando o PC enquanto isso.' }
            elseif ($ids -contains 'nvidiadrv' -and -not (Find-NvInspector)) { 'Leva uns 2 a 4 minutos (na primeira vez baixa uma ferramenta da NVIDIA). Depois, é só reiniciar o PC.' }
            else { 'Leva cerca de 1 a 2 minutos. Depois, é só reiniciar o PC.' }
    $script:WzWin.FindName('WzTime').Text = $time
}

function Invoke-Mode([string]$Key) {
    if ($sync.Running) { return }
    $m = $ModeInfo | Where-Object Key -eq $Key
    $r = Show-ModeWizard $Key
    if ($r -and $r.Ids) { Start-Run $r.Ids $r.Restore 'tasks' $m.Title }
}

Build-ModeCards

# Faixa "Este PC" acima dos modos: tipo de PC, plano de energia e tomada/bateria. Devolve um aviso para o diagnóstico, se houver.
function Update-PcBanner([string]$Hardware, $D) {
    $plan = $D.Plan
    if (-not $plan) {
        $out = [string]$D.PlanOut
        $known = @{ '381b4222-f694-41f0-9685-ff5bb260df2e' = 'Equilibrado'; '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' = 'Alto desempenho'
                    'a1841308-3541-4fab-bc81-f71556f20b4a' = 'Economia de energia'; 'e9a42b02-d5df-448d-aa00-03f14749eb61' = 'Desempenho Máximo' }
        $guid = [regex]::Match($out, '[0-9a-fA-F]{8}-[0-9a-fA-F-]{27}').Value.ToLower()
        $plan = if ($known[$guid]) { $known[$guid] } elseif ($out -match '\(([^)]+)\)\s*$') { $Matches[1] } else { 'não identificado' }
    }
    $fast = $plan -match 'Alto|High|M.ximo|Ultimate|Desempenho'
    $saver = $plan -match 'Economia|saver'
    $bat = $D.Bat
    $warn = $null
    if ($Global:IsLaptop -and $bat) {
        $onAC = $bat.BatteryStatus -ne 1
        $ui.PcIcon.Text = [string][char]0xE7F8
        $ui.PcTitle.Text = "Notebook detectado  ·  $Hardware"
        $ui.PcDetail.Text = "Plano de energia: $plan. Para não gastar bateria, nenhum modo mexe na energia. Se ele vive na tomada, dá para ligar os ajustes de energia nos Extras da revisão."
        $ui.PcPowerText.Text = if ($onAC) { "Na tomada  ·  $($bat.EstimatedChargeRemaining)%" } else { "Na bateria  ·  $($bat.EstimatedChargeRemaining)%" }
        $ui.PcPowerIcon.Text = [string][char]$(if ($onAC) { 0xE945 } else { 0xE7F8 })
        $fg = if ($onAC) { '#4ADE80' } else { '#F5A524' }
        $ui.PcPowerPill.Background = if ($onAC) { '#163326' } else { '#3A2E12' }
        if (-not $onAC -and $fast) { $warn = "Notebook na bateria com o plano '$plan': a bateria acaba bem mais rápido. Para trabalho fora da tomada, use o plano Equilibrado." }
    } else {
        $fg = '#4ADE80'
        $ui.PcIcon.Text = [string][char]0xE7F4
        $ui.PcTitle.Text = "PC de mesa detectado  ·  $Hardware"
        $ui.PcDetail.Text = if ($fast) { "Plano de energia: $plan. Já está no modo de desempenho." }
                            else { "Plano de energia: $plan. Os modos colocam em Alto Desempenho, que deixa o processador sempre pronto (em PC de mesa o gasto de luz a mais é pequeno)." }
        $ui.PcPowerText.Text = 'Ligado na tomada'
        $ui.PcPowerIcon.Text = [string][char]0xE945
        $ui.PcPowerPill.Background = '#163326'
        if ($saver) { $warn = "PC de mesa no plano '$plan': o processador fica limitado sem necessidade. Qualquer modo resolve." }
    }
    $ui.PcPowerText.Foreground = $fg
    $ui.PcPowerIcon.Foreground = $fg
    return $warn
}

# ---------------------------------------------------------------- inicialização (startup)
# Get-StartupEntries e Set-StartupEntry ficam em src\dados\base.ps1
function Load-Startup {
    $ui.PanelStartup.Children.Clear()
    $script:StartupBoxes = @()
    $entries = @(Get-StartupEntries | Sort-Object Name)
    if (-not $entries) {
        [void]$ui.PanelStartup.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text='Nenhum programa de inicialização encontrado.'; Foreground='#8A91A3' }))
    }
    foreach ($e in $entries) {
        $x = @"
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Background="#171B24" BorderBrush="#232836" BorderThickness="1" CornerRadius="12" Padding="16,12" Margin="0,0,0,8">
  <CheckBox>
    <StackPanel>
      <StackPanel Orientation="Horizontal">
        <TextBlock Text="$(Esc $e.Name)" FontSize="14" FontWeight="SemiBold" Foreground="#F1F3F8"/>
        <Border Background="#232838" CornerRadius="6" Padding="7,1" Margin="10,0,0,0" VerticalAlignment="Center"><TextBlock Text="$(Esc $e.Scope)" FontSize="10.5" Foreground="#AEB4C2"/></Border>
      </StackPanel>
      <TextBlock Text="$(Esc $e.Command)" Foreground="#6F778A" FontSize="11.5" FontFamily="Consolas" TextTrimming="CharacterEllipsis" Margin="0,4,0,0"/>
    </StackPanel>
  </CheckBox>
</Border>
"@
        $card = [Windows.Markup.XamlReader]::Parse($x)
        $cb = $card.Child
        $cb.Style = $window.FindResource('Toggle')
        $cb.IsChecked = $e.Enabled
        $cb.Tag = $e
        $script:StartupBoxes += $cb
        [void]$ui.PanelStartup.Children.Add($card)
    }
    return $entries
}

# ---------------------------------------------------------------- painel
function Add-Diag([string]$Text, [string]$Color) {
    $x = @"
<DockPanel xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Margin="0,0,0,8">
  <Ellipse Width="9" Height="9" Fill="$Color" VerticalAlignment="Top" Margin="0,5,12,0"/>
  <TextBlock Text="$(Esc $Text)" Foreground="#D5D9E3" FontSize="13" TextWrapping="Wrap"/>
</DockPanel>
"@
    [void]$ui.PanelDiag.Children.Add([Windows.Markup.XamlReader]::Parse($x))
    $script:Penalty += switch ($Color) { '#F87171' { 22 } '#F5A524' { 8 } default { 0 } }
}

function Set-Score {
    $score = [math]::Max(5, 100 - $script:Penalty)
    $label, $color = if ($score -ge 85) { 'Ótimo', '#4ADE80' } elseif ($score -ge 65) { 'Bom', '#A3E635' }
                     elseif ($score -ge 45) { 'Regular', '#F5A524' } else { 'Precisa de atenção', '#F87171' }
    $ui.ScoreLabel.Text = $label
    $ui.ScoreLabel.Foreground = $color
    $ui.ScoreRing.Stroke = $color
    # a nota sobe animada a partir de onde o anel está (o temporizador do anel desenha)
    $script:RingTarget = [double]$score; $script:RingMode = 'score'
    $ringTimer.Start()
}

# Lê tudo o que o Painel mostra, sem tocar na tela: roda em segundo plano (Start-InfoLoad) para a janela não travar
function Get-PcData {
    $d = @{}
    $d.Os  = Get-CimInstance Win32_OperatingSystem
    $d.Cs  = Get-CimInstance Win32_ComputerSystem
    $d.Cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $d.Cv  = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    # InfoStep: etapa atual, mostrada na lista de carregamento do Painel
    $sync.InfoStep = 1
    $d.Disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'"
    try {
        $dn = (Get-Partition -DriveLetter $env:SystemDrive.TrimEnd(':') -ErrorAction Stop).DiskNumber
        $d.AllPd = @(Get-PhysicalDisk -ErrorAction Stop)
        $d.Pd  = $d.AllPd | Where-Object { $_.DeviceId -eq "$dn" } | Select-Object -First 1
        $d.Rel = $d.Pd | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue
    } catch {}
    $sync.InfoStep = 2
    $d.Gpus = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch 'Remote|Virtual|Parsec|Mirage|DisplayLink|Meta ' })
    $d.Res  = @(Get-CimInstance CIM_VideoControllerResolution -ErrorAction SilentlyContinue)
    $sync.InfoStep = 3
    $d.Mp   = try { Get-MpComputerStatus -ErrorAction Stop } catch { $null }
    $d.RebootPending = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or
                       (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')
    $sync.InfoStep = 4
    $d.Bat = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($Global:IsLaptop) {
        try {
            $d.BatFull   = (Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity -ErrorAction Stop | Select-Object -First 1).FullChargedCapacity
            $d.BatDesign = (Get-CimInstance -Namespace root\wmi -ClassName BatteryStaticData -ErrorAction Stop | Select-Object -First 1).DesignedCapacity
        } catch {}
    }
    $d.Plan = (Get-CimInstance -Namespace root\cimv2\power -ClassName Win32_PowerPlan -Filter 'IsActive=True' -ErrorAction SilentlyContinue | Select-Object -First 1).ElementName
    if (-not $d.Plan) { $d.PlanOut = "$(powercfg /getactivescheme 2>$null)" }
    $d
}

# Leitura em segundo plano: dados do Painel e detecção de uso. O temporizador chama Complete-InfoLoad quando termina.
$infoWorker = {
    param($sync, $LibText, $FnText, $Competitive, $NotGamesRx)
    try {
        $CompetitiveGames = $Competitive; $NotGames = $NotGamesRx
        . ([scriptblock]::Create($LibText))
        . ([scriptblock]::Create($FnText))
        $sync.InfoData = Get-PcData
        $sync.InfoStep = 5
        $sync.UsageData = Get-UsageGuess
        $sync.InfoStep = 6
    } catch {
        $sync.InfoError = $_.Exception.Message
    } finally {
        $sync.InfoDone = $true
    }
}

# ---------------------------------------------------------------- carregamento animado
# Enquanto lê: o anel da nota vira uma barra de progresso e o Diagnóstico mostra cada etapa sendo conferida
$InfoSteps = 'Sistema e processador', 'Disco e saúde do SSD', 'Placa de vídeo e monitor', 'Antivírus e atualizações',
             'Energia e bateria', 'Jogos e programas instalados'

# anel de 0 a 100 (circunferência em unidades de espessura do traço: pi * (132 - 11) / 11)
function Set-Ring([double]$Pct) {
    $ui.ScoreRing.StrokeDashArray = New-Object Windows.Media.DoubleCollection (,[double[]]@((([math]::PI * 121 / 11) * $Pct / 100), 1000))
}

function Show-LoadSteps {
    $ui.PanelDiag.Children.Clear()
    $script:LoadRows = @()
    foreach ($name in $InfoSteps) {
        $x = @"
<DockPanel xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Margin="0,0,0,7" Opacity="0.45">
  <TextBlock Text="&#xE91F;" FontFamily="Segoe MDL2 Assets" FontSize="13" Width="16" Foreground="#5B6275" Margin="0,2,12,0" RenderTransformOrigin="0.5,0.5">
    <TextBlock.RenderTransform><RotateTransform/></TextBlock.RenderTransform>
  </TextBlock>
  <TextBlock DockPanel.Dock="Right" Text="" FontSize="12" Foreground="#8A91A3" Margin="12,1,0,0"/>
  <TextBlock Text="$(Esc $name)" Foreground="#D5D9E3" FontSize="13"/>
</DockPanel>
"@
        $row = [Windows.Markup.XamlReader]::Parse($x)
        [void]$ui.PanelDiag.Children.Add($row)
        $script:LoadRows += $row
    }
    $script:LoadStepShown = -1
}

# Marca as etapas já feitas, a atual (ícone girando) e as que faltam
function Update-LoadSteps([int]$Step) {
    for ($i = 0; $i -lt $script:LoadRows.Count; $i++) {
        $row = $script:LoadRows[$i]; $icon = $row.Children[0]; $tag = $row.Children[1]
        if ($i -lt $Step -and $tag.Text -ne 'ok') {
            $icon.BeginAnimation([Windows.Controls.TextBlock]::OpacityProperty, $null)
            $icon.RenderTransform.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $null)
            $icon.RenderTransform.Angle = 0
            $icon.Text = [string][char]0xE73E; $icon.Foreground = '#4ADE80'
            $tag.Text = 'ok'; $tag.Foreground = '#4ADE80'
            $row.Opacity = 1
        } elseif ($i -eq $Step -and $tag.Text -ne 'lendo...') {
            $icon.Text = [string][char]0xE72C; $icon.Foreground = '#A99BFF'
            $spin = New-Object Windows.Media.Animation.DoubleAnimation 0, 360, ([TimeSpan]::FromSeconds(1.1))
            $spin.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
            $icon.RenderTransform.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $spin)
            $tag.Text = 'lendo...'; $tag.Foreground = '#A99BFF'
            $row.Opacity = 1
        }
    }
}

# Um só temporizador rápido anima o anel: no carregamento ele avança com as etapas (e um pouco dentro de cada uma,
# para nunca parecer travado); depois sobe suave até a nota final
$script:RingShown = 0.0
# prioridade Normal: na padrão (Background) ele fica sem vez enquanto a tela monta os cartões e a nota para no meio
$ringTimer = New-Object Windows.Threading.DispatcherTimer ([Windows.Threading.DispatcherPriority]::Normal)
$ringTimer.Interval = [TimeSpan]::FromMilliseconds(30)
$ringTimer.Add_Tick({
    if ($script:RingMode -eq 'load') {
        $step = [int]$sync.InfoStep
        if ($step -ne $script:LoadStepShown) {
            $script:LoadStepShown = $step; $script:StepT0 = Get-Date
            Update-LoadSteps $step
            if ($step -lt $InfoSteps.Count) { $ui.ScoreLabel.Text = 'Analisando'; if (-not $sync.Running) { $ui.StatusText.Text = "Lendo: $($InfoSteps[$step])..." } }
        }
        $t = ((Get-Date) - $script:StepT0).TotalSeconds
        $target = 100.0 * ([math]::Min($step, $InfoSteps.Count) + 0.85 * (1 - [math]::Exp(-$t / 1.2))) / $InfoSteps.Count
        $script:RingShown += ([math]::Min(100.0, $target) - $script:RingShown) * 0.15
        $ui.ScoreText.Text = '{0:N0}%' -f $script:RingShown
        $ui.ScoreText.FontSize = 30
        if (-not $sync.Running) { $ui.Progress.Value = $script:RingShown }
    } else {
        $script:RingShown += ($script:RingTarget - $script:RingShown) * 0.12
        if ([math]::Abs($script:RingTarget - $script:RingShown) -lt 0.4) { $script:RingShown = [double]$script:RingTarget; $ringTimer.Stop() }
        $ui.ScoreText.Text = '{0:N0}' -f $script:RingShown
    }
    Set-Ring $script:RingShown
})

function Start-InfoLoad {
    if ($sync.InfoBusy) { return }
    $sync.InfoBusy = $true; $sync.InfoDone = $false; $sync.InfoError = $null; $sync.InfoStep = 0
    if (-not $script:InfoLoadedOnce) {
        $ui.TxtHost.Text = 'Conferindo o computador, leva só alguns segundos...'
        # modos ficam esperando a detecção de uso: assim ninguém aplica um modo antes de saber para que o PC serve
        $ui.PanelModes.Opacity = 0.45; $ui.PanelModes.IsHitTestVisible = $false; $ui.BtnUsage.IsEnabled = $false
    }
    Show-LoadSteps
    $ui.ScoreLabel.Foreground = '#A99BFF'; $ui.ScoreRing.Stroke = '#7C5CFF'
    $script:RingShown = 0.0; $script:RingMode = 'load'
    $ringTimer.Start()
    $fns = 'Get-PcData', 'Get-InstalledNames', 'ConvertFrom-Rot13', 'Get-FriendlyApp', 'Get-InstalledGames', 'Get-AppUsage', 'Get-UsageGuess' |
           ForEach-Object { (Get-Item "function:$_").ScriptBlock.Ast.Extent.Text }
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($infoWorker.ToString()).AddArgument($sync).AddArgument($TaskLibrary.ToString()).AddArgument($fns -join "`r`n").AddArgument($CompetitiveGames).AddArgument($NotGames)
    $script:infoJob = @{ PS = $ps; H = $ps.BeginInvoke() }
}

function Complete-InfoLoad {
    $sync.InfoBusy = $false
    try { [void]$script:infoJob.PS.EndInvoke($script:infoJob.H); $script:infoJob.PS.Runspace.Dispose(); $script:infoJob.PS.Dispose() } catch {}
    if (-not $sync.Running) { $ui.Progress.Value = 0 }
    $ui.ScoreText.FontSize = 40
    $script:RingShown = 0.0
    Update-Info $sync.InfoData
    if (-not $script:InfoLoadedOnce) {
        $script:InfoLoadedOnce = $true
        $ui.PanelModes.Opacity = 1; $ui.PanelModes.IsHitTestVisible = $true; $ui.BtnUsage.IsEnabled = $true
        # primeira vez: com os dados de uso prontos, indica o modo (e pergunta, se ainda não perguntou)
        Initialize-Usage -Guess $sync.UsageData
        $ui.StatusText.Text = 'Pronto. Escolha um modo no Painel.'
    } elseif (-not $sync.Running) { $ui.StatusText.Text = 'Informações atualizadas.' }
}

# Desenha o Painel com os dados já lidos (rápido: nada de consulta ao Windows aqui)
function Update-Info($D) {
    if (-not $D) {
        $ui.PanelDiag.Children.Clear()
        Add-Diag "Não foi possível ler as informações do computador. $($sync.InfoError)" '#F5A524'
        Set-Score
        return
    }
    $ui.PanelDiag.Children.Clear()
    $script:Penalty = 0
    $red = '#F87171'; $yellow = '#F5A524'; $green = '#4ADE80'; $blue = '#60A5FA'
    $issues = 0
    try {
        $os = $D.Os; $cs = $D.Cs; $cpu = $D.Cpu; $cv = $D.Cv

        $who = if ($Global:UserHive) { "aplicado por $($Global:RunAs) no usuário $($Global:TargetUser)" } else { "executando como $($Global:RunAs)" }
        $ui.TxtHost.Text = "$($cs.Manufacturer) $($cs.Model)  •  $env:COMPUTERNAME  •  $who"

        $ui.InfoOS.Text = ($os.Caption -replace '^Microsoft\s+', '')
        $ui.InfoOSSub.Text = "Versão $($cv.DisplayVersion)  •  build $($os.BuildNumber).$($cv.UBR)"

        $ui.InfoCPU.Text = ($cpu.Name -replace '\(R\)|\(TM\)|CPU|Processor', '' -replace '\s+', ' ').Trim()
        $ui.InfoCPUSub.Text = "$($cpu.NumberOfCores) núcleos / $($cpu.NumberOfLogicalProcessors) threads  •  uso atual $($cpu.LoadPercentage)%"

        $ramTotal = $os.TotalVisibleMemorySize * 1KB
        $ramFree  = $os.FreePhysicalMemory * 1KB
        $ramPct   = [int](100 * ($ramTotal - $ramFree) / $ramTotal)
        $ramGB    = [math]::Round($ramTotal / 1GB)
        $ui.InfoRAM.Text = "$ramGB GB"
        $ui.InfoRAMSub.Text = "$ramPct% em uso  •  $(Format-Size $ramFree) livres"
        $ui.BarRAM.Value = $ramPct

        $disk = $D.Disk
        $freePct = [int](100 * $disk.FreeSpace / $disk.Size)
        $ui.InfoDisk.Text = "$(Format-Size $disk.FreeSpace) livres"
        $ui.InfoDiskSub.Text = "de $(Format-Size $disk.Size)  •  $freePct% livre"
        $ui.BarDisk.Value = 100 - $freePct

        $media = 'Não identificado'; $model = ''; $wear = $null; $sick = @()
        try {
            $allPd = @($D.AllPd); $pd = $D.Pd
            if (-not $pd) { throw 'sem disco' }
            $model = $pd.FriendlyName
            $media = switch ("$($pd.MediaType)") { 'SSD' { if ("$($pd.BusType)" -eq 'NVMe') { 'SSD NVMe' } else { 'SSD' } } 'HDD' { 'HD mecânico' } default { 'Não identificado' } }
            $sick = @($allPd | Where-Object { $_.HealthStatus -and "$($_.HealthStatus)" -ne 'Healthy' })
            $rel = $D.Rel
            $parts = @($model)
            if ("$($pd.HealthStatus)" -eq 'Healthy') { $parts += 'saúde boa' }
            if ($null -ne $rel.Wear -and $media -like 'SSD*') { $wear = [int]$rel.Wear; $parts += "desgaste $wear%" }
            if ($rel.Temperature) { $parts += "$($rel.Temperature) °C" }
            $model = $parts -join '  •  '
        } catch {}
        $ui.InfoMedia.Text = $media
        $ui.InfoMediaSub.Text = $model

        $up = (Get-Date) - $os.LastBootUpTime
        $ui.InfoUptime.Text = '{0}d {1}h {2}min' -f $up.Days, $up.Hours, $up.Minutes
        $ui.InfoUptimeSub.Text = "desde $($os.LastBootUpTime.ToString('dd/MM/yyyy HH:mm'))"

        # vídeo: prefere a placa dedicada quando há mais de uma
        $gpus = @($D.Gpus)
        $gpu = $gpus | Sort-Object { if ($_.Name -match 'NVIDIA|Radeon|Arc') { 0 } else { 1 } } | Select-Object -First 1
        $script:DriverUrl = $null
        $drvAge = 0
        if ($gpu) {
            $ui.InfoGPU.Text = ($gpu.Name -replace '\(R\)|\(TM\)', '').Trim()
            $ui.InfoGPUSub.Text = if ($gpus.Count -gt 1) { 'Também: ' + (($gpus | Where-Object Name -ne $gpu.Name | ForEach-Object Name) -join ', ') } else { $gpu.VideoProcessor }
            $script:DriverUrl = Get-LinkDoDriver $gpu.Name
            $ui.InfoDrv.Text = "$($gpu.DriverVersion)"
            if ($gpu.DriverDate) {
                $drvAge = [int]((Get-Date) - $gpu.DriverDate).TotalDays
                $ui.InfoDrvSub.Text = "de $($gpu.DriverDate.ToString('dd/MM/yyyy'))  •  há $([math]::Round($drvAge / 30)) meses"
            }
        } else {
            $ui.InfoGPU.Text = 'Não identificada'
        }
        $ui.BtnDriver.Visibility = if ($script:DriverUrl) { 'Visible' } else { 'Collapsed' }

        # [largura, altura, Hz atual, Hz máximo na resolução atual], lido dos modos que o driver de vídeo oferece
        $mon = $null
        $active = $gpus | Where-Object CurrentRefreshRate | Select-Object -First 1
        if ($active) {
            $w = $active.CurrentHorizontalResolution; $h = $active.CurrentVerticalResolution
            $maxHz = ($D.Res |
                      Where-Object { $_.HorizontalResolution -eq $w -and $_.VerticalResolution -eq $h } |
                      Measure-Object RefreshRate -Maximum).Maximum
            $maxHz = [math]::Max([int]$maxHz, [int]$active.CurrentRefreshRate)
            $mon = @($w, $h, [int]$active.CurrentRefreshRate, $maxHz)
        }
        $script:MonitorHz = if ($mon) { $mon[2] } else { $null }
        if ($mon) {
            $ui.InfoMon.Text = "$($mon[2]) Hz"
            $ui.InfoMonSub.Text = "$($mon[0]) x $($mon[1])  •  máximo nesta resolução: $($mon[3]) Hz"
        }

        # diagnóstico
        foreach ($d in $sick) { Add-Diag "O disco '$($d.FriendlyName)' está avisando que vai falhar ($($d.HealthStatus)). Faça backup dos arquivos e troque o disco o quanto antes." $red; $issues++ }
        if ($wear -ge 80) { Add-Diag "O SSD já gastou $wear% da vida útil. Planeje a troca." $yellow; $issues++ }
        if ([int]$os.BuildNumber -lt 22000) { Add-Diag 'Windows 10: o suporte gratuito acabou em outubro de 2025. Sem o programa ESU, o PC não recebe mais correções de segurança. Se o hardware for compatível, migre para o Windows 11.' $yellow; $issues++ }
        try {
            $mp = $D.Mp
            if (-not $mp) { throw 'sem antivírus' }
            if (-not $mp.AMRunningMode -or $mp.AMRunningMode -eq 'Normal') {
                if (-not $mp.RealTimeProtectionEnabled) { Add-Diag 'A proteção em tempo real do Microsoft Defender está DESLIGADA. Ligue em Segurança do Windows > Proteção contra vírus e ameaças.' $red; $issues++ }
                elseif ($mp.AntivirusSignatureAge -gt 7) { Add-Diag "O antivírus está com as definições de $($mp.AntivirusSignatureAge) dias atrás. Rode o Windows Update." $yellow; $issues++ }
            }
        } catch {}
        if ($D.RebootPending) {
            Add-Diag 'Há atualizações do Windows esperando o PC reiniciar para terminar de instalar.' $yellow; $issues++
        }
        if ($Global:IsLaptop) {
            try {
                $full = $D.BatFull; $design = $D.BatDesign
                if ($full -and $design) {
                    $bh = [math]::Min(100, [int](100 * $full / $design))
                    if ($bh -lt 60) { Add-Diag "A bateria segura só $bh% da carga original. Está na hora de trocar." $yellow; $issues++ }
                    else { Add-Diag "Bateria com $bh% da capacidade original." $blue }
                }
            } catch {}
        }
        if ($gpu -and $gpu.Name -match 'Microsoft Basic|Básico') { Add-Diag 'A placa de vídeo está sem driver (usando o driver básico da Microsoft). Instale o driver: muda tudo em jogos e até no uso normal.' $red; $issues++ }
        elseif ($drvAge -gt 365 -and $gpu.Name -match 'NVIDIA|Radeon|Arc') { Add-Diag "Driver de vídeo com mais de $([math]::Floor($drvAge / 365)) ano(s). Para jogos, atualizar o driver é o que mais dá FPS. Use o botão 'Baixar driver de vídeo'." $yellow; $issues++ }
        if ($mon -and $mon[3] -gt $mon[2]) { Add-Diag "O monitor está em $($mon[2]) Hz, mas aceita até $($mon[3]) Hz. Mude em Configurações > Sistema > Vídeo > Vídeo avançado: fica muito mais fluido em jogos." $yellow; $issues++ }
        if ($media -eq 'HD mecânico') { Add-Diag 'O Windows está num HD mecânico. Trocar por um SSD é, de longe, o upgrade que mais deixa um PC antigo rápido (custa pouco).' $red; $issues++ }
        if ($ramGB -lt 4)     { Add-Diag "Só $ramGB GB de RAM. Windows 10/11 com navegador e Office precisa de pelo menos 8 GB." $red; $issues++ }
        elseif ($ramGB -lt 8) { Add-Diag "$ramGB GB de RAM é o limite. Se der, coloque mais um pente para chegar em 8 GB." $yellow; $issues++ }
        if ($freePct -lt 10)     { Add-Diag "Só $freePct% livre no $env:SystemDrive. Com pouco espaço o Windows fica lento e as atualizações falham." $red; $issues++ }
        elseif ($freePct -lt 20) { Add-Diag "$freePct% livre no $env:SystemDrive. Rode a Limpeza para ganhar espaço." $yellow; $issues++ }
        if ($up.TotalDays -ge 7) { Add-Diag "PC ligado há $($up.Days) dias sem reiniciar. Reiniciar de vez em quando libera memória e conclui atualizações." $yellow; $issues++ }
        $hw = @($media, "$ramGB GB de RAM", $(if ($gpu) { ($gpu.Name -replace '\(R\)|\(TM\)|NVIDIA |AMD |GeForce ', '').Trim() })) | Where-Object { $_ -and $_ -ne 'Não identificado' }
        $powerWarn = Update-PcBanner ($hw -join '  ·  ') $D
        if ($powerWarn) { Add-Diag $powerWarn $yellow; $issues++ }

        $enabledStartup = @($script:StartupBoxes | Where-Object { $_.IsChecked }).Count
        if ($enabledStartup -gt 8) { Add-Diag "$enabledStartup programas abrem junto com o Windows. Veja Programas > Inicialização." $yellow; $issues++ }

        # senha de admin do técnico com outra pessoa logada: os ajustes de usuário vão para quem está na tela
        if ($Global:UserHive) {
            Add-Diag "Rodando com a conta de admin '$($Global:RunAs)'. Os ajustes de usuário (visual, mouse, Iniciar, extensões...) vão para quem está logado: '$($Global:TargetUser)'. Os programas são instalados para todos os usuários." $blue
        } elseif ($Global:UsuarioDesconhecido) {
            Add-Diag $Global:SemUsuario $yellow
        } elseif (-not $Global:SessionUser) {
            Add-Diag "Ninguém está logado na tela (acesso remoto?): os ajustes de usuário vão para a conta '$($Global:RunAs)'." $yellow
        }
        if ($Global:IsDomain) {
            $dom = $cs.Domain
            Add-Diag "PC no domínio '$dom'. As políticas da empresa (GPO) mandam no que configuram: se alguma delas mexer na mesma coisa, a da empresa vale. Por isso os ajustes de navegador e de atualizações entre PCs ficam fora dos modos aqui." $blue
        }
        if ($issues -eq 0) { Add-Diag 'Nada crítico encontrado. Use o modo Recomendado de vez em quando para manter tudo em dia.' $green }
    } catch {
        Add-Diag "Não foi possível ler todas as informações: $($_.Exception.Message)" $yellow
    }
    Set-Score
}

# ---------------------------------------------------------------- relatório
function Export-Report {
    $h   = { param($s) [Net.WebUtility]::HtmlEncode([string]$s) }
    $css = { param($brush) '#{0:X2}{1:X2}{2:X2}' -f $brush.Color.R, $brush.Color.G, $brush.Color.B }
    $cards = foreach ($n in 'OS','CPU','RAM','Disk','Media','Uptime','GPU','Drv','Mon') {
        $title = $ui["Info$n"].Parent.Children[0].Children[1].Text
        "<div class='c'><div class='t'>$(& $h $title)</div><div class='v'>$(& $h $ui["Info$n"].Text)</div><div class='s'>$(& $h $ui["Info$($n)Sub"].Text)</div></div>"
    }
    $diag = foreach ($d in $ui.PanelDiag.Children) {
        "<li><span style='background:$(& $css $d.Children[0].Fill)'></span>$(& $h $d.Children[1].Text)</li>"
    }
    $html = @"
<!doctype html><html lang="pt-br"><head><meta charset="utf-8"><title>TurboPC - $env:COMPUTERNAME</title>
<style>
body{font-family:Segoe UI,Arial,sans-serif;background:#f5f6fa;color:#1d2130;margin:0;padding:32px}
.w{max-width:1000px;margin:auto} h1{margin:0} .sub{color:#667;margin:4px 0 24px}
.score{display:inline-block;background:$(& $css $ui.ScoreLabel.Foreground);color:#000;border-radius:12px;padding:10px 18px;font-size:22px;font-weight:700;margin-bottom:20px}
.g{display:grid;grid-template-columns:repeat(3,1fr);gap:12px}
.c{background:#fff;border:1px solid #e3e5ec;border-radius:12px;padding:14px 16px}
.t{font-size:11px;font-weight:600;color:#778;letter-spacing:.5px}.v{font-size:18px;font-weight:600;margin:6px 0 2px}.s{font-size:12px;color:#667}
ul{list-style:none;padding:0} li{background:#fff;border:1px solid #e3e5ec;border-radius:10px;padding:10px 14px;margin-bottom:8px;display:flex;gap:12px;align-items:flex-start}
li span{width:10px;height:10px;border-radius:50%;flex:none;margin-top:5px}
pre{background:#0e1117;color:#c9d1e0;padding:16px;border-radius:12px;white-space:pre-wrap;font-size:12px}
@media print{body{background:#fff;padding:0}pre{background:#fff;color:#000;border:1px solid #ccc}}
</style></head><body><div class="w">
<h1>Relatório TurboPC</h1>
<div class="sub">$(& $h $ui.TxtHost.Text)<br>Gerado em $(Get-Date -Format 'dd/MM/yyyy HH:mm') pelo TurboPC $AppVersion, criado por William Silva Esquilino</div>
<div class="score">Saúde do PC: $($ui.ScoreText.Text) / 100 - $(& $h $ui.ScoreLabel.Text)</div>
<div class="g">$($cards -join '')</div>
<h2>Diagnóstico</h2><ul>$($diag -join '')</ul>
<h2>O que foi feito nesta sessão</h2><pre>$(& $h $(if ($ui.LogBox.Text) { $ui.LogBox.Text } else { 'Nenhuma otimização executada ainda.' }))</pre>
</div></body></html>
"@
    $name = 'Relatorio_TurboPC_{0}_{1}.html' -f $env:COMPUTERNAME, (Get-Date -Format 'yyyy-MM-dd_HH-mm')
    # uma cópia fica sempre no PC, num lugar fixo para o técnico achar depois
    $keep = Join-Path $env:ProgramData 'TurboPC\relatorios'
    New-Item -ItemType Directory -Path $keep -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $keep $name), $html, (New-Object Text.UTF8Encoding $true))
    $file = Join-Path (Get-UserDesktop) $name
    try { [IO.File]::WriteAllText($file, $html, (New-Object Text.UTF8Encoding $true)) } catch { $file = Join-Path $keep $name }
    Write-TLog "Relatório salvo em $file (cópia em $keep)" 'OK'
    Start-Process $file
}
# ---------------------------------------------------------------- monitor em tempo real
# Thread separada que lê os contadores de desempenho do Windows uma vez por segundo enquanto a aba Monitor está aberta.
$monitorWorker = {
    param($sync)
    function New-PC([string]$Cat, [string]$Ctr, [string]$Inst = '') {
        try { $c = New-Object Diagnostics.PerformanceCounter $Cat, $Ctr, $Inst, $true; [void]$c.NextValue(); $c } catch { $null }
    }
    function Get-Val($c) { if ($c) { try { return [double]$c.NextValue() } catch {} }; 0.0 }

    $cpu = New-PC 'Processor Information' '% Processor Utility' '_Total'
    if (-not $cpu) { $cpu = New-PC 'Processor' '% Processor Time' '_Total' }
    $idle   = New-PC 'PhysicalDisk' '% Idle Time' '_Total'
    $dRead  = New-PC 'PhysicalDisk' 'Disk Read Bytes/sec' '_Total'
    $dWrite = New-PC 'PhysicalDisk' 'Disk Write Bytes/sec' '_Total'
    $avail  = New-PC 'Memory' 'Available Bytes'
    $ramTotal = [double](Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory
    $gpuCat = try { New-Object Diagnostics.PerformanceCounterCategory 'GPU Engine' } catch { $null }
    $gpuPrev = $null
    $nets = @(); $netAt = [datetime]::MinValue
    $cpuPrev = @{}; $procAt = $null
    $cores = [Environment]::ProcessorCount
    $tick = 0

    while (-not $sync.Quit) {
        if (-not $sync.MonActive) { Start-Sleep -Milliseconds 300; continue }
        $t0 = [datetime]::Now
        if (($t0 - $netAt).TotalSeconds -ge 30) {
            $nets = @()
            try {
                foreach ($n in (New-Object Diagnostics.PerformanceCounterCategory 'Network Interface').GetInstanceNames()) {
                    $nets += ,@((New-PC 'Network Interface' 'Bytes Received/sec' $n), (New-PC 'Network Interface' 'Bytes Sent/sec' $n))
                }
            } catch {}
            $netAt = $t0
        }
        $m = @{}
        $m.Cpu   = [math]::Min(100.0, (Get-Val $cpu))
        $m.Disk  = if ($idle) { [math]::Max(0.0, [math]::Min(100.0, 100 - (Get-Val $idle))) } else { 0 }
        $m.DiskR = Get-Val $dRead
        $m.DiskW = Get-Val $dWrite
        $m.RamTotal = $ramTotal
        $m.RamUsed  = $ramTotal - (Get-Val $avail)
        $down = 0.0; $up = 0.0
        foreach ($n in $nets) { $down += Get-Val $n[0]; $up += Get-Val $n[1] }
        $m.Down = $down; $m.Up = $up

        # GPU: soma o uso de cada motor (3D, vídeo, cópia) entre os processos e mostra o motor mais ocupado, como o Gerenciador de Tarefas
        $m.Gpu = -1
        if ($gpuCat) {
            try {
                $all = $gpuCat.ReadCategory()
                $key = @($all.Keys) | Where-Object { $_ -match 'tiliz' } | Select-Object -First 1
                $cur = $all[$key]
                if ($gpuPrev) {
                    $grp = @{}
                    foreach ($s in $cur.Values) {
                        $p = $gpuPrev[$s.InstanceName]
                        if (-not $p) { continue }
                        $grp[($s.InstanceName -replace '^.*?_luid_', '')] += [Diagnostics.CounterSample]::Calculate($p.Sample, $s.Sample)
                    }
                    $m.Gpu = [math]::Min(100.0, [double](($grp.Values | Measure-Object -Maximum).Maximum))
                }
                $gpuPrev = $cur
            } catch { $gpuCat = $null }
        }

        # processos agrupados por nome (Chrome com 30 abas vira uma linha só)
        if ($tick % 2 -eq 0) {
            $now  = [datetime]::Now
            $span = if ($procAt) { ($now - $procAt).TotalMilliseconds } else { 0 }
            $procAt = $now
            $agg = @{}; $seen = @{}; $count = 0
            foreach ($p in [Diagnostics.Process]::GetProcesses()) {
                $count++
                if ($p.Id -le 4) { $p.Dispose(); continue }
                $ms = 0.0
                try { $ms = $p.TotalProcessorTime.TotalMilliseconds } catch {}
                $seen[$p.Id] = $ms
                $d = if ($span -gt 0 -and $cpuPrev.ContainsKey($p.Id)) { [math]::Max(0.0, $ms - $cpuPrev[$p.Id]) } else { 0 }
                $name = $p.ProcessName
                if (-not $agg.ContainsKey($name)) { $agg[$name] = @{ Name = $name; Cpu = 0.0; Ram = [int64]0; Count = 0 } }
                $a = $agg[$name]
                $a.Cpu += $d; $a.Ram += $p.WorkingSet64; $a.Count++
                $p.Dispose()
            }
            $cpuPrev = $seen
            foreach ($a in $agg.Values) { $a.Cpu = if ($span -gt 0) { [math]::Min(100.0, 100 * $a.Cpu / ($span * $cores)) } else { 0 } }
            $sortKey = if ($sync.ProcSort -eq 'ram') { 'Ram' } else { 'Cpu' }
            $sync.Procs = @($agg.Values | Sort-Object { $_[$sortKey] }, { $_.Ram } -Descending | Select-Object -First 14)
            $sync.ProcCount = $count
        }
        $sync.Mon = $m
        $sync.MonSeq++
        $tick++
        $wait = 1000 - ([datetime]::Now - $t0).TotalMilliseconds
        if ($wait -gt 0) { Start-Sleep -Milliseconds ([int]$wait) }
    }
}

$HistLen = 60
$script:Hist = @{}
foreach ($k in 'Cpu','Ram','Gpu','Disk','Down','Up') { $script:Hist[$k] = New-Object 'System.Collections.Generic.List[double]' }
$script:MonSeq = -1
$script:LastProcs = $null
function Format-Rate([double]$b) {
    if ($b -ge 1MB) { '{0:N1} MB/s' -f ($b / 1MB) } elseif ($b -ge 1KB) { '{0:N0} KB/s' -f ($b / 1KB) } else { '{0:N0} B/s' -f $b }
}

function Push-Hist([string]$Key, [double]$Value) {
    $l = $script:Hist[$Key]
    $l.Add($Value)
    if ($l.Count -gt $HistLen) { $l.RemoveAt(0) }
}

# Cor com transparência a partir de "#RRGGBB"
function Get-Color([string]$Hex, [byte]$Alpha = 255) {
    $c = [Windows.Media.ColorConverter]::ConvertFromString($Hex)
    [Windows.Media.Color]::FromArgb($Alpha, $c.R, $c.G, $c.B)
}

# Curva suave (Catmull-Rom convertida em Bézier) passando pelos pontos; com -Area fecha até a base para preencher
function New-SmoothFigure([Windows.Point[]]$P, [double]$Height, [switch]$Area) {
    $fig = New-Object Windows.Media.PathFigure
    $n = $P.Count
    if ($Area) {
        $fig.StartPoint = [Windows.Point]::new($P[0].X, $Height)
        $fig.Segments.Add([Windows.Media.LineSegment]::new($P[0], $false))
    } else {
        $fig.StartPoint = $P[0]
    }
    for ($i = 0; $i -lt $n - 1; $i++) {
        $p0 = $P[[math]::Max(0, $i - 1)]; $p1 = $P[$i]; $p2 = $P[$i + 1]; $p3 = $P[[math]::Min($n - 1, $i + 2)]
        $c1 = [Windows.Point]::new($p1.X + ($p2.X - $p0.X) / 6, [math]::Min($Height, [math]::Max(0.0, $p1.Y + ($p2.Y - $p0.Y) / 6)))
        $c2 = [Windows.Point]::new($p2.X - ($p3.X - $p1.X) / 6, [math]::Min($Height, [math]::Max(0.0, $p2.Y - ($p3.Y - $p1.Y) / 6)))
        $fig.Segments.Add([Windows.Media.BezierSegment]::new($c1, $c2, $p2, $true))
    }
    if ($Area) {
        $fig.Segments.Add([Windows.Media.LineSegment]::new([Windows.Point]::new($P[$n - 1].X, $Height), $false))
        $fig.IsClosed = $true
    }
    $g = New-Object Windows.Media.PathGeometry
    $g.Figures.Add($fig)
    $g
}

# Gráfico de área com curva suave, degradê embaixo e um ponto no valor atual. -Grid desenha linhas-guia.
function Draw-Chart($Canvas, [object[]]$Series, [double]$Max, [switch]$Grid) {
    $w = $Canvas.ActualWidth; $h = $Canvas.ActualHeight
    if ($w -le 0 -or $h -le 0) { return }
    $Canvas.Children.Clear()
    if ($Grid) {
        foreach ($k in 1..3) {
            $ln = New-Object Windows.Shapes.Line
            $ln.X1 = 0; $ln.X2 = $w; $ln.Y1 = [math]::Round($h * $k / 4) + 0.5; $ln.Y2 = $ln.Y1
            $ln.Stroke = '#222736'; $ln.StrokeThickness = 1; $ln.StrokeDashArray = New-Object Windows.Media.DoubleCollection (,[double[]]@(3, 4))
            [void]$Canvas.Children.Add($ln)
        }
    }
    $step = $w / ($HistLen - 1)
    $top = 5.0
    foreach ($s in $Series) {
        $vals = $s.Values; $n = $vals.Count
        if ($n -lt 2) { continue }
        $x0 = $w - ($n - 1) * $step
        $pts = [Windows.Point[]]@(for ($i = 0; $i -lt $n; $i++) {
            [Windows.Point]::new($x0 + $i * $step, $h - 1.5 - [math]::Min(1.0, $vals[$i] / $Max) * ($h - 1.5 - $top))
        })
        $area = New-Object Windows.Shapes.Path
        $area.Data = New-SmoothFigure $pts $h -Area
        $area.Fill = New-Object Windows.Media.LinearGradientBrush ((Get-Color $s.Color 105), (Get-Color $s.Color 0), 90.0)
        [void]$Canvas.Children.Add($area)
        $line = New-Object Windows.Shapes.Path
        $line.Data = New-SmoothFigure $pts $h
        $line.Stroke = New-Object Windows.Media.SolidColorBrush (Get-Color $s.Color)
        $line.StrokeThickness = 2; $line.StrokeLineJoin = 'Round'
        [void]$Canvas.Children.Add($line)
        $last = $pts[$n - 1]
        $dot = New-Object Windows.Shapes.Ellipse
        $dot.Width = 9; $dot.Height = 9; $dot.Fill = $line.Stroke; $dot.Stroke = '#171B24'; $dot.StrokeThickness = 2
        [Windows.Controls.Canvas]::SetLeft($dot, $last.X - 7); [Windows.Controls.Canvas]::SetTop($dot, $last.Y - 4.5)
        [void]$Canvas.Children.Add($dot)
    }
}

# Arco de velocímetro (270°, abrindo embaixo) para os medidores 150x124
function New-GaugeArc([double]$Pct) {
    $cx = 75.0; $cy = 66.0; $r = 54.0
    $sweep = [math]::Max(0.6, 270.0 * [math]::Max(0.0, [math]::Min(100.0, $Pct)) / 100)
    $at = { param($deg) $rad = $deg * [math]::PI / 180; [Windows.Point]::new($cx + $r * [math]::Cos($rad), $cy + $r * [math]::Sin($rad)) }
    $fig = New-Object Windows.Media.PathFigure
    $fig.StartPoint = & $at 135.0
    $fig.Segments.Add([Windows.Media.ArcSegment]::new((& $at (135.0 + $sweep)), [Windows.Size]::new($r, $r), 0.0, ($sweep -gt 180), [Windows.Media.SweepDirection]::Clockwise, $true))
    $g = New-Object Windows.Media.PathGeometry
    $g.Figures.Add($fig)
    $g
}

# Palavra simples para quem não entende porcentagem
function Get-LoadState([double]$Pct) {
    if ($Pct -lt 50) { 'Tranquilo', '#4ADE80' } elseif ($Pct -lt 80) { 'Moderado', '#F5A524' } else { 'Pesado', '#F87171' }
}

function Set-Gauge([string]$Key, [double]$Pct, [string]$Text) {
    $ui["Gauge$($Key)Arc"].Data = New-GaugeArc $Pct
    $state, $color = Get-LoadState $Pct
    $ui["Gauge$($Key)Arc"].Stroke = New-Object Windows.Media.LinearGradientBrush ((Get-Color $color 150), (Get-Color $color), 0.0)
    $ui["Mon$Key"].Text = $Text
    $ui["Mon$($Key)State"].Text = $state
    $ui["Mon$($Key)State"].Foreground = $color
}

foreach ($g in $GaugeDefs) { $ui["Gauge$($g.Key)Track"].Data = New-GaugeArc 100 }

function Update-ProcList {
    $script:LastProcs = $sync.Procs
    $selName = if ($ui.ProcList.SelectedItem) { $ui.ProcList.SelectedItem.Tag } else { $null }
    $ui.ProcList.Items.Clear()
    foreach ($p in $script:LastProcs) {
        $g = New-Object Windows.Controls.Grid
        foreach ($wd in 0, 90, 110, 80) {
            $cd = New-Object Windows.Controls.ColumnDefinition
            $cd.Width = if ($wd) { New-Object Windows.GridLength $wd } else { New-Object Windows.GridLength 1, 'Star' }
            $g.ColumnDefinitions.Add($cd)
        }
        $cpuColor = if ($p.Cpu -ge 50) { '#F87171' } elseif ($p.Cpu -ge 15) { '#F5A524' } else { '#D5D9E3' }
        $cells = @(
            @($p.Name, '#F1F3F8', 'Left'),
            @(('{0:N1}%' -f $p.Cpu), $cpuColor, 'Right'),
            @((Format-Size $p.Ram), '#D5D9E3', 'Right'),
            @("$($p.Count)", '#8A91A3', 'Right')
        )
        for ($i = 0; $i -lt 4; $i++) {
            $tb = New-Object Windows.Controls.TextBlock
            $tb.Text = $cells[$i][0]; $tb.Foreground = $cells[$i][1]; $tb.HorizontalAlignment = $cells[$i][2]
            $tb.FontSize = 13; $tb.TextTrimming = 'CharacterEllipsis'
            [Windows.Controls.Grid]::SetColumn($tb, $i)
            [void]$g.Children.Add($tb)
        }
        $item = New-Object Windows.Controls.ListBoxItem
        $item.Content = $g; $item.Tag = $p.Name
        [void]$ui.ProcList.Items.Add($item)
        if ($p.Name -eq $selName) { $item.IsSelected = $true }
    }
}

function Update-Monitor {
    $m = $sync.Mon
    if (-not $m) { return }
    $ramPct = 100 * $m.RamUsed / $m.RamTotal
    Push-Hist Cpu $m.Cpu; Push-Hist Ram $ramPct; Push-Hist Disk $m.Disk
    Push-Hist Gpu ([math]::Max(0, $m.Gpu)); Push-Hist Down $m.Down; Push-Hist Up $m.Up

    Set-Gauge Cpu $m.Cpu ('{0:N0}%' -f $m.Cpu)
    $ui.MonCpuSub.Text = "$($sync.ProcCount) processos abertos"
    Set-Gauge Ram $ramPct ('{0:N0}%' -f $ramPct)
    $ui.MonRamSub.Text = "$(Format-Size $m.RamUsed) de $(Format-Size $m.RamTotal)"
    if ($m.Gpu -ge 0) {
        Set-Gauge Gpu $m.Gpu ('{0:N0}%' -f $m.Gpu)
    } else {
        Set-Gauge Gpu 0 'n/d'; $ui.MonGpuState.Text = 'sem leitura'; $ui.MonGpuState.Foreground = '#8A91A3'
    }
    $ui.MonGpuSub.Text = $ui.InfoGPU.Text
    Set-Gauge Disk $m.Disk ('{0:N0}%' -f $m.Disk)
    $ui.MonDiskSub.Text = "Lê $(Format-Rate $m.DiskR)  ·  grava $(Format-Rate $m.DiskW)"

    $ui.MonNet.Text = Format-Rate $m.Down
    $ui.MonNetSub.Text = Format-Rate $m.Up
    $peakDown = [double]($script:Hist.Down | Measure-Object -Maximum).Maximum
    $peakUp   = [double]($script:Hist.Up | Measure-Object -Maximum).Maximum
    $ui.MonNetPeak.Text = "Pico no último minuto: $(Format-Rate $peakDown) recebendo  ·  $(Format-Rate $peakUp) enviando"
    $netMax = [math]::Max([double]128KB, [math]::Max($peakDown, $peakUp)) * 1.15

    foreach ($g in $GaugeDefs) { Draw-Chart $ui["Chart$($g.Key)"] @(@{ Values = $script:Hist[$g.Key]; Color = $g.Color }) 100 }
    Draw-Chart $ui.ChartNet @(@{ Values = $script:Hist.Down; Color = '#4ADE80' }, @{ Values = $script:Hist.Up; Color = '#60A5FA' }) $netMax -Grid

    if ($sync.Procs -and -not [object]::ReferenceEquals($sync.Procs, $script:LastProcs)) { Update-ProcList }
}

function Update-Drives {
    $ui.PanelDrives.Children.Clear()
    foreach ($d in Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue) {
        if (-not $d.Size) { continue }
        $pct = [int](100 * ($d.Size - $d.FreeSpace) / $d.Size)
        $color = if ($pct -ge 90) { '#F87171' } elseif ($pct -ge 80) { '#F5A524' } else { '#7C5CFF' }
        if ($d.DeviceID -eq $env:SystemDrive) {
            # anel grande: unidade do Windows. Circunferência em unidades de espessura do traço: pi * (118 - 12) / 12
            $ui.DiskRing.StrokeDashArray = New-Object Windows.Media.DoubleCollection (,[double[]]@((([math]::PI * 106 / 12) * $pct / 100), 1000))
            $ui.DiskRing.Stroke = $color
            $ui.DiskPct.Text = "$pct%"
        }
        $label = if ($d.VolumeName) { "$($d.DeviceID) $($d.VolumeName)" } else { $d.DeviceID }
        $x = @"
<StackPanel xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Margin="0,0,0,10">
  <DockPanel>
    <TextBlock DockPanel.Dock="Right" Text="$(Esc "$(Format-Size $d.FreeSpace) livres")" Foreground="#8A91A3" FontSize="12"/>
    <TextBlock Text="$(Esc $label)" Foreground="#F1F3F8" FontSize="13" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
  </DockPanel>
  <ProgressBar Height="6" Margin="0,6,0,0" Maximum="100" Value="$pct" Foreground="$color" Background="#262B37" BorderThickness="0"/>
</StackPanel>
"@
        [void]$ui.PanelDrives.Children.Add([Windows.Markup.XamlReader]::Parse($x))
    }
}

# ---------------------------------------------------------------- espaço em disco: análise (thread separada)
# Mede pastas com o robocopy em modo lista (/L): não copia nada e é bem mais rápido que o PowerShell em pastas grandes.
$diskWorker = {
    param($sync, $Drive, $Folder)

    # Roda um programa sem janela e devolve a saída inteira
    function Invoke-Hidden([string]$Exe, [string]$Arguments) {
        $psi = New-Object Diagnostics.ProcessStartInfo $Exe, $Arguments
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true
        # o robocopy escreve na página de código OEM do sistema (850 no Brasil): sem isso os acentos dos caminhos quebram
        $psi.StandardOutputEncoding = $oem
        $p = [Diagnostics.Process]::Start($psi)
        [pscustomobject]@{ Proc = $p; Out = $p.StandardOutput.ReadToEndAsync() }
    }

    # Total de bytes no resumo do robocopy: a 3ª linha com 6 números (Pastas, Arquivos, Bytes), primeira coluna
    function Get-RoboBytes([string]$Text) {
        $rows = [regex]::Matches($Text, '(?m)^\s*[^:\r\n]+:\s*(\d+)\s+\d+\s+\d+\s+\d+\s+\d+\s+\d+\s*$')
        if ($rows.Count -ge 3) { [int64]$rows[2].Groups[1].Value } else { [int64]0 }
    }

    # Mede várias pastas, 6 de cada vez
    # OneDrive: arquivos "só online" aparecem com o tamanho cheio, mas não ocupam o disco.
    # As pastas do OneDrive são medidas pelos atributos (só o que está mesmo no PC) e ficam fora do robocopy.
    $OnlineOnly = 0x441000   # RECALL_ON_DATA_ACCESS | RECALL_ON_OPEN | OFFLINE
    $cloudRoots = @(Get-CimInstance Win32_UserProfile -ErrorAction SilentlyContinue | Where-Object { -not $_.Special -and $_.LocalPath } |
                    ForEach-Object { Get-ChildItem -LiteralPath $_.LocalPath -Directory -Force -Filter 'OneDrive*' -ErrorAction SilentlyContinue } | ForEach-Object FullName)
    $cloudCache = @{}
    function Get-CloudRoot([string]$Path) { $cloudRoots | Where-Object { $Path -eq $_ -or $Path.StartsWith("$_\", 'OrdinalIgnoreCase') } | Select-Object -First 1 }
    function Measure-CloudLocal([string]$Path) {
        if ($cloudCache.ContainsKey($Path)) { return $cloudCache[$Path] }
        $s = [int64]0
        Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue | ForEach-Object { if (-not ([int64]$_.Attributes -band $OnlineOnly)) { $s += $_.Length } }
        $cloudCache[$Path] = $s
        $s
    }

    function Measure-Paths([string[]]$Paths) {
        $res = @{}
        $queue = New-Object Collections.Queue
        foreach ($p in ($Paths | Where-Object { $_ } | Select-Object -Unique)) {
            if (-not (Test-Path -LiteralPath $p -PathType Container)) { continue }
            if (Get-CloudRoot $p) { $res[$p] = Measure-CloudLocal $p } else { $queue.Enqueue($p) }
        }
        $total = $queue.Count; $done = 0
        $running = New-Object Collections.ArrayList
        while ($queue.Count -or $running.Count) {
            while ($queue.Count -and $running.Count -lt 6) {
                $p = $queue.Dequeue()
                $inside = @($cloudRoots | Where-Object { $_.StartsWith("$($p.TrimEnd('\'))\", 'OrdinalIgnoreCase') })
                $xd = if ($inside) { ' /XD ' + (($inside | ForEach-Object { "`"$_`"" }) -join ' ') } else { '' }
                $job = Invoke-Hidden "$env:windir\System32\robocopy.exe" "`"$($p.TrimEnd('\'))`" NUL /L /S /NJH /NFL /NDL /NC /BYTES /XJ /R:0 /W:0 /NP$xd"
                [void]$running.Add([pscustomobject]@{ P = $p; Job = $job; Inside = $inside })
            }
            foreach ($r in @($running)) {
                if ($r.Job.Proc.HasExited -and $r.Job.Out.IsCompleted) {
                    $res[$r.P] = (Get-RoboBytes $r.Job.Out.Result) + [int64](@($r.Inside | ForEach-Object { Measure-CloudLocal $_ }) | Measure-Object -Sum).Sum
                    $running.Remove($r); $done++
                    $sync.DiskStatus = "Medindo pastas: $done de $total"
                    $sync.DiskProgress = [int](100 * $done / [math]::Max(1, $total))
                }
            }
            if ($running.Count) { Start-Sleep -Milliseconds 120 }
        }
        $res
    }

    function Get-FileSize([string]$Path) {
        $i = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
        if ($i -and -not $i.PSIsContainer) { [int64]$i.Length } else { [int64]0 }
    }

    $oem = try { [Text.Encoding]::GetEncoding([int](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Nls\CodePage').OEMCP) } catch { [Text.Encoding]::Default }
    $skipRoot = 'System Volume Information', '$Recycle.Bin', 'Recovery', 'Config.Msi', 'Documents and Settings'
    try {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        # ---- só uma pasta (quando a pessoa clica para entrar)
        if ($Folder) {
            $sync.DiskStatus = 'Medindo a pasta...'
            $children = @(Get-ChildItem -LiteralPath $Folder -Force -ErrorAction SilentlyContinue | Where-Object { (-not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $cloudRoots -contains $_.FullName) -and $skipRoot -notcontains $_.Name })
            $sizes = Measure-Paths @($children | Where-Object PSIsContainer | ForEach-Object FullName)
            $items = foreach ($c in $children) {
                if (-not $c.PSIsContainer -and ([int64]$c.Attributes -band $OnlineOnly)) { continue }
                [pscustomobject]@{ Name = $c.Name; Path = $c.FullName; IsDir = $c.PSIsContainer
                                   Size = $(if ($c.PSIsContainer) { [int64]$sizes[$c.FullName] } else { [int64]$c.Length }) }
            }
            $sync.FolderResult = [pscustomobject]@{ Path = $Folder; Items = @($items | Sort-Object Size -Descending | Select-Object -First 80) }
            return
        }

        # ---- análise completa da unidade
        $root = "$Drive\"
        $sys  = $Drive -eq $env:SystemDrive
        $vol  = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$Drive'"
        $sync.DiskStatus = 'Procurando pastas...'
        $rootDirs = @(Get-ChildItem -LiteralPath $root -Directory -Force -ErrorAction SilentlyContinue |
                      Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $skipRoot -notcontains $_.Name })
        $profiles = if ($sys) { @(Get-CimInstance Win32_UserProfile -ErrorAction SilentlyContinue | Where-Object { -not $_.Special -and $_.LocalPath -and (Test-Path $_.LocalPath) } | ForEach-Object LocalPath) } else { @() }
        $userParts = @(foreach ($p in $profiles) {
            Get-ChildItem -LiteralPath $p -Directory -Force -ErrorAction SilentlyContinue | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $cloudRoots -contains $_.FullName } | ForEach-Object FullName
        })

        # o que dá para limpar com segurança (cada item aponta para a otimização que limpa)
        $junk = @()
        if ($sys) {
            $L = @(); $tmp = @("$env:windir\Temp"); $br = @(); $ap = @(); $wer = @("$env:ProgramData\Microsoft\Windows\WER\ReportArchive", "$env:ProgramData\Microsoft\Windows\WER\ReportQueue", "$env:windir\Minidump", "$env:windir\LiveKernelReports"); $sh = @()
            foreach ($p in $profiles) {
                $l = "$p\AppData\Local"; $r = "$p\AppData\Roaming"
                $tmp += "$l\Temp"
                foreach ($b in 'Google\Chrome', 'Microsoft\Edge', 'BraveSoftware\Brave-Browser') { $br += "$l\$b\User Data\*\Cache", "$l\$b\User Data\*\Code Cache", "$l\$b\User Data\*\GPUCache" }
                $br += "$l\Mozilla\Firefox\Profiles\*\cache2"
                foreach ($a in "$r\Microsoft\Teams", "$r\discord", "$r\Slack", "$l\Steam\htmlcache") { $ap += "$a\Cache", "$a\Code Cache", "$a\GPUCache" }
                $ap += "$l\Spotify\Data"
                $wer += "$l\CrashDumps", "$l\Microsoft\Windows\WER\ReportArchive"
                $sh += "$l\D3DSCache", "$l\NVIDIA\DXCache", "$l\NVIDIA\GLCache", "$l\AMD\DxCache", "$l\AMD\DxcCache"
            }
            $expand = { param($list) @($list | ForEach-Object { Get-Item -Path $_ -Force -ErrorAction SilentlyContinue } | Where-Object PSIsContainer | ForEach-Object FullName) }
            $junk = @(
                [pscustomobject]@{ Key = 'temp';    Ids = @('temp');          Glyph = 'E74D'; Title = 'Arquivos temporários'; Desc = 'Sobras de instalações e programas. O Windows não precisa deles.'; Paths = (& $expand $tmp); Extra = 0; Safe = $true }
                [pscustomobject]@{ Key = 'wu';      Ids = @('wucache');       Glyph = 'E777'; Title = 'Atualizações já instaladas'; Desc = 'Instaladores do Windows Update que já foram usados.'; Paths = (& $expand @("$env:windir\SoftwareDistribution\Download")); Extra = 0; Safe = $true }
                [pscustomobject]@{ Key = 'browser'; Ids = @('browsercache');  Glyph = 'E774'; Title = 'Cache dos navegadores'; Desc = 'Só o cache. Senhas, favoritos e logins continuam.'; Paths = (& $expand $br); Extra = 0; Safe = $true }
                [pscustomobject]@{ Key = 'apps';    Ids = @('appcache');      Glyph = 'E8BD'; Title = 'Cache de Teams, Discord, Spotify, Steam'; Desc = 'Conversas e contas não são apagadas. Feche os apps antes.'; Paths = (& $expand $ap); Extra = 0; Safe = $true }
                [pscustomobject]@{ Key = 'dumps';   Ids = @('dumps');         Glyph = 'E7BA'; Title = 'Relatórios de erro'; Desc = 'Registros de travamentos antigos.'; Paths = (& $expand $wer); Extra = (Get-FileSize "$env:windir\MEMORY.DMP"); Safe = $true }
                [pscustomobject]@{ Key = 'drivers'; Ids = @('driverinstallers'); Glyph = 'E7F4'; Title = 'Instaladores de driver antigos'; Desc = 'Pastas C:\NVIDIA e C:\AMD que sobram depois de instalar o driver de vídeo.'; Paths = (& $expand @("${root}NVIDIA", "${root}AMD")); Extra = 0; Safe = $true }
                [pscustomobject]@{ Key = 'recycle'; Ids = @('recycle');       Glyph = 'E107'; Title = 'Lixeira'; Desc = 'Arquivos que já foram apagados. Depois de esvaziar, não dá para recuperar.'; Paths = (& $expand @("$root`$Recycle.Bin")); Extra = 0; Safe = $false }
                [pscustomobject]@{ Key = 'winold';  Ids = @('cleanmgr');      Glyph = 'E8B7'; Title = 'Versão anterior do Windows'; Desc = 'Windows.old e instalações antigas. Depois não dá para voltar para a versão anterior. Demora até 30 minutos.'; Paths = (& $expand @("${root}Windows.old")); Extra = 0; Safe = $false }
                [pscustomobject]@{ Key = 'shader';  Ids = @('shadercache');   Glyph = 'E7F4'; Title = 'Cache de shaders'; Desc = 'Os jogos recriam aos poucos (pode dar travadinhas nas primeiras partidas). Útil depois de trocar o driver.'; Paths = (& $expand $sh); Extra = 0; Safe = $false }
                [pscustomobject]@{ Key = 'hiber';   Ids = @('hibernate');     Glyph = 'E708'; Title = 'Arquivo de hibernação'; Desc = 'Some a opção Hibernar e a Inicialização Rápida.'; Paths = @(); Extra = (Get-FileSize "${root}hiberfil.sys"); Safe = $false }
            )
        }

        # ---- coisas escondidas que ocupam muito (não aparecem como programa instalado)
        # Cada item: Kind (define o botão na tela), Paths (pastas a medir) ou Size já conhecido.
        $hidden = New-Object Collections.ArrayList
        $newHidden = { param($Kind, $Glyph, $Title, $Desc, $Path, $Paths, $Size, $Date, $Extra)
            [void]$hidden.Add([pscustomobject]@{ Kind = $Kind; Glyph = $Glyph; Title = $Title; Desc = $Desc; Path = $Path; Paths = @($Paths | Where-Object { $_ })
                                                  Size = [int64]$Size; Date = $Date; Extra = $Extra }) }
        if ($sys) {
            $sync.DiskStatus = 'Procurando coisas escondidas...'
            foreach ($p in $profiles) {
                $l = "$p\AppData\Local"; $r = "$p\AppData\Roaming"
                # Docker: disco virtual que não diminui sozinho
                $dv = @(Get-Item "$l\Docker\wsl\disk\*.vhdx", "$l\Docker\wsl\data\*.vhdx", "$l\Docker\wsl\main\*.vhdx" -Force -ErrorAction SilentlyContinue)
                if ($dv) {
                    & $newHidden 'docker' 'E7F4' 'Docker (disco virtual)' 'Imagens e containers do Docker. Esse disco não diminui sozinho, mesmo apagando imagens. Não usa Docker? Desinstale o Docker Desktop. Usa? Docker Desktop > Troubleshoot > Clean / Purge data.' `
                        "$l\Docker" $null ([int64](@($dv | ForEach-Object Length) | Measure-Object -Sum).Sum) (($dv | Sort-Object LastWriteTime -Descending | Select-Object -First 1).LastWriteTime) $null
                }
                # Linux do WSL (Ubuntu, Debian...)
                foreach ($v in Get-ChildItem "$l\Packages\*\LocalState\ext4.vhdx" -Force -ErrorAction SilentlyContinue) {
                    $pkg = Split-Path (Split-Path (Split-Path $v.FullName)) -Leaf
                    $name = ($pkg -replace '_[a-z0-9]{13}$', '' -replace '^[^.]+\.', '' -replace '(Ubuntu|Debian|kali|SUSE|Fedora|Alpine).*', '$1')
                    & $newHidden 'wsl' 'E756' "Linux do WSL: $name" "Disco do Linux instalado pelo WSL. Para remover (apaga tudo dentro dele), abra o Terminal e rode: wsl --unregister <nome> (veja o nome com wsl -l)." `
                        $v.DirectoryName $null $v.Length $v.LastWriteTime $name
                }
                # máquinas virtuais
                foreach ($vmRoot in "$p\VirtualBox VMs", "$p\Documents\Virtual Machines", "$p\VMs") {
                    foreach ($d in Get-ChildItem -LiteralPath $vmRoot -Directory -Force -ErrorAction SilentlyContinue) {
                        $disks = @(Get-ChildItem -LiteralPath $d.FullName -Recurse -Force -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -match '^\.(vdi|vhdx?|vmdk|sav|vmem)$' })
                        if ($disks) {
                            & $newHidden 'vm' 'E7F4' "Máquina virtual: $($d.Name)" 'Se não precisa mais dela, apague pelo próprio VirtualBox/VMware (Remover > Excluir todos os arquivos) ou mova a pasta para um HD externo.' `
                                $d.FullName $null ([int64](@($disks | ForEach-Object Length) | Measure-Object -Sum).Sum) (($disks | Sort-Object LastWriteTime -Descending | Select-Object -First 1).LastWriteTime) $null
                        }
                    }
                }
                # Minecraft: launchers, modpacks e mundos
                $mc = @("$p\curseforge\minecraft", "$l\.ftba", "$r\.minecraft", "$r\PrismLauncher", "$r\.tlauncher", "$r\ATLauncher", "$r\com.modrinth.theseus", "$r\gdlauncher_next") | Where-Object { Test-Path -LiteralPath $_ }
                if ($mc) { & $newHidden 'mc' 'E7FC' 'Minecraft (launchers, modpacks e mundos)' 'Modpacks, mundos e versões baixadas pelos launchers (CurseForge, FTB, Prism...). Abra o launcher e apague os modpacks e instâncias que não joga mais.' $mc[0] $mc 0 $null $null }
                # caches de programação
                $caches = [ordered]@{ 'npm' = "$l\npm-cache"; 'NuGet' = "$p\.nuget\packages"; 'pip' = "$l\pip\cache"; 'Gradle' = "$p\.gradle\caches"; 'Maven' = "$p\.m2\repository"; 'Yarn' = "$l\Yarn\Cache"; 'Cargo' = "$p\.cargo\registry" }
                foreach ($c in $caches.Keys) {
                    if (Test-Path -LiteralPath $caches[$c]) { & $newHidden 'cache' 'E943' "Cache de programação: $c" 'Pacotes baixados por ferramentas de programação. Pode limpar: eles baixam de novo quando algum projeto precisar.' $caches[$c] $caches[$c] 0 $null $null }
                }
                # logs gigantes dentro do AppData
                foreach ($base in $l, $r) {
                    $job = Invoke-Hidden "$env:windir\System32\robocopy.exe" "`"$base`" NUL /L /S /NJH /NJS /NDL /NC /BYTES /FP /XJ /R:0 /W:0 /NP /MIN:314572800 /IF *.log *.json *.txt *.etl *.old *.bak"
                    $job.Proc.WaitForExit()
                    foreach ($mm in [regex]::Matches($job.Out.Result, '(?m)^\s+(\d+)\s+([A-Za-z]:\\[^\r\n]+?)\s*$')) {
                        $fp = $mm.Groups[2].Value
                        $app = ($fp.Substring($base.Length + 1) -split '\\')[0]
                        & $newHidden 'log' 'E9F9' "Arquivo de log gigante ($app)" "Registro de erros que o programa '$app' foi acumulando. Pode apagar: o programa cria outro." `
                            $fp $null ([int64]$mm.Groups[1].Value) ((Get-Item -LiteralPath $fp -Force -ErrorAction SilentlyContinue).LastWriteTime) $null
                    }
                }
                # Windows extraído de uma ISO (pasta com sources\install.wim): cópia do que já está na ISO
                $job = Invoke-Hidden "$env:windir\System32\robocopy.exe" "`"$p`" NUL /L /S /NJH /NJS /NDL /NC /BYTES /FP /XJ /R:0 /W:0 /NP /IF install.wim install.esd /XD AppData `"Application Data`""
                $job.Proc.WaitForExit()
                foreach ($mm in [regex]::Matches($job.Out.Result, '(?m)^\s+\d+\s+([A-Za-z]:\\[^\r\n]+?)\\sources\\install\.(wim|esd)\s*$')) {
                    $dir = $mm.Groups[1].Value
                    if (Get-CloudRoot $dir) { continue }
                    & $newHidden 'isoext' 'EDA2' "Windows extraído de uma ISO: $(Split-Path $dir -Leaf)" 'Conteúdo de uma ISO do Windows já descompactado. Se você tem a ISO, isto é cópia e pode ser apagado (a ISO serve para criar o pendrive de novo).' $dir $dir 0 $null $null
                }
            }
            # pontos de restauração (só como administrador)
            try {
                $volId = (Get-CimInstance Win32_Volume -Filter "DriveLetter='$Drive'" -ErrorAction Stop).DeviceID
                $ss = Get-CimInstance Win32_ShadowStorage -ErrorAction Stop | Where-Object { $_.Volume.DeviceID -eq $volId } | Select-Object -First 1
                if ($ss) {
                    $limit = if ($ss.MaxSpace -ge [int64]::MaxValue / 2) { 'sem limite' } else { "limite de $([math]::Round($ss.MaxSpace / 1GB, 1)) GB" }
                    & $newHidden 'restore' 'E777' 'Pontos de restauração' "Cópias que o Windows guarda para voltar o PC no tempo ($limit). Em Proteção do Sistema > Configurar dá para apagar os antigos ou diminuir o limite (5% a 10% é suficiente)." `
                        "${root}System Volume Information" $null ([int64]$ss.UsedSpace) $null $null
                }
            } catch {}
        }

        $toMeasure = @($rootDirs | Where-Object { $_.Name -ne 'Users' -or -not $sys } | ForEach-Object FullName) + $userParts + @($junk | ForEach-Object { $_.Paths }) + @($hidden | ForEach-Object { $_.Paths })
        $sizes = Measure-Paths $toMeasure
        $sz = { param($p) if ($p) { [int64]$sizes[$p] } else { [int64]0 } }
        $sum = { param($list) [int64](@($list | Where-Object { $_ } | ForEach-Object { [int64]$sizes[$_] }) | Measure-Object -Sum).Sum }

        # jogos (tamanho real informado pela Steam e pela Epic)
        $sync.DiskStatus = 'Vendo jogos e programas...'
        $games = @()
        $steam = @(Get-ItemProperty 'Registry::HKEY_USERS\*\Software\Valve\Steam' -ErrorAction SilentlyContinue | Where-Object SteamPath | ForEach-Object SteamPath) | Select-Object -First 1
        if (-not $steam) { $steam = (Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' -ErrorAction SilentlyContinue).InstallPath }
        if ($steam -and (Test-Path "$steam\steamapps")) {
            $libs = @($steam) + @(Select-String -Path "$steam\steamapps\libraryfolders.vdf" -Pattern '"path"\s+"(.+)"' -ErrorAction SilentlyContinue | ForEach-Object { $_.Matches[0].Groups[1].Value -replace '\\\\', '\' })
            foreach ($lib in ($libs | ForEach-Object { $_ -replace '/', '\' } | Sort-Object -Unique)) {
                foreach ($m in Get-ChildItem "$lib\steamapps\appmanifest_*.acf" -ErrorAction SilentlyContinue) {
                    $txt = Get-Content $m.FullName -Raw -ErrorAction SilentlyContinue
                    $name = [regex]::Match($txt, '"name"\s+"(.+?)"').Groups[1].Value
                    $sv   = [regex]::Match($txt, '"SizeOnDisk"\s+"(\d+)"').Groups[1].Value
                    $size = if ($sv) { [int64]$sv } else { [int64]0 }
                    $id   = [regex]::Match($txt, '"appid"\s+"(\d+)"').Groups[1].Value
                    $dir  = [regex]::Match($txt, '"installdir"\s+"(.+?)"').Groups[1].Value
                    if ($name -match 'Steamworks|Redistributable') { continue }
                    $games += [pscustomobject]@{ Name = $name; Size = $size; Kind = 'Steam'; AppId = $id; Path = "$lib\steamapps\common\$dir"; Uninstall = '' }
                }
            }
        }
        foreach ($m in Get-ChildItem "$env:ProgramData\Epic\EpicGamesLauncher\Data\Manifests\*.item" -ErrorAction SilentlyContinue) {
            try { $j = Get-Content $m.FullName -Raw | ConvertFrom-Json; $games += [pscustomobject]@{ Name = $j.DisplayName; Size = [int64]$j.InstallSize; Kind = 'Epic'; AppId = ''; Path = $j.InstallLocation; Uninstall = '' } } catch {}
        }
        $games = @($games | Where-Object { $_.Path -and $_.Path.StartsWith($Drive, 'OrdinalIgnoreCase') })

        # programas instalados (tamanho informado pelo próprio programa)
        $u = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
        $progs = @(Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*", "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*", "Registry::HKEY_USERS\*\$u" -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -and $_.EstimatedSize -and $_.UninstallString -and -not $_.SystemComponent -and -not $_.ParentKeyName -and $_.DisplayName -notmatch 'Update for|Hotfix|Security Update|Steam App \d' } |
            Where-Object { -not $_.InstallLocation -or "$($_.InstallLocation)".StartsWith($Drive, 'OrdinalIgnoreCase') } |
            Where-Object { $gn = $_.DisplayName; -not @($games | Where-Object { $_.Name -eq $gn }).Count } |
            ForEach-Object { [pscustomobject]@{ Name = $_.DisplayName; Size = [int64]$_.EstimatedSize * 1KB; Kind = $(if ("$($_.InstallLocation) $($_.DisplayName)" -match 'Riot Games|Epic Games|XboxGames|steamapps|VALORANT|League of Legends|Fortnite') { 'Jogo' } else { 'Programa' }); AppId = ''; Path = $_.InstallLocation; Uninstall = $_.UninstallString } } |
            Sort-Object Name -Unique)
        if (-not $sys) { $progs = @($progs | Where-Object { $_.Path }) }
        $apps = @(@($games) + @($progs) | Sort-Object Size -Descending | Select-Object -First 20)

        # arquivos grandes (500 MB ou mais) nas pastas da pessoa; jogos e AppData ficam de fora
        $sync.DiskStatus = 'Procurando arquivos grandes...'
        $big = @()
        $bigRoots = if ($sys) { $profiles } else { @($rootDirs | ForEach-Object FullName) }
        $jobs = foreach ($b in $bigRoots) {
            Invoke-Hidden "$env:windir\System32\robocopy.exe" "`"$($b.TrimEnd('\'))`" NUL /L /S /NJH /NJS /NDL /NC /BYTES /FP /XJ /R:0 /W:0 /NP /MIN:524288000 /XD AppData `"Application Data`" steamapps SteamLibrary `"Epic Games`" `"Riot Games`" XboxGames"
        }
        foreach ($j in $jobs) {
            $j.Proc.WaitForExit()
            foreach ($mm in [regex]::Matches($j.Out.Result, '(?m)^\s+(\d+)\s+([A-Za-z]:\\[^\r\n]+?)\s*$')) {
                $path = $mm.Groups[2].Value
                $fi = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
                # só na nuvem: não ocupa o disco, apagar não libera nada
                if (-not $fi -or ([int64]$fi.Attributes -band $OnlineOnly)) { continue }
                $big += [pscustomobject]@{ Path = $path; Name = [IO.Path]::GetFileName($path); Folder = [IO.Path]::GetDirectoryName($path); Size = [int64]$mm.Groups[1].Value; Date = $fi.LastWriteTime; Cloud = [bool](Get-CloudRoot $path) }
            }
        }
        $big = @($big | Sort-Object Size -Descending | Select-Object -First 40)

        # pastas da raiz (com Usuários somado das pastas de cada perfil)
        $folders = foreach ($d in $rootDirs) {
            $s = if ($sys -and $d.Name -eq 'Users') { & $sum $userParts } else { & $sz $d.FullName }
            [pscustomobject]@{ Name = $d.Name; Path = $d.FullName; IsDir = $true; Size = $s }
        }
        $sysFiles = foreach ($n in 'pagefile.sys', 'hiberfil.sys', 'swapfile.sys') { $s = Get-FileSize "$root$n"; if ($s) { [pscustomobject]@{ Name = $n; Path = "$root$n"; IsDir = $false; Size = $s } } }
        $folders = @(@($folders) + @($sysFiles) | Sort-Object Size -Descending)

        # divisão do disco para o gráfico
        $used = [int64]($vol.Size - $vol.FreeSpace)
        $gamesSize = [int64](@($games | ForEach-Object Size) | Measure-Object -Sum).Sum
        foreach ($n in 'Riot Games', 'XboxGames') { $gamesSize += & $sz "$root$n" }
        $sysSize = [int64](@($sysFiles | ForEach-Object Size) | Measure-Object -Sum).Sum
        $buckets = [ordered]@{}
        if ($sys) {
            $pf = & $sum @("${root}Program Files", "${root}Program Files (x86)", "${root}ProgramData")
            $gamesInPf = [int64](@($games | Where-Object { $_.Path -match '\\Program Files' } | ForEach-Object Size) | Measure-Object -Sum).Sum
            $buckets['Windows']            = & $sz "${root}Windows"
            $buckets['Programas']          = [math]::Max([int64]0, $pf - $gamesInPf)
            $buckets['Jogos']              = $gamesSize
            $buckets['Seus arquivos']      = & $sum @($userParts | Where-Object { (Split-Path $_ -Leaf) -ne 'AppData' })
            $buckets['Dados de programas'] = & $sum @($userParts | Where-Object { (Split-Path $_ -Leaf) -eq 'AppData' })
            $buckets['Arquivos do sistema'] = $sysSize
        } else {
            $buckets['Jogos'] = $gamesSize
            $buckets['Seus arquivos e pastas'] = [math]::Max([int64]0, [int64](@($folders | Where-Object IsDir | ForEach-Object Size) | Measure-Object -Sum).Sum - $gamesSize)
        }
        $known = [int64](@($buckets.Values) | Measure-Object -Sum).Sum
        $buckets['Outros'] = [math]::Max([int64]0, $used - $known)

        foreach ($j in $junk) { $j | Add-Member -NotePropertyName Size -NotePropertyValue ((& $sum $j.Paths) + [int64]$j.Extra) }
        foreach ($h in $hidden) { if ($h.Paths.Count) { $h.Size = & $sum $h.Paths } }
        $hidden = @($hidden | Where-Object { $_.Size -ge 500MB } | Sort-Object Size -Descending)
        $sync.DiskResult = [pscustomobject]@{
            Drive = $Drive; System = $sys; Total = [int64]$vol.Size; Free = [int64]$vol.FreeSpace; Used = $used
            Buckets = $buckets; Junk = @($junk | Where-Object { $_.Size -ge 1MB } | Sort-Object Size -Descending); Big = $big; Apps = $apps; Folders = $folders; Hidden = $hidden
            Seconds = [int]$sw.Elapsed.TotalSeconds
        }
    } catch {
        $sync.DiskStatus = "Não foi possível analisar: $($_.Exception.Message)"
    } finally {
        $sync.DiskDone = $true
    }
}

# ---------------------------------------------------------------- espaço em disco: tela
$SpaceColors = @{ 'Windows' = '#60A5FA'; 'Programas' = '#A78BFA'; 'Jogos' = '#38BDF8'; 'Seus arquivos' = '#4ADE80'; 'Seus arquivos e pastas' = '#4ADE80'
                  'Dados de programas' = '#F5A524'; 'Arquivos do sistema' = '#F472B6'; 'Outros' = '#5F6679' }
$script:SpaceDrive = $env:SystemDrive
$script:SpaceStale = $true
$script:FolderStack = New-Object Collections.ArrayList
$script:FolderCache = @{}

function Format-Age($Date) {
    if (-not $Date) { return '' }
    $d = ((Get-Date) - $Date).TotalDays
    if ($d -lt 7) { 'esta semana' } elseif ($d -lt 31) { "há $([int]($d / 7)) semana(s)" } elseif ($d -lt 365) { "há $([int]($d / 30)) mes(es)" } else { "há $([math]::Round($d / 365, 1)) ano(s)" }
}

# Só deixa apagar onde não quebra nada: pastas da pessoa (fora do AppData) e outras unidades (fora da raiz e das bibliotecas de jogos)
function Test-CanDelete([string]$Path) {
    try { $p = [IO.Path]::GetFullPath($Path).TrimEnd('\') } catch { return $false }
    if ($p.Length -le 3) { return $false }
    if ($p.StartsWith($env:SystemDrive, 'OrdinalIgnoreCase')) {
        foreach ($prof in (Get-ProfilePaths)) {
            if ($p.StartsWith("$prof\", 'OrdinalIgnoreCase')) {
                # só dentro de pastas comuns: nada de AppData, pastas/arquivos de configuração (".algo") ou arquivo solto na raiz do perfil
                $rest = $p.Substring($prof.Length + 1)
                $top = $rest.Split('\')[0]
                if ($top -match '^(AppData|NTUSER|ntuser|Application Data|Local Settings|Cookies|\.)') { return $false }
                # as pastas padrão do Windows ficam; o que está dentro delas pode ir
                if (-not $rest.Contains('\') -and $top -match '^(Desktop|Downloads|Documents|Pictures|Videos|Music|OneDrive.*|Favorites|Contacts|Links|Saved Games|Searches|3D Objects)$') { return $false }
                return ($rest.Contains('\') -or (Test-Path -LiteralPath $p -PathType Container))
            }
        }
        return $false
    }
    -not ($p -match '^[A-Za-z]:\\(System Volume Information|\$Recycle\.Bin)|\\steamapps\\|\\SteamLibrary$|\\Epic Games\\|\\Riot Games\\|\\XboxGames\\')
}

# Quanto cabe na Lixeira desta unidade (0 = Lixeira desligada). Sem configuração própria, o Windows usa uns 5% do disco.
function Get-RecycleCapacity([string]$Path) {
    $drive = [IO.Path]::GetPathRoot($Path).TrimEnd('\')
    $vol = Get-CimInstance Win32_Volume -Filter "DriveLetter='$drive'" -ErrorAction SilentlyContinue | Select-Object -First 1
    $guid = if ($vol) { [regex]::Match($vol.DeviceID, '\{[0-9a-fA-F-]+\}').Value }
    $cfg = if ($guid) { Get-ItemProperty (Resolve-UserPath "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\BitBucket\Volume\$guid") -ErrorAction SilentlyContinue }
    if ($cfg.NukeOnDelete -eq 1) { return [int64]0 }
    if ($cfg.MaxCapacity) { return [int64]$cfg.MaxCapacity * 1MB }
    if ($vol) { [int64]($vol.Capacity * 0.05) } else { [int64]0 }
}

function Remove-ToRecycle([string]$Path) {
    Add-Type -AssemblyName Microsoft.VisualBasic
    # AllDialogs: se o Windows não conseguir usar a Lixeira (caminho longo demais, por exemplo), ele mesmo pergunta antes de apagar de vez.
    # Com OnlyErrorDialogs ele apagaria de vez sem avisar. Em uso normal não aparece janela extra.
    if (Test-Path -LiteralPath $Path -PathType Container) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($Path, 'AllDialogs', 'SendToRecycleBin') }
    else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($Path, 'AllDialogs', 'SendToRecycleBin') }
}

function Invoke-DeleteItem([string]$Path, [int64]$Size) {
    if (-not (Test-CanDelete $Path)) { Show-Msg 'Essa pasta é do Windows ou de um programa. Para liberar esse espaço, desinstale o programa.' 'OK' 'Warning' | Out-Null; return $false }
    $cloud = if ($Path -match '\\OneDrive') { "`n`nAtenção: está no OneDrive. Apagar aqui apaga também na nuvem e nos outros computadores. Para só liberar espaço no PC, use 'Deixar só na nuvem'." } else { '' }
    $fits = $Size -lt (Get-RecycleCapacity $Path)
    $where = if ($fits) { 'Vai para a Lixeira: dá para recuperar até você esvaziar a Lixeira.' }
             else { 'ATENÇÃO: é grande demais para a Lixeira deste disco. Vai ser apagado DE VEZ, sem como recuperar.' }
    $msg = "Apagar '$([IO.Path]::GetFileName($Path))' ($(Format-Size $Size))?`n`n$Path`n`n$where$cloud"
    if ((Show-Msg $msg 'YesNo' 'Warning') -ne 'Yes') { return $false }
    try {
        if ($fits) { Remove-ToRecycle $Path } else { Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop }
        Write-TLog "Espaço: enviado para a Lixeira: $Path ($(Format-Size $Size))" 'OK'
        $script:SpaceStale = $true
        return $true
    } catch {
        if ($_.Exception -isnot [OperationCanceledException] -and $_.Exception.InnerException -isnot [OperationCanceledException]) { Show-Msg "Não foi possível apagar: $($_.Exception.Message)" 'OK' 'Error' | Out-Null }
        return $false
    }
}

# Igual ao "Liberar espaço" do OneDrive: o arquivo continua na nuvem e baixa de novo quando for aberto
function Invoke-CloudOnly([string]$Path, [int64]$Size) {
    $msg = "Deixar '$([IO.Path]::GetFileName($Path))' só na nuvem?`n`nLibera $(Format-Size $Size) no PC. O arquivo NÃO é apagado: continua no OneDrive e baixa de novo sozinho quando você abrir (precisa de internet)."
    if ((Show-Msg $msg 'YesNo' 'Question') -ne 'Yes') { return $false }
    $p = Start-Process -FilePath "$env:windir\System32\attrib.exe" -ArgumentList "-P +U `"$Path`"" -WindowStyle Hidden -Wait -PassThru
    if ($p.ExitCode -eq 0) { Write-TLog "Espaço: deixado só na nuvem: $Path ($(Format-Size $Size))" 'OK'; $script:SpaceStale = $true; return $true }
    Show-Msg 'Não deu certo. Confira se o OneDrive está aberto e conectado.' 'OK' 'Warning' | Out-Null
    $false
}

# Entrada de desinstalação de um programa pelo nome (para os botões da aba Espaço)
function Get-UninstallEntry([string]$Pattern) {
    $u = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    $e = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*", "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*", "Registry::HKEY_USERS\*\$u" -ErrorAction SilentlyContinue |
         Where-Object { $_.DisplayName -match $Pattern -and $_.UninstallString } | Select-Object -First 1
    if ($e) { [pscustomobject]@{ Name = $e.DisplayName; Size = [int64]$e.EstimatedSize * 1KB; Kind = 'Programa'; AppId = ''; Path = $e.InstallLocation; Uninstall = $e.UninstallString } }
}

# Cache de programação: apaga de vez (não vale ocupar a Lixeira com algo que baixa de novo)
function Invoke-ClearCache($Item) {
    $msg = "Limpar '$($Item.Title)' ($(Format-Size $Item.Size))?`n`n$($Item.Path)`n`nÉ só cache: é apagado de vez (sem Lixeira) e baixado de novo quando algum projeto precisar."
    if ((Show-Msg $msg 'YesNo' 'Question') -ne 'Yes') { return $false }
    Get-ChildItem -LiteralPath $Item.Path -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    Write-TLog "Espaço: cache limpo: $($Item.Path) ($(Format-Size $Item.Size))" 'OK'
    $script:SpaceStale = $true
    $true
}

# Log gigante: apaga de vez; se estiver em uso, pede para fechar o programa
function Invoke-DeleteLog($Item) {
    $msg = "Apagar '$([IO.Path]::GetFileName($Item.Path))' ($(Format-Size $Item.Size))?`n`n$($Item.Path)`n`nÉ só um registro de erros: é apagado de vez e o programa cria outro."
    if ((Show-Msg $msg 'YesNo' 'Question') -ne 'Yes') { return $false }
    try {
        Remove-Item -LiteralPath $Item.Path -Force -ErrorAction Stop
        Write-TLog "Espaço: log apagado: $($Item.Path) ($(Format-Size $Item.Size))" 'OK'
        $script:SpaceStale = $true
        $true
    } catch {
        Show-Msg "O arquivo está em uso. Feche o programa dele e tente de novo.`n`n$($_.Exception.Message)" 'OK' 'Warning' | Out-Null
        $false
    }
}

# Copia "wsl --unregister <nome>" com o nome certo da distribuição
function Copy-WslCommand([string]$Hint) {
    $names = @(wsl.exe -l -q 2>$null | ForEach-Object { ($_ -replace "`0", '').Trim() } | Where-Object { $_ })
    $name = $names | Where-Object { $_ -like "*$Hint*" } | Select-Object -First 1
    if (-not $name) { $name = '<nome>' }
    Set-Clipboard -Value "wsl --unregister $name"
    Show-Msg "Comando copiado: wsl --unregister $name`n`nAbra o Terminal, cole e aperte Enter. ATENÇÃO: apaga tudo que está dentro desse Linux.$(if ($names) { "`n`nDistribuições neste PC: $($names -join ', ')" })" | Out-Null
}

function Invoke-UninstallApp($App) {
    if ($App.Kind -eq 'Steam' -and $App.AppId) { Start-Process "steam://uninstall/$($App.AppId)"; return }
    if ($App.Kind -eq 'Epic') { Show-Msg "Para desinstalar '$($App.Name)', abra a Epic Games, vá em Biblioteca, clique nos três pontinhos do jogo e em Desinstalar." | Out-Null; Start-Process 'com.epicgames.launcher://store' -ErrorAction SilentlyContinue; return }
    if ((Show-Msg "Desinstalar '$($App.Name)' ($(Format-Size $App.Size))?`n`nVai abrir o desinstalador do próprio programa. Siga as telas dele." 'YesNo' 'Question') -ne 'Yes') { return }
    $s = "$($App.Uninstall)".Trim()
    if ($s -match '^(?i)msiexec(\.exe)?\s+/[IX]\s*(\{[^}]+\})') { $exe = 'msiexec.exe'; $arg = "/x $($Matches[2])" }
    elseif ($s -match '^"([^"]+)"\s*(.*)$') { $exe = $Matches[1]; $arg = $Matches[2] }
    elseif ($s -match '^(.+?\.exe)\s*(.*)$') { $exe = $Matches[1]; $arg = $Matches[2] }
    else { $exe = $s; $arg = '' }
    try {
        if ($arg) { Start-Process -FilePath $exe -ArgumentList $arg } else { Start-Process -FilePath $exe }
        Write-TLog "Espaço: desinstalador aberto para $($App.Name)" 'OK'
        $script:SpaceStale = $true
    } catch { Show-Msg "Não foi possível abrir o desinstalador: $($_.Exception.Message)" 'OK' 'Error' | Out-Null }
}

function Start-DiskScan([string]$Drive, [string]$Folder) {
    if ($sync.UpdateBusy -and $sync.UpdateDone) { Complete-UpdateCheck }
    if ($sync.FpsBusy) {
        $ui.FpsInfo.Text = $sync.FpsStatus; $ui.StatusText.Text = $sync.FpsStatus
        if ($sync.FpsDone) { Complete-FpsTest }
    }
    if ($sync.DiskBusy) { return }
    $sync.DiskBusy = $true; $sync.DiskDone = $false; $sync.DiskStatus = 'Começando...'; $sync.DiskProgress = 0
    $script:DiskMode = if ($Folder) { 'folder' } else { 'full' }
    if ($Folder) { $ui.TxtFolderPath.Text = "Medindo $Folder..." }
    else {
        $script:SpaceDrive = $Drive; $script:SpaceStale = $false
        $script:FolderStack.Clear(); $script:FolderCache = @{}
        $ui.SpaceTitle.Text = "Analisando a unidade $Drive..."
        $ui.SpaceProgress.Visibility = 'Visible'
        Build-DriveButtons
    }
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($diskWorker.ToString()).AddArgument($sync).AddArgument($Drive).AddArgument($Folder)
    $script:diskJob = @{ PS = $ps; H = $ps.BeginInvoke() }
}

function Complete-DiskScan {
    $sync.DiskBusy = $false
    try { [void]$script:diskJob.PS.EndInvoke($script:diskJob.H); $script:diskJob.PS.Runspace.Dispose(); $script:diskJob.PS.Dispose() } catch {}
    if ($script:DiskMode -eq 'folder') {
        $r = $sync.FolderResult
        if ($r) { $script:FolderCache[$r.Path] = $r.Items; Render-Folders $r.Path $r.Items }
    } else {
        $ui.SpaceProgress.Visibility = 'Collapsed'
        if ($sync.DiskResult) { Render-Space $sync.DiskResult } else { $ui.SpaceTitle.Text = 'Não deu para analisar'; $ui.SpaceStatus.Text = $sync.DiskStatus }
    }
}

function Build-DriveButtons {
    $ui.PanelDriveBtns.Children.Clear()
    foreach ($d in Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue) {
        $b = New-Object Windows.Controls.Button
        $b.Style = $window.FindResource($(if ($d.DeviceID -eq $script:SpaceDrive) { 'Btn' } else { 'BtnGhost' }))
        $b.Content = "$($d.DeviceID)  ·  $(Format-Size $d.FreeSpace) livres"
        $b.Padding = '12,8'; $b.Margin = '0,0,6,0'; $b.Tag = $d.DeviceID
        $b.Add_Click({ param($s) Start-DiskScan $s.Tag $null })
        [void]$ui.PanelDriveBtns.Children.Add($b)
    }
}

# linha genérica: ícone, título, texto menor, valor à direita e botões
function New-SpaceRow([string]$Glyph, [string]$Color, [string]$Title, [string]$Sub, [string]$Right, [double]$Fill = -1, [switch]$Wrap) {
    $tint = '#26' + $Color.TrimStart('#')
    $bar = if ($Fill -ge 0) {
        "<Border Height=""4"" CornerRadius=""2"" Background=""#232838"" Margin=""0,7,0,0""><Border HorizontalAlignment=""Left"" CornerRadius=""2"" Background=""$Color"" Width=""$([int](300 * [math]::Max(0.01, [math]::Min(1.0, $Fill))))""/></Border>"
    } else { '' }
    $x = @"
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Background="#171B24" BorderBrush="#232836" BorderThickness="1" CornerRadius="12" Padding="14,10" Margin="0,0,0,8">
  <DockPanel>
    <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center"/>
    <TextBlock DockPanel.Dock="Right" Text="$(Esc $Right)" FontSize="14" FontWeight="SemiBold" Foreground="#F1F3F8" VerticalAlignment="Center" Margin="12,0,16,0"/>
    <Border Width="36" Height="36" CornerRadius="10" Background="$tint" VerticalAlignment="Center" Margin="0,0,14,0">
      <TextBlock Text="&#x$Glyph;" FontFamily="Segoe MDL2 Assets" FontSize="16" Foreground="$Color" HorizontalAlignment="Center" VerticalAlignment="Center"/>
    </Border>
    <StackPanel VerticalAlignment="Center">
      <TextBlock Text="$(Esc $Title)" FontSize="13.5" FontWeight="SemiBold" Foreground="#F1F3F8" TextTrimming="CharacterEllipsis"/>
      <TextBlock Text="$(Esc $Sub)" FontSize="12" Foreground="#8A91A3" $(if ($Wrap) { 'TextWrapping="Wrap"' } else { 'TextTrimming="CharacterEllipsis"' }) Margin="0,2,0,0"/>$bar
    </StackPanel>
  </DockPanel>
</Border>
"@
    [Windows.Markup.XamlReader]::Parse($x)
}

function Add-RowButton($Row, [string]$Glyph, [string]$Text, [scriptblock]$OnClick, $Tag, [string]$Style = 'BtnGhost') {
    $b = New-Object Windows.Controls.Button
    $b.Style = $window.FindResource($Style)
    $b.Padding = '12,7'; $b.Margin = '6,0,0,0'; $b.Tag = $Tag
    $b.Content = [Windows.Markup.XamlReader]::Parse("<StackPanel xmlns=""http://schemas.microsoft.com/winfx/2006/xaml/presentation"" Orientation=""Horizontal""><TextBlock Text=""&#x$Glyph;"" FontFamily=""Segoe MDL2 Assets"" Margin=""0,2,7,0""/><TextBlock Text=""$(Esc $Text)""/></StackPanel>")
    $b.Add_Click($OnClick)
    [void]$Row.Child.Children[0].Children.Add($b)
    $b
}

function Get-FileGlyph([string]$Name) {
    switch -Regex ($Name) {
        '\.(mp4|mkv|avi|mov|wmv|m4v|ts)$' { 'E714'; break }
        '\.(jpe?g|png|gif|bmp|heic|raw|psd)$' { 'E91B'; break }
        '\.(iso|img|vhdx?|vmdk|ova)$' { 'EDA2'; break }
        '\.(zip|rar|7z|tar|gz|bak|pst|ost)$' { 'E8F1'; break }
        '\.(exe|msi)$' { 'E896'; break }
        default { 'E8A5' }
    }
}

function Render-BigFiles {
    $ui.PanelBigFiles.Children.Clear()
    if (-not $script:BigAll) { [void]$ui.PanelBigFiles.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = 'Nenhum arquivo de 500 MB ou mais nas suas pastas.'; Foreground = '#8A91A3'; Margin = '2,0,0,10' })) }
    foreach ($f in ($script:BigAll | Select-Object -First $script:BigShown)) {
        $age = Format-Age $f.Date
        $row = New-SpaceRow (Get-FileGlyph $f.Name) '#38BDF8' $f.Name "$(if ($age) { "Modificado $age  ·  " })$($f.Folder)" (Format-Size $f.Size)
        [void](Add-RowButton $row 'E8DA' 'Abrir pasta' { param($s) Start-Process explorer.exe "/select,`"$($s.Tag.Path)`"" } $f)
        if ($f.Cloud) {
            [void](Add-RowButton $row 'E753' 'Deixar só na nuvem' { param($s) if (Invoke-CloudOnly $s.Tag.Path $s.Tag.Size) { $ui.PanelBigFiles.Children.Remove($s.Parent.Parent.Parent) } } $f)
        }
        if (Test-CanDelete $f.Path) {
            [void](Add-RowButton $row 'E74D' 'Apagar' { param($s) if (Invoke-DeleteItem $s.Tag.Path $s.Tag.Size) { $ui.PanelBigFiles.Children.Remove($s.Parent.Parent.Parent) } } $f)
        }
        [void]$ui.PanelBigFiles.Children.Add($row)
    }
    $rest = $script:BigAll.Count - $script:BigShown
    if ($rest -gt 0) {
        $more = New-Object Windows.Controls.Button
        $more.Style = $window.FindResource('BtnGhost'); $more.HorizontalAlignment = 'Left'; $more.Margin = '0,2,0,8'
        $more.Content = "Mostrar mais $([math]::Min(10, $rest)) (de $rest)"
        $more.Add_Click({ $script:BigShown += 10; Render-BigFiles })
        [void]$ui.PanelBigFiles.Children.Add($more)
    }
}

function Render-Space($r) {
    $usedPct = 100.0 * $r.Used / $r.Total
    $ui.SpaceRing.StrokeDashArray = New-Object Windows.Media.DoubleCollection (,[double[]]@((([math]::PI * 123 / 13) * $usedPct / 100), 1000))
    $ui.SpaceRing.Stroke = if ($usedPct -ge 90) { '#F87171' } elseif ($usedPct -ge 80) { '#F5A524' } else { '#7C5CFF' }
    $ui.SpaceFree.Text = Format-Size $r.Free
    $ui.SpaceTitle.Text = "$(Format-Size $r.Used) usados de $(Format-Size $r.Total)  ·  unidade $($r.Drive)"
    $ui.SpaceStatus.Text = if ($usedPct -ge 90) { "O disco está quase cheio ($([int]$usedPct)%). Com menos de 10% livre o Windows fica lento e as atualizações falham." }
                           else { "$([int]$usedPct)% ocupado. Análise feita em $($r.Seconds) segundos." }

    # barra empilhada e legenda
    $ui.SpaceBar.Children.Clear(); $ui.SpaceBar.ColumnDefinitions.Clear(); $ui.SpaceLegend.Children.Clear()
    $col = 0
    foreach ($k in $r.Buckets.Keys) {
        $v = [double]$r.Buckets[$k]
        if ($v -lt 100MB) { continue }
        $cd = New-Object Windows.Controls.ColumnDefinition; $cd.Width = New-Object Windows.GridLength $v, 'Star'
        $ui.SpaceBar.ColumnDefinitions.Add($cd)
        $seg = New-Object Windows.Controls.Border; $seg.Background = $SpaceColors[$k]; $seg.Margin = '0,0,2,0'; $seg.ToolTip = "$k  ·  $(Format-Size ([int64]$v))"
        [Windows.Controls.Grid]::SetColumn($seg, $col); [void]$ui.SpaceBar.Children.Add($seg); $col++
        $leg = [Windows.Markup.XamlReader]::Parse("<StackPanel xmlns=""http://schemas.microsoft.com/winfx/2006/xaml/presentation"" Orientation=""Horizontal"" Margin=""0,0,18,6""><Ellipse Width=""9"" Height=""9"" Fill=""$($SpaceColors[$k])"" VerticalAlignment=""Center"" Margin=""0,0,7,0""/><TextBlock Text=""$(Esc $k)"" FontSize=""12.5"" Foreground=""#C9CFDB""/><TextBlock Text=""  $(Format-Size ([int64]$v))"" FontSize=""12.5"" FontWeight=""SemiBold"" Foreground=""#F1F3F8""/></StackPanel>")
        [void]$ui.SpaceLegend.Children.Add($leg)
    }
    $cd = New-Object Windows.Controls.ColumnDefinition; $cd.Width = New-Object Windows.GridLength ([double]$r.Free), 'Star'; $ui.SpaceBar.ColumnDefinitions.Add($cd)
    [void]$ui.SpaceLegend.Children.Add([Windows.Markup.XamlReader]::Parse("<StackPanel xmlns=""http://schemas.microsoft.com/winfx/2006/xaml/presentation"" Orientation=""Horizontal"" Margin=""0,0,18,6""><Ellipse Width=""9"" Height=""9"" Fill=""#232838"" Stroke=""#5F6679"" VerticalAlignment=""Center"" Margin=""0,0,7,0""/><TextBlock Text=""Livre"" FontSize=""12.5"" Foreground=""#C9CFDB""/><TextBlock Text=""  $(Format-Size $r.Free)"" FontSize=""12.5"" FontWeight=""SemiBold"" Foreground=""#F1F3F8""/></StackPanel>"))

    # dá para liberar
    $ui.PanelJunk.Children.Clear()
    $safe = @($r.Junk | Where-Object Safe)
    $safeSize = [int64](@($safe | ForEach-Object Size) | Measure-Object -Sum).Sum
    $script:SafeJunkIds = @($safe | ForEach-Object { $_.Ids })
    $ui.BtnFreeSafe.Visibility = if ($safeSize -ge 50MB) { 'Visible' } else { 'Collapsed' }
    $ui.TxtFreeSafe.Text = "Liberar o que é seguro ($(Format-Size $safeSize))"
    if (-not $r.Junk) { [void]$ui.PanelJunk.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = 'Quase nada para limpar. O disco já está em ordem.'; Foreground = '#8A91A3'; Margin = '2,0,0,10' })) }
    foreach ($j in $r.Junk) {
        $color = if ($j.Safe) { '#4ADE80' } else { '#F5A524' }
        $tint = '#26' + $color.TrimStart('#')
        $x = @"
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Background="#171B24" BorderBrush="#232836" BorderThickness="1" CornerRadius="12" Padding="14,12" Margin="0,0,12,12">
  <DockPanel>
    <DockPanel DockPanel.Dock="Top">
      <TextBlock DockPanel.Dock="Right" Text="$(Format-Size $j.Size)" FontSize="18" FontWeight="Bold" Foreground="#F4F5F9"/>
      <Border Width="34" Height="34" CornerRadius="9" Background="$tint" HorizontalAlignment="Left">
        <TextBlock Text="&#x$($j.Glyph);" FontFamily="Segoe MDL2 Assets" FontSize="15" Foreground="$color" HorizontalAlignment="Center" VerticalAlignment="Center"/>
      </Border>
    </DockPanel>
    <StackPanel DockPanel.Dock="Bottom" Orientation="Horizontal" Margin="0,10,0,0"/>
    <StackPanel Margin="0,10,0,0">
      <TextBlock Text="$(Esc $j.Title)" FontSize="13.5" FontWeight="SemiBold" Foreground="#F1F3F8"/>
      <TextBlock Text="$(Esc $j.Desc)" FontSize="12" Foreground="#8A91A3" TextWrapping="Wrap" Margin="0,3,0,0"/>
    </StackPanel>
  </DockPanel>
</Border>
"@
        $card = [Windows.Markup.XamlReader]::Parse($x)
        $b = New-Object Windows.Controls.Button
        $b.Style = $window.FindResource($(if ($j.Safe) { 'Btn' } else { 'BtnGhost' }))
        $b.Padding = '14,7'; $b.Content = 'Limpar'; $b.Tag = $j
        $b.Add_Click({ param($s) Start-Run @($s.Tag.Ids) ([bool]$ui.ChkRestore.IsChecked) 'tasks' "Liberar espaço: $($s.Tag.Title)"; $script:SpaceStale = $true })
        [void]$card.Child.Children[1].Children.Add($b)
        [void]$ui.PanelJunk.Children.Add($card)
    }

    # coisas escondidas
    $ui.PanelHidden.Children.Clear()
    $ui.SecHidden.Visibility = if ($r.Hidden) { 'Visible' } else { 'Collapsed' }
    $colors = @{ docker = '#38BDF8'; wsl = '#F5A524'; vm = '#A78BFA'; mc = '#4ADE80'; cache = '#F472B6'; log = '#F87171'; isoext = '#60A5FA'; restore = '#22D3EE' }
    foreach ($h in $r.Hidden) {
        $age = Format-Age $h.Date
        $sub = $h.Desc + $(if ($age) { "  ·  Mexido pela última vez $age." } else { '' })
        $row = New-SpaceRow $h.Glyph $colors[$h.Kind] $h.Title $sub (Format-Size $h.Size) -Wrap
        switch ($h.Kind) {
            'docker'  { $d = Get-UninstallEntry 'Docker Desktop'
                        if ($d) { [void](Add-RowButton $row 'E74D' 'Desinstalar Docker' { param($s) Invoke-UninstallApp $s.Tag } $d) } }
            'wsl'     { [void](Add-RowButton $row 'E8C8' 'Copiar comando' { param($s) Copy-WslCommand $s.Tag.Extra } $h) }
            'cache'   { [void](Add-RowButton $row 'E74D' 'Limpar' { param($s) if (Invoke-ClearCache $s.Tag) { $ui.PanelHidden.Children.Remove($s.Parent.Parent.Parent) } } $h 'Btn') }
            'log'     { [void](Add-RowButton $row 'E74D' 'Apagar' { param($s) if (Invoke-DeleteLog $s.Tag) { $ui.PanelHidden.Children.Remove($s.Parent.Parent.Parent) } } $h 'Btn') }
            'restore' { [void](Add-RowButton $row 'E713' 'Configurar' { param($s) Start-Process "$env:windir\System32\SystemPropertiesProtection.exe" } $h) }
            { 'vm', 'isoext' -contains $_ } {
                if (Test-CanDelete $h.Path) { [void](Add-RowButton $row 'E74D' 'Apagar' { param($s) if (Invoke-DeleteItem $s.Tag.Path $s.Tag.Size) { $ui.PanelHidden.Children.Remove($s.Parent.Parent.Parent) } } $h) }
            }
        }
        if ($h.Kind -ne 'restore') {
            [void](Add-RowButton $row 'E8DA' 'Abrir pasta' { param($s) if (Test-Path -LiteralPath $s.Tag.Path -PathType Leaf) { Start-Process explorer.exe "/select,`"$($s.Tag.Path)`"" } else { Start-Process explorer.exe "`"$($s.Tag.Path)`"" } } $h)
        }
        [void]$ui.PanelHidden.Children.Add($row)
    }

    # arquivos grandes (10 de cada vez)
    $script:BigAll = @($r.Big)
    $script:BigShown = 10
    Render-BigFiles

    # programas e jogos
    $ui.PanelBigApps.Children.Clear()
    $max = [double](@($r.Apps | ForEach-Object Size) | Measure-Object -Maximum).Maximum
    foreach ($a in $r.Apps) {
        $isGame = 'Steam', 'Epic', 'Jogo' -contains $a.Kind
        $kindTxt = switch ($a.Kind) { 'Steam' { 'Jogo da Steam' } 'Epic' { 'Jogo da Epic' } 'Jogo' { 'Jogo' } default { 'Programa' } }
        $row = New-SpaceRow $(if ($isGame) { 'E7FC' } else { 'E71D' }) $(if ($isGame) { '#38BDF8' } else { '#A78BFA' }) $a.Name $kindTxt (Format-Size $a.Size) ($a.Size / [math]::Max(1.0, $max))
        [void](Add-RowButton $row 'E74D' 'Desinstalar' { param($s) Invoke-UninstallApp $s.Tag } $a)
        [void]$ui.PanelBigApps.Children.Add($row)
    }

    # pastas da raiz
    $script:FolderStack.Clear()
    $script:FolderCache["$($r.Drive)\"] = $r.Folders
    Render-Folders "$($r.Drive)\" $r.Folders
}

function Render-Folders([string]$Path, $Items) {
    $ui.PanelFolders.Children.Clear()
    $ui.BtnFolderUp.Visibility = if ($script:FolderStack.Count) { 'Visible' } else { 'Collapsed' }
    $total = [int64](@($Items | ForEach-Object Size) | Measure-Object -Sum).Sum
    $ui.TxtFolderPath.Text = "$Path  ·  $(Format-Size $total)  ·  clique numa pasta para ver o que tem dentro"
    $max = [double](@($Items | ForEach-Object Size) | Measure-Object -Maximum).Maximum
    foreach ($it in ($Items | Where-Object { $_.Size -ge 1MB } | Select-Object -First 40)) {
        $pct = if ($total) { '{0:N0}% desta pasta' -f (100.0 * $it.Size / $total) } else { '' }
        $row = New-SpaceRow $(if ($it.IsDir) { 'E8B7' } else { Get-FileGlyph $it.Name }) $(if ($it.IsDir) { '#F5A524' } else { '#38BDF8' }) $it.Name $pct (Format-Size $it.Size) ($it.Size / [math]::Max(1.0, $max))
        if ($it.IsDir) {
            $row.Cursor = 'Hand'; $row.Tag = $it.Path
            # os botões da linha tratam o próprio clique, então isso só dispara clicando no resto da linha
            $row.Add_MouseLeftButtonUp({ param($s) Open-SpaceFolder $s.Tag })
            [void](Add-RowButton $row 'E8A7' 'Abrir no Explorador' { param($s) Start-Process explorer.exe "`"$($s.Tag.Path)`"" } $it)
        } else {
            [void](Add-RowButton $row 'E8DA' 'Mostrar' { param($s) Start-Process explorer.exe "/select,`"$($s.Tag.Path)`"" } $it)
        }
        if (Test-CanDelete $it.Path) {
            [void](Add-RowButton $row 'E74D' 'Apagar' { param($s) if (Invoke-DeleteItem $s.Tag.Path $s.Tag.Size) { $ui.PanelFolders.Children.Remove($s.Parent.Parent.Parent) } } $it)
        }
        [void]$ui.PanelFolders.Children.Add($row)
    }
}

function Open-SpaceFolder([string]$Path) {
    if ($sync.UpdateBusy -and $sync.UpdateDone) { Complete-UpdateCheck }
    if ($sync.FpsBusy) {
        $ui.FpsInfo.Text = $sync.FpsStatus; $ui.StatusText.Text = $sync.FpsStatus
        if ($sync.FpsDone) { Complete-FpsTest }
    }
    if ($sync.DiskBusy) { return }
    $current = if ($script:FolderStack.Count) { $script:FolderStack[$script:FolderStack.Count - 1] } else { "$($script:SpaceDrive)\" }
    if ($current -eq $Path) { return }
    [void]$script:FolderStack.Add($Path)
    if ($script:FolderCache.ContainsKey($Path)) { Render-Folders $Path $script:FolderCache[$Path] } else { Start-DiskScan $script:SpaceDrive $Path }
}

# ---------------------------------------------------------------- teste de FPS (PresentMon, da Intel)
# O PresentMon lê os quadros pelo próprio Windows (ETW): não toca no jogo, então não mexe com anti-cheat.
$Global:FpsFile = Join-Path $env:ProgramData 'TurboPC\fps.json'

# Analisa o CSV do PresentMon (colunas 1.x): pega o programa com mais quadros e calcula FPS médio e 1% baixo
function Get-FpsFromCsv([string]$Path) {
    $rows = @(Import-Csv -LiteralPath $Path)
    if (-not $rows) { return $null }
    $col = @('MsBetweenPresents', 'FrameTime') | Where-Object { $rows[0].PSObject.Properties.Name -contains $_ } | Select-Object -First 1
    if (-not $col) { return $null }
    $skip = '^(dwm|explorer|TurboPC.*|PresentMon.*|powershell|chrome|msedge|firefox|opera|brave|Discord|Spotify|steamwebhelper|EpicWebHelper|ShellExperienceHost|SearchHost|StartMenuExperienceHost|TextInputHost)\.exe$'
    $g = $rows | Where-Object { $_.Application -and $_.Application -notmatch $skip } | Group-Object Application | Sort-Object Count -Descending | Select-Object -First 1
    if (-not $g) { return $null }
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $ms = @($g.Group | ForEach-Object { $v = 0.0; if ([double]::TryParse($_.$col, [Globalization.NumberStyles]::Float, $inv, [ref]$v)) { $v } } | Where-Object { $_ -gt 0 -and $_ -lt 1000 } | Sort-Object)
    if ($ms.Count -lt 30) { return $null }
    $sum = [double](($ms | Measure-Object -Sum).Sum)
    $p99 = $ms[[int][math]::Floor(0.99 * ($ms.Count - 1))]
    [pscustomobject]@{
        Game = ($g.Name -replace '\.exe$', '' -replace '(-Win64)?-Shipping$', '' -replace '_x64$', '')
        Exe = $g.Name; Avg = [math]::Round(1000.0 * $ms.Count / $sum, 1); Low1 = [math]::Round(1000.0 / $p99, 1)
        Frames = $ms.Count; Seconds = [math]::Round($sum / 1000, 1); Date = (Get-Date).ToString('s')
    }
}

$fpsWorker = {
    param($sync, $Delay, $Seconds, $OutFile, $Winget, $Parser)
    function Find-PresentMon {
        foreach ($root in "$env:ProgramFiles\WinGet\Packages", "$env:LOCALAPPDATA\Microsoft\WinGet\Packages") {
            $f = Get-ChildItem -Path $root -Filter 'PresentMon*.exe' -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch 'Service' } | Select-Object -First 1
            if ($f) { return $f.FullName }
        }
        $null
    }
    function Run-Hidden([string]$Exe, [string]$Arguments) {
        $psi = New-Object Diagnostics.ProcessStartInfo $Exe, $Arguments
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $p = [Diagnostics.Process]::Start($psi)
        [pscustomobject]@{ Proc = $p; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync() }
    }
    try {
        . ([scriptblock]::Create($Parser))
        $exe = Find-PresentMon
        if (-not $exe) {
            if (-not $Winget) { $sync.FpsError = 'O medidor precisa do winget para ser baixado. Veja a aba Programas > Instalar programas.'; return }
            $sync.FpsStatus = 'Baixando o medidor de FPS da Intel (só na primeira vez)...'
            $base = 'install --id Intel.PresentMon.Console -e --source winget --silent --accept-package-agreements --accept-source-agreements'
            $j = Run-Hidden $Winget "$base --scope machine --disable-interactivity"; $j.Proc.WaitForExit()
            $exe = Find-PresentMon
            if (-not $exe) { $j = Run-Hidden $Winget $base; $j.Proc.WaitForExit(); $exe = Find-PresentMon }
            if (-not $exe) { $sync.FpsError = 'Não foi possível baixar o medidor (PresentMon). Confira a internet e tente de novo.'; return }
        }
        for ($i = [int]$Delay; $i -gt 0; $i--) { $sync.FpsStatus = "Volte para o jogo: a medição começa em $i s"; Start-Sleep -Seconds 1 }
        [System.Media.SystemSounds]::Exclamation.Play()
        Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue
        $args2 = "--output_file `"$OutFile`" --timed $Seconds --terminate_after_timed --stop_existing_session --no_console_stats --v1_metrics --session_name TurboPC_FPS"
        $j = Run-Hidden $exe $args2
        $t0 = [datetime]::Now
        while (-not $j.Proc.HasExited) {
            $left = [int]($Seconds - ([datetime]::Now - $t0).TotalSeconds)
            $sync.FpsStatus = if ($left -gt 0) { "Medindo o FPS... faltam $left s (continue jogando)" } else { 'Terminando a medição...' }
            if (([datetime]::Now - $t0).TotalSeconds -gt $Seconds + 40) { try { $j.Proc.Kill() } catch {}; break }
            Start-Sleep -Milliseconds 500
        }
        [System.Media.SystemSounds]::Asterisk.Play()
        if (-not (Test-Path -LiteralPath $OutFile)) {
            $err = "$($j.Err.Result) $($j.Out.Result)".Trim()
            $sync.FpsError = "O medidor não gerou resultado. $(if ($err) { $err.Substring(0, [math]::Min(300, $err.Length)) })"
            return
        }
        $r = Get-FpsFromCsv $OutFile
        if (-not $r) { $sync.FpsError = 'Nenhum jogo foi detectado durante a medição. Deixe o jogo aberto e na tela (não minimizado) enquanto mede.'; return }
        $sync.FpsResult = $r
    } catch {
        $sync.FpsError = $_.Exception.Message
    } finally {
        $sync.FpsDone = $true
    }
}

function Get-FpsHistory {
    # no PowerShell 5 o ConvertFrom-Json devolve a lista inteira como um item só: o ForEach-Object desmonta
    try { if (Test-Path $Global:FpsFile) { return @(Get-Content $Global:FpsFile -Raw -Encoding UTF8 | ConvertFrom-Json | ForEach-Object { $_ }) } } catch {}
    @()
}

# Guarda a medição nova e devolve as anteriores
function Add-FpsHistory($r) {
    $hist = @(Get-FpsHistory)
    try {
        New-Item -ItemType Directory -Path (Split-Path $Global:FpsFile) -Force | Out-Null
        ConvertTo-Json -InputObject @(@($hist) + @($r) | Select-Object -Last 100) -Depth 3 | Set-Content -Path $Global:FpsFile -Encoding UTF8
    } catch {}
    $hist
}

function Start-FpsTest {
    if ($sync.UpdateBusy -and $sync.UpdateDone) { Complete-UpdateCheck }
    if ($sync.FpsBusy) { return }
    $msg = "Como funciona:`n`n1. Abra o jogo e vá para um lugar que dê para repetir depois (no Valorant, o The Range).`n2. Clique em OK e volte para o jogo.`n3. Em 10 segundos começa a medição, que dura 30 segundos. Você ouve um aviso sonoro no começo e no fim.`n4. Continue jogando normalmente nesse tempo.`n`nMeça antes e depois de otimizar, no mesmo lugar, para comparar. Na primeira vez o TurboPC baixa o medidor da Intel (PresentMon)."
    if ((Show-Msg $msg 'OKCancel' 'Information') -ne 'OK') { return }
    $sync.FpsBusy = $true; $sync.FpsDone = $false; $sync.FpsResult = $null; $sync.FpsError = $null; $sync.FpsStatus = 'Preparando...'
    $ui.BtnFps.IsEnabled = $false
    $parser = (Get-Item function:Get-FpsFromCsv).ScriptBlock.Ast.Extent.Text
    $out = Join-Path $env:ProgramData 'TurboPC\fps_ultima_medicao.csv'
    New-Item -ItemType Directory -Path (Split-Path $out) -Force | Out-Null
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($fpsWorker.ToString()).AddArgument($sync).AddArgument(10).AddArgument(30).AddArgument($out).AddArgument((Find-Winget)).AddArgument($parser)
    $script:fpsJob = @{ PS = $ps; H = $ps.BeginInvoke() }
}

function Complete-FpsTest {
    $sync.FpsBusy = $false
    try { [void]$script:fpsJob.PS.EndInvoke($script:fpsJob.H); $script:fpsJob.PS.Runspace.Dispose(); $script:fpsJob.PS.Dispose() } catch {}
    $ui.BtnFps.IsEnabled = $true
    if ($sync.FpsError -or -not $sync.FpsResult) {
        $ui.FpsInfo.Text = "Não deu para medir: $($sync.FpsError)"
        $ui.StatusText.Text = 'Teste de FPS não concluído.'
        return
    }
    $r = $sync.FpsResult
    $hist = @(Add-FpsHistory $r)
    Write-TLog ("Teste de FPS: {0} | média {1} | 1% baixo {2} | {3} quadros em {4} s" -f $r.Game, $r.Avg, $r.Low1, $r.Frames, $r.Seconds) 'OK'
    $ui.StatusText.Text = "Teste de FPS concluído: $($r.Game), $([int]$r.Avg) FPS."
    Render-FpsResult $r $hist
}

# Mostra o resultado e compara com a medição anterior do mesmo jogo; se caiu depois de uma otimização, oferece desfazer
function Render-FpsResult($r, $hist) {
    $ui.FpsResult.Children.Clear()
    $prev = @($hist | Where-Object { $_.Game -eq $r.Game -and [datetime]$_.Date -lt [datetime]$r.Date }) | Select-Object -Last 1
    $line = "<StackPanel xmlns=""http://schemas.microsoft.com/winfx/2006/xaml/presentation"" Orientation=""Horizontal"" Margin=""0,2,0,0""><TextBlock Text=""$(Esc $r.Game)"" FontSize=""13"" Foreground=""#8A91A3"" VerticalAlignment=""Bottom"" Margin=""0,0,14,3""/><TextBlock Text=""$([int]$r.Avg)"" FontSize=""30"" FontWeight=""Bold"" Foreground=""White""/><TextBlock Text="" FPS médio"" FontSize=""13"" Foreground=""#C9CFDB"" VerticalAlignment=""Bottom"" Margin=""4,0,18,5""/><TextBlock Text=""$([int]$r.Low1)"" FontSize=""20"" FontWeight=""SemiBold"" Foreground=""#E6E8EE"" VerticalAlignment=""Bottom"" Margin=""0,0,0,2""/><TextBlock Text="" no 1% mais baixo"" FontSize=""13"" Foreground=""#8A91A3"" VerticalAlignment=""Bottom"" Margin=""4,0,0,5""/></StackPanel>"
    [void]$ui.FpsResult.Children.Add([Windows.Markup.XamlReader]::Parse($line))

    $text = ''; $color = '#8A91A3'; $undoRun = $null
    if (-not $prev) {
        $text = 'Primeira medição deste jogo. Depois de otimizar, meça de novo no mesmo lugar para comparar.'
    } else {
        $diff = 100.0 * ($r.Avg - $prev.Avg) / [math]::Max(1.0, $prev.Avg)
        $run = @(Get-UndoRuns | Where-Object { -not $_.Undone -and [datetime]$_.Date -gt [datetime]$prev.Date -and [datetime]$_.Date -lt [datetime]$r.Date }) | Select-Object -First 1
        $what = if ($run) { "depois da otimização '$($run.Label)' de $(([datetime]$run.Date).ToString('dd/MM HH:mm'))" } else { "comparado com a medição de $(([datetime]$prev.Date).ToString('dd/MM HH:mm'))" }
        $nums = "$([int]$prev.Avg) → $([int]$r.Avg) FPS ($('{0:+0.0;-0.0}' -f $diff)%)"
        if ($diff -ge 3) { $text = "Melhorou: $nums $what."; $color = '#4ADE80' }
        elseif ($diff -gt -3) { $text = "Ficou igual: $nums $what. Até 3% para cima ou para baixo é variação normal entre medições."; $color = '#C9CFDB' }
        elseif ($diff -gt -6) { $text = "Caiu um pouco: $nums $what. Pode ser variação; meça de novo no mesmo lugar para confirmar."; $color = '#F5A524' }
        else { $text = "O FPS caiu: $nums $what."; $color = '#F87171'; $undoRun = $run }
    }
    # jogo travado no limite de FPS (V-Sync ou limite do próprio jogo): a comparação perde o sentido
    $caps = @(30, 60, 75, 120, 144, 165, 240, 360) + @($script:MonitorHz | Where-Object { $_ })
    $cap = $caps | Where-Object { [math]::Abs($r.Avg - $_) -le ($_ * 0.02) } | Select-Object -First 1
    if ($cap) { $text += " Parece que o jogo está limitado em $cap FPS (V-Sync ou limite do jogo): para comparar o desempenho, tire o limite antes de medir." }
    $tb = New-Object Windows.Controls.TextBlock
    $tb.Text = $text; $tb.Foreground = $color; $tb.FontSize = 12.8; $tb.TextWrapping = 'Wrap'; $tb.Margin = '0,6,0,0'
    [void]$ui.FpsResult.Children.Add($tb)
    if ($undoRun) {
        $b = New-Object Windows.Controls.Button
        $b.Style = $window.FindResource('Btn'); $b.Background = '#B4374A'; $b.HorizontalAlignment = 'Left'; $b.Margin = '0,10,0,0'; $b.Padding = '14,8'
        $b.Content = "Desfazer a otimização '$($undoRun.Label)'"
        $b.Tag = $undoRun
        $b.Add_Click({ param($s) Invoke-Undo $s.Tag })
        [void]$ui.FpsResult.Children.Add($b)
    }
    $ui.FpsInfo.Text = "Medido em $(([datetime]$r.Date).ToString("dd/MM 'às' HH:mm")): $($r.Frames) quadros em $($r.Seconds) s."
}

# ---------------------------------------------------------------- por que o PC está lento (só leitura)
$slowWorker = {
    param($sync, $Motor, $Relatorio, $Versao)
    try {
        $AppVersion = $Versao
        . ([scriptblock]::Create($Motor))
        . ([scriptblock]::Create($Relatorio))
        # a medição roda sozinha, para as outras verificações não pesarem no resultado
        $sync.SlowStatus = 'Medindo por 1 minuto. Use o PC normalmente, do jeito que ele fica lento...'
        $lentidao = @(Invoke-Verificacoes -Ids lentidao -LimiteGeral 150)
        $sync.SlowStatus = 'Conferindo disco, desligamentos, internet, atualizações e proteção...'
        $resto = @(Invoke-Verificacoes)
        $todos = $lentidao + $resto
        $sync.SlowHtml = New-RelatorioHtml -Resultados $todos -Pc (Get-PcRelatorio)
        $graves = @($resto | Where-Object { $_.Estado -eq 'urgente' })
        $sync.SlowText = "$($lentidao[0].Texto).$(if ($graves.Count) { " Também achamos: $(($graves | ForEach-Object { $_.Texto }) -join '; ')." }) Os detalhes estão no relatório."
    } catch { $sync.SlowError = $_.Exception.Message }
    finally { $sync.SlowDone = $true }
}

function Start-SlowTest {
    if ($sync.SlowBusy) { return }
    $sync.SlowBusy = $true; $sync.SlowDone = $false; $sync.SlowHtml = $null; $sync.SlowText = $null; $sync.SlowError = $null; $sync.SlowStatus = 'Preparando...'
    $ui.BtnSlow.IsEnabled = $false
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($slowWorker.ToString()).AddArgument($sync).AddArgument($DiagLibrary.ToString()).AddArgument($RelatorioLibrary.ToString()).AddArgument($AppVersion)
    $script:slowJob = @{ PS = $ps; H = $ps.BeginInvoke() }
}

function Complete-SlowTest {
    $sync.SlowBusy = $false
    try { [void]$script:slowJob.PS.EndInvoke($script:slowJob.H); $script:slowJob.PS.Runspace.Dispose(); $script:slowJob.PS.Dispose() } catch {}
    $ui.BtnSlow.IsEnabled = $true
    $ui.StatusText.Text = 'Pronto.'
    if ($sync.SlowError -or -not $sync.SlowHtml) {
        $ui.SlowInfo.Text = "Não deu para medir: $($sync.SlowError)"
        return
    }
    $ui.SlowInfo.Text = $sync.SlowText
    Write-TLog "Por que está lento: $($sync.SlowText)" 'OK'
    $nome = 'Lentidao_TurboPC_{0}.html' -f (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss')
    $pasta = Join-Path $env:ProgramData 'TurboPC\relatorios'
    try {
        New-Item -ItemType Directory -Path $pasta -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $pasta $nome), $sync.SlowHtml, (New-Object Text.UTF8Encoding $true))
        $arquivo = Join-Path (Get-UserDesktop) $nome
        try { [IO.File]::WriteAllText($arquivo, $sync.SlowHtml, (New-Object Text.UTF8Encoding $true)) } catch { $arquivo = Join-Path $pasta $nome }
        Start-Process $arquivo
    } catch { $ui.SlowInfo.Text = "$($sync.SlowText) Não deu para salvar o relatório: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------- instalar programas (winget / Chocolatey)
# o catálogo ($AppCatalog) fica em src\dados\base.ps1
$script:AppBoxes = @{}
$script:AppCards = @()
$script:AppsLoaded = $false

function Find-Choco {
    $c = Get-Command choco.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    if (Test-Path "$env:ProgramData\chocolatey\bin\choco.exe") { return "$env:ProgramData\chocolatey\bin\choco.exe" }
    $null
}

function Get-InstalledNames {
    $u = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    @(Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*", "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
                       "Registry::HKEY_USERS\*\$u" -ErrorAction SilentlyContinue | Where-Object DisplayName | ForEach-Object DisplayName)
}

function Update-PkgStatus {
    $ui.TxtWinget.Text = if ($script:Winget) { '✔  winget disponível' } else { '✖  winget não encontrado. Clique em "Instalar winget" (Instalador de Aplicativo da Microsoft Store).' }
    $ui.TxtWinget.Foreground = if ($script:Winget) { '#4ADE80' } else { '#F87171' }
    $ui.TxtChoco.Text = if ($script:Choco) { '✔  Chocolatey disponível' } else { '•  Chocolatey não instalado (opcional: serve de reserva quando o winget falha)' }
    $ui.TxtChoco.Foreground = if ($script:Choco) { '#4ADE80' } else { '#8A91A3' }
    $ui.BtnInstallChoco.Visibility = if ($script:Choco -or -not $script:Winget) { 'Collapsed' } else { 'Visible' }
    $ui.BtnGetWinget.Visibility = if ($script:Winget) { 'Collapsed' } else { 'Visible' }
}

function Update-AppSel {
    $n = @($script:AppBoxes.Values | Where-Object { $_.IsChecked }).Count
    $ui.TxtAppSel.Text = if ($n) { "$n programa(s) marcado(s)." } else { 'Nenhum programa marcado.' }
}

function Load-Apps {
    $script:AppsLoaded = $true
    $script:Winget = Find-Winget
    $script:Choco  = Find-Choco
    Update-PkgStatus
    $installed = Get-InstalledNames
    $ui.PanelApps.Children.Clear()
    $script:AppBoxes = @{}
    $script:AppCards = @()
    foreach ($grp in ($AppCatalog | Group-Object Cat)) {
        $hdr = New-Object Windows.Controls.TextBlock
        $hdr.Text = $grp.Name.ToUpper(); $hdr.FontSize = 11.5; $hdr.FontWeight = 'SemiBold'; $hdr.Foreground = '#7C849A'; $hdr.Margin = '2,6,0,10'
        [void]$ui.PanelApps.Children.Add($hdr)
        $grid = New-Object Windows.Controls.Primitives.UniformGrid
        $grid.Columns = 3; $grid.Margin = '0,0,-10,10'
        [void]$ui.PanelApps.Children.Add($grid)
        foreach ($a in $grp.Group) {
            $isIn = $a.Match -and ($installed -match $a.Match)
            # embaixo da descrição: na linha do título não cabe com 3 colunas
            $pill = if ($isIn) { '<TextBlock Text="&#x2714;  Instalado" FontSize="11.5" Foreground="#4ADE80" FontWeight="SemiBold" Margin="0,5,0,0"/>' } else { '' }
            $glyph = if ($AppIcons[$a.Cat]) { $AppIcons[$a.Cat] } else { 'E71D' }
            $card = [Windows.Markup.XamlReader]::Parse((New-IconCardXaml $glyph '#8B7CFF' (Esc $a.Name) '' (Esc $a.Desc) $pill '0,0,10,10'))
            $cb = $card.Child
            $cb.Style = $window.FindResource('ToggleRight')
            $cb.Tag = $a
            $cb.Add_Checked({ Update-AppSel })
            $cb.Add_Unchecked({ Update-AppSel })
            $script:AppBoxes[$a.Id] = $cb
            $script:AppCards += [pscustomobject]@{ Card = $card; App = $a; Header = $hdr; Grid = $grid }
            [void]$grid.Children.Add($card)
        }
    }
    Update-AppSel
    Filter-Apps
}

function Filter-Apps {
    $q = $ui.TxtAppSearch.Text.Trim()
    $ui.TxtAppHint.Visibility = if ($q) { 'Collapsed' } else { 'Visible' }
    foreach ($c in $script:AppCards) {
        $show = (-not $q) -or ("$($c.App.Name) $($c.App.Desc) $($c.App.Cat)" -like "*$q*")
        $c.Card.Visibility = if ($show) { 'Visible' } else { 'Collapsed' }
    }
    foreach ($g in ($script:AppCards | Group-Object { $_.Header.GetHashCode() })) {
        $any = @($g.Group | Where-Object { $_.Card.Visibility -eq 'Visible' }).Count -gt 0
        $g.Group[0].Header.Visibility = if ($any) { 'Visible' } else { 'Collapsed' }
        $g.Group[0].Grid.Visibility   = if ($any) { 'Visible' } else { 'Collapsed' }
    }
}

$appWorker = {
    param($sync, $apps, $action, $useChoco, $winget, $choco, $logFile)
    function Log([string]$Message, [string]$Level = 'INFO') {
        $line = '[{0}] {1,-4} {2}' -f (Get-Date -Format 'HH:mm:ss'), $Level, $Message
        try { Add-Content -Path $logFile -Value $line -Encoding UTF8 } catch {}
        $sync.Queue.Enqueue($line)
    }
    # roda sem abrir janela e joga a saída no log, sem as barras de progresso
    function Run([string]$Exe, [string]$Arguments) {
        $psi = New-Object Diagnostics.ProcessStartInfo $Exe, $Arguments
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
        $p = [Diagnostics.Process]::Start($psi)
        $err = $p.StandardError.ReadToEndAsync()
        while ($null -ne ($line = $p.StandardOutput.ReadLine())) {
            $t = $line.Trim()
            if ($t.Length -lt 3 -or $t -match '[█▒]|^[-\\|/]+$|\d+(\.\d+)?\s*[KMG]B\s*/\s*\d') { continue }
            Log "    $t"
        }
        $p.WaitForExit()
        if ($err.Result.Trim()) { Log "    $($err.Result.Trim())" 'WARN' }
        return $p.ExitCode
    }
    function Run-Winget([string]$Arguments) {
        $c = Run $winget "$Arguments --accept-source-agreements --disable-interactivity"
        # winget antigo não conhece --disable-interactivity
        if ($c -eq -1978335230) { $c = Run $winget "$Arguments --accept-source-agreements" }
        return $c
    }
    $okCodes = 0, 3010, 1641, -1978335189, -1978335135   # sucesso, pedir reinício, já instalado/atualizado
    $ok = 0; $fail = 0
    try {
        if ($action -eq 'upgrade') {
            if ($winget) {
                $sync.Current = 'Atualizando programas pelo winget...'
                Log '> Atualizando todos os programas (winget)' 'STEP'
                $c = Run-Winget 'upgrade --all --silent --accept-package-agreements'
                if ($okCodes -contains $c) { $ok++; Log '  winget: atualização concluída' 'OK' } else { $fail++; Log "  winget terminou com código $c" 'WARN' }
            }
            if ($useChoco -and $choco) {
                $sync.Progress = 50
                $sync.Current = 'Atualizando programas pelo Chocolatey...'
                Log '> Atualizando todos os programas (Chocolatey)' 'STEP'
                $c = Run $choco 'upgrade all -y --no-progress'
                if ($okCodes -contains $c) { $ok++; Log '  Chocolatey: atualização concluída' 'OK' } else { $fail++; Log "  Chocolatey terminou com código $c" 'WARN' }
            }
        } else {
            $verb = if ($action -eq 'uninstall') { 'Desinstalando' } else { 'Instalando' }
            for ($i = 0; $i -lt $apps.Count; $i++) {
                $a = $apps[$i]
                $sync.Progress = [int](100 * $i / $apps.Count)
                $sync.Current = "$verb $($a.Name) ($($i + 1) de $($apps.Count))"
                Log "> $verb $($a.Name)" 'STEP'
                $done = $false
                if ($winget -and $a.Winget) {
                    if ($action -eq 'uninstall') { $c = Run-Winget "uninstall --id $($a.Winget) -e --silent" }
                    else {
                        # para todos os usuários do PC: com a senha de admin do técnico, "só para este usuário" instalaria na conta do técnico
                        $install = "install --id $($a.Winget) -e --source $($a.Source) --silent --accept-package-agreements"
                        $c = Run-Winget "$install --scope machine"
                        if ($okCodes -notcontains $c) { Log '  o programa não instala para todos os usuários; tentando só para este usuário...'; $c = Run-Winget $install }
                    }
                    if ($okCodes -contains $c) { $done = $true } else { Log "  winget não conseguiu (código $c)" 'WARN' }
                }
                if (-not $done -and $useChoco -and $a.Choco) {
                    if (-not $choco -and (Test-Path "$env:ProgramData\chocolatey\bin\choco.exe")) { $choco = "$env:ProgramData\chocolatey\bin\choco.exe" }
                    if ($choco) {
                        Log '  tentando pelo Chocolatey...'
                        $c = Run $choco "$(if ($action -eq 'uninstall') { 'uninstall' } else { 'install' }) $($a.Choco) -y --no-progress"
                        if ($okCodes -contains $c) { $done = $true } else { Log "  Chocolatey não conseguiu (código $c)" 'WARN' }
                    }
                }
                if ($done) { $ok++; Log "  $($a.Name): pronto" 'OK' } else { $fail++; Log "  $($a.Name): não foi possível" 'ERRO' }
            }
        }
    } catch {
        Log "Erro: $($_.Exception.Message)" 'ERRO'
    } finally {
        $sync.AppOk = $ok; $sync.AppFail = $fail
        $sync.Progress = 100
        $sync.Done = $true
    }
}

function Start-AppJob([string]$Action, [object[]]$Apps) {
    if ($sync.Running) { return }
    $useChoco = [bool]$ui.ChkChoco.IsChecked
    if (-not $script:Winget -and -not ($useChoco -and $script:Choco)) {
        Show-Msg 'O winget não foi encontrado neste PC. Clique em "Instalar winget" para instalar o Instalador de Aplicativo pela Microsoft Store e tente de novo.' 'OK' 'Warning' | Out-Null
        return
    }
    if ($Action -ne 'upgrade') {
        if (-not $Apps) { Show-Msg 'Marque pelo menos um programa.' 'OK' 'Warning' | Out-Null; return }
        $verb = if ($Action -eq 'uninstall') { 'desinstalados' } else { 'instalados' }
        $names = ($Apps | ForEach-Object { "  •  $($_.Name)" }) -join "`n"
        $r = Show-Msg "Serão $verb $(@($Apps).Count) programa(s):`n`n$names`n`nPode demorar alguns minutos, dependendo da internet. Continuar?" 'YesNo' 'Question'
    } else {
        $r = Show-Msg "Atualizar todos os programas do PC que tenham versão nova?`n`nFeche os programas abertos antes. Pode demorar bastante." 'YesNo' 'Question'
    }
    if ($r -ne 'Yes') { return }
    $sync.Done = $false; $sync.Running = $true; $sync.Progress = 0; $sync.Mode = 'apps'; $sync.Current = ''
    Set-Busy $true
    $ui.Tabs.SelectedItem = $ui.TabLog
    Start-Worker $appWorker @($sync, [object[]]@($Apps), $Action, $useChoco, $script:Winget, $script:Choco, $Global:TLogFile)
}

# ---------------------------------------------------------------- execução em segundo plano
function Start-Worker([scriptblock]$Script, [object[]]$Arguments) {
    $rs = [runspacefactory]::CreateRunspace()
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript($Script.ToString())
    foreach ($a in $Arguments) { [void]$ps.AddArgument($a) }
    $script:job = @{ PS = $ps; Handle = $ps.BeginInvoke() }
}

$worker = {
    param($sync, $libText, $ids, $makeRP, $logFile, $label, $undoFile)
    try {
        $Global:TLogFile = $logFile
        $Global:TQueue   = $sync.Queue
        . ([scriptblock]::Create($libText))
        $progress = { param($p, $n) $sync.Progress = $p; $sync.Current = $n }
        if ($undoFile) { Undo-TRun -File $undoFile -OnProgress $progress }
        else { Invoke-TTasks -Ids $ids -RestorePoint:$makeRP -OnProgress $progress -Label $label }
        $sync.Freed = $Global:TotalFreed
    } catch {
        $sync.Queue.Enqueue("[ERRO] $($_.Exception.Message)")
    } finally {
        $sync.Done = $true
    }
}

function Set-Busy([bool]$Busy) {
    foreach ($b in @($script:ModeButtons) + @($script:UndoButtons)) { if ($b) { $b.IsEnabled = -not $Busy } }
    foreach ($n in 'BtnRun','BtnRec','BtnRecGame','BtnNone','BtnRestore','BtnSaveStartup',
                   'AllLimpeza','AllDesempenho','AllPrivacidade','AllJogos','AllAjustes','AllReparo',
                   'BtnInstall','BtnUninstall','BtnUpgradeAll','BtnInstallChoco') {
        $ui[$n].IsEnabled = -not $Busy
    }
    foreach ($cb in $script:CheckMap.Values) { $cb.IsEnabled = -not $Busy }
}

# ---------------------------------------------------------------- janela de revisão
# os extras de cada modo vêm de Get-ModeExtras (biblioteca de tarefas)

function Add-ReviewHeader($List, [string]$Glyph, [string]$Color, [string]$Text, [string]$Sub = '') {
    $subXaml = if ($Sub) { "<TextBlock Text=""$(Esc $Sub)"" Foreground=""#8A91A3"" FontSize=""12.3"" TextWrapping=""Wrap"" Margin=""0,3,0,0""/>" } else { '' }
    $x = @"
<StackPanel xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Margin="2,14,0,10">
  <StackPanel Orientation="Horizontal">
    <TextBlock Text="&#x$Glyph;" FontFamily="Segoe MDL2 Assets" FontSize="14" Foreground="$Color" Margin="0,3,10,0"/>
    <TextBlock Text="$(Esc $Text)" FontSize="15" FontWeight="SemiBold" Foreground="#F4F5F9"/>
  </StackPanel>$subXaml
</StackPanel>
"@
    [void]$List.Children.Add([Windows.Markup.XamlReader]::Parse($x))
}

# Mostra o que vai ser aplicado, separado por categoria, e deixa desligar ou somar extras.
# Devolve @{ Ids; Restore } ou $null se cancelar.
function Show-Review([string]$Title, [string]$Subtitle, [string[]]$Ids, [string[]]$Extras = @()) {
    if (-not $Ids) { Show-Msg 'Selecione pelo menos uma otimização.' 'OK' 'Warning' | Out-Null; return $null }
    $Extras = @($Extras | Where-Object { $Ids -notcontains $_ -and $script:CheckMap.ContainsKey($_) })
    $x = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="$(Esc $Title) - TurboPC" Width="800" Height="740" MinWidth="640" MinHeight="480" WindowStartupLocation="CenterOwner"
        Background="#0E1117" FontFamily="Segoe UI" Foreground="#E6E8EE" ShowInTaskbar="False">
  <DockPanel Margin="28,22,28,20">
    <StackPanel DockPanel.Dock="Top" Margin="0,0,0,6">
      <TextBlock Text="$(Esc $Title)" FontSize="24" FontWeight="SemiBold" Foreground="#F4F5F9"/>
      <TextBlock Text="$(Esc $Subtitle)" FontSize="13" Foreground="#8A91A3" TextWrapping="Wrap" Margin="0,4,0,0"/>
    </StackPanel>
    <Border DockPanel.Dock="Bottom" BorderBrush="#1F2430" BorderThickness="0,1,0,0" Padding="0,16,0,0" Margin="0,12,0,0">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
          <Button x:Name="RvCancel" Content="Cancelar" IsCancel="True" Margin="0,0,8,0"/>
          <Button x:Name="RvApply" IsDefault="True"/>
        </StackPanel>
        <CheckBox x:Name="RvRestore" VerticalAlignment="Center">
          <TextBlock Text="Criar ponto de restauração antes" Foreground="#C9CFDB" FontSize="12.5"/>
        </CheckBox>
      </DockPanel>
    </Border>
    <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="RvList" Margin="0,0,14,0"/></ScrollViewer>
  </DockPanel>
</Window>
"@
    $rw = [Windows.Markup.XamlReader]::Parse($x)
    $rw.Owner = $window
    $rw.Resources = $window.Resources
    $list = $rw.FindName('RvList')
    $script:RvApply = $rw.FindName('RvApply')
    $rvRestore = $rw.FindName('RvRestore')
    $rvRestore.Style = $window.FindResource('Toggle')
    $rvRestore.IsChecked = $ui.ChkRestore.IsChecked
    $script:RvApply.Style = $window.FindResource('Btn')
    $rw.FindName('RvCancel').Style = $window.FindResource('BtnGhost')
    $script:RvBoxes = [ordered]@{}
    $refresh = {
        $n = @($script:RvBoxes.Values | Where-Object { $_.IsChecked }).Count
        $script:RvApply.Content = "Aplicar $n otimização(ões)"
        $script:RvApply.IsEnabled = $n -gt 0
    }
    $addCard = {
        param($t, [bool]$On)
        $card = New-TaskCard $t
        $card.Child.IsChecked = $On
        $card.Child.Add_Checked($refresh)
        $card.Child.Add_Unchecked($refresh)
        $script:RvBoxes[$t.Id] = $card.Child
        [void]$list.Children.Add($card)
    }
    foreach ($c in $Categories) {
        $ts = @($TTasks | Where-Object { $_.Cat -eq $c.Name -and $Ids -contains $_.Id })
        if (-not $ts) { continue }
        Add-ReviewHeader $list $c.Glyph $c.Color "$($c.Name)  ·  $($ts.Count)"
        foreach ($t in $ts) { & $addCard $t $true }
    }
    if ($Extras) {
        Add-ReviewHeader $list 'E734' '#F5A524' "Extras opcionais  ·  $($Extras.Count)" 'Ficam de fora do pacote porque têm algum efeito colateral (veja o aviso em laranja de cada um). Ligue os que fizerem sentido para este PC.'
        foreach ($t in ($TTasks | Where-Object { $Extras -contains $_.Id })) { & $addCard $t $false }
    }
    & $refresh
    $script:RvResult = $null
    $script:RvApply.Add_Click({
        $script:RvResult = @{
            Ids     = @($TTasks | Where-Object { $script:RvBoxes.Contains($_.Id) -and $script:RvBoxes[$_.Id].IsChecked } | ForEach-Object Id)
            Restore = [bool]$rvRestore.IsChecked
        }
        $rw.Close()
    })
    [void]$rw.ShowDialog()
    if ($script:RvResult) { $ui.ChkRestore.IsChecked = $script:RvResult.Restore }
    return $script:RvResult
}

# ---------------------------------------------------------------- atualização (releases do GitHub)
# O GitHub Actions publica os .exe a cada tag de versão; o app confere a última release e se troca sozinho.
$UpdateRepo = 'williamesquilino/TurboPC'

$updateWorker = {
    param($sync, $Repo)
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $rel = Invoke-RestMethod "https://api.github.com/repos/$Repo/releases/latest" -UseBasicParsing -TimeoutSec 20 -Headers @{ 'User-Agent' = 'TurboPC' }
        $sync.UpdateInfo = [pscustomobject]@{
            Version = ($rel.tag_name -replace '^v', ''); Notes = "$($rel.body)"; Url = $rel.html_url
            Assets = @($rel.assets | ForEach-Object { [pscustomobject]@{ Name = $_.name; Url = $_.browser_download_url; Size = [int64]$_.size; Digest = "$($_.digest)" } })
        }
    } catch {
        $sync.UpdateError = $_.Exception.Message
    } finally {
        $sync.UpdateDone = $true
    }
}

function Start-UpdateCheck([switch]$Manual) {
    if ($sync.UpdateBusy) { return }
    $script:UpdateManual = [bool]$Manual
    $sync.UpdateBusy = $true; $sync.UpdateDone = $false; $sync.UpdateInfo = $null; $sync.UpdateError = $null
    if ($script:TxtUpdate) { $script:TxtUpdate.Text = 'Procurando...' }
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($updateWorker.ToString()).AddArgument($sync).AddArgument($UpdateRepo)
    $script:updJob = @{ PS = $ps; H = $ps.BeginInvoke() }
}

function Complete-UpdateCheck {
    $sync.UpdateBusy = $false
    try { [void]$script:updJob.PS.EndInvoke($script:updJob.H); $script:updJob.PS.Runspace.Dispose(); $script:updJob.PS.Dispose() } catch {}
    $info = $sync.UpdateInfo
    $newer = $false
    if ($info) { try { $newer = [version]$info.Version -gt [version]$AppVersion } catch {} }
    $script:PendingUpdate = if ($newer) { $info } else { $null }
    if ($newer) {
        $script:TxtUpdate.Text = "Atualizar para v$($info.Version)"
        $script:BtnUpdate.Style = $window.FindResource('Btn'); $script:BtnUpdate.Background = '#10B981'
        $ui.StatusText.Text = "Tem versão nova do TurboPC (v$($info.Version)). Clique em 'Atualizar' na barra lateral."
        if ($script:UpdateManual) { Install-Update $info }
    } else {
        $script:TxtUpdate.Text = 'Procurar atualização'
        if ($script:UpdateManual) {
            if ($info) { Show-Msg "Você já está na versão mais nova (v$AppVersion)." | Out-Null }
            else { Show-Msg "Não deu para procurar atualização agora. Confira a internet.`n`n$($sync.UpdateError)" 'OK' 'Warning' | Out-Null }
        }
    }
}

# Os .exe desta pasta que a release também publica
function Get-AlvosDaAtualizacao($Info, [string]$Pasta) {
    @(Get-ChildItem -LiteralPath $Pasta -Filter 'TurboPC*.exe' -ErrorAction SilentlyContinue | Where-Object { @($Info.Assets.Name) -contains $_.Name })
}

# Baixa, confere o SHA-256 e troca os arquivos, sem tocar em tela nenhuma. Falhou: os atuais continuam.
function Update-Executaveis {
    param($Info, [object[]]$Alvos,
          [scriptblock]$Baixar = { param($url, $destino) Invoke-WebRequest -Uri $url -OutFile $destino -UseBasicParsing -TimeoutSec 120 -Headers @{ 'User-Agent' = 'TurboPC' } })
    $done = @()
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        foreach ($t in $Alvos) {
            $a = $Info.Assets | Where-Object Name -eq $t.Name | Select-Object -First 1
            $new = "$($t.FullName).new"
            $null = & $Baixar $a.Url $new
            if ($a.Digest -match '^sha256:([0-9a-fA-F]{64})$' -and (Get-FileHash -LiteralPath $new -Algorithm SHA256).Hash -ne $Matches[1].ToUpper()) {
                throw "o arquivo $($t.Name) chegou diferente do publicado (SHA-256 não confere)"
            }
            $done += $t
        }
        foreach ($t in $done) {
            Remove-Item -LiteralPath "$($t.FullName).old" -Force -ErrorAction SilentlyContinue
            Rename-Item -LiteralPath $t.FullName -NewName "$($t.Name).old" -ErrorAction Stop
            Rename-Item -LiteralPath "$($t.FullName).new" -NewName $t.Name -ErrorAction Stop
        }
        @{ Ok = $true; Trocados = $done.Count }
    } catch {
        foreach ($t in $Alvos) { Remove-Item -LiteralPath "$($t.FullName).new" -Force -ErrorAction SilentlyContinue }
        @{ Ok = $false; Texto = $_.Exception.Message }
    }
}

# Baixa os .exe novos (conferindo o SHA-256 publicado pelo GitHub), troca os atuais e reinicia.
# O Windows deixa renomear um .exe em uso: o atual vira .old e é apagado na próxima abertura.
function Install-Update($Info) {
    if (-not $IsCompiled) {
        Show-Msg "Tem versão nova (v$($Info.Version)). Como você está usando o TurboPC.ps1, a página da release vai abrir para baixar." | Out-Null
        Start-Process $Info.Url
        return
    }
    $targets = @(Get-AlvosDaAtualizacao $Info (Split-Path $ExePath))
    if (-not $targets) { Start-Process $Info.Url; return }
    $notes = ($Info.Notes -replace '\r', '').Trim()
    if ($notes.Length -gt 700) { $notes = $notes.Substring(0, 700) + '...' }
    $msg = "Versão nova do TurboPC: v$($Info.Version) (você tem a v$AppVersion).$(if ($notes) { "`n`nO que mudou:`n$notes" })`n`nAtualizar agora? O TurboPC fecha e abre de novo sozinho."
    if ((Show-Msg $msg 'YesNo' 'Question') -ne 'Yes') { return }
    $ui.StatusText.Text = 'Baixando a atualização...'
    $r = Update-Executaveis $Info $targets
    if (-not $r.Ok) {
        Show-Msg "A atualização não foi feita: $($r.Texto)`n`nO TurboPC continua na versão atual." 'OK' 'Warning' | Out-Null
        $ui.StatusText.Text = 'Atualização não concluída.'
        return
    }
    Write-TLog "Atualizado para a v$($Info.Version) ($($r.Trocados) arquivo(s))" 'OK'
    Start-Process -FilePath $ExePath
    $window.Close()
}

# ---------------------------------------------------------------- histórico e desfazer
function Load-History {
    $ui.PanelHistory.Children.Clear()
    $script:UndoButtons = @()
    $runs = @(Get-UndoRuns | Select-Object -First 40)
    if (-not $runs) {
        $tb = New-Object Windows.Controls.TextBlock
        $tb.Text = 'Nenhuma otimização feita ainda. Depois de aplicar um modo, ela aparece aqui e dá para desfazer.'
        $tb.Foreground = '#8A91A3'; $tb.FontSize = 13; $tb.Margin = '2,0,0,6'
        [void]$ui.PanelHistory.Children.Add($tb)
        return
    }
    foreach ($r in $runs) {
        $when = try { ([datetime]$r.Date).ToString("dd/MM/yyyy 'às' HH:mm") } catch { $r.Date }
        $nItems = @($r.Items).Count
        $info = "$when  ·  $(@($r.Tasks).Count) otimização(ões)  ·  $nItems configuração(ões) guardada(s)"
        $undone = [bool]$r.Undone
        $right = if ($undone) {
            $u = try { ([datetime]$r.Undone).ToString('dd/MM HH:mm') } catch { '' }
            "<Border DockPanel.Dock=""Right"" Background=""#232838"" CornerRadius=""8"" Padding=""10,5"" VerticalAlignment=""Center""><TextBlock Text=""Desfeito em $u"" FontSize=""12"" Foreground=""#8A91A3""/></Border>"
        } else { '<ContentControl DockPanel.Dock="Right" VerticalAlignment="Center"/>' }
        $x = @"
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Background="#171B24" BorderBrush="#232836" BorderThickness="1" CornerRadius="12" Padding="14,12" Margin="0,0,0,8" Opacity="$(if ($undone) { '0.6' } else { '1' })">
  <DockPanel>
    $right
    <Border Width="38" Height="38" CornerRadius="10" Background="#26A78BFA" VerticalAlignment="Center" Margin="0,0,14,0">
      <TextBlock Text="&#xE81C;" FontFamily="Segoe MDL2 Assets" FontSize="16" Foreground="#A78BFA" HorizontalAlignment="Center" VerticalAlignment="Center"/>
    </Border>
    <StackPanel VerticalAlignment="Center">
      <TextBlock Text="$(Esc $r.Label)" FontSize="14" FontWeight="SemiBold" Foreground="#F1F3F8"/>
      <TextBlock Text="$(Esc $info)" FontSize="12.3" Foreground="#8A91A3" Margin="0,3,0,0"/>
    </StackPanel>
  </DockPanel>
</Border>
"@
        $card = [Windows.Markup.XamlReader]::Parse($x)
        $card.ToolTip = (@($r.Tasks) | ForEach-Object { "•  $_" }) -join "`n"
        if (-not $undone) {
            $btn = New-Object Windows.Controls.Button
            $btn.Style = $window.FindResource('BtnGhost')
            $btn.Padding = '14,8'
            $btn.Content = [Windows.Markup.XamlReader]::Parse('<StackPanel xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Orientation="Horizontal"><TextBlock Text="&#xE7A7;" FontFamily="Segoe MDL2 Assets" Margin="0,2,8,0"/><TextBlock Text="Desfazer"/></StackPanel>')
            $btn.Tag = $r
            $btn.IsEnabled = -not $sync.Running
            $btn.Add_Click({ param($s) Invoke-Undo $s.Tag })
            $card.Child.Children[0].Content = $btn
            $script:UndoButtons += $btn
        }
        [void]$ui.PanelHistory.Children.Add($card)
    }
}

function Invoke-Undo($Run) {
    if ($sync.Running) { return }
    $when = try { ([datetime]$Run.Date).ToString("dd/MM/yyyy 'às' HH:mm") } catch { $Run.Date }
    $notes = @($Run.Notes | Where-Object { $_ })
    $notesText = if ($notes) { "`n`nO que não tem como voltar:`n" + (($notes | ForEach-Object { "  •  $_" }) -join "`n") } else { '' }
    $msg = "Desfazer '$($Run.Label)' de $when?`n`nAs $(@($Run.Items).Count) configurações que o TurboPC mudou voltam a ser o que eram antes (registro, serviços, tarefas agendadas e energia).$notesText`n`nContinuar?"
    if ((Show-Msg $msg 'YesNo' 'Question') -ne 'Yes') { return }
    Start-Run @() $false 'undo' "Desfazer: $($Run.Label)" $Run.File
}

# Revisa e, se confirmado, executa. Não mexe no que está marcado na aba Otimizar.
function Invoke-Review([string]$Title, [string]$Subtitle, [string[]]$Ids, [string[]]$Extras = @()) {
    if ($sync.Running) { return }
    $r = Show-Review $Title $Subtitle $Ids $Extras
    if ($r -and $r.Ids) { Start-Run $r.Ids $r.Restore 'tasks' $Title }
}

function Start-Run([string[]]$Ids, [bool]$RestorePoint, [string]$Mode = 'tasks', [string]$Label = 'Otimização', [string]$UndoFile = '') {
    if ($sync.Running) { return }
    $sync.Done = $false; $sync.Running = $true; $sync.Progress = 0; $sync.Freed = 0; $sync.Mode = $Mode
    Set-Busy $true
    $ui.Tabs.SelectedItem = $ui.TabLog
    Start-Worker $worker @($sync, $TaskLibrary.ToString(), [string[]]@($Ids), $RestorePoint, $Global:TLogFile, $Label, $UndoFile)
}

function Complete-Run {
    $sync.Running = $false
    try { [void]$script:job.PS.EndInvoke($script:job.Handle) } catch {}
    try { $script:job.PS.Runspace.Dispose(); $script:job.PS.Dispose() } catch {}
    Set-Busy $false
    $ui.StatusText.Text = 'Concluído.'
    if ($sync.Mode -eq 'restore') {
        Show-Msg 'Pronto. Veja o resultado no Histórico.' | Out-Null
        return
    }
    if ($sync.Mode -eq 'undo') {
        Load-History
        Start-InfoLoad
        $r = Show-Msg "Pronto, as alterações foram desfeitas. Veja os detalhes no Histórico.`n`nReiniciar agora para valer tudo?" 'YesNo' 'Information'
        if ($r -eq 'Yes') { shutdown.exe /r /t 5 /c "Reiniciando após desfazer (TurboPC)" }
        return
    }
    if ($sync.Mode -eq 'apps') {
        Load-Apps
        $icon = if ($sync.AppFail) { 'Warning' } else { 'Information' }
        Show-Msg "Concluído: $($sync.AppOk) com sucesso, $($sync.AppFail) com problema.`n`nOs detalhes estão no Histórico." 'OK' $icon | Out-Null
        return
    }
    Load-History
    $script:SpaceStale = $true
    $script:SessionFreed += [int64]$sync.Freed
    $ui.TxtFreed.Text = "Espaço liberado nesta sessão: $(Format-Size $script:SessionFreed)"
    Start-InfoLoad
    $r = Show-Msg "Otimização concluída!`n`nEspaço liberado: $(Format-Size $sync.Freed)`n`nSe algo ficar diferente do que você queria, dá para desfazer no Histórico.`n`nAlgumas mudanças só valem depois de reiniciar. Reiniciar agora?" 'YesNo' 'Information'
    if ($r -eq 'Yes') { shutdown.exe /r /t 5 /c "Reiniciando após otimização (TurboPC)" }
}

$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(200)
$timer.Add_Tick({
    $line = $null
    $sb = New-Object Text.StringBuilder
    while ($sync.Queue.TryDequeue([ref]$line)) { [void]$sb.AppendLine($line) }
    if ($sb.Length -gt 0) { $ui.LogBox.AppendText($sb.ToString()); $ui.LogBox.ScrollToEnd() }
    if ($sync.Running) {
        $ui.Progress.Value = $sync.Progress
        if ($sync.Current) { $ui.StatusText.Text = "Executando: $($sync.Current)" }
        if ($sync.Done) { Complete-Run }
    }
    if ($sync.UpdateBusy -and $sync.UpdateDone) { Complete-UpdateCheck }
    if ($sync.InfoBusy -and $sync.InfoDone) { Complete-InfoLoad }
    if ($sync.FpsBusy) {
        $ui.FpsInfo.Text = $sync.FpsStatus; $ui.StatusText.Text = $sync.FpsStatus
        if ($sync.FpsDone) { Complete-FpsTest }
    }
    if ($sync.SlowBusy) {
        $ui.SlowInfo.Text = $sync.SlowStatus; $ui.StatusText.Text = $sync.SlowStatus
        if ($sync.SlowDone) { Complete-SlowTest }
    }
    if ($sync.DiskBusy) {
        if ($script:DiskMode -eq 'full') { $ui.SpaceStatus.Text = $sync.DiskStatus; $ui.SpaceProgress.Value = $sync.DiskProgress }
        if ($sync.DiskDone) { Complete-DiskScan }
    }
    if ($sync.MonActive -and $sync.MonSeq -ne $script:MonSeq) {
        $script:MonSeq = $sync.MonSeq
        Update-Monitor
    }
})
$timer.Start()

# ---------------------------------------------------------------- eventos
$ui.BtnRun.Add_Click({
    Invoke-Review 'Executar selecionados' 'Estas são as otimizações que você marcou. Feche os programas abertos antes de aplicar.' @(Get-SelectedIds)
})
$ui.BtnRec.Add_Click({ Set-Profile 'Escritorio' })
$ui.BtnRecGame.Add_Click({ Set-Profile 'Jogos' })
$ui.BtnNone.Add_Click({ foreach ($cb in $script:CheckMap.Values) { $cb.IsChecked = $false } })
foreach ($b in $script:ModeButtons) { $b.Add_Click({ param($s) Invoke-Mode $s.Tag }) }
$ui.BtnDriver.Add_Click({ if ($script:DriverUrl) { Start-Process $script:DriverUrl } })
$ui.BtnRestore.Add_Click({ Start-Run @() $true 'restore' })
$ui.BtnRefresh.Add_Click({ Start-InfoLoad })
$ui.BtnReport.Add_Click({
    try { Export-Report } catch { Show-Msg "Não foi possível gerar o relatório: $($_.Exception.Message)" 'OK' 'Error' | Out-Null }
})
$ui.BtnOpenLogs.Add_Click({ Start-Process explorer.exe $LogDir })
$ui.BtnUndo.Add_Click({ $ui.Tabs.SelectedItem = $ui.TabLog })
$ui.BtnUsage.Add_Click({ Initialize-Usage -Ask })
$ui.BtnFps.Add_Click({ Start-FpsTest })
$ui.BtnSlow.Add_Click({ Start-SlowTest })
# espaço em disco
$ui.BtnSpaceScan.Add_Click({ Start-DiskScan $script:SpaceDrive $null })
$ui.BtnFreeSafe.Add_Click({ if ($script:SafeJunkIds) { Start-Run @($script:SafeJunkIds) ([bool]$ui.ChkRestore.IsChecked) 'tasks' 'Liberar espaço'; $script:SpaceStale = $true } })
$ui.BtnFolderUp.Add_Click({
    if ($script:FolderStack.Count) { $script:FolderStack.RemoveAt($script:FolderStack.Count - 1) }
    $p = if ($script:FolderStack.Count) { $script:FolderStack[$script:FolderStack.Count - 1] } else { "$($script:SpaceDrive)\" }
    Render-Folders $p $script:FolderCache[$p]
})
$ui.BtnSysRestore.Add_Click({ Start-Process "$env:windir\System32\rstrui.exe" })

# monitor
$ui.BtnSortCpu.Add_Click({ $sync.ProcSort = 'cpu' })
$ui.BtnSortRam.Add_Click({ $sync.ProcSort = 'ram' })
$ui.BtnKill.Add_Click({
    $item = $ui.ProcList.SelectedItem
    if (-not $item) { Show-Msg 'Clique primeiro num programa da lista.' | Out-Null; return }
    $name = [string]$item.Tag
    if ($ProtectedProcs -contains $name.ToLower()) {
        Show-Msg "'$name' faz parte do Windows (ou é o próprio TurboPC) e não deve ser encerrado." 'OK' 'Warning' | Out-Null
        return
    }
    if ((Show-Msg "Encerrar '$name'? O que não foi salvo nesse programa será perdido." 'YesNo' 'Warning') -ne 'Yes') { return }
    Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object Id -ne $PID | Stop-Process -Force -ErrorAction SilentlyContinue
    Write-TLog "Monitor: programa encerrado: $name" 'OK'
})

# programas
$ui.TxtAppSearch.Add_TextChanged({ Filter-Apps })
$ui.BtnInstall.Add_Click({ Start-AppJob 'install' @($AppCatalog | Where-Object { $script:AppBoxes[$_.Id].IsChecked }) })
$ui.BtnUninstall.Add_Click({ Start-AppJob 'uninstall' @($AppCatalog | Where-Object { $script:AppBoxes[$_.Id].IsChecked }) })
$ui.BtnUpgradeAll.Add_Click({ Start-AppJob 'upgrade' @() })
$ui.BtnInstallChoco.Add_Click({
    Start-AppJob 'install' @([pscustomobject]@{ Name = 'Chocolatey'; Winget = 'Chocolatey.Chocolatey'; Choco = ''; Source = 'winget' })
})
$ui.BtnGetWinget.Add_Click({ Start-Process 'ms-windows-store://pdp/?ProductId=9NBLGGH4NNS1' })
$ui.BtnAppsNone.Add_Click({ foreach ($cb in $script:AppBoxes.Values) { $cb.IsChecked = $false } })

$ui.Tabs.Add_SelectionChanged({
    param($s, $e)
    if ($e.OriginalSource -ne $ui.Tabs) { return }
    $sel = $ui.Tabs.SelectedItem
    $sync.MonActive = ($sel -eq $ui.TabHome)
    $ui.FooterTasks.Visibility = if ($sel -eq $ui.TabOpt) { 'Visible' } else { 'Collapsed' }
    if ($sel -eq $ui.TabHome) { Update-Drives }
    if ($sel -eq $ui.TabSpace -and $script:SpaceStale -and -not $sync.DiskBusy) { Start-DiskScan $script:SpaceDrive $null }
    if ($sel -eq $ui.TabProg -and -not $script:AppsLoaded) {
        $ui.StatusText.Text = 'Verificando programas instalados...'
        Load-Apps
        $ui.StatusText.Text = 'Pronto.'
    }
})

foreach ($n in 'AllLimpeza','AllDesempenho','AllPrivacidade','AllJogos','AllAjustes','AllReparo') {
    $ui[$n].Add_Click({
        param($s)
        foreach ($t in ($TTasks | Where-Object Cat -eq $s.Tag)) { $script:CheckMap[$t.Id].IsChecked = $true }
    })
}

$ui.BtnReloadStartup.Add_Click({ [void](Load-Startup) })
$ui.BtnSaveStartup.Add_Click({
    $changed = 0
    foreach ($cb in $script:StartupBoxes) {
        $e = $cb.Tag
        if ([bool]$cb.IsChecked -ne $e.Enabled) {
            try {
                Set-StartupEntry $e ([bool]$cb.IsChecked)
                $e.Enabled = [bool]$cb.IsChecked
                Write-TLog ("Inicialização: {0} -> {1}" -f $e.Name, $(if ($e.Enabled) { 'ativado' } else { 'desativado' })) 'OK'
                $changed++
            } catch {
                Write-TLog "Inicialização: falha em $($e.Name): $($_.Exception.Message)" 'ERRO'
            }
        }
    }
    Show-Msg "$changed alteração(ões) salva(s). Vale a partir do próximo login." | Out-Null
})

$window.Add_ContentRendered({
    $mrs = [runspacefactory]::CreateRunspace()
    $mrs.Open()
    $script:monPS = [powershell]::Create()
    $script:monPS.Runspace = $mrs
    [void]$script:monPS.AddScript($monitorWorker.ToString()).AddArgument($sync)
    [void]$script:monPS.BeginInvoke()
    $ui.StatusText.Text = 'Lendo informações do computador...'
    $ui.FooterTasks.Visibility = 'Collapsed'
    # o Painel e a detecção de uso são lidos em segundo plano: a janela já fica usável (Complete-InfoLoad termina o resto)
    Start-InfoLoad
    [void](Load-Startup)
    Load-History
    Update-Drives
    $sync.MonActive = $true
    # barra lateral fica no modelo visual das abas: os elementos dela são achados por lá
    $tpl = $ui.Tabs.Template
    $script:BtnUpdate = $tpl.FindName('BtnUpdate', $ui.Tabs)
    $script:TxtUpdate = $tpl.FindName('TxtUpdate', $ui.Tabs)
    $script:BtnUpdate.Add_Click({ if ($script:PendingUpdate) { Install-Update $script:PendingUpdate } else { Start-UpdateCheck -Manual } })
    if ($IsCompiled) { Remove-Item -Path (Join-Path (Split-Path $ExePath) 'TurboPC*.exe.old') -Force -ErrorAction SilentlyContinue }
    Start-UpdateCheck
    $lastFps = @(Get-FpsHistory) | Select-Object -Last 1
    if ($lastFps) { Render-FpsResult $lastFps @(Get-FpsHistory | Select-Object -SkipLast 1) }
})

$window.Add_Closing({
    param($s, $e)
    if ($sync.Running) {
        Show-Msg 'Aguarde a otimização terminar antes de fechar.' 'OK' 'Warning' | Out-Null
        $e.Cancel = $true
        return
    }
    $sync.Quit = $true
})

Write-TLog "TurboPC $AppVersion (por $AppAuthor) iniciado em $env:COMPUTERNAME"
[void]$window.ShowDialog()
$timer.Stop()
$sync.Quit = $true
if ($script:monPS) { try { $script:monPS.Stop(); $script:monPS.Runspace.Dispose(); $script:monPS.Dispose() } catch {} }
