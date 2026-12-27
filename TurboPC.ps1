# ARQUIVO GERADO pelo build.ps1 a partir da pasta src\. Não edite aqui: edite os arquivos em src\ e rode o build.
# A lista das partes da janela, do motor e da biblioteca existe só no TurboPC2.main.ps1:
#   #partes <arquivo> <pasta>   inclui as partes dessa pasta que o arquivo lista
#   #janela <arquivo>           inclui o arquivo inteiro (sem a versão própria dele: vale a do cabeçalho)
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
      TurboPC.ps1 -Atualizar       -> procura versão nova e troca os .exe, sem interface
                                      (sai com 0 = atualizado ou já em dia, 1 = não deu)
      -NoRestorePoint              -> não cria ponto de restauração
#>
param(
    [switch]$Auto,
    [string[]]$Tasks,
    [switch]$List,
    [switch]$NoRestorePoint,
    [switch]$NoPause,
    [switch]$Verificar,
    [switch]$Atualizar,
    [string]$Saida,
    [ValidateSet('Recomendado','Escritorio','Jogos','Maximo','Gpu')][string]$Perfil = 'Recomendado'
)

$AppName    = 'TurboPC'
$AppAuthor  = 'William Silva Esquilino'
$AppVersion = '2.0.0'

# Quando compilado com ps2exe: um .exe com "Auto" no nome roda direto um modo (o nome do arquivo diz qual).
$ExePath    = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
$IsCompiled = $ExePath -notmatch '\\(powershell|pwsh|powershell_ise)\.exe$'
if ($IsCompiled -and [IO.Path]::GetFileNameWithoutExtension($ExePath) -match 'auto') {
    $Auto = $true
    $exeName = [IO.Path]::GetFileNameWithoutExtension($ExePath)
    $Perfil = if ($exeName -match 'jogo') { 'Jogos' } elseif ($exeName -match 'escrit') { 'Escritorio' } elseif ($exeName -match 'max') { 'Maximo' } else { 'Recomendado' }
}

# ---------------------------------------------------------------- atualização (releases do GitHub)
# O GitHub Actions publica os .exe a cada tag de versão.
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

function Test-VersaoNova($Info, [string]$Atual) {
    try { [version]$Info.Version -gt [version]$Atual } catch { $false }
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
        $motivo = $_.Exception.Message
        # parou no meio da troca: o antigo volta para o lugar
        foreach ($t in $done) {
            if (-not (Test-Path -LiteralPath $t.FullName) -and (Test-Path -LiteralPath "$($t.FullName).old")) { Rename-Item -LiteralPath "$($t.FullName).old" -NewName $t.Name -ErrorAction SilentlyContinue }
        }
        foreach ($t in $Alvos) { Remove-Item -LiteralPath "$($t.FullName).new" -Force -ErrorAction SilentlyContinue }
        @{ Ok = $false; Texto = $motivo }
    }
}

function Remove-SobraDeAtualizacao([string]$Pasta) {
    Remove-Item -Path (Join-Path $Pasta 'TurboPC*.exe.old') -Force -ErrorAction SilentlyContinue
}

function Find-VersaoPublicada {
    $resposta = @{}
    $null = & $updateWorker $resposta $UpdateRepo
    $resposta.UpdateInfo
}

# -Atualizar: devolve o código de saída
function Invoke-ModoAtualizar {
    param([string]$Atual, [string]$Pasta, [bool]$Compilado, [scriptblock]$Procurar = { Find-VersaoPublicada }, [scriptblock]$Baixar)
    $info = & $Procurar
    if (-not $info) { Write-Host 'Não deu para procurar atualização. Confira a internet.'; return 1 }
    if (-not (Test-VersaoNova $info $Atual)) { Write-Host "Você já está na versão mais nova ($Atual)."; return 0 }
    if (-not $Compilado) { Write-Host "Tem a versão $($info.Version): baixe em $($info.Url)"; return 0 }
    $alvos = @(Get-AlvosDaAtualizacao $info $Pasta)
    if (-not $alvos) { Write-Host 'Nenhum .exe do TurboPC desta versão está na pasta.'; return 1 }
    $mais = @{}
    if ($Baixar) { $mais.Baixar = $Baixar }
    $r = Update-Executaveis $info $alvos @mais
    if (-not $r.Ok) { Write-Host "A atualização não foi feita: $($r.Texto)"; return 1 }
    Write-Host "Atualizado para a versão $($info.Version)."
    0
}
# a atualização deixa o .exe antigo como .old, que some na abertura seguinte
if ($IsCompiled) { Remove-SobraDeAtualizacao (Split-Path $ExePath) }
if ($Atualizar) { exit (Invoke-ModoAtualizar -Atual $AppVersion -Pasta (Split-Path $ExePath) -Compilado $IsCompiled) }

# ---------------------------------------------------------------- sem janela
if ($List -or $Verificar -or $Auto) {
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
                # sem HibernateEnabled vale o padrão do Windows (HibernateEnabledDefault)
                $hib = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -ErrorAction SilentlyContinue
                if ($hib.HibernateEnabled -eq 1 -or ($null -eq $hib.HibernateEnabled -and $hib.HibernateEnabledDefault -eq 1)) { Add-UndoItem ([ordered]@{ T = 'hib' }) 'hib' }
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
        $esforco = -not $m.EmJogo -and (($null -ne $m.Cpu.Media -and $m.Cpu.Media -ge 30) -or $ms -ge 15)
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

}

# ---------------------------------------------------------------- janela
# nada acima consulta o PC neste caminho: a janela aparece antes de qualquer leitura
. {
# Uso:
#   TurboPC2.ps1                  -> pede administrador; se for negado, abre só para leitura
#   TurboPC2.ps1 -Exemplo         -> prévia com as 9 telas e dados inventados; não lê nem muda nada no PC
#   TurboPC2.ps1 -Foto <pasta>    -> salva PNG das telas, sem mostrar janela, e fecha (com ou sem -Exemplo)
#   TurboPC2.ps1 -Medir           -> fora da área visível, mede o tempo até a janela aparecer e, sem -Exemplo,
#                                    o maior intervalo sem resposta durante a verificação; depois fecha
#Requires -Version 5.1
param([string]$Foto, [switch]$Medir, [switch]$Exemplo)
$ErrorActionPreference = 'Stop'

# Fotos, medida e prévia só leem: não pedem nada
$log = $null
if (-not ($Exemplo -or $Foto -or $Medir)) {
    $ModoLeituraSeNegar = $true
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

    $log = $Global:TLogFile
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

# Estado da janela. Hashtable para valer em qualquer escopo (o executor de testes carrega as partes dentro de um bloco).
$App = @{ Janela = $null; Leve = $false; Tela = 'inicio'; Tema = 'claro'; MenuAberto = $false; Visita = 0; Confirmacao = $null; TemaEscolhido = 'windows' }

$TemaNomes = 'Janela', 'Fundo', 'Cartao', 'Linha', 'Texto', 'Texto2', 'Azul', 'SobreAzul', 'Selecao', 'Borda', 'Erro', 'Alerta', 'Certo', 'Barra'
$TemaCores = @{
    claro  = '#F3F3F3', '#FAFAFA', '#FFFFFF', '#E8E8E8', '#1B1B1B', '#5D5D5D', '#005FB8', '#FFFFFF', '#E6E6E6', '#D4D4D4', '#C42B1C', '#9D5D00', '#0F7B0F', '#E4E4E4'
    escuro = '#202020', '#282828', '#323232', '#3C3C3C', '#FFFFFF', '#C8C8C8', '#60CDFF', '#00131C', '#343434', '#4E4E4E', '#FF99A4', '#FCE100', '#6CCB5F', '#4A4A4A'
}

function Get-Tema([Parameter(Mandatory)][ValidateSet('claro', 'escuro')][string]$Nome) {
    $t = @{}
    for ($i = 0; $i -lt $TemaNomes.Count; $i++) { $t[$TemaNomes[$i]] = $TemaCores[$Nome][$i] }
    $t
}

function Get-TemaDoWindows {
    $v = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction SilentlyContinue
    if ($v -and $v.AppsUseLightTheme -eq 0) { 'escuro' } else { 'claro' }
}

# Modo leve: placa sem aceleração ou animações do Windows desligadas. Só o círculo de espera continua girando.
function Test-ModoLeve {
    param(
        [int]$Nivel = ([Windows.Media.RenderCapability]::Tier -shr 16),
        [bool]$Animacoes = [Windows.SystemParameters]::ClientAreaAnimation
    )
    $Nivel -eq 0 -or -not $Animacoes
}

# Troca os pincéis da janela; quem usa DynamicResource muda sozinho, sem recriar nada.
function Set-Tema([Parameter(Mandatory)][ValidateSet('claro', 'escuro')][string]$Nome) {
    $cores = Get-Tema $Nome
    $App.Tema = $Nome
    foreach ($k in $TemaNomes) {
        $cor = [Windows.Media.ColorConverter]::ConvertFromString($cores[$k])
        $antigo = $App.Janela.Resources[$k]
        $pincel = [Windows.Media.SolidColorBrush]::new($cor)   # New-Object embrulharia o pincel e o recurso não valeria
        if ($antigo -and -not $App.Leve) {
            $anim = New-Object Windows.Media.Animation.ColorAnimation $antigo.Color, $cor, ([Windows.Duration][TimeSpan]::FromMilliseconds(250))
            $anim.FillBehavior = 'Stop'
            $pincel.BeginAnimation([Windows.Media.SolidColorBrush]::ColorProperty, $anim)
        }
        $App.Janela.Resources[$k] = $pincel   # depois de animar: pincel já guardado na janela pode ser congelado
    }
    if ($UI.BotaoTema) {
        $UI.BotaoTema.Content = New-Icone $(if ($Nome -eq 'escuro') { 'weather_sunny_20_regular' } else { 'weather_moon_20_regular' }) -Tamanho 18
    }
}
$Icones = @{
    'apps_20_filled' = 'M4.5 17A1.5 1.5 0 0 1 3 15.65V4.5c0-.78.6-1.42 1.36-1.5H9c.78 0 1.42.6 1.5 1.36v.4l2.19-2.27a1.5 1.5 0 0 1 2-.14l.12.1 2.76 2.72c.55.55.6 1.42.11 2.02l-.1.11-2.31 2.2h.23c.78 0 1.42.6 1.5 1.36v4.64c0 .78-.6 1.42-1.36 1.5H4.5m5-6.5H4v5c0 .22.14.4.33.47l.08.02.09.01h5zm6 0h-5V16h5a.5.5 0 0 0 .5-.4V11a.5.5 0 0 0-.41-.5zm-5-2.79V9.5h1.79zM9 4.01H4.5a.5.5 0 0 0-.5.4v5.1h5.5v-5a.5.5 0 0 0-.33-.48l-.08-.02z'
    'apps_20_regular' = 'M4.5 17A1.5 1.5 0 0 1 3 15.65V4.5c0-.78.6-1.42 1.36-1.5H9c.78 0 1.42.6 1.5 1.36v.4l2.19-2.27a1.5 1.5 0 0 1 2-.14l.12.1 2.76 2.72c.55.55.6 1.42.11 2.02l-.1.11-2.31 2.2h.23c.78 0 1.42.6 1.5 1.36v4.64c0 .78-.6 1.42-1.36 1.5H4.5m5-6.5H4v5c0 .22.14.4.33.47l.08.02.09.01h5zm6 0h-5V16h5a.5.5 0 0 0 .5-.4V11a.5.5 0 0 0-.41-.5zm-5-2.79V9.5h1.79zM9 4.01H4.5a.5.5 0 0 0-.5.4v5.1h5.5v-5a.5.5 0 0 0-.33-.48l-.08-.02zm5.12-.84a.5.5 0 0 0-.64-.05l-.07.06-2.62 2.71a.5.5 0 0 0-.05.63l.06.07 2.61 2.62c.17.17.43.2.62.07l.08-.06 2.76-2.63a.5.5 0 0 0 .05-.64l-.05-.06z'
    'arrow_clockwise_20_regular' = 'M4 10a6 6 0 0 1 10.47-4H12.5a.5.5 0 0 0 0 1h3a.5.5 0 0 0 .5-.5v-3a.5.5 0 0 0-1 0v1.6a7 7 0 1 0 1.98 4.36.5.5 0 1 0-1 .08L16 10a6 6 0 0 1-12 0'
    'arrow_download_20_regular' = 'M15.5 17a.5.5 0 0 1 .09 1H4.5a.5.5 0 0 1-.09-1H15.5M10 2a.5.5 0 0 1 .5.41V14.3l3.64-3.65a.5.5 0 0 1 .64-.06l.07.06c.17.17.2.44.06.63l-.06.07-4.5 4.5a.5.5 0 0 1-.25.14L10 16a.5.5 0 0 1-.4-.2l-4.46-4.45a.5.5 0 0 1 .64-.76l.07.06 3.65 3.64V2.5c0-.27.22-.5.5-.5'
    'arrow_sync_20_regular' = 'M11.41 3.64a.5.5 0 0 0 0-.71L9.3.8a.5.5 0 0 0-.7.7l1 1a7.5 7.5 0 0 0-4.08 13.5.5.5 0 0 0 .6-.8A6.5 6.5 0 0 1 10.14 3.5L8.59 5.04a.5.5 0 0 0 .7.7zM8.6 16.36a.5.5 0 0 0 0 .71l2.12 2.12a.5.5 0 0 0 .7-.7l-1-1a7.5 7.5 0 0 0 4.07-13.5.5.5 0 1 0-.59.8q.37.28.7.61a6.5 6.5 0 0 1-4.73 11.1l1.55-1.55a.5.5 0 1 0-.7-.7z'
    'arrow_undo_20_regular' = 'M5 2.5a.5.5 0 0 0-1 0v4.9c0 .33.27.6.6.6h4.9a.5.5 0 0 0 0-1H5.9l3.48-3.02a4 4 0 0 1 5.25 6.04l-8.17 7.1a.5.5 0 0 0 .65.76l8.17-7.1a5 5 0 0 0-6.56-7.55L5 6.46z'
    'arrow_upload_20_regular' = 'M15 3a.5.5 0 0 0 .09-.99H4a.5.5 0 0 0-.09.98L4 3zM9.5 18a.5.5 0 0 0 .5-.41V5.7l3.64 3.65c.17.18.44.2.64.06l.07-.06a.5.5 0 0 0 .06-.63l-.06-.07-4.5-4.5A.5.5 0 0 0 9.6 4h-.1a.5.5 0 0 0-.4.19L4.64 8.65a.5.5 0 0 0 .64.76l.07-.06L9 5.71V17.5c0 .28.22.5.5.5'
    'bin_recycle_20_regular' = 'M11.3 7.75c-.58-1-2.02-1-2.6 0l-.45.78a.5.5 0 1 0 .87.5l.45-.78a.5.5 0 0 1 .86 0l.45.78a.5.5 0 0 0 .87-.5zm.86 3.5-.1-.19a.5.5 0 0 1 .86-.5l.11.19a1.5 1.5 0 0 1-1.3 2.25H11a.5.5 0 0 1 0-1h.73a.5.5 0 0 0 .43-.75M9 12a.5.5 0 0 1 0 1h-.73a1.5 1.5 0 0 1-1.3-2.25l.1-.19a.5.5 0 0 1 .87.5l-.1.19a.5.5 0 0 0 .43.75zm6.91-9.41A2 2 0 0 1 16.5 4v.56l-1.33 11.67a2 2 0 0 1-2 1.77H6.85a2 2 0 0 1-2-1.77L3.5 4.56V4a2 2 0 0 1 2-2h9a2 2 0 0 1 1.41.59M14.5 3h-9a1 1 0 0 0-1 1h11a1 1 0 0 0-1-1m-.67 13.75a1 1 0 0 0 .33-.64L15.44 5H4.56l1.28 11.11a1 1 0 0 0 1 .89h6.32a1 1 0 0 0 .67-.25'
    'broom_20_filled' = 'M17.91 2.18c.2.2.2.51 0 .7L13.3 7.5a6 6 0 0 0-.7-.7l4.6-4.62c.2-.2.51-.2.71 0m-5.66 5.66a4.5 4.5 0 0 0-6.36 0l-.42.42 6.36 6.36.42-.42a4.5 4.5 0 0 0 0-6.36m-10.5 2.75 2.9-1.74 6.5 6.5.1.08-1.75 2.92a.5.5 0 0 1-.78.1l-7.07-7.08a.5.5 0 0 1 .1-.78'
    'broom_20_regular' = 'M17.91 2.18c.2.2.2.51 0 .7l-5.32 5.33a4.5 4.5 0 0 1-.34 6l-.66.66-2.09 3.48a.5.5 0 0 1-.78.1l-7.07-7.08a.5.5 0 0 1 .1-.78L5.22 8.5l.66-.66a4.5 4.5 0 0 1 5.99-.34l5.32-5.32c.2-.2.51-.2.71 0M6.24 8.9l4.95 4.95.36-.35A3.5 3.5 0 1 0 6.6 8.55zm-.78.63L2.8 11.12l6.16 6.17 1.6-2.66z'
    'calendar_clock_20_regular' = 'M17 5.5A2.5 2.5 0 0 0 14.5 3h-9A2.5 2.5 0 0 0 3 5.5v9A2.5 2.5 0 0 0 5.5 17h4.1q-.24-.48-.4-1H5.5A1.5 1.5 0 0 1 4 14.5V7h12v2.2q.52.16 1 .4zM5.5 4h9c.83 0 1.5.67 1.5 1.5V6H4v-.5C4 4.67 4.67 4 5.5 4m9 15a4.5 4.5 0 1 0 0-9 4.5 4.5 0 0 0 0 9m-.5-6.5a.5.5 0 0 1 1 0V14h1a.5.5 0 0 1 0 1h-1.5a.5.5 0 0 1-.5-.5z'
    'chat_20_regular' = 'M10 2a8 8 0 1 1-3.61 15.14l-.12-.07-3.65.92a.5.5 0 0 1-.62-.45v-.08l.01-.08.92-3.64-.07-.12a8 8 0 0 1-.83-2.9l-.02-.37L2 10a8 8 0 0 1 8-8m0 1a7 7 0 0 0-6.1 10.42.5.5 0 0 1 .06.28l-.02.1-.75 3.01 3.02-.75.19-.01.09.02.09.04A7 7 0 1 0 10 3m.5 8a.5.5 0 0 1 .09 1H7.5a.5.5 0 0 1-.09-1h3.09m2-3a.5.5 0 0 1 .09 1H7.5a.5.5 0 0 1-.09-1h5.09'
    'checkmark_12_filled' = 'M9.76 3.2c.3.29.32.76.04 1.06l-4.25 4.5a.75.75 0 0 1-1.08.02L2.22 6.53a.75.75 0 0 1 1.06-1.06l1.7 1.7L8.7 3.24a.75.75 0 0 1 1.06-.04'
    'checkmark_20_filled' = 'M7.03 13.9 3.56 10a.75.75 0 0 0-1.12 1l4 4.5c.29.32.79.34 1.09.03l10.5-10.5a.75.75 0 0 0-1.06-1.06z'
    'checkmark_circle_20_filled' = 'M10 2a8 8 0 1 1 0 16 8 8 0 0 1 0-16m3.36 5.65a.5.5 0 0 0-.64-.06l-.07.06L9 11.3 7.35 9.65l-.07-.06a.5.5 0 0 0-.7.7l.07.07 2 2 .07.06c.17.11.4.11.56 0l.07-.06 4-4 .07-.08a.5.5 0 0 0-.06-.63'
    'checkmark_circle_20_regular' = 'M10 2a8 8 0 1 1 0 16 8 8 0 0 1 0-16m0 1a7 7 0 1 0 0 14 7 7 0 0 0 0-14m3.36 4.65c.17.17.2.44.06.63l-.06.07-4 4a.5.5 0 0 1-.64.07l-.07-.06-2-2a.5.5 0 0 1 .63-.77l.07.06L9 11.3l3.65-3.65c.2-.2.51-.2.7 0'
    'chevron_down_20_regular' = 'M15.85 7.65c.2.2.2.5 0 .7l-5.46 5.49a.55.55 0 0 1-.78 0L4.15 8.35a.5.5 0 1 1 .7-.7L10 12.8l5.15-5.16c.2-.2.5-.2.7 0'
    'chevron_right_20_regular' = 'M7.65 4.15c.2-.2.5-.2.7 0l5.49 5.46c.21.22.21.57 0 .78l-5.49 5.47a.5.5 0 0 1-.7-.71L12.8 10 7.65 4.85a.5.5 0 0 1 0-.7'
    'chevron_up_20_regular' = 'M4.15 12.35a.5.5 0 0 1 0-.7L9.6 6.16a.55.55 0 0 1 .78 0l5.47 5.49a.5.5 0 0 1-.71.7L10 7.2l-5.15 5.16a.5.5 0 0 1-.7 0'
    'clock_20_regular' = 'M10 2a8 8 0 1 1 0 16 8 8 0 0 1 0-16m0 1a7 7 0 1 0 0 14 7 7 0 0 0 0-14m-.5 2a.5.5 0 0 1 .5.41V10h2.5a.5.5 0 0 1 .09 1H9.5a.5.5 0 0 1-.5-.41V5.5c0-.28.22-.5.5-.5'
    'comment_20_regular' = 'M10.48 13.84h4.92c.9 0 1.6-.71 1.6-1.56V5.57C17 4.7 16.3 4 15.4 4H4.6C3.7 4 3 4.71 3 5.57v6.7c0 .86.7 1.57 1.6 1.57h1.6V17zM6.8 17.8a1 1 0 0 1-1.4-.2 1 1 0 0 1-.2-.59v-2.17h-.6A2.6 2.6 0 0 1 2 12.28V5.57A2.6 2.6 0 0 1 4.6 3h10.8C16.84 3 18 4.15 18 5.57v6.7a2.6 2.6 0 0 1-2.6 2.57h-4.59z'
    'cursor_20_regular' = 'M5 3.06a1 1 0 0 1 1.64-.77l11 9.06a1 1 0 0 1-.63 1.77h-5.6c-.43 0-.85.19-1.13.52L6.76 17.7A1 1 0 0 1 5 17.06zm12 9.06L6 3.06v14l3.52-4.08a2.5 2.5 0 0 1 1.9-.86z'
    'delete_20_regular' = 'M8.5 4h3a1.5 1.5 0 0 0-3 0m-1 0a2.5 2.5 0 0 1 5 0h5a.5.5 0 0 1 0 1h-1.05l-1.2 10.34A3 3 0 0 1 12.27 18H7.73a3 3 0 0 1-2.98-2.66L3.55 5H2.5a.5.5 0 0 1 0-1zM5.74 15.23A2 2 0 0 0 7.73 17h4.54a2 2 0 0 0 1.99-1.77L15.44 5H4.56zM8.5 7.5c.28 0 .5.22.5.5v6a.5.5 0 0 1-1 0V8c0-.28.22-.5.5-.5M12 8a.5.5 0 0 0-1 0v6a.5.5 0 0 0 1 0z'
    'desktop_20_filled' = 'M3.5 2C2.67 2 2 2.67 2 3.5v10c0 .83.67 1.5 1.5 1.5H7v2H5.5a.5.5 0 0 0 0 1h9a.5.5 0 0 0 0-1H13v-2h3.5c.83 0 1.5-.67 1.5-1.5v-10c0-.83-.67-1.5-1.5-1.5zM12 15v2H8v-2z'
    'desktop_20_regular' = 'M4 2a2 2 0 0 0-2 2v9c0 1.1.9 2 2 2h3v2H5.5a.5.5 0 0 0 0 1h9a.5.5 0 0 0 0-1H13v-2h3a2 2 0 0 0 2-2V4a2 2 0 0 0-2-2zm8 13v2H8v-2zM3 4a1 1 0 0 1 1-1h12a1 1 0 0 1 1 1v9a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1z'
    'developer_board_20_regular' = 'M10 7a3 3 0 1 0 0 6 3 3 0 0 0 0-6m-2 3a2 2 0 1 1 4 0 2 2 0 0 1-4 0m-.5-8c.28 0 .5.22.5.5V4h1.5V2.5a.5.5 0 0 1 1 0V4H12V2.5a.5.5 0 0 1 1 0V4h.5A2.5 2.5 0 0 1 16 6.5V7h1.5a.5.5 0 0 1 0 1H16v1.5h1.5a.5.5 0 0 1 0 1H16V12h1.5a.5.5 0 0 1 0 1H16v.5a2.5 2.5 0 0 1-2.5 2.5H13v1.5a.5.5 0 0 1-1 0V16h-1.5v1.5a.5.5 0 0 1-1 0V16H8v1.5a.5.5 0 0 1-1 0V16h-.5A2.5 2.5 0 0 1 4 13.5V13H2.5a.5.5 0 0 1 0-1H4v-1.5H2.5a.5.5 0 0 1 0-1H4V8H2.5a.5.5 0 0 1 0-1H4v-.5A2.5 2.5 0 0 1 6.5 4H7V2.5c0-.28.22-.5.5-.5M15 6.5c0-.83-.67-1.5-1.5-1.5h-7C5.67 5 5 5.67 5 6.5v7c0 .83.67 1.5 1.5 1.5h7c.83 0 1.5-.67 1.5-1.5z'
    'dismiss_20_regular' = 'm4.09 4.22.06-.07a.5.5 0 0 1 .63-.06l.07.06L10 9.29l5.15-5.14a.5.5 0 0 1 .63-.06l.07.06c.18.17.2.44.06.63l-.06.07L10.71 10l5.14 5.15c.18.17.2.44.06.63l-.06.07a.5.5 0 0 1-.63.06l-.07-.06L10 10.71l-5.15 5.14a.5.5 0 0 1-.63.06l-.07-.06a.5.5 0 0 1-.06-.63l.06-.07L9.29 10 4.15 4.85a.5.5 0 0 1-.06-.63l.06-.07z'
    'dismiss_circle_20_filled' = 'M10 2a8 8 0 1 1 0 16 8 8 0 0 1 0-16M7.8 7.11a.5.5 0 0 0-.63.06l-.06.07a.5.5 0 0 0 .06.64L9.3 10l-2.12 2.12-.06.07a.5.5 0 0 0 .06.64l.07.06c.2.13.47.11.64-.06L10 10.7l2.12 2.12.07.06c.2.13.46.11.64-.06l.06-.07a.5.5 0 0 0-.06-.64L10.7 10l2.12-2.12.06-.07a.5.5 0 0 0-.06-.64l-.07-.06a.5.5 0 0 0-.64.06L10 9.3 7.88 7.17z'
    'dismiss_circle_20_regular' = 'M10 2a8 8 0 1 1 0 16 8 8 0 0 1 0-16m0 1a7 7 0 1 0 0 14 7 7 0 0 0 0-14M7.8 7.11l.08.06L10 9.3l2.12-2.12a.5.5 0 0 1 .64-.06l.07.06c.17.18.2.44.06.64l-.06.07L10.7 10l2.12 2.12c.17.17.2.44.06.64l-.06.07a.5.5 0 0 1-.64.06l-.07-.06L10 10.7l-2.12 2.12a.5.5 0 0 1-.64.06l-.07-.06a.5.5 0 0 1-.06-.64l.06-.07L9.3 10 7.17 7.88a.5.5 0 0 1-.06-.64l.06-.07a.5.5 0 0 1 .64-.06'
    'document_20_regular' = 'M6 2a2 2 0 0 0-2 2v12c0 1.1.9 2 2 2h8a2 2 0 0 0 2-2V7.41c0-.4-.16-.78-.44-1.06l-3.91-3.91A1.5 1.5 0 0 0 10.59 2zM5 4a1 1 0 0 1 1-1h4v3.5c0 .83.67 1.5 1.5 1.5H15v8a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1zm9.8 3h-3.3a.5.5 0 0 1-.5-.5V3.2z'
    'document_error_20_regular' = 'M6 2a2 2 0 0 0-2 2v5.2q.49-.13 1-.18V4a1 1 0 0 1 1-1h4v3.5c0 .83.67 1.5 1.5 1.5H15v8a1 1 0 0 1-1 1h-3.6q-.27.54-.66 1H14a2 2 0 0 0 2-2V7.41c0-.4-.16-.78-.44-1.06l-3.91-3.91A1.5 1.5 0 0 0 10.59 2zm8.8 5h-3.3a.5.5 0 0 1-.5-.5V3.2zM10 14.5a4.5 4.5 0 1 1-9 0 4.5 4.5 0 0 1 9 0M5.5 12a.5.5 0 0 0-.5.5v2a.5.5 0 0 0 1 0v-2a.5.5 0 0 0-.5-.5m0 5.13a.62.62 0 1 0 0-1.25.62.62 0 0 0 0 1.24'
    'document_search_20_regular' = 'M4 4c0-1.1.9-2 2-2h4.59q.62.01 1.06.44l3.91 3.91c.28.28.44.67.44 1.06V16a2 2 0 0 1-2 2h-2.09a2 2 0 0 0-.35-.56l-.44-.44H14a1 1 0 0 0 1-1V8h-3.5A1.5 1.5 0 0 1 10 6.5V3H6a1 1 0 0 0-1 1v5.03q-.52.05-1 .23zm7.5 3h3.3L11 3.2v3.3c0 .28.22.5.5.5m-6 10q1.2-.02 2.1-.7l2.55 2.55a.5.5 0 1 0 .7-.7L8.3 15.6A3.5 3.5 0 1 0 5.5 17m0-1a2.5 2.5 0 1 1 0-5 2.5 2.5 0 0 1 0 5'
    'error_circle_20_filled' = 'M10 2a8 8 0 1 1 0 16 8 8 0 0 1 0-16m0 10.5a.75.75 0 1 0 0 1.5.75.75 0 0 0 0-1.5M10 6a.5.5 0 0 0-.5.41v4.68a.5.5 0 0 0 1 0V6.41A.5.5 0 0 0 10 6'
    'eye_off_20_regular' = 'M2.85 2.15a.5.5 0 1 0-.7.7l3.5 3.5a8 8 0 0 0-3.37 5.05.5.5 0 1 0 .98.2 7 7 0 0 1 3.1-4.53l1.6 1.59a3.5 3.5 0 1 0 4.88 4.89l4.3 4.3a.5.5 0 0 0 .71-.7zm9.27 10.68a2.5 2.5 0 1 1-3.45-3.45zm-2-4.83 3.38 3.38A3.5 3.5 0 0 0 10.12 8M10 6q-.86 0-1.67.21l-.8-.8A8 8 0 0 1 10 5c3.7 0 6.94 2.67 7.72 6.4a.5.5 0 0 1-.98.2A7 7 0 0 0 10 6'
    'flash_20_filled' = 'M7.21 2c-.47 0-.89.31-1.02.77l-2.25 7.87c-.2.68.32 1.36 1.02 1.36h1.27l-1.17 4.68c-.26 1.05 1.04 1.78 1.8 1l8.67-8.86c.65-.68.19-1.82-.76-1.82H12.2l1.26-3.6c.23-.69-.28-1.4-1-1.4z'
    'flash_20_regular' = 'M6.2 2.77C6.31 2.31 6.73 2 7.2 2h5.25c.73 0 1.24.71 1 1.4L12.22 7h2.56c.95 0 1.4 1.14.77 1.81l-8.68 8.86c-.76.79-2.06.06-1.8-1L6.23 12H4.96c-.7 0-1.21-.68-1.02-1.36zM7.2 3a.1.1 0 0 0-.06.05L4.9 10.92q0 .07.06.08h1.91a.5.5 0 0 1 .49.62l-1.33 5.3v.04l.03.03.04.01h.01l.03-.02 8.68-8.86.01-.03v-.05l-.03-.03-.03-.01H11.5a.5.5 0 0 1-.47-.67l1.5-4.25a.06.06 0 0 0-.07-.08z'
    'folder_20_regular' = 'M4.5 3A2.5 2.5 0 0 0 2 5.5v9A2.5 2.5 0 0 0 4.5 17h11a2.5 2.5 0 0 0 2.5-2.5v-7A2.5 2.5 0 0 0 15.5 5H9.7L8.23 3.51A1.8 1.8 0 0 0 6.98 3zM3 5.5C3 4.67 3.67 4 4.5 4h2.48q.32 0 .53.22L8.8 5.5 7.44 6.85a.5.5 0 0 1-.35.15H3zM3 8h4.09c.4 0 .78-.16 1.06-.44L9.7 6h5.79c.83 0 1.5.67 1.5 1.5v7c0 .83-.67 1.5-1.5 1.5h-11A1.5 1.5 0 0 1 3 14.5z'
    'games_20_filled' = 'M7.5 4a5.5 5.5 0 1 0 0 11h5a5.5 5.5 0 1 0 0-11zM6 7.5a.5.5 0 0 1 1 0V9h1.5a.5.5 0 0 1 0 1H7v1.5a.5.5 0 0 1-1 0V10H4.5a.5.5 0 0 1 0-1H6zm9 .5a1 1 0 1 1-2 0 1 1 0 0 1 2 0m-3 4a1 1 0 1 1 0-2 1 1 0 0 1 0 2'
    'games_20_regular' = 'M6 7.5a.5.5 0 0 1 1 0V9h1.5a.5.5 0 0 1 0 1H7v1.5a.5.5 0 0 1-1 0V10H4.5a.5.5 0 0 1 0-1H6zm9 .5a1 1 0 1 1-2 0 1 1 0 0 1 2 0m-3 4a1 1 0 1 0 0-2 1 1 0 0 0 0 2M2 9.5A5.5 5.5 0 0 1 7.5 4h5a5.5 5.5 0 1 1 0 11h-5A5.5 5.5 0 0 1 2 9.5M7.5 5a4.5 4.5 0 0 0 0 9h5a4.5 4.5 0 1 0 0-9z'
    'globe_20_regular' = 'M10 18a8 8 0 1 0 0-16 8 8 0 0 0 0 16m0-15c.66 0 1.4.59 2.02 1.9q.33.71.56 1.6H7.42q.23-.89.56-1.6C8.59 3.6 9.34 3 10 3M7.07 4.49q-.4.9-.68 2.01H3.94A7 7 0 0 1 7.7 3.38q-.36.5-.64 1.1M6.2 7.5a16 16 0 0 0 0 5H3.46a7 7 0 0 1 0-5zm.2 6q.26 1.12.68 2.01.28.61.64 1.1a7 7 0 0 1-3.77-3.11zm1.03 0h5.16a9 9 0 0 1-.56 1.6C11.41 16.4 10.66 17 10 17s-1.4-.59-2.02-1.9q-.33-.71-.56-1.6m5.37-1H7.21a15 15 0 0 1 0-5h5.58a15 15 0 0 1 0 5m.82 1h2.45a7 7 0 0 1-3.77 3.12q.36-.5.64-1.1.4-.9.68-2.02m2.93-1h-2.73a16 16 0 0 0 0-5h2.73a7 7 0 0 1 0 5m-4.25-9.12a7 7 0 0 1 3.77 3.12h-2.45a11 11 0 0 0-.68-2.01q-.28-.61-.64-1.1'
    'hard_drive_20_regular' = 'M2 12q0-.61.24-1.16l2.41-5.63A2 2 0 0 1 6.5 4h7.1c.75 0 1.43.41 1.77 1.09a55 55 0 0 1 2.45 5.77q.2.56.19 1.14v2a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2zm11.6-7H6.48a1 1 0 0 0-.92.6l-1.9 4.43L4 10h12q.23 0 .45.05a57 57 0 0 0-2-4.52A1 1 0 0 0 13.6 5M16 15a1 1 0 0 0 1-1v-2a1 1 0 0 0-1-1H4a1 1 0 0 0-1 1v2a1 1 0 0 0 1 1zm-1.25-1.25a.75.75 0 1 0 0-1.5.75.75 0 0 0 0 1.5'
    'history_20_filled' = 'M10 4a6 6 0 1 1-6 5.78.75.75 0 1 0-1.5-.06V10A7.5 7.5 0 1 0 5 4.41V3.25a.75.75 0 0 0-1.5 0v3c0 .41.34.75.75.75h3a.75.75 0 0 0 0-1.5H6.03A6 6 0 0 1 10 4m.5 2.25a.75.75 0 0 0-1.5 0v4c0 .41.34.75.75.75h3a.75.75 0 0 0 0-1.5H10.5z'
    'history_20_regular' = 'M10 4a6 6 0 1 1-5.98 5.54.5.5 0 1 0-1-.08L3 10a7 7 0 1 0 2-4.9V3.5a.5.5 0 0 0-1 0v3c0 .28.22.5.5.5h3a.5.5 0 0 0 0-1H5.53c1.1-1.23 2.7-2 4.47-2m0 2.5a.5.5 0 0 0-1 0v4c0 .28.22.5.5.5h3a.5.5 0 0 0 0-1H10z'
    'home_20_filled' = 'M11 2.39a1.5 1.5 0 0 0-2 0L3.5 7.33c-.32.28-.5.69-.5 1.12v7.05c0 .83.67 1.5 1.5 1.5h2c.83 0 1.5-.67 1.5-1.5v-4c0-.28.22-.5.5-.5h3c.28 0 .5.22.5.5v4c0 .83.67 1.5 1.5 1.5h2c.83 0 1.5-.67 1.5-1.5V8.45c0-.43-.18-.84-.5-1.12z'
    'home_20_regular' = 'M9 2.39a1.5 1.5 0 0 1 2 0l5.5 4.94c.32.28.5.69.5 1.12v7.05c0 .83-.67 1.5-1.5 1.5H13a1.5 1.5 0 0 1-1.5-1.5V12a.5.5 0 0 0-.5-.5H9a.5.5 0 0 0-.5.5v3.5c0 .83-.67 1.5-1.5 1.5H4.5A1.5 1.5 0 0 1 3 15.5V8.45c0-.43.18-.84.5-1.12zm1.33.74a.5.5 0 0 0-.66 0l-5.5 4.94a.5.5 0 0 0-.17.38v7.05c0 .28.22.5.5.5H7a.5.5 0 0 0 .5-.5V12c0-.83.67-1.5 1.5-1.5h2c.83 0 1.5.67 1.5 1.5v3.5c0 .28.22.5.5.5h2.5a.5.5 0 0 0 .5-.5V8.45a.5.5 0 0 0-.17-.38z'
    'image_20_regular' = 'M14 7.5a1.5 1.5 0 1 1-3 0 1.5 1.5 0 0 1 3 0m-1 0a.5.5 0 1 0-1 0 .5.5 0 0 0 1 0M3 6a3 3 0 0 1 3-3h8a3 3 0 0 1 3 3v8a3 3 0 0 1-3 3H6a3 3 0 0 1-3-3zm3-2a2 2 0 0 0-2 2v8q0 .56.28 1.02l4.67-4.59a1.5 1.5 0 0 1 2.1 0l4.67 4.59Q16 14.56 16 14V6a2 2 0 0 0-2-2zm0 12h8a2 2 0 0 0 1.01-.27l-4.66-4.58a.5.5 0 0 0-.7 0l-4.66 4.58A2 2 0 0 0 6 16'
    'info_20_filled' = 'M18 10a8 8 0 1 0-16 0 8 8 0 0 0 16 0M9.5 8.91a.5.5 0 0 1 1 0v4.69a.5.5 0 0 1-1 0V8.9m-.25-2.16a.75.75 0 1 1 1.5 0 .75.75 0 0 1-1.5 0'
    'info_20_regular' = 'M10.5 8.91a.5.5 0 0 0-1 .09v4.6a.5.5 0 0 0 1-.1V8.91m.3-2.16a.75.75 0 1 0-1.5 0 .75.75 0 0 0 1.5 0M18 10a8 8 0 1 0-16 0 8 8 0 0 0 16 0M3 10a7 7 0 1 1 14 0 7 7 0 0 1-14 0'
    'keyboard_20_regular' = 'M5 12.5c0-.28.22-.5.5-.5h9a.5.5 0 0 1 0 1h-9a.5.5 0 0 1-.5-.5M11.5 8a.75.75 0 1 0 0-1.5.75.75 0 0 0 0 1.5m3.75-.75a.75.75 0 1 1-1.5 0 .75.75 0 0 1 1.5 0M5.5 8a.75.75 0 1 0 0-1.5.75.75 0 0 0 0 1.5m2.25 1.75a.75.75 0 1 1-1.5 0 .75.75 0 0 1 1.5 0m2.25.75A.75.75 0 1 0 10 9a.75.75 0 0 0 0 1.5m3.76-.75a.75.75 0 1 1-1.5 0 .75.75 0 0 1 1.5 0M8.5 8a.75.75 0 1 0 0-1.5.75.75 0 0 0 0 1.5M2 5.5C2 4.67 2.67 4 3.5 4h13c.83 0 1.5.67 1.5 1.5v8c0 .83-.67 1.5-1.5 1.5h-13A1.5 1.5 0 0 1 2 13.5zM3.5 5a.5.5 0 0 0-.5.5v8c0 .28.22.5.5.5h13a.5.5 0 0 0 .5-.5v-8a.5.5 0 0 0-.5-.5z'
    'lightbulb_20_regular' = 'M10 2c3.31 0 6 2.6 6 5.8q-.01 2.53-2.2 4.6a1 1 0 0 0-.15.2l-.02.09-.94 3.92a1.8 1.8 0 0 1-1.67 1.38l-.15.01H9.13c-.82 0-1.54-.52-1.78-1.26l-.04-.14-.93-3.91a.6.6 0 0 0-.17-.3A6.3 6.3 0 0 1 4 8.04L4 7.8v-.2A5.9 5.9 0 0 1 10 2m2.05 13h-4.1l.32 1.33.03.1c.1.3.38.52.71.56l.12.01h1.81a.9.9 0 0 0 .75-.53l.03-.1zM10 3a4.9 4.9 0 0 0-4.98 4.41L5 7.63V8q.08 1.95 1.9 3.67.27.27.4.64l.05.15.37 1.54h4.57l.38-1.61.05-.16q.13-.32.39-.56Q15 9.87 15 7.8A4.9 4.9 0 0 0 10 3'
    'megaphone_20_regular' = 'M18 4.8c0-.98-.93-1.7-1.89-1.45l-13 3.47A1.5 1.5 0 0 0 2 8.27v2.5c0 .65.41 1.23 1.03 1.43l1.97.66v.89a3.25 3.25 0 0 0 6.27 1.2l4.76 1.59A1.5 1.5 0 0 0 18 15.1zm-7.68 9.83A2.25 2.25 0 0 1 6 13.75v-.56zm6.05-10.31a.5.5 0 0 1 .63.48v10.31a.5.5 0 0 1-.66.48l-13-4.34a.5.5 0 0 1-.34-.47V8.27a.5.5 0 0 1 .37-.48z'
    'mic_20_regular' = 'M10 13a3 3 0 0 0 3-3V5a3 3 0 1 0-6 0v5a3 3 0 0 0 3 3m0-1a2 2 0 0 1-2-2V5a2 2 0 1 1 4 0v5a2 2 0 0 1-2 2M5 9.5c.28 0 .5.22.5.5a4.5 4.5 0 1 0 9 0 .5.5 0 0 1 1 0 5.5 5.5 0 0 1-5 5.48v2.02a.5.5 0 0 1-1 0v-2.02a5.5 5.5 0 0 1-5-5.48c0-.28.22-.5.5-.5'
    'navigation_20_regular' = 'M2 4.5c0-.28.22-.5.5-.5h15a.5.5 0 0 1 0 1h-15a.5.5 0 0 1-.5-.5m0 5c0-.28.22-.5.5-.5h15a.5.5 0 0 1 0 1h-15a.5.5 0 0 1-.5-.5m.5 4.5a.5.5 0 0 0 0 1h15a.5.5 0 0 0 0-1z'
    'news_20_regular' = 'M5 6.5c0-.28.22-.5.5-.5h7a.5.5 0 0 1 0 1h-7a.5.5 0 0 1-.5-.5M10.5 9a.5.5 0 0 0 0 1h2a.5.5 0 0 0 0-1zm-.5 3.5c0-.28.22-.5.5-.5h2a.5.5 0 0 1 0 1h-2a.5.5 0 0 1-.5-.5M5.5 9a.5.5 0 0 0-.5.5v3c0 .28.22.5.5.5h3a.5.5 0 0 0 .5-.5v-3a.5.5 0 0 0-.5-.5zm.5 3v-2h2v2zM2 5c0-1.1.9-2 2-2h10a2 2 0 0 1 2 2v1a2 2 0 0 1 2 2v5.5a2.5 2.5 0 0 1-2.5 2.5h-11A2.5 2.5 0 0 1 2 13.5zm13 0a1 1 0 0 0-1-1H4a1 1 0 0 0-1 1v8.5c0 .83.67 1.5 1.5 1.5h11c.83 0 1.5-.67 1.5-1.5V8a1 1 0 0 0-1-1v6.5a.5.5 0 0 1-1 0z'
    'plug_connected_20_regular' = 'M17.85 2.85a.5.5 0 0 0-.7-.7L14.48 4.8a4.04 4.04 0 0 0-5.33.34l-.3.3a1.5 1.5 0 0 0 0 2.1l3.6 3.6c.58.59 1.52.59 2.1 0l.3-.3a4.04 4.04 0 0 0 .34-5.33zm-4 7.6c-.2.19-.5.19-.7 0l-3.6-3.6c-.19-.2-.19-.5 0-.7l.3-.3a3.04 3.04 0 0 1 4.3 4.3zm-6.3-1.6a1.5 1.5 0 0 0-2.1 0l-.3.3a4.04 4.04 0 0 0-.34 5.33l-2.66 2.67a.5.5 0 0 0 .7.7l2.67-2.66a4.04 4.04 0 0 0 5.33-.34l.3-.3c.59-.58.59-1.52 0-2.1zm-1.4.7c.2-.19.5-.19.7 0l3.6 3.6c.19.2.19.5 0 .7l-.3.3a3.04 3.04 0 1 1-4.3-4.3z'
    'power_20_regular' = 'M10.5 2.5a.5.5 0 0 0-1 0v6a.5.5 0 0 0 1 0zM13.74 4a.5.5 0 1 0-.5.87 6.5 6.5 0 1 1-6.49 0 .5.5 0 1 0-.5-.87 7.5 7.5 0 1 0 7.5 0'
    'print_20_regular' = 'M5 4.5C5 3.67 5.67 3 6.5 3h7c.83 0 1.5.67 1.5 1.5V5h.5A2.5 2.5 0 0 1 18 7.5v5c0 .83-.67 1.5-1.5 1.5H15v1.5c0 .83-.67 1.5-1.5 1.5h-7A1.5 1.5 0 0 1 5 15.5V14H3.5A1.5 1.5 0 0 1 2 12.5v-5A2.5 2.5 0 0 1 4.5 5H5zM6 5h8v-.5a.5.5 0 0 0-.5-.5h-7a.5.5 0 0 0-.5.5zm-1 8v-1.5c0-.83.67-1.5 1.5-1.5h7c.83 0 1.5.67 1.5 1.5V13h1.5a.5.5 0 0 0 .5-.5v-5c0-.83-.67-1.5-1.5-1.5h-11C3.67 6 3 6.67 3 7.5v5c0 .28.22.5.5.5zm1.5-2a.5.5 0 0 0-.5.5v4c0 .28.22.5.5.5h7a.5.5 0 0 0 .5-.5v-4a.5.5 0 0 0-.5-.5z'
    'question_circle_20_filled' = 'M10 2a8 8 0 1 1 0 16 8 8 0 0 1 0-16m0 11.5a.75.75 0 1 0 0 1.5.75.75 0 0 0 0-1.5m0-8A2.5 2.5 0 0 0 7.5 8a.5.5 0 0 0 1 0 1.5 1.5 0 1 1 2.63.98l-.1.11-.12.1-.25.19q-.19.14-.35.32A3.2 3.2 0 0 0 9.5 12a.5.5 0 0 0 1 0c0-.76.2-1.25.53-1.61l.08-.08.08-.07.09-.07.22-.17.15-.12A2.5 2.5 0 0 0 10 5.5'
    'question_circle_20_regular' = 'M10 2a8 8 0 1 1 0 16 8 8 0 0 1 0-16m0 1a7 7 0 1 0 0 14 7 7 0 0 0 0-14m0 10.5a.75.75 0 1 1 0 1.5.75.75 0 0 1 0-1.5m0-8a2.5 2.5 0 0 1 1.65 4.38l-.15.12-.22.17-.09.07-.16.15c-.33.36-.53.85-.53 1.61a.5.5 0 0 1-1 0 3.2 3.2 0 0 1 1.16-2.62l.25-.19.12-.1A1.5 1.5 0 0 0 10 6.5c-.83 0-1.5.67-1.5 1.5a.5.5 0 0 1-1 0A2.5 2.5 0 0 1 10 5.5'
    'ram_20_regular' = 'M16.04 4q.39 0 .74.16A2.1 2.1 0 0 1 18 5.96V11a2 2 0 0 1-1 1.73v1.77a1.5 1.5 0 0 1-.44 1.05q-.2.21-.48.33-.28.14-.58.12h-4a.5.5 0 0 1-.35-.15L10 14.7l-1.15 1.15q-.14.15-.35.15h-4a1.5 1.5 0 0 1-1.05-.44q-.21-.2-.33-.48A1.3 1.3 0 0 1 3 14.5v-1.77q-.45-.26-.73-.73A2 2 0 0 1 2 11V5.96q0-.38.16-.74A2.1 2.1 0 0 1 3.96 4zM17 6a1 1 0 0 0-.08-.38 1 1 0 0 0-.2-.32A1 1 0 0 0 16 5H3.99a1 1 0 0 0-.7.29q-.14.14-.22.32A1 1 0 0 0 3 6v5q0 .2.08.4.08.17.2.31.15.14.32.21T4 12h12a1 1 0 0 0 .7-.29q.14-.14.22-.32A1 1 0 0 0 17 11zm-2 0q.2 0 .38.08t.32.2q.15.14.22.33A1 1 0 0 1 16 7v3a1 1 0 0 1-.29.7q-.14.14-.32.22A1 1 0 0 1 15 11H5a1 1 0 0 1-.4-.08 1 1 0 0 1-.31-.2 1 1 0 0 1-.21-.32A1 1 0 0 1 4 10V7a1 1 0 0 1 .29-.7q.14-.14.32-.22A1 1 0 0 1 5 6zM7.5 7H5v3h2.5zm4 3V7h-3v3zm1 0H15V7h-2.5zm3.5 3H4v1.5q0 .2.15.35t.35.15h3.8l1.35-1.35q.14-.15.35-.15t.35.15L11.71 15h3.79q.2 0 .35-.15t.15-.35z'
    'search_20_regular' = 'M13.73 14.44a6.5 6.5 0 1 1 .7-.7l3.42 3.4a.5.5 0 0 1-.63.77l-.07-.06zm-.71-.71A5.5 5.5 0 0 0 15 9.5a5.5 5.5 0 1 0-1.98 4.23'
    'settings_20_filled' = 'M1.91 7.38A8.5 8.5 0 0 1 3.7 4.3a.5.5 0 0 1 .54-.13l1.92.68a1 1 0 0 0 1.32-.76l.36-2a.5.5 0 0 1 .4-.4 9 9 0 0 1 3.55 0q.32.08.38.4l.37 2a1 1 0 0 0 1.32.76l1.92-.68a.5.5 0 0 1 .54.13 8.5 8.5 0 0 1 1.78 3.08q.08.31-.15.54l-1.56 1.32a1 1 0 0 0 0 1.52l1.56 1.32a.5.5 0 0 1 .15.54 8.5 8.5 0 0 1-1.78 3.08.5.5 0 0 1-.54.13l-1.92-.68a1 1 0 0 0-1.32.76l-.37 2a.5.5 0 0 1-.38.4 8.5 8.5 0 0 1-3.56 0 .5.5 0 0 1-.39-.4l-.36-2a1 1 0 0 0-1.32-.76l-1.92.68a.5.5 0 0 1-.54-.13 8.5 8.5 0 0 1-1.78-3.08.5.5 0 0 1 .15-.54l1.56-1.32a1 1 0 0 0 0-1.52L2.06 7.92a.5.5 0 0 1-.15-.54M8 10a2 2 0 1 0 4 0 2 2 0 0 0-4 0'
    'settings_20_regular' = 'M1.91 7.38A8.5 8.5 0 0 1 3.7 4.3a.5.5 0 0 1 .54-.13l1.92.68a1 1 0 0 0 1.32-.76l.36-2a.5.5 0 0 1 .4-.4 9 9 0 0 1 3.55 0q.32.08.38.4l.37 2a1 1 0 0 0 1.32.76l1.92-.68a.5.5 0 0 1 .54.13 8.5 8.5 0 0 1 1.78 3.08q.08.31-.15.54l-1.56 1.32a1 1 0 0 0 0 1.52l1.56 1.32a.5.5 0 0 1 .15.54 8.5 8.5 0 0 1-1.78 3.08.5.5 0 0 1-.54.13l-1.92-.68a1 1 0 0 0-1.32.76l-.37 2a.5.5 0 0 1-.38.4 8.5 8.5 0 0 1-3.56 0 .5.5 0 0 1-.39-.4l-.36-2a1 1 0 0 0-1.32-.76l-1.92.68a.5.5 0 0 1-.54-.13 8.5 8.5 0 0 1-1.78-3.08.5.5 0 0 1 .15-.54l1.56-1.32a1 1 0 0 0 0-1.52L2.06 7.92a.5.5 0 0 1-.15-.54m1.06 0 1.3 1.1a2 2 0 0 1 0 3.04l-1.3 1.1q.45 1.19 1.25 2.16l1.6-.58a2 2 0 0 1 2.63 1.53l.3 1.67a8 8 0 0 0 2.5 0l.3-1.67a2 2 0 0 1 2.64-1.53l1.6.58a8 8 0 0 0 1.24-2.16l-1.3-1.1a2 2 0 0 1 0-3.04l1.3-1.1a8 8 0 0 0-1.25-2.16l-1.6.58a2 2 0 0 1-2.63-1.53l-.3-1.67a8 8 0 0 0-2.5 0l-.3 1.67A2 2 0 0 1 5.81 5.8l-1.6-.58a8 8 0 0 0-1.24 2.16M7.5 10a2.5 2.5 0 1 1 5 0 2.5 2.5 0 0 1-5 0m1 0a1.5 1.5 0 1 0 3 0 1.5 1.5 0 0 0-3 0'
    'shield_20_regular' = 'M9.72 2.08a.5.5 0 0 1 .56 0q2.9 1.94 6.3 2.43A.5.5 0 0 1 17 5v4.5c0 3.9-2.3 6.73-6.82 8.47a.5.5 0 0 1-.36 0C5.31 16.23 3 13.39 3 9.5V5a.5.5 0 0 1 .43-.5 15 15 0 0 0 6.3-2.42M9.6 3.35A16 16 0 0 1 4 5.43V9.5c0 3.4 1.97 5.86 6 7.46 4.03-1.6 6-4.07 6-7.46V5.43a16 16 0 0 1-5.6-2.08L10 3.1z'
    'speaker_2_20_regular' = 'M12 3a1 1 0 0 0-1.68-.73l-3.88 3.6A.5.5 0 0 1 6.1 6H3.5C2.67 6 2 6.67 2 7.5v5c0 .83.67 1.5 1.5 1.5h2.6a.5.5 0 0 1 .34.13l3.88 3.6a1 1 0 0 0 1.68-.74zM7.12 6.6 11 3v14l-3.88-3.6A1.5 1.5 0 0 0 6.1 13H3.5a.5.5 0 0 1-.5-.5v-5c0-.28.22-.5.5-.5h2.6c.38 0 .75-.14 1.02-.4m8.14-1.97a.5.5 0 0 1 .7.04 8 8 0 0 1 0 10.66.5.5 0 0 1-.74-.66 7 7 0 0 0 0-9.34.5.5 0 0 1 .04-.7m-1.18 8.3a.5.5 0 0 1-.18-.68 4.5 4.5 0 0 0 0-4.5.5.5 0 1 1 .86-.5 5.5 5.5 0 0 1 0 5.5.5.5 0 0 1-.68.18'
    'temperature_20_regular' = 'M10 6.5c.28 0 .5.22.5.5v5.06a2 2 0 1 1-1 0V7c0-.28.22-.5.5-.5M10 2a3 3 0 0 0-3 3v6.35A3.99 3.99 0 0 0 10 18a4 4 0 0 0 3-6.65V5a3 3 0 0 0-3-3m0 1a2 2 0 0 1 2 2v6.75l.14.15a3 3 0 1 1-4.29 0l.15-.15V5c0-1.1.9-2 2-2'
    'top_speed_20_filled' = 'M10 2a8 8 0 0 1 5.52 13.8.75.75 0 0 1-1.04-1.1 6.5 6.5 0 0 0 1.94-3.7h-1.17a.75.75 0 0 1 0-1.5h1.23a6.5 6.5 0 0 0-5.73-5.96v1.27c0 .4-.36.69-.75.69-.4 0-.75-.3-.75-.69V3.54A6.5 6.5 0 0 0 5.97 4.9l.8.82a.75.75 0 0 1-1.05 1.06l-.81-.82A6.5 6.5 0 0 0 3.52 9.5h1.3a.75.75 0 0 1 0 1.5H3.58c.2 1.34.82 2.54 1.71 3.48l.23.23.05.05a.75.75 0 0 1-1.09 1.03A8 8 0 0 1 10 2m3.2 4.1a.5.5 0 0 1 .74.64l-.01.01-.02.04-.08.14a195 195 0 0 1-2.1 3.64l-.37.6q-.15.24-.3.39a1.5 1.5 0 0 1-2.12-2.12c.12-.12.46-.4.86-.72a153 153 0 0 1 3.23-2.5q.08-.05.12-.09l.04-.02'
    'top_speed_20_regular' = 'M10 2a8 8 0 0 1 5.44 13.87l-.08.06a.5.5 0 0 1-.6-.8l.25-.24a7 7 0 0 0 1.97-4.39h-1.5A.5.5 0 0 1 15 10c0-.27.2-.5.48-.5h1.5a7 7 0 0 0-6.48-6.48v1.5A.5.5 0 0 1 10 5c-.27 0-.5-.2-.5-.48v-1.5A7 7 0 0 0 5.42 4.7l1.06 1.06c.2.2.17.5-.02.7-.18.18-.5.2-.69.01L4.71 5.42A7 7 0 0 0 3.02 9.5h1.5c.27 0 .48.23.48.5s-.2.5-.48.5h-1.5c.12 1.7.85 3.24 1.97 4.39l.25.24.07.08a.5.5 0 0 1-.75.66A8 8 0 0 1 10 2m3.2 4.1a.5.5 0 0 1 .74.64l-.01.01-.02.04-.08.14a195 195 0 0 1-2.1 3.64l-.37.6q-.15.24-.3.39a1.5 1.5 0 0 1-2.12-2.12c.12-.12.46-.4.86-.72a153 153 0 0 1 3.23-2.5q.08-.05.12-.09l.04-.02'
    'video_20_regular' = 'M5 4a3 3 0 0 0-3 3v6a3 3 0 0 0 3 3h5a3 3 0 0 0 3-3v-.32l3.04 2.1c.83.57 1.96-.03 1.96-1.03v-7.5c0-1-1.13-1.6-1.96-1.03L13 7.32V7a3 3 0 0 0-3-3zm8 4.54 3.6-2.5c.17-.1.4.01.4.21v7.5c0 .2-.23.32-.4.2L13 11.46zM3 7c0-1.1.9-2 2-2h5a2 2 0 0 1 2 2v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z'
    'warning_20_filled' = 'M7.37 3.56a3 3 0 0 1 5.26 0l5.5 10A3 3 0 0 1 15.5 18h-11a3 3 0 0 1-2.63-4.44zM10 12.75a.75.75 0 1 0 0 1.5.75.75 0 0 0 0-1.5m0-6.25a.5.5 0 0 0-.5.5v4a.5.5 0 0 0 1 0V7a.5.5 0 0 0-.5-.5'
    'weather_moon_20_regular' = 'M15.5 13.5A6.98 6.98 0 0 1 4 14.39c2.83-1.09 4.56-2.42 5.6-4.4 1.04-2 1.33-4.16.75-6.9q1.36.17 2.58.87a7 7 0 0 1 2.55 9.54M5.45 16.92A7.98 7.98 0 1 0 9.88 2.04a.6.6 0 0 0-.61.73c.69 2.82.43 4.88-.55 6.76-.94 1.78-2.55 3.03-5.55 4.1a.6.6 0 0 0-.3.9 8 8 0 0 0 2.59 2.39'
    'weather_sunny_20_regular' = 'M10 2c.28 0 .5.22.5.5v1a.5.5 0 0 1-1 0v-1c0-.28.22-.5.5-.5m0 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8m0-1a3 3 0 1 1 0-6 3 3 0 0 1 0 6m7.5-2.5a.5.5 0 0 0 0-1h-1a.5.5 0 0 0 0 1zM10 16c.28 0 .5.22.5.5v1a.5.5 0 0 1-1 0v-1c0-.28.22-.5.5-.5m-6.5-5.5a.5.5 0 0 0 0-1H2.46a.5.5 0 0 0 0 1zm.65-6.35c.2-.2.5-.2.7 0l1 1a.5.5 0 1 1-.7.7l-1-1a.5.5 0 0 1 0-.7m.7 11.7a.5.5 0 0 1-.7-.7l1-1a.5.5 0 0 1 .7.7zm11-11.7a.5.5 0 0 0-.7 0l-1 1a.5.5 0 0 0 .7.7l1-1a.5.5 0 0 0 0-.7m-.7 11.7a.5.5 0 0 0 .7-.7l-1-1a.5.5 0 0 0-.7.7z'
    'window_20_filled' = 'M3 6a3 3 0 0 1 3-3h8a3 3 0 0 1 3 3v8a3 3 0 0 1-3 3H6a3 3 0 0 1-3-3zm1 1v7c0 1.1.9 2 2 2h8a2 2 0 0 0 2-2V7z'
    'window_20_regular' = 'M6 3a3 3 0 0 0-3 3v8a3 3 0 0 0 3 3h8a3 3 0 0 0 3-3V6a3 3 0 0 0-3-3zM4 6c0-1.1.9-2 2-2h8a2 2 0 0 1 2 2zm0 1h12v7a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2z'
    'wrench_20_filled' = 'M13.5 2a4.5 4.5 0 0 0-4.42 5.36l-6.42 6.66a2.36 2.36 0 0 0 3.37 3.3l6.37-6.46a4.5 4.5 0 0 0 5.49-5.37.5.5 0 0 0-.84-.24L14.5 7.79 12.2 5.5l2.55-2.55a.5.5 0 0 0-.24-.84 5 5 0 0 0-1-.11'
    'wrench_20_regular' = 'M9 6.5a4.5 4.5 0 0 1 6.35-4.1.5.5 0 0 1 .15.8l-2.3 2.3 1.3 1.3 2.3-2.3a.5.5 0 0 1 .8.15A4.5 4.5 0 0 1 13.5 11a5 5 0 0 1-1.1-.14l-6.37 6.45a2.36 2.36 0 0 1-3.37-3.3l6.42-6.65A5 5 0 0 1 9 6.5M13.5 3a3.5 3.5 0 0 0-3.39 4.39.5.5 0 0 1-.12.47L3.38 14.7a1.36 1.36 0 0 0 1.94 1.9l6.57-6.66a.5.5 0 0 1 .51-.12 3.5 3.5 0 0 0 4.53-4.05l-2.08 2.07a.5.5 0 0 1-.7 0l-2-2a.5.5 0 0 1 0-.7l2.07-2.08A4 4 0 0 0 13.5 3'
}
# Quem monta uma tela usa só estas funções. $App.Leve vem de janela.ps1: com ele, nada se move além do girador.

function Get-Duracao([int]$Ms) { [Windows.Duration][TimeSpan]::FromMilliseconds($Ms) }

# Anima um número com a curva do protótipo (0.32, 0.72, 0, 1). Em modo leve aplica o valor final direto.
function Start-Animacao($Alvo, $Propriedade, [double]$Para, [int]$Ms, $De = $null, [scriptblock]$AoTerminar) {
    if ($App.Leve) {
        $Alvo.BeginAnimation($Propriedade, $null); $Alvo.SetValue($Propriedade, $Para)
        if ($AoTerminar) { & $AoTerminar }
        return
    }
    $anim = New-Object Windows.Media.Animation.DoubleAnimationUsingKeyFrames
    if ($null -eq $De) { $De = [double]$Alvo.GetValue($Propriedade) }
    if ([double]::IsNaN($De)) { $De = $Para }
    [void]$anim.KeyFrames.Add((New-Object Windows.Media.Animation.DiscreteDoubleKeyFrame $De, ([Windows.Media.Animation.KeyTime][TimeSpan]::Zero)))
    $curva = New-Object Windows.Media.Animation.KeySpline 0.32, 0.72, 0, 1
    [void]$anim.KeyFrames.Add((New-Object Windows.Media.Animation.SplineDoubleKeyFrame $Para, ([Windows.Media.Animation.KeyTime][TimeSpan]::FromMilliseconds($Ms)), $curva))
    if ($AoTerminar) { $anim.add_Completed($AoTerminar) }
    $Alvo.SetValue($Propriedade, $Para)
    $anim.FillBehavior = 'Stop'
    $Alvo.BeginAnimation($Propriedade, $anim)
}

# Surgir de leve: opacidade e um pequeno deslocamento para cima (ou crescimento, para ícones)
function Start-Surgir($Elemento, [int]$Ms = 320, [switch]$Crescer) {
    if ($App.Leve) { return }
    if ($Crescer) {
        $t = New-Object Windows.Media.ScaleTransform 1, 1
        $Elemento.RenderTransformOrigin = '0.5,0.5'; $Elemento.RenderTransform = $t
        Start-Animacao $t ([Windows.Media.ScaleTransform]::ScaleXProperty) 1 $Ms 0.8
        Start-Animacao $t ([Windows.Media.ScaleTransform]::ScaleYProperty) 1 $Ms 0.8
    } else {
        $t = New-Object Windows.Media.TranslateTransform
        $Elemento.RenderTransform = $t
        Start-Animacao $t ([Windows.Media.TranslateTransform]::YProperty) 0 $Ms 8
    }
    Start-Animacao $Elemento ([Windows.UIElement]::OpacityProperty) 1 $Ms 0
}

# Faz algo depois de um tempo, sem travar a janela
function Start-Depois([int]$Ms, [scriptblock]$Acao, $Dados) {
    $t = New-Object Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($Ms)
    $t.Tag = @{ Acao = $Acao; Dados = $Dados }
    $t.add_Tick({ $this.Stop(); & $this.Tag.Acao $this.Tag.Dados })
    $t.Start()
}

function New-Icone {
    param([Parameter(Mandatory, Position = 0)][string]$Nome, [double]$Tamanho = 20, [string]$Cor = 'Texto')
    if (-not $Icones.ContainsKey($Nome)) { throw "Ícone desconhecido: $Nome" }
    $p = New-Object Windows.Shapes.Path
    $p.Data = [Windows.Media.Geometry]::Parse('F1 ' + $Icones[$Nome])
    $p.SetResourceReference([Windows.Shapes.Shape]::FillProperty, $Cor)
    $tela = New-Object Windows.Controls.Canvas
    $tela.Width = 20; $tela.Height = 20
    [void]$tela.Children.Add($p)
    $v = New-Object Windows.Controls.Viewbox
    $v.Width = $Tamanho; $v.Height = $Tamanho; $v.Child = $tela
    $v.VerticalAlignment = 'Center'
    $v.Tag = $Nome
    $v
}

function New-Texto {
    param([Parameter(Position = 0)][string]$Texto, [double]$Tamanho = 14, [string]$Cor = 'Texto', [switch]$Forte, [switch]$Titulo)
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = $Texto
    $t.FontSize = $Tamanho
    $t.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty, $Cor)
    $t.VerticalAlignment = 'Center'
    $t.TextTrimming = 'CharacterEllipsis'
    if ($Forte) { $t.FontWeight = 'SemiBold' }
    if ($Titulo) { $t.FontFamily = 'Segoe UI Variable Display, Segoe UI' }
    $t
}

function Set-Nome($Elemento, [string]$Nome) { [Windows.Automation.AutomationProperties]::SetName($Elemento, $Nome) }

function New-Botao {
    param([Parameter(Position = 0)][string]$Texto, [switch]$Principal, [string]$Icone, [string]$Dica)
    if (-not $Texto -and (-not $Icone -or -not $Dica)) { throw 'Botão sem texto precisa de ícone e dica.' }
    $b = New-Object Windows.Controls.Button
    $b.SetResourceReference([Windows.FrameworkElement]::StyleProperty, $(if ($Principal) { 'BotaoPrincipal' } else { 'Botao' }))
    $cor = if ($Principal) { 'SobreAzul' } else { 'Texto' }
    $caixa = New-Object Windows.Controls.StackPanel
    $caixa.Orientation = 'Horizontal'
    if ($Icone) { [void]$caixa.Children.Add((New-Icone $Icone -Tamanho 18 -Cor $cor)) }
    if ($Texto) {
        $t = New-Texto $Texto -Cor $cor
        if ($Icone) { $t.Margin = '8,0,0,0' }
        [void]$caixa.Children.Add($t)
    } else { $b.Padding = '10,0' }
    $b.Content = $caixa
    Set-Nome $b $(if ($Texto) { $Texto } else { $Dica })
    if ($Dica) { $b.ToolTip = $Dica }
    $b
}

# Estado de um botão de correção: normal, girando (desligado, com círculo) ou feito (com o certo)
function Set-BotaoEstado {
    param([Parameter(Mandatory)]$Botao, [Parameter(Mandatory)][ValidateSet('normal', 'girando', 'feito')][string]$Estado)
    if ($Estado -ne 'normal' -and -not $Botao.Resources.Contains('conteudo')) {
        $Botao.Resources['conteudo'] = $Botao.Content
        if ($Botao.ActualWidth -gt 0) { $Botao.Width = $Botao.ActualWidth }
    }
    $cor = if ($Botao.Style -and $Botao.Style -eq $Botao.TryFindResource('BotaoPrincipal')) { 'SobreAzul' } else { 'Texto' }
    switch ($Estado) {
        'girando' { $Botao.Content = New-Girador -Tamanho 16 -Cor $cor; $Botao.IsEnabled = $false }
        'feito' {
            $ok = New-Icone 'checkmark_20_filled' -Tamanho 16 -Cor $cor
            $Botao.Content = $ok; $Botao.IsEnabled = $false
            Start-Surgir $ok 350 -Crescer
        }
        'normal' {
            if ($Botao.Resources.Contains('conteudo')) {
                $Botao.Content = $Botao.Resources['conteudo']; $Botao.Resources.Remove('conteudo')
            }
            $Botao.Width = [double]::NaN; $Botao.IsEnabled = $true
        }
    }
}

# Move a bolinha da chave até a posição do estado atual
function Set-BolaDaChave($Chave, [bool]$Animar) {
    $bola = $Chave.Template.FindName('Bola', $Chave)
    if (-not $bola) { return }
    $t = $bola.RenderTransform
    if ($t.IsFrozen) { $t = New-Object Windows.Media.TranslateTransform; $bola.RenderTransform = $t }
    $x = if ($Chave.IsChecked) { 18 } else { 0 }
    if ($Animar) { Start-Animacao $t ([Windows.Media.TranslateTransform]::XProperty) $x 260 }
    else { $t.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, $null); $t.X = $x }
}

function New-Chave {
    param([Parameter(Mandatory, Position = 0)][string]$Nome, [switch]$Ligada)
    $c = New-Object Windows.Controls.Primitives.ToggleButton
    $c.SetResourceReference([Windows.FrameworkElement]::StyleProperty, 'Chave')
    $c.IsChecked = [bool]$Ligada
    Set-Nome $c $Nome
    $c.add_Loaded({ [void]$this.ApplyTemplate(); Set-BolaDaChave $this $false })
    $c.add_Checked({ Set-BolaDaChave $this $true })
    $c.add_Unchecked({ Set-BolaDaChave $this $true })
    $c
}

# Cartão: borda arredondada com uma pilha dentro (.Child)
function New-Cartao {
    $b = New-Object Windows.Controls.Border
    $b.CornerRadius = 12; $b.BorderThickness = 1
    $b.SetResourceReference([Windows.Controls.Border]::BackgroundProperty, 'Cartao')
    $b.SetResourceReference([Windows.Controls.Border]::BorderBrushProperty, 'Linha')
    $b.Child = New-Object Windows.Controls.StackPanel
    $b
}

function New-Linha {
    param($Icone, [string]$Texto, [string]$Dica, [Windows.UIElement]$Direita, [string]$CorIcone = 'Texto', [string]$Detalhe)
    $linha = New-Object Windows.Controls.Border
    $linha.BorderThickness = '0,1,0,0'; $linha.MinHeight = 54; $linha.Padding = '16,8'
    $linha.SetResourceReference([Windows.Controls.Border]::BorderBrushProperty, 'Linha')
    $g = New-Object Windows.Controls.Grid
    foreach ($w in 'Auto', '*', 'Auto') {
        $col = New-Object Windows.Controls.ColumnDefinition
        $col.Width = [Windows.GridLength](New-Object Windows.GridLengthConverter).ConvertFromString($w)
        [void]$g.ColumnDefinitions.Add($col)
    }
    if ($Icone) {
        $i = if ($Icone -is [string]) { New-Icone $Icone -Cor $CorIcone } else { $Icone }
        $i.Margin = '0,0,14,0'; $i.VerticalAlignment = 'Center'
        [void]$g.Children.Add($i)
    }
    $t = New-Texto $Texto
    $t.TextWrapping = 'Wrap'
    if ($Dica) { $t.ToolTip = New-Dica $Dica; $t.HorizontalAlignment = 'Left' }
    $meio = $t
    if ($Detalhe) {
        $meio = New-Object Windows.Controls.StackPanel
        $meio.VerticalAlignment = 'Center'
        $sub = New-Texto $Detalhe -Tamanho 12 -Cor 'Texto2'
        $sub.TextWrapping = 'Wrap'
        [void]$meio.Children.Add($t); [void]$meio.Children.Add($sub)
    }
    [Windows.Controls.Grid]::SetColumn($meio, 1)
    [void]$g.Children.Add($meio)
    if ($Direita) {
        $Direita.Margin = '14,0,0,0'; $Direita.VerticalAlignment = 'Center'
        [Windows.Controls.Grid]::SetColumn($Direita, 2)
        [void]$g.Children.Add($Direita)
    }
    $linha.Child = $g
    $linha
}

# Cartão já com linhas; a primeira fica sem o risco de cima
function New-Lista([object[]]$Linhas) {
    $c = New-Cartao
    foreach ($l in $Linhas) { [void]$c.Child.Children.Add($l) }
    if ($c.Child.Children.Count) { $c.Child.Children[0].BorderThickness = '0' }
    $c
}

# Lista comprida: o que aparece de cara entra já, o resto em pedaços, para a janela continuar atendendo.
# $Linha recebe (item, contexto) e roda depois de a tela pronta: não enxerga variáveis de quem chamou
function New-ListaAosPoucos([object[]]$Itens, [scriptblock]$Linha, $Contexto) {
    $c = New-Lista @()
    $fila = New-Object System.Collections.Queue
    foreach ($i in $Itens) { if ($null -ne $i) { $fila.Enqueue($i) } }
    $d = @{ Fila = $fila; Linha = $Linha; Contexto = $Contexto; Painel = $c.Child }
    Add-PedacoDaLista $d 14
    if ($c.Child.Children.Count) { $c.Child.Children[0].BorderThickness = '0' }
    $c
}

function Add-PedacoDaLista([hashtable]$D, [int]$Quantos = 6) {
    while ($Quantos-- -gt 0 -and $D.Fila.Count) { [void]$D.Painel.Children.Add((& $D.Linha $D.Fila.Dequeue() $D.Contexto)) }
    if ($D.Fila.Count) { Start-Depois 15 { param($d) Add-PedacoDaLista $d } $D }
}

# Recolhe (ou mostra) um elemento pela altura, como as linhas do protótipo
function Set-Recolhido($Elemento, [bool]$Recolher, [scriptblock]$AoTerminar) {
    $altura = [Windows.FrameworkElement]::MaxHeightProperty
    $Elemento.ClipToBounds = $true
    if ($Recolher) {
        $de = if ($Elemento.ActualHeight -gt 0) { $Elemento.ActualHeight } else { 0 }
        $Elemento.MinHeight = 0
        Start-Animacao $Elemento ([Windows.UIElement]::OpacityProperty) 0 250
        Start-Animacao $Elemento $altura 0 340 $de $AoTerminar
    } else {
        $Elemento.Visibility = 'Visible'
        $Elemento.Measure((New-Object Windows.Size ([double]::PositiveInfinity), ([double]::PositiveInfinity)))
        $Elemento.BeginAnimation($altura, $null)
        $Elemento.MaxHeight = [double]::PositiveInfinity
        $Elemento.Measure((New-Object Windows.Size ([double]::PositiveInfinity), ([double]::PositiveInfinity)))
        $h = $Elemento.DesiredSize.Height
        Start-Animacao $Elemento ([Windows.UIElement]::OpacityProperty) 1 250 0
        if (-not $App.Leve) {
            $anim = New-Object Windows.Media.Animation.DoubleAnimation 0, $h, (Get-Duracao 340)
            $anim.FillBehavior = 'Stop'
            $Elemento.BeginAnimation($altura, $anim)
        }
    }
}

# Círculo fino girando; é o único movimento que continua no modo leve
function New-Girador {
    param([double]$Tamanho = 92, [string]$Icone, [string]$Cor = 'Azul')
    $traco = if ($Tamanho -le 24) { 2 } else { 3 }
    $raio = $Tamanho / 2 - $traco
    $meio = $Tamanho / 2
    $g = New-Object Windows.Controls.Grid
    $g.Width = $Tamanho; $g.Height = $Tamanho
    if ($Tamanho -gt 24) {
        $trilho = New-Object Windows.Shapes.Ellipse
        $trilho.Width = 2 * $raio + $traco; $trilho.Height = $trilho.Width; $trilho.StrokeThickness = $traco
        $trilho.SetResourceReference([Windows.Shapes.Shape]::StrokeProperty, 'Barra')
        [void]$g.Children.Add($trilho)
    }
    $angulo = $raio * 1.7 / $raio   # mesmo comprimento de arco do protótipo, em radianos
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $d = [string]::Format($inv, 'M {0},{1} A {2},{2} 0 0 1 {3},{4}', ($meio + $raio), $meio, $raio,
        ($meio + $raio * [math]::Cos($angulo)), ($meio + $raio * [math]::Sin($angulo)))
    $arco = New-Object Windows.Shapes.Path
    $arco.Data = [Windows.Media.Geometry]::Parse($d)
    $arco.Width = $Tamanho; $arco.Height = $Tamanho
    $arco.StrokeThickness = $traco
    $arco.StrokeStartLineCap = 'Round'; $arco.StrokeEndLineCap = 'Round'
    $arco.SetResourceReference([Windows.Shapes.Shape]::StrokeProperty, $Cor)
    $giro = New-Object Windows.Media.RotateTransform 0, $meio, $meio
    $arco.RenderTransform = $giro
    $volta = New-Object Windows.Media.Animation.DoubleAnimation 0, 360, (Get-Duracao 900)
    $volta.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
    $giro.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $volta)
    [void]$g.Children.Add($arco)
    if ($Icone) {
        $i = New-Icone $Icone -Tamanho 34
        $i.HorizontalAlignment = 'Center'
        [void]$g.Children.Add($i)
    }
    $g
}

# ------------------------------------------------------------ montagem de tela

# Chama uma ação recebida nos dados da tela. Sem a ação, não faz nada.
function Invoke-Acao($Dados, [string]$Nome) {
    $acao = if ($Dados.Acoes) { $Dados.Acoes[$Nome] }
    if ($acao) { & $acao @args }
}

function New-Cabecalho([string]$Titulo, [object[]]$Direita) {
    $g = New-Object Windows.Controls.DockPanel
    $g.MinHeight = 38; $g.Margin = '0,0,0,20'
    if ($Direita) {
        $caixa = New-Object Windows.Controls.StackPanel
        $caixa.Orientation = 'Horizontal'; $caixa.VerticalAlignment = 'Center'
        foreach ($e in $Direita) { if ($caixa.Children.Count) { $e.Margin = '8,0,0,0' }; [void]$caixa.Children.Add($e) }
        [Windows.Controls.DockPanel]::SetDock($caixa, 'Right')
        [void]$g.Children.Add($caixa)
    }
    [void]$g.Children.Add((New-Texto $Titulo -Tamanho 26 -Forte -Titulo))
    $g
}

function New-Secao([string]$Titulo) {
    $t = New-Texto $Titulo -Forte
    $t.Margin = '0,22,0,8'
    $t
}

# Colunas iguais com 10 px entre elas
function New-Colunas([object[]]$Itens) {
    $g = New-Object Windows.Controls.Primitives.UniformGrid
    $g.Rows = 1; $g.Columns = $Itens.Count; $g.Margin = '-5,0,-5,0'
    foreach ($i in $Itens) { $i.Margin = '5,0,5,0'; [void]$g.Children.Add($i) }
    $g
}

# Marca de um programa: lado do desenho e pares (cor, caminho). Cor sem # é um recurso do tema.
function New-Marca($Marca) {
    $lado, $partes = $Marca
    $tela = New-Object Windows.Controls.Canvas
    $tela.Width = 256; $tela.Height = $lado
    for ($i = 0; $i -lt $partes.Count; $i += 2) {
        $p = New-Object Windows.Shapes.Path
        if ($partes[$i].StartsWith('#')) { $p.Fill = [Windows.Media.BrushConverter]::new().ConvertFromString($partes[$i]) }
        else { $p.SetResourceReference([Windows.Shapes.Shape]::FillProperty, $partes[$i]) }
        $p.Data = [Windows.Media.Geometry]::Parse('F1 ' + $partes[$i + 1])
        [void]$tela.Children.Add($p)
    }
    $v = New-Object Windows.Controls.Viewbox
    $v.Width = 24; $v.Height = 24; $v.Child = $tela
    $v
}

function New-Dica([string]$Texto) {
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = $Texto; $t.MaxWidth = 340; $t.TextWrapping = 'Wrap'
    $t
}

# Dica no mouse e no teclado; o leitor de tela recebe o mesmo texto
function Set-Dica($Elemento, [string]$Texto) {
    if (-not $Texto) { return }
    $Elemento.ToolTip = New-Dica $Texto
    [Windows.Automation.AutomationProperties]::SetHelpText($Elemento, $Texto)
}

# ------------------------------------------------------------ controles

function New-Caixa {
    param([Parameter(Mandatory, Position = 0)][string]$Nome, [switch]$Marcada)
    $c = New-Object Windows.Controls.CheckBox
    $c.SetResourceReference([Windows.FrameworkElement]::StyleProperty, 'Caixa')
    $c.IsChecked = [bool]$Marcada; $c.VerticalAlignment = 'Center'
    Set-Nome $c $Nome
    $c
}

function Update-CartaoModo($Cartao) {
    $marcado = [bool]$Cartao.IsChecked
    $icone = New-Icone "$($Cartao.Uid)_20_$(if ($marcado) { 'filled' } else { 'regular' })" -Tamanho 26 -Cor $(if ($marcado) { 'Azul' } else { 'Texto' })
    $icone.HorizontalAlignment = 'Center'
    $Cartao.Content.Children[0].Child = $icone
    $Cartao.Content.Children[1].SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty, $(if ($marcado) { 'Azul' } else { 'Texto' }))
}

# Icone = nome sem tamanho (ex.: 'desktop'); precisa das versões regular e filled
function New-CartaoModo {
    param([Parameter(Mandatory, Position = 0)][string]$Nome, [Parameter(Mandatory)][string]$Icone, [string]$Grupo = 'modo', [switch]$Marcado)
    $r = New-Object Windows.Controls.RadioButton
    $r.SetResourceReference([Windows.FrameworkElement]::StyleProperty, 'CartaoModo')
    $r.GroupName = $Grupo; $r.Uid = $Icone
    $caixa = New-Object Windows.Controls.StackPanel
    $lugar = New-Object Windows.Controls.Border
    $lugar.Height = 26
    $t = New-Texto $Nome -Tamanho 12
    $t.HorizontalAlignment = 'Center'; $t.Margin = '0,8,0,0'
    [void]$caixa.Children.Add($lugar); [void]$caixa.Children.Add($t)
    $r.Content = $caixa
    $r.IsChecked = [bool]$Marcado
    Update-CartaoModo $r
    $r.add_Checked({ Update-CartaoModo $this })
    $r.add_Unchecked({ Update-CartaoModo $this })
    Set-Nome $r $Nome
    $r
}

function New-Abas {
    param([Parameter(Mandatory)][object[]]$Abas, [string]$Nome = 'Abas')
    $t = New-Object Windows.Controls.TabControl
    $t.SetResourceReference([Windows.FrameworkElement]::StyleProperty, 'Abas')
    Set-Nome $t $Nome
    foreach ($a in $Abas) {
        $aba = New-Object Windows.Controls.TabItem
        $aba.SetResourceReference([Windows.FrameworkElement]::StyleProperty, 'Aba')
        $aba.Header = $a.Nome
        $pilha = New-Object Windows.Controls.StackPanel
        foreach ($e in $a.Itens) { [void]$pilha.Children.Add($e) }
        $aba.Content = $pilha
        Set-Nome $aba $a.Nome
        [void]$t.Items.Add($aba)
    }
    $t.SelectedIndex = 0
    $t
}

function New-Busca {
    param([Parameter(Mandatory, Position = 0)][string]$Nome)
    $t = New-Object Windows.Controls.TextBox
    $t.SetResourceReference([Windows.FrameworkElement]::StyleProperty, 'Busca')
    $t.Tag = $Nome
    Set-Nome $t $Nome
    $g = New-Object Windows.Controls.Grid
    $g.Margin = '0,0,0,10'
    $lupa = New-Icone 'search_20_regular' -Tamanho 16 -Cor 'Texto2'
    $lupa.HorizontalAlignment = 'Left'; $lupa.Margin = '11,0,0,0'; $lupa.IsHitTestVisible = $false
    [void]$g.Children.Add($t); [void]$g.Children.Add($lupa)
    @{ Quadro = $g; Texto = $t }
}

function New-Escolha {
    param([Parameter(Mandatory, Position = 0)][string]$Nome, [Parameter(Mandatory)][object[]]$Opcoes, [string]$Atual)
    $c = New-Object Windows.Controls.ComboBox
    $c.SetResourceReference([Windows.FrameworkElement]::StyleProperty, 'Escolha')
    foreach ($o in $Opcoes) {
        $i = New-Object Windows.Controls.ComboBoxItem
        $i.Content = $o.Nome; $i.Uid = $o.Id
        [void]$c.Items.Add($i)
        if ($o.Id -eq $Atual) { $c.SelectedItem = $i }
    }
    Set-Nome $c $Nome
    $c
}

# Botão de linha inteira com texto à esquerda e seta à direita
function New-BotaoLinha([string]$Texto, [switch]$Titulo) {
    $b = New-Object Windows.Controls.Button
    $b.SetResourceReference([Windows.FrameworkElement]::StyleProperty, 'BotaoLinha')
    $b.MinHeight = if ($Titulo) { 36 } else { 46 }
    $b.Padding = if ($Titulo) { '4,0' } else { '16,0' }
    $d = New-Object Windows.Controls.DockPanel
    $seta = New-Object Windows.Controls.Border
    $seta.Child = New-Icone 'chevron_down_20_regular' -Tamanho 16 -Cor 'Texto2'
    [Windows.Controls.DockPanel]::SetDock($seta, 'Right')
    $t = if ($Titulo) { New-Texto $Texto -Forte } else { New-Texto $Texto -Cor 'Texto2' }
    [void]$d.Children.Add($seta); [void]$d.Children.Add($t)
    $b.Content = $d
    Set-Nome $b $Texto
    $b
}

function Switch-Painel($Botao) {
    $painel = $Botao.Tag
    $abrir = $painel.Visibility -ne 'Visible'
    if ($abrir) { Set-Recolhido $painel $false } else { $painel.Visibility = 'Collapsed' }
    $texto = $Botao.Content.Children[1]
    if ($texto.Text -like 'Mostrar *') {
        $texto.Text = if ($abrir) { 'Mostrar menos' } else { "Mostrar mais ($($painel.Children.Count))" }
        Set-Nome $Botao $texto.Text
    }
    $Botao.Content.Children[0].Child = New-Icone $(if ($abrir) { 'chevron_up_20_regular' } else { 'chevron_down_20_regular' }) -Tamanho 16 -Cor 'Texto2'
}

# Cartão com as linhas principais e o resto atrás de "Mostrar mais"
function New-Grupo {
    param([object[]]$Principais, [object[]]$Extras)
    $c = New-Lista $Principais
    if ($Extras) {
        $painel = New-Object Windows.Controls.StackPanel
        $painel.Visibility = 'Collapsed'
        foreach ($e in $Extras) { [void]$painel.Children.Add($e) }
        $mais = New-BotaoLinha "Mostrar mais ($($Extras.Count))"
        $mais.Tag = $painel
        $mais.add_Click({ Switch-Painel $this })
        $borda = New-Object Windows.Controls.Border
        $borda.BorderThickness = '0,1,0,0'
        $borda.SetResourceReference([Windows.Controls.Border]::BorderBrushProperty, 'Linha')
        $borda.Child = $mais
        [void]$c.Child.Children.Add($painel); [void]$c.Child.Children.Add($borda)
    }
    $c
}

# ------------------------------------------------------------ tarefas

# Linha de uma tarefa da biblioteca. Item: @{Id;Nome;Icone;Descricao;Aviso;Botao;Ligado}; o lido de verdade traz
# também Estado (ligado, desligado, parcial, desconhecido, naoaplica), Bloqueado e Motivo.
# Com Botao vira ação com botão; sem, vira chave. Aviso pede confirmação antes de mudar.
function New-LinhaTarefa($Item, $Dados) {
    $dica = if ($Item.Aviso) { "$($Item.Descricao)`n`n$($Item.Aviso)" } else { $Item.Descricao }
    # o que não é um simples ligado ou desligado diz o nome na linha e o motivo na dica
    $rotulo = if ($Item.Bloqueado) { 'Bloqueado' } else { switch ($Item.Estado) { 'parcial' { 'Parcial' } 'desconhecido' { 'Não verificado' } 'naoaplica' { 'Não se aplica' } } }
    if ($Item.Motivo) { $dica += "`n`n$($Item.Motivo)" }
    elseif ($Item.Estado -eq 'parcial') { $dica += "`n`nSó uma parte do ajuste está aplicada" }
    if ($Item.Estado -eq 'naoaplica') {
        $c = New-Object Windows.Controls.Control
        $c.Focusable = $false
    } elseif ($Item.Botao) {
        $c = New-Botao $Item.Botao
        Set-Nome $c "$($Item.Botao): $($Item.Nome)"
        $c.add_Click({
            $t = $this.Tag
            $rodar = { param($t) Invoke-Acao $t.Dados 'Executar' $t.Item $t.Controle }
            if ($t.Item.Aviso -or $t.Item.Confirmar) {
                Show-Confirmacao -Titulo "$($t.Item.Nome)?" -Texto $(if ($t.Item.Aviso) { $t.Item.Aviso } else { $t.Item.Descricao }) -Acao $t.Item.Botao -Origem $this -Argumento $t -AoConfirmar $rodar
            } else { & $rodar $t }
        })
    } elseif ($Item.Estado -eq 'desconhecido' -and -not $Item.Bloqueado) {
        # sem saber como está, uma chave numa das posições mentiria: só oferece ligar
        $c = New-Botao 'Ligar'
        Set-Nome $c "Ligar: $($Item.Nome)"
        $c.add_Click({
            $t = $this.Tag
            $rodar = { param($t) Invoke-Acao $t.Dados 'Alternar' $t.Item $true $t.Controle }
            if ($t.Item.Aviso) { Show-Confirmacao -Titulo "Ligar $($t.Item.Nome)?" -Texto $t.Item.Aviso -Acao 'Ligar' -Origem $this -Argumento $t -AoConfirmar $rodar }
            else { & $rodar $t }
        })
    } else {
        $c = New-Chave $Item.Nome -Ligada:([bool]$Item.Ligado)
        if ($Item.Bloqueado) { $c.IsEnabled = $false }
        $c.add_Click({
            $t = $this.Tag
            if ($this.IsChecked -and $t.Item.Aviso) {
                $this.IsChecked = $false
                Show-Confirmacao -Titulo "Ligar $($t.Item.Nome)?" -Texto $t.Item.Aviso -Acao 'Ligar' -Origem $this -Argumento $t -AoConfirmar {
                    param($t)
                    $t.Controle.IsChecked = $true; $t.Item.Ligado = $true
                    Invoke-Acao $t.Dados 'Alternar' $t.Item $true $t.Controle
                }
            } else {
                $t.Item.Ligado = [bool]$this.IsChecked
                Invoke-Acao $t.Dados 'Alternar' $t.Item $t.Item.Ligado $this
            }
        })
    }
    $c.Tag = @{ Item = $Item; Dados = $Dados; Controle = $c }
    $direita = $c
    if ($rotulo) {
        $direita = New-Object Windows.Controls.StackPanel
        $direita.Orientation = 'Horizontal'
        $r = New-Texto $rotulo -Tamanho 12 -Cor $(if ($Item.Estado -eq 'parcial' -or $Item.Bloqueado) { 'Alerta' } else { 'Texto2' })
        $r.Margin = '0,0,12,0'
        Set-Dica $r $dica
        [void]$direita.Children.Add($r); [void]$direita.Children.Add($c)
    }
    $linha = New-Linha -Icone $Item.Icone -Texto $Item.Nome -Direita $direita
    $c.Tag.Linha = $linha
    $linha.Child.Children[1].ToolTip = New-Dica $dica
    $linha.Child.Children[1].HorizontalAlignment = 'Left'
    Set-Dica $c $dica
    [Windows.Automation.AutomationProperties]::SetAutomationId($linha, "tarefa:$($Item.Id)")
    [Windows.Automation.AutomationProperties]::SetHelpText($linha, $dica)
    $linha
}

# ------------------------------------------------------------ confirmação dentro da janela

function Show-Confirmacao {
    param([Parameter(Mandatory)][string]$Titulo, [Parameter(Mandatory)][string]$Texto, [Parameter(Mandatory)][string]$Acao,
          [Parameter(Mandatory)][scriptblock]$AoConfirmar, $Argumento, $Origem = [Windows.Input.Keyboard]::FocusedElement, [switch]$SoAviso)
    $fundo = New-Object Windows.Controls.Border
    $fundo.Background = [Windows.Media.BrushConverter]::new().ConvertFromString('#66000000')
    $caixa = New-Object Windows.Controls.Border
    $caixa.Width = 440; $caixa.CornerRadius = 12; $caixa.BorderThickness = 1; $caixa.Padding = '24,20,24,20'
    $caixa.HorizontalAlignment = 'Center'; $caixa.VerticalAlignment = 'Center'
    $caixa.SetResourceReference([Windows.Controls.Border]::BackgroundProperty, 'Cartao')
    $caixa.SetResourceReference([Windows.Controls.Border]::BorderBrushProperty, 'Linha')
    foreach ($nav in 'Tab', 'Directional', 'ControlTab') { [Windows.Input.KeyboardNavigation]::"Set${nav}Navigation"($caixa, 'Cycle') }
    [Windows.Automation.AutomationProperties]::SetName($caixa, $Titulo)
    $pilha = New-Object Windows.Controls.StackPanel
    $t = New-Texto $Titulo -Tamanho 18 -Forte -Titulo
    $t.TextWrapping = 'Wrap'
    $frase = New-Texto $Texto -Cor 'Texto2'
    $frase.TextWrapping = 'Wrap'
    # revisão comprida rola dentro da caixa, sem empurrar os botões para fora
    $corpo = New-Object Windows.Controls.ScrollViewer
    $corpo.MaxHeight = 320; $corpo.VerticalScrollBarVisibility = 'Auto'; $corpo.Margin = '0,8,0,20'; $corpo.Content = $frase
    $botoes = New-Object Windows.Controls.StackPanel
    $botoes.Orientation = 'Horizontal'; $botoes.HorizontalAlignment = 'Right'
    $cancelar = New-Botao 'Cancelar'
    $cancelar.add_Click({ Close-Confirmacao })
    $ok = New-Botao $Acao -Principal
    $ok.Margin = '8,0,0,0'
    $ok.add_Click({
        $c = $App.Confirmacao
        Close-Confirmacao
        & $c.AoConfirmar $c.Argumento
    })
    if (-not $SoAviso) { [void]$botoes.Children.Add($cancelar) } else { $cancelar = $ok; $ok.Margin = '0' }
    [void]$botoes.Children.Add($ok)
    foreach ($e in $t, $corpo, $botoes) { [void]$pilha.Children.Add($e) }
    $caixa.Child = $pilha
    $UI.Camada.Children.Clear()
    [void]$UI.Camada.Children.Add($fundo); [void]$UI.Camada.Children.Add($caixa)
    $UI.Camada.Visibility = 'Visible'
    # o resto fica desligado: nem o mouse nem o teclado saem da caixa
    foreach ($n in 'Menu', 'Conteudo', 'BotaoMenu', 'BotaoTema') { $UI[$n].IsEnabled = $false }
    $App.Confirmacao = @{ AoConfirmar = $AoConfirmar; Argumento = $Argumento; Origem = $Origem; Caixa = $caixa; Cancelar = $cancelar }
    Start-Surgir $caixa 200
    # o foco começa no botão que não muda nada
    $cancelar.add_Loaded({ [void]$this.Focus() })
}

function Show-Aviso([string]$Titulo, [string]$Texto) {
    Show-Confirmacao -Titulo $Titulo -Texto $Texto -Acao 'Entendi' -AoConfirmar { } -SoAviso
}

function Close-Confirmacao {
    if (-not $App.Confirmacao) { return }
    $origem = $App.Confirmacao.Origem
    $App.Confirmacao = $null
    $UI.Camada.Visibility = 'Collapsed'
    $UI.Camada.Children.Clear()
    foreach ($n in 'Menu', 'Conteudo', 'BotaoMenu', 'BotaoTema') { $UI[$n].IsEnabled = $true }
    if ($origem -is [Windows.UIElement]) { $App.Janela.UpdateLayout(); [void]$origem.Focus() }
}

# ------------------------------------------------------------ espera e resultado grande

# Tela do meio com um ícone, um texto e, se quiser, algo embaixo
function New-Centro([object[]]$Itens) {
    $caixa = New-Object Windows.Controls.StackPanel
    $caixa.VerticalAlignment = 'Center'; $caixa.HorizontalAlignment = 'Center'
    foreach ($i in $Itens) { if ($caixa.Children.Count) { $i.Margin = '0,20,0,0' }; $i.HorizontalAlignment = 'Center'; [void]$caixa.Children.Add($i) }
    $quadro = New-Object Windows.Controls.Grid
    [void]$quadro.Children.Add($caixa)
    # acompanha a altura visível: fica no meio da janela sem criar barra de rolagem
    [void]$quadro.SetBinding([Windows.FrameworkElement]::HeightProperty, (New-Object Windows.Data.Binding 'ViewportHeight' -Property @{ Source = $UI.Conteudo }))
    $quadro
}

# Troca o conteúdo pelo círculo de espera. Quem chama avisa cada passo com Set-EsperaPasso.
function Show-Espera {
    $App.Visita++
    $circulo = New-Girador -Tamanho 92
    $centro = New-Object Windows.Controls.Border
    $centro.Width = 34; $centro.Height = 34
    [void]$circulo.Children.Add($centro)
    $legenda = New-Texto '' -Cor 'Texto2'
    [Windows.Automation.AutomationProperties]::SetLiveSetting($legenda, 'Polite')
    $quadro = New-Centro @($circulo, $legenda)
    $UI.Conteudo.Content = $quadro
    $UI.Conteudo.ScrollToTop()
    Start-Surgir $quadro 300
    @{ Centro = $centro; Legenda = $legenda; Visita = $App.Visita }
}

function Set-EsperaPasso($Espera, [string]$Icone, [string]$Texto) {
    $i = New-Icone $Icone -Tamanho 34
    $Espera.Centro.Child = $i
    $Espera.Legenda.Text = $Texto
    Start-Surgir $i 300 -Crescer
}

# ------------------------------------------------------------ problemas (Início e Reparar)

# Ícone de cada verificação do motor; nome desconhecido usa o neutro
function Get-IconeDaVerificacao([string]$Nome) {
    $mapa = @{
        disco = 'hard_drive'; espaco = 'hard_drive'
        reiniciar = 'arrow_clockwise'; reinicio = 'arrow_clockwise'
        energia = 'flash'; desligamentos = 'flash'
        telaazul = 'desktop'; telasazuis = 'desktop'
        internet = 'globe'; som = 'speaker_2'; impressora = 'print'
        atualizacoes = 'arrow_sync'; aparelhos = 'plug_connected'; protecao = 'shield'
        wmi = 'developer_board'; relogio = 'clock'; travando = 'dismiss_circle'; equipamento = 'developer_board'
        lentidao = 'top_speed'; temperatura = 'temperature'; bitlocker = 'shield'
    }
    if ($Nome -and $mapa.ContainsKey($Nome)) { "$($mapa[$Nome])_20_regular" } else { 'info_20_regular' }
}

function Get-TextoDoMotivo([string]$Motivo) {
    switch ($Motivo) {
        'tempo' { 'Demorou demais' }
        'permissao' { 'Sem permissão para ler' }
        'cancelado' { 'Cancelado' }
        default { 'Não deu para ler' }
    }
}

# Problemas abertos: urgente antes de atenção; o que já foi recolhido sai
function Get-Problemas($Resultados) {
    # o WMI parado vem antes de tudo: é ele que explica o que ficou sem resposta
    $abertos = @($Resultados | Where-Object { $_ -and $_.Estado -in 'urgente', 'atencao' -and -not $_.Recolhido })
    $abertos | Where-Object { $_.Id -eq 'wmi' }
    foreach ($estado in 'urgente', 'atencao') { $abertos | Where-Object { $_.Estado -eq $estado -and $_.Id -ne 'wmi' } }
}

function Update-PontoReparar($Resultados) {
    Set-PontoReparar ([bool]@(Get-Problemas $Resultados | Where-Object { $_.Feito.Resultado -ne 'resolvido' }).Count)
}

# Contexto = @{Resultado;Dados;Botao;Bloco;Visita}. Feito = @{Resultado;Texto;Proximo}
# É o que a ação Corrigir chama quando termina o novo teste.
function Complete-Correcao($Contexto, $Feito) {
    $Contexto.Resultado.Feito = $Feito
    if ($Contexto.Visita -ne $App.Visita) {
        if ($Feito.Resultado -eq 'resolvido') { $Contexto.Resultado.Recolhido = $true; Update-PontoReparar $Contexto.Dados.Resultados }
        return
    }
    if ($Feito.Resultado -ne 'resolvido') { Set-BlocoResultado $Contexto.Bloco $Contexto.Resultado $Contexto.Dados; return }
    if ($Contexto.Botao) { Set-BotaoEstado $Contexto.Botao feito }
    Start-Depois 600 {
        param($c)
        $c.Resultado.Recolhido = $true
        if ($c.Visita -eq $App.Visita) { Set-Recolhido $c.Bloco $true }
        Update-PontoReparar $c.Dados.Resultados
    } $Contexto
}

function Start-Correcao($Botao) {
    $c = $Botao.Tag
    $rodar = {
        param($c)
        if ($c.Botao) { Set-BotaoEstado $c.Botao girando }
        Invoke-Acao $c.Dados 'Corrigir' $c.Resultado $c
    }
    $r = $c.Resultado
    $aviso = if ($r.Confirmar) { $r.Confirmar } elseif ($r.Correcao -eq 'reiniciar') { 'O PC reinicia. Salve o que estiver aberto.' }
    if ($aviso) { Show-Confirmacao -Titulo "$($r.Texto)" -Texto $aviso -Acao "$($Botao.Uid)" -Origem $Botao -Argumento $c -AoConfirmar $rodar }
    else { & $rodar $c }
}

function New-BotaoDoResultado([string]$Rotulo, $Resultado, $Dados, $Bloco) {
    $b = New-Botao $Rotulo
    $b.Uid = $Rotulo
    Set-Nome $b "${Rotulo}: $($Resultado.Texto)"
    $b.Tag = @{ Resultado = $Resultado; Dados = $Dados; Bloco = $Bloco; Botao = $b; Visita = $App.Visita }
    $b
}

# (Re)desenha a linha de um resultado conforme o estado e o que a correção devolveu
function Set-BlocoResultado($Bloco, $R, $Dados) {
    $risco = if ($Bloco.Children.Count) { $Bloco.Children[0].BorderThickness } else { $null }
    $Bloco.Children.Clear()
    $icone = Get-IconeDaVerificacao $R.Icone
    $cor = 'Texto'; $titulo = $R.Texto; $detalhe = $null; $botao = $null
    if ($R.Estado -eq 'urgente') { $icone = 'error_circle_20_filled'; $cor = 'Erro' }
    elseif ($R.Estado -eq 'atencao') { $cor = 'Alerta' }

    if ($R.Explicacao) { $detalhe = $R.Explicacao }

    if ($R.Feito) {
        # o motor manda a frase do que aconteceu; o próximo passo vira botão quando é uma ação curta
        $disse = "$($R.Feito.Texto)"
        $junta = { param($a, $b) if ($b) { "$($a.TrimEnd('.')). $b" } else { $a } }
        switch ($R.Feito.Resultado) {
            'resolvido' { $icone = 'checkmark_circle_20_filled'; $cor = 'Certo'; $detalhe = if ($disse) { $disse } else { 'Resolvido' } }
            'aberto' { $icone = 'info_20_regular'; $cor = 'Texto2'; $detalhe = 'Aberto no Windows' }
            'semadmin' { $icone = 'shield_20_regular'; $cor = 'Alerta'; $detalhe = 'Precisa abrir o TurboPC como administrador' }
            'naoresolveu' {
                $icone = 'warning_20_filled'; if ($cor -eq 'Texto') { $cor = 'Alerta' }
                $detalhe = if ($disse) { & $junta $disse $R.Feito.Proximo } else { "Não resolveu. $($R.Feito.Proximo)".Trim() }
                $botao = New-BotaoDoResultado 'Tentar de novo' $R $Dados $Bloco
                $botao.add_Click({ Start-Correcao $this })
            }
            'reiniciar' {
                $icone = 'arrow_clockwise_20_regular'; $cor = 'Alerta'; $detalhe = if ($disse) { $disse } else { 'Falta reiniciar' }
                $botao = New-BotaoDoResultado 'Reiniciar' $R $Dados $Bloco
                $botao.add_Click({
                    Show-Confirmacao -Titulo 'Reiniciar agora?' -Texto 'O PC reinicia. Salve o que estiver aberto.' -Acao 'Reiniciar' -Origem $this -Argumento $this.Tag -AoConfirmar {
                        param($c) Invoke-Acao $c.Dados 'Proximo' $c.Resultado
                    }
                })
            }
            'faltatestar' {
                $icone = 'info_20_regular'; $cor = 'Texto2'; $detalhe = if ($disse) { $disse } else { 'Aplicado, falta testar' }
                if ($R.Feito.Proximo -and $R.Feito.Proximo -notin 'Procurar atualizações', 'Verifique de novo') { $detalhe = & $junta $detalhe $R.Feito.Proximo }
                elseif ($R.Feito.Proximo) {
                    $botao = New-BotaoDoResultado $R.Feito.Proximo $R $Dados $Bloco
                    $botao.add_Click({ $c = $this.Tag; Invoke-Acao $c.Dados 'Proximo' $c.Resultado })
                }
            }
        }
    } elseif ($R.Estado -eq 'naoverificado') {
        $icone = 'question_circle_20_regular'; $cor = 'Texto2'; $titulo = $R.Nome; $detalhe = Get-TextoDoMotivo $R.Motivo
        $botao = New-BotaoDoResultado 'Tentar de novo' $R $Dados $Bloco
        Set-Nome $botao "Tentar de novo: $($R.Nome)"
        $botao.add_Click({ $c = $this.Tag; Invoke-Acao $c.Dados 'TentarDeNovo' $c.Resultado })
    } elseif (-not $R.Dicas -and $R.Correcao) {
        $rotulo = switch ($R.Correcao) { 'limpar' { 'Limpar' } 'reiniciar' { 'Reiniciar' } 'abrirseguranca' { 'Abrir' } default { 'Corrigir' } }
        $botao = New-BotaoDoResultado $rotulo $R $Dados $Bloco
        $botao.add_Click({ Start-Correcao $this })
    }

    $dicas = if ($R.Dicas) { $R.Dicas } elseif ($R.Detalhe) { @($R.Detalhe -split "`n" | ForEach-Object { @{ Icone = 'info_20_regular'; Texto = $_ } }) }
    $temVer = -not $R.Feito -and -not $botao -and $dicas
    if ($temVer) { $botao = New-BotaoDoResultado 'Ver' $R $Dados $Bloco }

    $linha = New-Linha -Icone $icone -CorIcone $cor -Texto $titulo -Detalhe $detalhe -Direita $botao
    if ($null -ne $risco) { $linha.BorderThickness = $risco }
    [void]$Bloco.Children.Add($linha)

    if ($temVer) {
        $det = New-Object Windows.Controls.StackPanel
        foreach ($d in $dicas) { [void]$det.Children.Add((New-Linha -Icone $d.Icone -Texto $d.Texto)) }
        $det.Visibility = 'Collapsed'
        [void]$Bloco.Children.Add($det)
        $botao.Tag = $det
        $botao.add_Click({
            $det = $this.Tag
            $abrir = $det.Visibility -ne 'Visible'
            if ($abrir) { Set-Recolhido $det $false; $rotulo = 'Fechar' }
            else { $det.Visibility = 'Collapsed'; $rotulo = 'Ver' }
            $this.Content.Children[0].Text = $rotulo
            Set-Nome $this "$rotulo$([Windows.Automation.AutomationProperties]::GetName($this) -replace '^[^:]+', '')"
        })
    }
}

function New-ListaDeResultados([object[]]$Resultados, $Dados) {
    $c = New-Cartao
    foreach ($r in $Resultados) {
        $bloco = New-Object Windows.Controls.StackPanel
        Set-BlocoResultado $bloco $r $Dados
        if (-not $c.Child.Children.Count) { $bloco.Children[0].BorderThickness = '0' }
        [void]$c.Child.Children.Add($bloco)
    }
    $c
}
# $EstilosXaml (o conteúdo de estilos.xaml) precisa estar definido antes de New-Janela.

$Telas = [ordered]@{}
$UI = @{}

function Register-Tela {
    param([Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][string]$Nome,
          [Parameter(Mandatory)][string]$Icone, [Parameter(Mandatory)][scriptblock]$Construir)
    $Telas[$Id] = [pscustomobject]@{ Id = $Id; Nome = $Nome; Icone = $Icone; Construir = $Construir }
}

function Show-Tela([Parameter(Mandatory)][string]$Id) {
    if (-not $Telas.Contains($Id)) { throw "Tela desconhecida: $Id" }
    $App.Visita++
    $App.Tela = $Id
    foreach ($t in $Telas.Values) {
        $item = $UI.Itens[$t.Id]
        $atual = $t.Id -eq $Id
        $item.Botao.Tag = if ($atual) { 's' } else { '' }
        $tipo = if ($atual) { 'filled' } else { 'regular' }
        $cor = if ($atual) { 'Azul' } else { 'Texto' }
        $item.Caixa.Child = New-Icone "$($t.Icone)_20_$tipo" -Cor $cor
    }
    $pagina = New-Object Windows.Controls.StackPanel
    $pagina.Margin = '30,24,30,24'
    foreach ($e in @(& $Telas[$Id].Construir)) { if ($e) { [void]$pagina.Children.Add($e) } }
    $UI.Conteudo.Content = $pagina
    $UI.Conteudo.ScrollToTop()
    Start-Surgir $pagina 320
}

function Set-Menu([bool]$Aberto) {
    $App.MenuAberto = $Aberto
    Start-Animacao $UI.Menu ([Windows.FrameworkElement]::WidthProperty) $(if ($Aberto) { 204 } else { 56 }) 340
    foreach ($item in $UI.Itens.Values) {
        Start-Animacao $item.Texto ([Windows.UIElement]::OpacityProperty) $(if ($Aberto) { 1 } else { 0 }) 200
        [Windows.Controls.ToolTipService]::SetIsEnabled($item.Botao, -not $Aberto)
    }
    $nome = if ($Aberto) { 'Fechar menu' } else { 'Abrir menu' }
    $UI.BotaoMenu.ToolTip = $nome
    Set-Nome $UI.BotaoMenu $nome
}

# Devolve $true quando a tecla foi usada
function Invoke-Tecla([string]$Tecla) {
    if ($Tecla -eq 'Escape' -and $App.Confirmacao) { Close-Confirmacao; return $true }
    if ($Tecla -eq 'Escape' -and $App.MenuAberto) { Set-Menu $false; return $true }
    $false
}

function Set-PontoReparar([bool]$Problema) {
    $UI.Ponto.Visibility = if ($Problema) { 'Visible' } else { 'Collapsed' }
}

function New-ItemDoMenu($Tela) {
    $b = New-Object Windows.Controls.Button
    $b.SetResourceReference([Windows.FrameworkElement]::StyleProperty, 'ItemMenu')
    $g = New-Object Windows.Controls.Grid
    $g.Width = 188; $g.HorizontalAlignment = 'Left'
    $caixa = New-Object Windows.Controls.Border
    $caixa.Width = 20; $caixa.Height = 20; $caixa.Margin = '10,0,0,0'; $caixa.HorizontalAlignment = 'Left'; $caixa.VerticalAlignment = 'Center'
    $texto = New-Texto $Tela.Nome
    $texto.Margin = '46,0,0,0'; $texto.Opacity = 0
    [void]$g.Children.Add($caixa)
    [void]$g.Children.Add($texto)
    if ($Tela.Id -eq 'reparar') {
        $ponto = New-Object Windows.Shapes.Ellipse
        $ponto.Width = 8; $ponto.Height = 8; $ponto.Margin = '25,6,0,0'
        $ponto.HorizontalAlignment = 'Left'; $ponto.VerticalAlignment = 'Top'
        $ponto.SetResourceReference([Windows.Shapes.Shape]::FillProperty, 'Erro')
        [void]$g.Children.Add($ponto)
        $UI.Ponto = $ponto
    }
    $b.Content = $g
    Set-Nome $b $Tela.Nome
    $b.ToolTip = $Tela.Nome
    [Windows.Controls.ToolTipService]::SetPlacement($b, 'Right')
    [Windows.Controls.ToolTipService]::SetInitialShowDelay($b, 100)
    $b.Uid = $Tela.Id
    $b.add_Click({ Show-Tela $this.Uid })
    $UI.Itens[$Tela.Id] = @{ Botao = $b; Caixa = $caixa; Texto = $texto }
    $b
}

# Cantos arredondados pelo próprio Windows 11. No Windows 10 a borda externa fica reta.
function Set-CantoDaJanela($Alvo) {
    if ([Environment]::OSVersion.Version.Build -lt 22000) { return }
    $nome = New-Object Reflection.AssemblyName 'TurboPCDwm'
    $modulo = [AppDomain]::CurrentDomain.DefineDynamicAssembly($nome, 'Run').DefineDynamicModule('TurboPCDwm')
    $tipo = $modulo.DefineType('Dwm', 'Public')
    $metodo = $tipo.DefinePInvokeMethod('DwmSetWindowAttribute', 'dwmapi.dll', 'Public,Static,PinvokeImpl', 'Standard',
        [int], [type[]]@([IntPtr], [int], [int].MakeByRefType(), [int]), 'Winapi', 'Auto')
    $metodo.SetImplementationFlags('PreserveSig')
    $valor = 2   # DWMWCP_ROUND
    $hwnd = (New-Object Windows.Interop.WindowInteropHelper $Alvo).Handle
    [void]$tipo.CreateType()::DwmSetWindowAttribute($hwnd, 33, [ref]$valor, 4)
}

# Resposta ao WM_GETMINMAXINFO: maximizada, a janela ocupa exatamente a área de trabalho do monitor dela
function Set-LimiteMaximizado([IntPtr]$Janelinha, [IntPtr]$Info) {
    Add-Type -AssemblyName System.Windows.Forms
    $tela = [Windows.Forms.Screen]::FromHandle($Janelinha)
    $todo = $tela.Bounds; $livre = $tela.WorkingArea
    $altura = $livre.Height
    if ($livre.Height -eq $todo.Height -and $livre.Width -eq $todo.Width) { $altura-- }   # barra escondida: sobra 1 px para ela aparecer
    $escala = [Windows.Interop.HwndSource]::FromHwnd($Janelinha).CompositionTarget.TransformToDevice.M11
    # MINMAXINFO: tamanho máximo (8, 12), posição (16, 20) e tamanho mínimo (24, 28)
    $valores = @{ 8 = $livre.Width; 12 = $altura; 16 = $livre.X - $todo.X; 20 = $livre.Y - $todo.Y
                  24 = [int]($App.Janela.MinWidth * $escala); 28 = [int]($App.Janela.MinHeight * $escala) }
    foreach ($p in $valores.GetEnumerator()) { [Runtime.InteropServices.Marshal]::WriteInt32($Info, $p.Key, $p.Value) }
}

function Update-Maximizada {
    $max = $App.Janela.WindowState -eq 'Maximized'
    $nome = if ($max) { 'Restaurar' } else { 'Maximizar' }
    $UI.BotaoMaximizar.Content = [string][char]$(if ($max) { 0xE923 } else { 0xE922 })
    $UI.BotaoMaximizar.ToolTip = $nome
    Set-Nome $UI.BotaoMaximizar $nome
}

function New-Janela {
    param([switch]$SemMovimento)
    $App.Leve = [bool]$SemMovimento -or (Test-ModoLeve)
    $App.MenuAberto = $false
    $App.Confirmacao = $null
    $UI.Clear()
    $UI.Itens = @{}
    $xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        xmlns:shell="clr-namespace:System.Windows.Shell;assembly=PresentationFramework"
        Title="TurboPC" Width="1040" Height="700" MinWidth="960" MinHeight="640" WindowStartupLocation="CenterScreen"
        Background="{DynamicResource Janela}" Foreground="{DynamicResource Texto}"
        FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="14"
        UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <shell:WindowChrome.WindowChrome>
    <shell:WindowChrome CaptionHeight="44" ResizeBorderThickness="6" GlassFrameThickness="0,0,0,1" CornerRadius="0" UseAeroCaptionButtons="False"/>
  </shell:WindowChrome.WindowChrome>
  <Grid x:Name="Raiz" Background="{DynamicResource Janela}">
    <Grid.RowDefinitions><RowDefinition Height="44"/><RowDefinition Height="*"/></Grid.RowDefinitions>
    <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
    <DockPanel Grid.ColumnSpan="2" LastChildFill="True">
      <StackPanel x:Name="BotoesJanela" DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BotaoMinimizar" shell:WindowChrome.IsHitTestVisibleInChrome="True"/>
        <Button x:Name="BotaoMaximizar" shell:WindowChrome.IsHitTestVisibleInChrome="True"/>
        <Button x:Name="BotaoFechar" shell:WindowChrome.IsHitTestVisibleInChrome="True"/>
      </StackPanel>
      <Button x:Name="BotaoTema" DockPanel.Dock="Right" Margin="0,0,8,0" shell:WindowChrome.IsHitTestVisibleInChrome="True"/>
      <Button x:Name="BotaoMenu" DockPanel.Dock="Left" Margin="8,0,0,0" shell:WindowChrome.IsHitTestVisibleInChrome="True"/>
      <TextBlock Text="TurboPC" FontSize="12" Margin="10,0,0,0" VerticalAlignment="Center"/>
    </DockPanel>
    <DockPanel x:Name="Menu" Grid.Row="1" Width="56" ClipToBounds="True" LastChildFill="True"
               KeyboardNavigation.DirectionalNavigation="Cycle" AutomationProperties.Name="Menu">
      <StackPanel x:Name="MenuFim" DockPanel.Dock="Bottom" Margin="8,0,8,6"/>
      <StackPanel x:Name="MenuItens" Margin="8,4,8,0"/>
    </DockPanel>
    <Border Grid.Row="1" Grid.Column="1" CornerRadius="14,0,0,0" BorderThickness="1,1,0,0"
            Background="{DynamicResource Fundo}" BorderBrush="{DynamicResource Linha}">
      <ScrollViewer x:Name="Conteudo" VerticalScrollBarVisibility="Auto" Focusable="False"/>
    </Border>
    <Grid x:Name="Camada" Grid.Row="1" Grid.ColumnSpan="2" Panel.ZIndex="10" Visibility="Collapsed"/>
  </Grid>
</Window>
'@
    $j = [Windows.Markup.XamlReader]::Parse($xaml)
    $App.Janela = $j
    foreach ($n in 'Raiz', 'Camada', 'Menu', 'MenuItens', 'MenuFim', 'Conteudo', 'BotaoMenu', 'BotaoTema', 'BotaoMinimizar', 'BotaoMaximizar', 'BotaoFechar') {
        $UI[$n] = $j.FindName($n)
    }
    Set-Tema (Get-TemaDoWindows)
    $j.Resources.MergedDictionaries.Add([Windows.Markup.XamlReader]::Parse($EstilosXaml))

    $UI.BotaoMenu.SetResourceReference([Windows.FrameworkElement]::StyleProperty, 'BotaoIcone')
    $UI.BotaoTema.SetResourceReference([Windows.FrameworkElement]::StyleProperty, 'BotaoIcone')
    $UI.BotaoMenu.Content = New-Icone 'navigation_20_regular'
    $UI.BotaoTema.ToolTip = 'Trocar tema'; Set-Nome $UI.BotaoTema 'Trocar tema'
    $UI.BotaoMenu.add_Click({ Set-Menu (-not $App.MenuAberto) })
    $UI.BotaoTema.add_Click({ Set-Tema $(if ($App.Tema -eq 'claro') { 'escuro' } else { 'claro' }) })

    foreach ($def in @('BotaoMinimizar', 'BotaoJanela', 0xE921, 'Minimizar'), @('BotaoMaximizar', 'BotaoJanela', 0xE922, 'Maximizar'), @('BotaoFechar', 'BotaoSair', 0xE8BB, 'Fechar')) {
        $b = $UI[$def[0]]
        $b.SetResourceReference([Windows.FrameworkElement]::StyleProperty, $def[1])
        $b.Content = [string][char]$def[2]
        $b.ToolTip = $def[3]
        Set-Nome $b $def[3]
    }
    $UI.BotaoMinimizar.add_Click({ $App.Janela.WindowState = 'Minimized' })
    $UI.BotaoMaximizar.add_Click({ $App.Janela.WindowState = if ($App.Janela.WindowState -eq 'Maximized') { 'Normal' } else { 'Maximized' } })
    $UI.BotaoFechar.add_Click({ $App.Janela.Close() })
    $j.add_StateChanged({ Update-Maximizada })
    $j.add_SourceInitialized({
        $h = (New-Object Windows.Interop.WindowInteropHelper $this).Handle
        [Windows.Interop.HwndSource]::FromHwnd($h).AddHook([Windows.Interop.HwndSourceHook] {
            param([IntPtr]$hwnd, [int]$msg, [IntPtr]$wParam, [IntPtr]$lParam, [ref]$handled)
            if ($msg -eq 0x24) { Set-LimiteMaximizado $hwnd $lParam; $handled.Value = $true }
            [IntPtr]::Zero
        })
        Set-CantoDaJanela $this
    })
    $j.add_PreviewKeyDown({ param($s, $e) if (Invoke-Tecla "$($e.Key)") { $e.Handled = $true } })

    foreach ($t in $Telas.Values) {
        $item = New-ItemDoMenu $t
        if ($t.Id -eq 'config') { [void]$UI.MenuFim.Children.Add($item) } else { [void]$UI.MenuItens.Children.Add($item) }
    }
    Set-Menu $false
    Show-Tela 'inicio'
    $j
}

# Valor $null = não medido: mostra traço, nunca zero
function New-Medidor($M, [switch]$Parado) {
    $c = New-Cartao
    $c.Child.Margin = '14'
    $topo = New-Object Windows.Controls.DockPanel
    $medido = $null -ne $M.Valor
    $mostra = if ($medido) { "$($M.Valor)%" } else { '–' }
    $v = New-Texto $mostra -Tamanho 19 -Forte
    [Windows.Controls.DockPanel]::SetDock($v, 'Right')
    $i = New-Icone $M.Icone -Tamanho 22
    $i.HorizontalAlignment = 'Left'
    [void]$topo.Children.Add($v); [void]$topo.Children.Add($i)
    $leg = New-Texto $M.Legenda -Tamanho 12 -Cor 'Texto2'
    $leg.Margin = '0,8,0,9'
    $barra = New-Object Windows.Controls.Grid
    $barra.Height = 4
    $parte = if ($medido) { [math]::Max(0, [math]::Min(100, $M.Valor)) } else { 0 }
    foreach ($w in $parte, (100 - $parte)) {
        $col = New-Object Windows.Controls.ColumnDefinition
        $col.Width = New-Object Windows.GridLength $w, 'Star'
        [void]$barra.ColumnDefinitions.Add($col)
    }
    $fundo = New-Object Windows.Controls.Border
    $fundo.CornerRadius = 2; [Windows.Controls.Grid]::SetColumnSpan($fundo, 2)
    $fundo.SetResourceReference([Windows.Controls.Border]::BackgroundProperty, 'Barra')
    $cheio = New-Object Windows.Controls.Border
    $cheio.CornerRadius = 2
    $cheio.SetResourceReference([Windows.Controls.Border]::BackgroundProperty, 'Azul')
    [void]$barra.Children.Add($fundo)
    if ($parte) { [void]$barra.Children.Add($cheio) }
    if (-not $App.Leve -and -not $Parado) {
        $escala = New-Object Windows.Media.ScaleTransform 1, 1
        $cheio.RenderTransform = $escala
        Start-Animacao $escala ([Windows.Media.ScaleTransform]::ScaleXProperty) 1 700 0
    }
    foreach ($e in $topo, $leg, $barra) { [void]$c.Child.Children.Add($e) }
    Set-Nome $c "$($M.Nome): $(if ($medido) { $mostra } else { 'não medido' }), $($M.Legenda)"
    $c
}

# Resumo honesto: "Tudo certo" só quando houve verificação e nada ficou por ler
function New-AtencaoDoInicio($Dados) {
    $problemas = @(Get-Problemas $Dados.Resultados)
    if ($problemas) { return New-ListaDeResultados $problemas $Dados }
    $semLer = @($Dados.Resultados | Where-Object { $_.Estado -eq 'naoverificado' })
    $linha = if ($semLer) {
        New-Linha -Icone 'question_circle_20_regular' -CorIcone 'Texto2' -Texto "Não verificado: $($semLer.Count)"
    } elseif (@($Dados.Resultados | Where-Object { $_.Estado -eq 'certo' -or $_.Recolhido }).Count) {
        New-Linha -Icone 'checkmark_circle_20_filled' -CorIcone 'Certo' -Texto 'Tudo certo'
    } else {
        New-Linha -Icone 'info_20_regular' -CorIcone 'Texto2' -Texto 'Ainda não verificado'
    }
    New-Lista @($linha)
}

function New-TelaInicio([hashtable]$Dados) {
    $verificar = New-Botao 'Verificar' -Principal
    $verificar.Tag = $Dados
    $verificar.add_Click({ Invoke-Acao $this.Tag 'Verificar' })
    New-Cabecalho 'Início' @($verificar)
    New-Colunas @(foreach ($m in $Dados.Medidores) { New-Medidor $m })
    New-Secao 'Precisa de atenção'
    New-AtencaoDoInicio $Dados
    Update-PontoReparar $Dados.Resultados

    $esq = New-Object Windows.Controls.StackPanel
    [void]$esq.Children.Add((New-Secao 'Abrem com o Windows'))
    $programas = @($Dados.Inicializacao | Where-Object { $_ } | Select-Object -First 3)
    [void]$esq.Children.Add((New-Lista @(
        if ($Dados.InicializacaoAviso) { New-Linha -Icone 'info_20_regular' -CorIcone 'Texto2' -Texto $Dados.InicializacaoAviso }
        else {
            foreach ($p in $programas) {
                if ($Dados.Acoes.AlternarInicializacao) { New-LinhaInicializacao $p $Dados }
                # sem a ação de ligar e desligar, mostra o estado: uma chave aqui só fingiria
                else { New-Linha -Icone 'apps_20_regular' -Texto $p.Nome -Direita (New-Texto $(if ($p.Ligado) { 'Ligado' } else { 'Desligado' }) -Tamanho 12 -Cor 'Texto2') }
            }
        })))
    $dir = New-Object Windows.Controls.StackPanel
    [void]$dir.Children.Add((New-Secao 'Recente'))
    [void]$dir.Children.Add((New-Lista @(
        if ($Dados.RecentesAviso) { New-Linha -Icone 'info_20_regular' -CorIcone 'Texto2' -Texto $Dados.RecentesAviso }
        else {
            foreach ($r in @($Dados.Recentes | Where-Object { $_ })) {
                New-Linha -Icone $r.Icone -Texto $r.Texto -Direita (New-Texto $r.Quando -Tamanho 12 -Cor 'Texto2') }
        })))
    New-Colunas @($esq, $dir)
}
#   Acoes = @{Verificar;Sintoma;Corrigir;TentarDeNovo;Proximo;ReparoCompleto;Executar;SalvarRelatorio} }
# Lentidao = o resultado "lentidao" (com Dados do motor); Reparo = o que Invoke-ReparoCompleto devolveu
# Resultado = o do motor (Id;Estado;Texto;Detalhe;Correcao;Motivo) mais Nome;Icone;Dicas;Confirmar;Feito

function New-Aviso([string]$Icone, [string]$Cor, [string]$Titulo, [string]$Detalhe, $Botao) {
    New-Lista @(New-Linha -Icone $Icone -CorIcone $Cor -Texto $Titulo -Detalhe $Detalhe -Direita $Botao)
}

# Ferramentas de reparo: os textos são cópia de src\biblioteca (um teste confere)
function Get-FerramentasDeReparo {
    foreach ($f in @(
        @('optimizedisk', 'Otimizar disco', 'hard_drive', 'Detecta sozinho: faz TRIM se for SSD e desfragmenta se for HD mecânico.', 'Em HD antigo a desfragmentação pode levar mais de uma hora.'),
        @('sfc', 'Arquivos do sistema', 'shield', 'Procura e corrige arquivos do Windows corrompidos. Bom para PC com erros estranhos ou tela azul.', 'Leva de 10 a 30 minutos.'),
        @('dism', 'Imagem do Windows', 'wrench', 'Conserta a base que o SFC usa. Rode antes do SFC quando o SFC não conseguir corrigir.', 'Precisa de internet e pode levar de 15 a 40 minutos.'),
        @('chkdsk', 'Erros no disco', 'document_search', 'Analisa o sistema de arquivos do C: sem precisar reiniciar (chkdsk /scan).', ''),
        @('netreset', 'Resetar a rede', 'globe', 'Para quando a internet "está conectada" mas nada abre.', 'Precisa reiniciar. Configurações de IP fixo e VPN podem precisar ser refeitas.'),
        @('wureset', 'Windows Update', 'arrow_sync', 'Para quando as atualizações ficam travadas em 0% ou falham sempre. Recria as pastas SoftwareDistribution e catroot2 (as antigas ficam com ".old").', 'O próximo Windows Update demora mais, porque ele reconstrói o histórico.'),
        @('printqueue', 'Fila de impressão', 'print', 'Para quando um documento trava a fila e nada mais imprime. Reinicia o Spooler e limpa os trabalhos presos.', 'Cancela todas as impressões que estão na fila.'),
        @('timesync', 'Relógio', 'clock', 'Sincroniza a hora com a internet ou com o servidor da empresa. Hora errada causa erro de certificado em sites e sistemas.', ''),
        @('audiostart', 'Serviço de som', 'speaker_2', 'Para quando o PC fica sem som porque o serviço de áudio do Windows parou ou foi desligado.', ''),
        @('iconcache', 'Ícones', 'image', 'Corrige ícones em branco, trocados ou que não atualizam na área de trabalho e no Explorador.', 'Vale depois de reiniciar.'))) {
        $icone = switch ($f[2]) {
            'hard_drive' { 'hard_drive_20_regular' } 'shield' { 'shield_20_regular' } 'wrench' { 'wrench_20_regular' }
            'document_search' { 'document_search_20_regular' } 'globe' { 'globe_20_regular' } 'arrow_sync' { 'arrow_sync_20_regular' }
            'print' { 'print_20_regular' } 'clock' { 'clock_20_regular' } 'speaker_2' { 'speaker_2_20_regular' } 'image' { 'image_20_regular' }
        }
        @{ Id = $f[0]; Nome = $f[1]; Icone = $icone; Descricao = $f[3]; Aviso = $f[4]; Botao = 'Executar' }
    }
}

# causas com as provas e o que fazer, ou "Não achamos a causa" com a orientação de medir de novo
function New-SecaoLentidao($Item, $Dados) {
    New-Secao 'Por que está lento'
    # programa em uso de propósito não é defeito, mas a pessoa fica sabendo quem pesa
    $pesa = @($Item.Dados.QuemPesa | Where-Object { $_ })
    if ($pesa) {
        $quem = New-Lista @(New-Linha -Icone 'apps_20_regular' -Texto 'Quem mais pesa no processador' -Detalhe (($pesa | ForEach-Object { "$($_.Nome) ($([math]::Round($_.Sustentado))%)" }) -join ', '))
        $quem.Margin = '0,0,0,8'
        $quem
    }
    if ($Item.Dados.SemCausa) {
        $medir = New-Botao 'Medir de novo'
        $medir.Tag = @{ Dados = $Dados; Item = $Item }
        $medir.add_Click({ Invoke-Acao $this.Tag.Dados 'TentarDeNovo' $this.Tag.Item })
        $reparo = New-Botao 'Reparo completo'
        $reparo.Margin = '8,0,0,0'
        $reparo.Tag = $Dados
        $reparo.add_Click({ Invoke-Acao $this.Tag 'ReparoCompleto' })
        $botoes = New-Object Windows.Controls.StackPanel
        $botoes.Orientation = 'Horizontal'
        [void]$botoes.Children.Add($medir); [void]$botoes.Children.Add($reparo)
        New-Aviso 'info_20_regular' 'Texto2' 'Não achamos a causa' 'Se o PC não estava lento agora, meça de novo na hora em que ele estiver' $botoes
        return
    }
    if ($Item.Estado -in 'atencao', 'urgente') { New-ListaDeResultados @($Item) $Dados }
    foreach ($c in @($Item.Dados.Causas)) {
        $certeza = if ($c.Confianca -eq 'provavel') { 'Provável' } else { 'Possível' }
        $cartao = New-Lista @(
            New-Linha -Icone 'top_speed_20_regular' -Texto $c.Texto -Direita (New-Texto $certeza -Tamanho 12 -Cor 'Texto2')
            foreach ($p in $c.Provas) { New-Linha -Icone 'info_20_regular' -CorIcone 'Texto2' -Texto $p }
            foreach ($p in $c.Sugestoes) { New-Linha -Icone 'wrench_20_regular' -Texto $p })
        $cartao.Margin = '0,8,0,0'
        $cartao
    }
}

function New-SecaoReparo($Reparo) {
    $titulos = @{ nadaerrado = 'Nada errado'; consertado = 'Consertado'; naoconsertou = 'Não consertou'; reiniciar = 'Falta reiniciar'; interrompido = 'Interrompido'; discoruim = 'Disco com problema' }
    New-Secao 'Reparo completo'
    New-Aviso 'wrench_20_regular' 'Texto' $titulos["$($Reparo.Resultado)"] $Reparo.Proximo
    $lista = New-Lista @(foreach ($e in $Reparo.Etapas) { New-LinhaDeEtapa $Global:EtapasReparo["$($e.Id)"] $e })
    $lista.Margin = '0,8,0,0'
    $lista
}

# Etapa = o que o motor devolveu; $null = ainda na fila
function New-LinhaDeEtapa([string]$Nome, $Etapa, [switch]$Rodando) {
    if ($Rodando) {
        return New-Linha -Icone (New-Girador -Tamanho 20) -Texto $Nome -Direita (New-Texto 'Fazendo' -Tamanho 12 -Cor 'Texto2')
    }
    if (-not $Etapa) { return New-Linha -Icone 'clock_20_regular' -CorIcone 'Texto2' -Texto $Nome -Direita (New-Texto 'Aguardando' -Tamanho 12 -Cor 'Texto2') }
    $icone, $cor, $palavra = switch ($Etapa.Estado) {
        'feito' { 'checkmark_circle_20_filled', 'Certo', 'Feito' }
        'consertou' { 'checkmark_circle_20_filled', 'Certo', 'Consertou' }
        'falhou' { 'error_circle_20_filled', 'Erro', 'Falhou' }
        default { 'info_20_regular', 'Texto2', 'Pulado' }
    }
    New-Linha -Icone $icone -CorIcone $cor -Texto $Nome -Detalhe $Etapa.Texto -Direita (New-Texto $palavra -Tamanho 12 -Cor 'Texto2')
}

function New-TelaReparar([hashtable]$Dados) {
    $verificar = New-Botao 'Verificar' -Principal
    $verificar.Tag = $Dados
    $verificar.add_Click({ Invoke-Acao $this.Tag 'Verificar' })
    $todos = @($Dados.Resultados | Where-Object { $_ })
    $botoes = @($verificar)
    if ($Dados.Acoes.SalvarRelatorio -and ($todos -or $Dados.Lentidao -or $Dados.Reparo)) {
        $salvar = New-Botao 'Salvar relatório'
        $salvar.Tag = $Dados
        $salvar.add_Click({ Invoke-Acao $this.Tag 'SalvarRelatorio' })
        $botoes = @($salvar, $verificar)
    }
    New-Cabecalho 'Reparar' $botoes

    New-Colunas @(foreach ($s in $Dados.Sintomas) {
        $b = New-Object Windows.Controls.Button
        $b.SetResourceReference([Windows.FrameworkElement]::StyleProperty, 'Sintoma')
        $caixa = New-Object Windows.Controls.StackPanel
        $i = New-Icone $s.Icone -Tamanho 26
        $i.HorizontalAlignment = 'Center'
        $t = New-Texto $s.Nome -Tamanho 12
        $t.HorizontalAlignment = 'Center'; $t.Margin = '0,8,0,0'
        [void]$caixa.Children.Add($i); [void]$caixa.Children.Add($t)
        $b.Content = $caixa
        Set-Nome $b $s.Nome
        $b.Tag = @{ Sintoma = $s; Dados = $Dados }
        $b.add_Click({ Invoke-Acao $this.Tag.Dados 'Sintoma' $this.Tag.Sintoma })
        $b
    })

    if ($Dados.Erro) { $erro = New-Aviso 'error_circle_20_filled' 'Erro' 'Não deu para verificar' $Dados.Erro; $erro.Margin = '0,22,0,0'; $erro }
    if ($Dados.Lentidao) { New-SecaoLentidao $Dados.Lentidao $Dados }
    if ($Dados.Reparo) { New-SecaoReparo $Dados.Reparo }

    $problemas = @(Get-Problemas $todos)
    $semLer = @($todos | Where-Object { $_.Estado -eq 'naoverificado' })
    $certos = @($todos | Where-Object { $_.Estado -eq 'certo' })

    if ($Dados.Lentidao) { }
    elseif ($Dados.SemCausa) {
        $reparo = New-Botao 'Reparo completo'
        $reparo.Tag = $Dados
        $reparo.add_Click({ Invoke-Acao $this.Tag 'ReparoCompleto' })
        $aviso = New-Aviso 'info_20_regular' 'Texto2' 'Não achamos a causa' 'Próximo passo: reparo completo do Windows' $reparo
        $aviso.Margin = '0,22,0,0'
        $aviso
    } elseif (-not $problemas -and -not $semLer -and ($certos -or @($todos | Where-Object Recolhido))) {
        $aviso = New-Aviso 'checkmark_circle_20_filled' 'Certo' 'Tudo certo'
        $aviso.Margin = '0,22,0,0'
        $aviso
    }
    if ($problemas) { New-Secao 'Encontrado'; New-ListaDeResultados $problemas $Dados }
    if ($semLer) { New-Secao 'Não verificado'; New-ListaDeResultados $semLer $Dados }
    if ($certos) {
        New-Secao 'Sem problema'
        New-Lista @(foreach ($r in $certos) {
            # temperatura só de placa e disco não leva o certo: o processador ficou sem medir
            if ($r.Id -eq 'temperatura' -and $r.Dados -and $null -eq $r.Dados.Processador) {
                $medir = $null
                if ($Dados.Acoes.AtivarTemperatura -and $r.Dados.PrecisaDriver -ne $false) {
                    $medir = New-Botao 'Medir processador'
                    $medir.Tag = $Dados
                    $medir.add_Click({ Invoke-Acao $this.Tag 'AtivarTemperatura' })
                }
                $linha = New-Linha -Icone (Get-IconeDaVerificacao $r.Icone) -Texto $r.Nome -Detalhe 'Processador não medido' -Direita $medir
            } else {
                $ok = New-Icone 'checkmark_circle_20_filled' -Cor 'Certo'
                Set-Nome $ok 'Sem problema'
                $linha = New-Linha -Icone (Get-IconeDaVerificacao $r.Icone) -Texto $r.Nome -Direita $ok
            }
            $linha.ToolTip = New-Dica $r.Texto
            $linha })
    }
    Update-PontoReparar @($todos + $Dados.Lentidao)

    $titulo = New-BotaoLinha 'Ferramentas' -Titulo
    $titulo.Margin = '0,18,0,6'
    $comecar = New-Botao 'Começar'
    Set-Nome $comecar 'Começar: Reparo completo'
    $comecar.Tag = $Dados
    $comecar.add_Click({ Invoke-Acao $this.Tag 'ReparoCompleto' })
    $lista = New-Lista @(
        New-Linha -Icone 'wrench_20_regular' -Texto 'Reparo completo' -Detalhe 'Confere o disco e conserta os arquivos do Windows' -Direita $comecar
        foreach ($t in $Dados.Ferramentas) { New-LinhaTarefa $t $Dados })
    $lista.Visibility = 'Collapsed'
    $titulo.Tag = $lista
    $titulo.add_Click({ Switch-Painel $this })
    $titulo
    $lista
}
# Item = @{Id;Nome;Icone;Descricao;Aviso;Marcado;Tamanho (bytes)}; o medido de verdade traz também Medido, Parcial e Motivo

function Format-Espaco([double]$Bytes) {
    $br = [Globalization.CultureInfo]::GetCultureInfo('pt-BR')
    if ($Bytes -ge 1GB) { [string]::Format($br, '{0:0.0} GB', $Bytes / 1GB) }
    else { [string]::Format($br, '{0:0} MB', $Bytes / 1MB) }
}

function Update-TotalDaLimpeza($Botao) {
    $marcados = @($Botao.Tag.Dados.Itens | Where-Object Marcado)
    $total = [double]($marcados | ForEach-Object { $_.Tamanho } | Measure-Object -Sum).Sum
    # parte sem medida: o total é só o que se sabe
    $incompleto = @($marcados | Where-Object { $_.Parcial -or ($_.ContainsKey('Medido') -and -not $_.Medido -and $_.Motivo -ne 'não libera espaço em disco') }).Count
    $texto = if ($total -le 0) { 'Limpar' } elseif ($incompleto) { "Limpar pelo menos $(Format-Espaco $total)" } else { "Limpar $(Format-Espaco $total)" }
    $Botao.Content.Children[0].Text = $texto
    Set-Nome $Botao $texto
    $Botao.IsEnabled = $marcados.Count -gt 0
    $Botao.Opacity = if ($marcados) { 1 } else { 0.4 }
}

# Quanto foi liberado de verdade. Feito = @{Liberado;PeloMenos;Falhas}; Remedir volta à lista
function New-ResultadoDaLimpeza($Feito) {
    $falhou = $Feito.Falhas -gt 0
    $icone = New-Icone $(if ($falhou) { 'warning_20_filled' } else { 'checkmark_circle_20_filled' }) -Tamanho 72 -Cor $(if ($falhou) { 'Alerta' } else { 'Certo' })
    $itens = @($icone)
    if ($Feito.Liberado -gt 0) {
        $itens += New-Texto "$(if ($Feito.PeloMenos) { 'Pelo menos ' })$(Format-Espaco $Feito.Liberado) liberados" -Tamanho 24 -Forte
    } else {
        $itens += New-Texto 'Limpeza concluída' -Tamanho 24 -Forte
        if ($Feito.PeloMenos) { $itens += New-Texto 'O Windows não informa quanto foi liberado' -Cor 'Texto2' }
        else { $itens += New-Texto 'Não havia espaço para liberar' -Cor 'Texto2' }
    }
    if ($falhou) { $itens += New-Texto "$($Feito.Falhas) item(ns) não terminaram: veja os registros" -Cor 'Texto2' }
    $voltar = New-Botao 'Medir de novo'
    $voltar.add_Click({ Restart-Limpeza })
    $itens += $voltar
    New-Centro $itens
    Start-Surgir $icone 350 -Crescer
}

# A ação de exemplo chama isto quando termina
function Complete-Limpeza([double]$Liberado) {
    $icone = New-Icone 'checkmark_circle_20_filled' -Tamanho 72 -Cor 'Certo'
    $t = New-Texto "$(Format-Espaco $Liberado) liberados" -Tamanho 24 -Forte
    $quadro = New-Centro @($icone, $t)
    $UI.Conteudo.Content = $quadro
    Start-Surgir $icone 350 -Crescer
}

function New-TelaLimpar([hashtable]$Dados) {
    # a análise de espaço é uma subtela desta
    if ($Espaco.Aberta) { New-TelaEspaco; return }

    $limpar = New-Botao 'Limpar' -Principal
    $limpar.Tag = @{ Dados = $Dados }
    Update-TotalDaLimpeza $limpar
    $limpar.add_Click({
        $d = $this.Tag.Dados
        $marcados = @($d.Itens | Where-Object Marcado)
        # a Lixeira pergunta à parte: é a única com arquivos que a pessoa talvez queira de volta
        $avisos = @($marcados | Where-Object { $_.Aviso -and $_.Id -ne 'recycle' } | ForEach-Object { "$($_.Nome): $($_.Aviso)" })
        $texto = @("Apaga: $(($marcados | ForEach-Object { $_.Nome }) -join ', '). Arquivos apagados não voltam.") + $avisos
        $c = @{ Dados = $d; Itens = $marcados; Origem = $this }
        Show-Confirmacao -Titulo 'Limpar os itens marcados?' -Texto ($texto -join "`n`n") -Acao 'Limpar' -Origem $this -Argumento $c -AoConfirmar {
            param($c)
            $lixeira = $c.Itens | Where-Object { $_.Id -eq 'recycle' }
            if (-not $lixeira) { Invoke-Acao $c.Dados 'Limpar' $c.Itens; return }
            Show-Confirmacao -Titulo 'Esvaziar a Lixeira também?' -Texto "$($lixeira.Aviso) Confira antes se não há nada que alguém queira de volta." -Acao 'Esvaziar e limpar' -Origem $c.Origem -Argumento $c -AoConfirmar {
                param($c) Invoke-Acao $c.Dados 'Limpar' $c.Itens
            }
        }
    })
    $direita = @($limpar)
    if ($Dados.Acoes.Remedir) {
        $de = New-Botao 'Medir de novo'
        $de.Tag = $Dados
        $de.add_Click({ Invoke-Acao $this.Tag 'Remedir' })
        $direita = @($de, $limpar)
    }
    New-Cabecalho 'Limpar' $direita

    New-Lista @(foreach ($item in $Dados.Itens) {
        $direita = New-Object Windows.Controls.StackPanel
        $direita.Orientation = 'Horizontal'
        # não medido nunca aparece como zero
        $medida = if ($item.ContainsKey('Medido')) {
            if (-not $item.Medido) { 'Não medido' } elseif ($item.Parcial) { "pelo menos $(Format-Espaco $item.Tamanho)" } else { Format-Espaco $item.Tamanho }
        } elseif ($item.Tamanho) { Format-Espaco $item.Tamanho }
        if ($medida) {
            $tam = New-Texto $medida -Tamanho 12 -Cor 'Texto2'
            $tam.Margin = '0,0,14,0'
            [void]$direita.Children.Add($tam)
        }
        $caixa = New-Caixa $item.Nome -Marcada:([bool]$item.Marcado)
        $caixa.Tag = @{ Item = $item; Botao = $limpar }
        $caixa.add_Click({ $t = $this.Tag; $t.Item.Marcado = [bool]$this.IsChecked; Update-TotalDaLimpeza $t.Botao })
        [void]$direita.Children.Add($caixa)
        $dica = if ($item.Aviso) { "$($item.Descricao)`n`n$($item.Aviso)" } else { $item.Descricao }
        if ($item.Motivo) { $dica += "`n`n$(if ($item.Medido) { 'Pode liberar mais' } else { 'Não medido' }): $($item.Motivo)" }
        $linha = New-Linha -Icone $item.Icone -Texto $item.Nome -Dica $dica -Direita $direita
        Set-Dica $caixa $dica
        [Windows.Automation.AutomationProperties]::SetAutomationId($linha, "tarefa:$($item.Id)")
        [Windows.Automation.AutomationProperties]::SetHelpText($linha, $dica)
        $linha
    })

    $ver = New-Botao 'Ver'
    Set-Nome $ver 'O que ocupa espaço'
    $ver.add_Click({ Show-Espaco })
    $espaco = New-Lista @(New-Linha -Icone 'hard_drive_20_regular' -Texto 'O que ocupa espaço' -Detalhe 'Pastas, arquivos, programas e jogos que mais pesam no disco' -Direita $ver)
    $espaco.Margin = '0,10,0,0'
    $espaco
}
# Sem a ligação (prévia), mostra dados inventados e não toca em nada.

$Espaco = @{}

function Show-Espaco {
    $Espaco.Aberta = $true
    $Espaco.Pasta = $null
    if (-not $Ligacao.Motor) {
        $Espaco.Analise = New-EspacoDeExemplo
        $Espaco.Unidade = 'C:\'
        $Espaco.Unidades = @(@{ Unidade = 'C:\'; Livre = 58GB; Total = 476GB }, @{ Unidade = 'D:\'; Livre = 610GB; Total = 931GB })
    } elseif (-not $Espaco.Analise -and -not $Espaco.Rodando) {
        $Espaco.Unidades = @(Get-UnidadesFixas)
        Start-AnaliseDeEspaco "$env:SystemDrive\"
    }
    Show-Tela 'limpar'
}

function Close-Espaco { $Espaco.Aberta = $false; Show-Tela 'limpar' }

function Update-TelaDoEspaco { if ($Espaco.Aberta -and $App.Janela -and $App.Tela -eq 'limpar') { Show-Tela 'limpar' } }

function Start-AnaliseDeEspaco([string]$Unidade) {
    if ($Espaco.Rodando) { $Espaco.Rodando.Controle.Cancelar = $true }
    $Espaco.Unidade = $Unidade
    $Espaco.Analise = $null; $Espaco.Erro = $null; $Espaco.Pasta = $null; $Espaco.Passo = 'Começando…'
    $corpo = {
        param($P, $Recados, $Controle)
        Get-AnaliseDeEspaco -Unidade $P.Unidade -Controle $Controle -LimiteSegundos 600 -Progresso { param($texto) $Recados.Enqueue(@{ Texto = $texto }) }
    }
    $Espaco.Rodando = Start-Trabalho -Tipo leitura -Solto -Limite 700 -Corpo $corpo -P @{ Unidade = $Unidade } -AoRecado {
        param($t, $m)
        if (-not [object]::ReferenceEquals($t, $Espaco.Rodando)) { return }
        $Espaco.Passo = $m.Texto
        if ($Espaco.Legenda) { $Espaco.Legenda.Text = $m.Texto }
    } -AoFim {
        param($t, $fim, $erro)
        # análise trocada por outra no meio do caminho: o resultado antigo não vale
        if (-not [object]::ReferenceEquals($t, $Espaco.Rodando)) { return }
        $Espaco.Rodando = $null
        $Espaco.Analise = $fim; $Espaco.Erro = $erro; $Espaco.Grandes = 10
        Update-TelaDoEspaco
    }
}

function Format-Idade($Data) {
    if (-not $Data) { return '' }
    $d = ((Get-Date) - $Data).TotalDays
    if ($d -lt 7) { 'esta semana' } elseif ($d -lt 31) { "há $([int][math]::Floor($d / 7)) semana(s)" }
    elseif ($d -lt 365) { "há $([int][math]::Floor($d / 30)) mês(es)" } else { "há $([int][math]::Floor($d / 365)) ano(s)" }
}

# ------------------------------------------------------------ ações

function Open-Local([string]$Caminho, [switch]$Arquivo) {
    if (-not $Ligacao.Motor) { return }
    $a = if ($Arquivo) { "/select,`"$Caminho`"" } else { "`"$($Caminho.TrimEnd('\'))\`"" }
    if ($Espaco.Explorar) { & $Espaco.Explorar $a } else { Start-Process explorer.exe $a }
}

function Confirm-ApagarEspaco($Alvo, $Origem) {
    if (-not $Ligacao.Motor) { Show-Aviso 'Prévia' 'Na prévia nada é apagado.'; return }
    if (-not (Test-PodeMudar)) { return }
    $texto = "$(Format-Espaco $Alvo.Tamanho)`n$($Alvo.Caminho)`n`nVai para a Lixeira: dá para recuperar. O espaço só é liberado quando a Lixeira for esvaziada."
    if ($Alvo.Caminho -match '\\OneDrive') { $texto += "`n`nEstá no OneDrive: apagar aqui apaga também na nuvem e nos outros aparelhos. Para só liberar espaço, use 'Deixar só na nuvem'." }
    Show-Confirmacao -Titulo "Apagar '$($Alvo.Nome)'?" -Texto $texto -Acao 'Mandar para a Lixeira' -Origem $Origem -Argumento $Alvo -AoConfirmar {
        param($alvo)
        $regra = @{ Perfis = @($Espaco.Analise.Perfis); Programas = @($Espaco.Analise.Protegidas); Permitidos = @($alvo.Permitidos) }
        Start-MudancaDeEspaco $alvo -P @{ Caminho = $alvo.Caminho; Tamanho = $alvo.Tamanho; Regra = $regra } -Corpo {
            param($P)
            Remove-ParaLixeira -Caminho $P.Caminho -Tamanho $P.Tamanho -Regra $P.Regra
        }
    }
}

function Confirm-SoNaNuvem($Alvo, $Origem) {
    if (-not $Ligacao.Motor) { Show-Aviso 'Prévia' 'Na prévia nada é mudado.'; return }
    if (-not (Test-PodeMudar)) { return }
    $texto = "Libera $(Format-Espaco $Alvo.Tamanho) no PC. O arquivo não é apagado: continua no OneDrive e baixa de novo quando você abrir (precisa de internet)."
    Show-Confirmacao -Titulo "Deixar '$($Alvo.Nome)' só na nuvem?" -Texto $texto -Acao 'Deixar na nuvem' -Origem $Origem -Argumento $Alvo -AoConfirmar {
        param($alvo)
        Start-MudancaDeEspaco $alvo -P @{ Caminho = $alvo.Caminho; Perfis = @($Espaco.Analise.Perfis) } -Corpo {
            param($P)
            Set-SoNaNuvem -Caminho $P.Caminho -Perfis $P.Perfis
        }
    }
}

# espera a vez como qualquer mudança; a linha só sai da tela se deu certo
function Start-MudancaDeEspaco($Alvo, [hashtable]$P, [scriptblock]$Corpo) {
    $P.Log = $Ligacao.Log
    $null = Start-Trabalho -Tipo espaco -Corpo $Corpo -P $P -Contexto $Alvo -AoFim {
        param($t, $fim, $erro)
        $alvo = $t.Contexto
        if ($erro -or -not $fim.Ok) { Show-Aviso "Nada mudou em '$($alvo.Nome)'" $(if ($erro) { $erro } else { $fim.Texto }); return }
        if ($t.P.Log) { try { Add-Content -LiteralPath $t.P.Log -Value "[$(Get-Date -Format 'HH:mm:ss')] Espaço: $($fim.Texto) $($alvo.Caminho)" -Encoding UTF8 } catch {} }
        $a = $Espaco.Analise
        if ($a) {
            $a.Grandes = @($a.Grandes | Where-Object { $_.Caminho -ne $alvo.Caminho })
            $a.Escondidos = @($a.Escondidos | Where-Object { $_.Caminho -ne $alvo.Caminho })
            $Espaco.Sairam[$alvo.Caminho] = $true
        }
        if ($alvo.Linha.Parent) { $alvo.Linha.Parent.Children.Remove($alvo.Linha) }
    }
}

# ------------------------------------------------------------ peças

function New-BarraDeEspaco([double]$Parte, [string]$Cor = 'Azul') {
    $Parte = [math]::Max(0.0, [math]::Min(1.0, $Parte))
    $g = New-Object Windows.Controls.Grid
    $g.Height = 4; $g.Margin = '0,6,0,2'
    foreach ($w in $Parte, (1 - $Parte)) {
        $c = New-Object Windows.Controls.ColumnDefinition
        $c.Width = New-Object Windows.GridLength $w, 'Star'
        [void]$g.ColumnDefinitions.Add($c)
    }
    foreach ($def in @(0, 2, 'Barra'), @(0, 1, $Cor)) {
        $b = New-Object Windows.Controls.Border
        $b.CornerRadius = 2
        $b.SetResourceReference([Windows.Controls.Border]::BackgroundProperty, $def[2])
        [Windows.Controls.Grid]::SetColumn($b, $def[0]); [Windows.Controls.Grid]::SetColumnSpan($b, $def[1])
        [void]$g.Children.Add($b)
    }
    $g
}

# linha com ícone, nome, explicação, barra (se $Parte >= 0), tamanho e botões
function New-LinhaDeEspaco([string]$Icone, [string]$Nome, [string]$Detalhe, [string]$Tamanho, [double]$Parte = -1, [object[]]$Botoes) {
    $direita = New-Object Windows.Controls.StackPanel
    $direita.Orientation = 'Horizontal'
    $t = New-Texto $Tamanho -Forte
    $t.Margin = '0,0,6,0'
    [void]$direita.Children.Add($t)
    foreach ($b in $Botoes) { if ($b) { $b.Margin = '6,0,0,0'; [void]$direita.Children.Add($b) } }
    $linha = New-Linha -Icone $Icone -Texto $Nome -Detalhe $(if ($Detalhe) { $Detalhe } else { ' ' }) -Direita $direita
    if ($Parte -ge 0) {
        $meio = $linha.Child.Children | Where-Object { [Windows.Controls.Grid]::GetColumn($_) -eq 1 }
        [void]$meio.Children.Add((New-BarraDeEspaco $Parte))
        if (-not $Detalhe) { $meio.Children[1].Visibility = 'Collapsed' }
    }
    $linha
}

function New-BotaoDeAcao([string]$Icone, [string]$Dica, $Alvo, [scriptblock]$AoClicar) {
    $b = New-Botao '' -Icone $Icone -Dica $Dica
    $b.Tag = $Alvo
    $b.add_Click($AoClicar)
    $b
}

# abrir local e, onde a regra deixa, apagar
function Get-BotoesDoItem([string]$Nome, [string]$Caminho, [long]$Tamanho, [bool]$Pasta, [string[]]$Permitidos) {
    $alvo = @{ Nome = $Nome; Caminho = $Caminho; Tamanho = $Tamanho; Pasta = $Pasta; Permitidos = $Permitidos }
    New-BotaoDeAcao 'folder_20_regular' "Abrir local de $Nome" $alvo { Open-Local $this.Tag.Caminho -Arquivo:(-not $this.Tag.Pasta) }
    $a = $Espaco.Analise
    if (Test-PodeApagar -Caminho $Caminho -Perfis @($a.Perfis) -Programas @($a.Protegidas) -Permitidos $Permitidos) {
        $b = New-BotaoDeAcao 'delete_20_regular' "Apagar $Nome" $alvo { $this.Tag.Linha = Get-LinhaDoBotao $this; Confirm-ApagarEspaco $this.Tag $this }
        $b
    }
}

function Get-LinhaDoBotao($Botao) {
    $e = $Botao
    while ($e -and -not ($e -is [Windows.Controls.Border] -and $e.MinHeight -eq 54)) { $e = $e.Parent }
    $e
}

# ------------------------------------------------------------ seções

function Update-Pastas {
    $a = $Espaco.Analise
    $onde = if ($Espaco.Pasta) { $Espaco.Pasta } else { $a.Raiz }
    $itens = @(Get-ItensDaPasta $a $onde 40 | Where-Object { ($_.Tamanho -ge 1MB -or $_.SemAcesso -or $_.Incompleta) -and -not $Espaco.Sairam[$_.Caminho] })
    $total = [double]($itens | ForEach-Object { $_.Tamanho } | Measure-Object -Sum).Sum
    $maior = [double]($itens | ForEach-Object { $_.Tamanho } | Measure-Object -Maximum).Maximum

    $linhas = @(
        $caminho = New-Texto "$($onde.TrimEnd('\'))\" -Tamanho 12 -Cor 'Texto2'
        $direita = $null
        if ($onde -ne $a.Raiz) {
            $direita = New-Botao 'Pasta de cima'
            $direita.add_Click({
                $cima = "$([IO.Path]::GetDirectoryName($Espaco.Pasta))".TrimEnd('\')
                $Espaco.Pasta = if ($cima -and $cima -ne $Espaco.Analise.Raiz) { $cima }
                Update-Pastas
            })
        }
        New-Linha -Icone 'hard_drive_20_regular' -Texto $caminho.Text -Direita $direita
        foreach ($i in $itens) {
            $parte = if ($maior) { $i.Tamanho / $maior } else { 0 }
            $detalhe = if ($i.SemAcesso) { 'O Windows não deixou abrir' } elseif ($total) { '{0:0}% desta pasta' -f (100 * $i.Tamanho / $total) }
            $botoes = @(
                if ($i.Pasta -and -not $i.SemAcesso) {
                    New-BotaoDeAcao 'chevron_right_20_regular' "Ver o que tem em $($i.Nome)" $i.Caminho { $Espaco.Pasta = $this.Tag; Update-Pastas }
                }
                Get-BotoesDoItem $i.Nome $i.Caminho $i.Tamanho $i.Pasta
            )
            New-LinhaDeEspaco $(if ($i.Pasta) { 'folder_20_regular' } else { 'document_20_regular' }) $i.Nome $detalhe (Format-TamanhoDoItem $i) $parte $botoes
        }
    )
    $Espaco.LugarDasPastas.Children.Clear()
    [void]$Espaco.LugarDasPastas.Children.Add((New-Lista $linhas))
}

function Update-Grandes {
    $todos = @($Espaco.Analise.Grandes)
    $linhas = @(foreach ($f in $todos | Select-Object -First $Espaco.Grandes) {
        $idade = Format-Idade $f.Data
        $icone = if ($f.Nome -match '\.(mp4|mkv|avi|mov|wmv|m4v)$') { 'video_20_regular' } elseif ($f.Nome -match '\.(jpe?g|png|heic|raw|psd)$') { 'image_20_regular' } else { 'document_20_regular' }
        $botoes = @(
            if ($f.Nuvem) {
                $alvo = @{ Nome = $f.Nome; Caminho = $f.Caminho; Tamanho = $f.Tamanho }
                New-BotaoDeAcao 'arrow_upload_20_regular' "Deixar só na nuvem $($f.Nome)" $alvo { $this.Tag.Linha = Get-LinhaDoBotao $this; Confirm-SoNaNuvem $this.Tag $this }
            }
            Get-BotoesDoItem $f.Nome $f.Caminho $f.Tamanho $false
        )
        New-LinhaDeEspaco $icone $f.Nome "$(if ($idade) { "Modificado $idade · " })$($f.Pasta)" (Format-Espaco $f.Tamanho) -1 $botoes
    })
    if (-not $linhas) { $linhas = @(New-Linha -Icone 'checkmark_circle_20_regular' -Texto 'Nenhum arquivo de 500 MB ou mais nas suas pastas') }
    $resto = $todos.Count - $Espaco.Grandes
    if ($resto -gt 0) {
        $mais = New-Botao "Mostrar mais $([math]::Min(10, $resto))"
        $mais.add_Click({ $Espaco.Grandes += 10; Update-Grandes })
        $linhas += New-Linha -Texto "$resto arquivo(s) a mais" -Direita $mais
    }
    $Espaco.LugarDosGrandes.Children.Clear()
    [void]$Espaco.LugarDosGrandes.Children.Add((New-Lista $linhas))
}

function New-LinhaEscondida($e) {
    $idade = Format-Idade $e.Data
    $detalhe = $e.Texto + $(if ($idade) { " Mexido pela última vez $idade." })
    $tamanho = "$(if ($e.Incompleta) { 'pelo menos ' })$(Format-Espaco $e.Tamanho)"
    $nome = $e.Titulo
    $botoes = @(
        switch ($e.Tipo) {
            'wsl' {
                New-BotaoDeAcao 'document_20_regular' 'Copiar o comando que remove este Linux' $e {
                    if (-not $Ligacao.Motor) { return }
                    $comando = "wsl --unregister $(if ($this.Tag.Extra) { $this.Tag.Extra } else { '<nome>' })"
                    Set-Clipboard -Value $comando
                    Show-Aviso 'Comando copiado' "$comando`n`nAbra o Terminal, cole e aperte Enter. Apaga tudo que está dentro desse Linux."
                }
            }
            'docker' { New-BotaoDeAcao 'apps_20_regular' 'Desinstalar Docker pela tela Programas' $null { Show-Tela 'programas' } }
            'restore' { New-BotaoDeAcao 'settings_20_regular' 'Abrir a Proteção do Sistema' $null { if ($Ligacao.Motor) { & $Ligacao.Abrir "$env:windir\System32\SystemPropertiesProtection.exe" } } }
        }
        if ($e.Caminho) {
            $arquivo = $e.Tipo -eq 'log'
            # cache e registro ficam no AppData: só estes, apontados pela análise, podem ir para a Lixeira
            $permitidos = if ($e.Tipo -in 'cache', 'log') { @($e.Caminho) }
            $curto = if ($arquivo) { [IO.Path]::GetFileName($e.Caminho) } else { $e.Titulo -replace '^[^:]+: ', '' }
            if ($e.Tipo -in 'cache', 'log', 'vm', 'isoext') { Get-BotoesDoItem $curto $e.Caminho $e.Tamanho (-not $arquivo) $permitidos }
            else { New-BotaoDeAcao 'folder_20_regular' "Abrir local de $curto" $e { Open-Local $this.Tag.Caminho } }
        }
    )
    New-LinhaDeEspaco $e.Icone $nome $detalhe $tamanho -1 $botoes
}

function New-LinhaDePrograma($p, [double]$Maior) {
    $jogo = $p.Tipo -in 'Steam', 'Epic', 'Jogo'
    $tipo = switch ($p.Tipo) { 'Steam' { 'Jogo da Steam' } 'Epic' { 'Jogo da Epic' } 'Jogo' { 'Jogo' } default { 'Programa' } }
    $b = New-BotaoDeAcao 'delete_20_regular' "Desinstalar $($p.Nome)" $p {
        $p = $this.Tag
        if ($p.Tipo -eq 'Epic') { Show-Aviso "Desinstalar $($p.Nome)" 'Abra a Epic Games, vá em Biblioteca, clique nos três pontinhos do jogo e em Desinstalar.'; return }
        if ($p.Tipo -eq 'Steam' -and "$($p.AppId)" -match '^\d+$') {
            if (-not $Ligacao.Motor) { return }
            # pelo Explorador, a Steam abre como o usuário comum, não como administrador
            $u = "steam://uninstall/$($p.AppId)"
            if ($Espaco.Explorar) { & $Espaco.Explorar $u } else { Start-Process explorer.exe $u }
            return
        }
        # os demais saem pela tela Programas, que já cuida da confirmação e da segurança
        Show-Tela 'programas'
    }
    New-LinhaDeEspaco $(if ($jogo) { 'games_20_regular' } else { 'apps_20_regular' }) $p.Nome $tipo (Format-Espaco $p.Tamanho) ($p.Tamanho / $Maior) @($b)
}

# ------------------------------------------------------------ a tela

function New-TelaEspaco {
    $voltar = New-Botao 'Voltar' -Icone 'arrow_undo_20_regular'
    Set-Nome $voltar 'Voltar para Limpar'
    $voltar.add_Click({ Close-Espaco })
    $direita = @($voltar)
    if (-not $Espaco.Rodando) {
        $de = New-Botao 'Analisar de novo' -Icone 'arrow_clockwise_20_regular'
        $de.add_Click({ if ($Ligacao.Motor) { $Espaco.Sairam = @{}; Start-AnaliseDeEspaco $Espaco.Unidade; Show-Tela 'limpar' } })
        $direita += $de
    }
    New-Cabecalho 'O que ocupa espaço' $direita
    if (-not $Espaco.Sairam) { $Espaco.Sairam = @{} }
    if (-not $Espaco.Grandes) { $Espaco.Grandes = 10 }

    if (@($Espaco.Unidades).Count -gt 1) {
        $unidades = New-Object Windows.Controls.WrapPanel
        $unidades.Margin = '0,0,0,12'
        foreach ($u in $Espaco.Unidades) {
            $b = New-Botao "$($u.Unidade.TrimEnd('\'))  ·  $(Format-Espaco $u.Livre) livres" -Principal:($u.Unidade -eq $Espaco.Unidade)
            $b.Margin = '0,0,8,0'; $b.Tag = $u.Unidade
            $b.add_Click({ if ($Ligacao.Motor) { $Espaco.Sairam = @{}; Start-AnaliseDeEspaco $this.Tag; Show-Tela 'limpar' } })
            [void]$unidades.Children.Add($b)
        }
        $unidades
    }

    if ($Espaco.Rodando) {
        $giro = New-Girador -Tamanho 92
        $giro.Margin = '0,70,0,0'; $giro.HorizontalAlignment = 'Center'
        $legenda = New-Texto $Espaco.Passo -Cor 'Texto2'
        $legenda.Margin = '0,20,0,20'; $legenda.HorizontalAlignment = 'Center'
        [Windows.Automation.AutomationProperties]::SetLiveSetting($legenda, 'Polite')
        $Espaco.Legenda = $legenda
        $cancelar = New-Botao 'Cancelar'
        $cancelar.HorizontalAlignment = 'Center'
        $cancelar.add_Click({ if ($Espaco.Rodando) { $Espaco.Rodando.Controle.Cancelar = $true }; $this.IsEnabled = $false })
        $giro; $legenda; $cancelar
        return
    }
    $a = $Espaco.Analise
    if (-not $a) {
        New-Lista @(New-Linha -Icone 'error_circle_20_filled' -CorIcone 'Erro' -Texto 'Não deu para analisar' -Detalhe "$($Espaco.Erro)")
        return
    }

    # resumo da unidade
    $cheio = $a.Usado / [math]::Max(1.0, $a.Total)
    $avisos = @(
        if ($a.Cancelado) { 'Análise cancelada: os números são parciais.' }
        if ($a.Estourou) { 'A análise passou de 10 minutos e parou: os números são parciais.' }
        if (@($a.SemAcesso).Count) { "Não deu para abrir $(@($a.SemAcesso).Count) pasta(s): o que está nelas aparece em 'Outros', não como zero." }
        if ($cheio -ge 0.9) { 'O disco está quase cheio: com menos de 10% livre o Windows fica lento e as atualizações falham.' }
    )
    $topo = New-Linha -Icone 'hard_drive_20_regular' -Texto "$(Format-Espaco $a.Usado) usados de $(Format-Espaco $a.Total)  ·  $(Format-Espaco $a.Livre) livres" -Detalhe $(if ($avisos) { $avisos -join ' ' } else { "Lido em $([int]$a.Segundos) s" })
    $meio = $topo.Child.Children | Where-Object { [Windows.Controls.Grid]::GetColumn($_) -eq 1 }
    [void]$meio.Children.Add((New-BarraDeEspaco $cheio $(if ($cheio -ge 0.9) { 'Erro' } else { 'Azul' })))
    if (@($a.SemAcesso).Count) { Set-Dica $topo ((@($a.SemAcesso) | Select-Object -First 15) -join "`n") }
    New-Lista @(
        $topo
        foreach ($k in $a.Resumo.Keys) {
            if ($a.Resumo[$k] -lt 100MB) { continue }
            $icone = switch ($k) { 'Windows' { 'window_20_regular' } 'Programas' { 'apps_20_regular' } 'Jogos' { 'games_20_regular' } 'Dados de programas' { 'settings_20_regular' }
                                   'Arquivos do sistema' { 'developer_board_20_regular' } 'Outros' { 'question_circle_20_regular' } default { 'document_20_regular' } }
            New-LinhaDeEspaco $icone $k '' (Format-Espaco $a.Resumo[$k]) ($a.Resumo[$k] / [math]::Max(1.0, $a.Usado))
        }
    )

    New-Secao 'Pastas que mais ocupam'
    $Espaco.LugarDasPastas = New-Object Windows.Controls.StackPanel
    Update-Pastas
    $Espaco.LugarDasPastas

    New-Secao 'Arquivos grandes'
    $Espaco.LugarDosGrandes = New-Object Windows.Controls.StackPanel
    Update-Grandes
    $Espaco.LugarDosGrandes

    if (@($a.Escondidos).Count) {
        New-Secao 'Escondidos que ocupam muito'
        New-Lista @(foreach ($e in $a.Escondidos) { New-LinhaEscondida $e })
    }
    if (@($a.Programas).Count) {
        New-Secao 'Programas e jogos que mais ocupam'
        $maior = [double]($a.Programas | ForEach-Object { $_.Tamanho } | Measure-Object -Maximum).Maximum
        New-Lista @(foreach ($p in $a.Programas) { New-LinhaDePrograma $p ([math]::Max(1.0, $maior)) })
    }
}

# ------------------------------------------------------------ prévia

function New-EspacoDeExemplo {
    $perfil = 'C:\Users\Exemplo'
    $item = { param($nome, $caminho, $pasta, [long]$tamanho, [switch]$SemAcesso)
        @{ Nome = $nome; Caminho = $caminho; Pasta = $pasta; Tamanho = $tamanho; SemAcesso = [bool]$SemAcesso; Incompleta = [bool]$SemAcesso } }
    $itens = @(
        & $item 'Jogos' 'C:\Jogos' $true 148GB
        & $item 'Users' 'C:\Users' $true 121GB
        & $item 'Program Files' 'C:\Program Files' $true 64GB
        & $item 'Windows' 'C:\Windows' $true 41GB
        & $item 'pagefile.sys' 'C:\pagefile.sys' $false 8GB
        & $item 'Arquivo do trabalho' 'C:\Arquivo do trabalho' $true 0 -SemAcesso
    )
    $arvore = @{ 'C:' = $itens }
    @{
        Raiz = 'C:'; Total = [long]476GB; Livre = [long]58GB; Usado = [long]418GB; Cancelado = $false; Estourou = $false; Segundos = 21
        Perfis = @($perfil); Protegidas = @(); SemAcesso = @('C:\Arquivo do trabalho')
        Resumo = [ordered]@{ Windows = [long]41GB; Programas = [long]52GB; Jogos = [long]180GB; 'Seus arquivos' = [long]86GB; 'Dados de programas' = [long]35GB; 'Arquivos do sistema' = [long]15GB; Outros = [long]9GB }
        Arvore = $arvore
        Grandes = @(
            [pscustomobject]@{ Nome = 'Férias na praia.mp4'; Caminho = "$perfil\Videos\Férias na praia.mp4"; Pasta = "$perfil\Videos"; Tamanho = [long]6.2GB; Data = (Get-Date).AddDays(-420); Nuvem = $false }
            [pscustomobject]@{ Nome = 'projeto-antigo.zip'; Caminho = "$perfil\OneDrive\projeto-antigo.zip"; Pasta = "$perfil\OneDrive"; Tamanho = [long]3.1GB; Data = (Get-Date).AddDays(-95); Nuvem = $true }
            [pscustomobject]@{ Nome = 'instalador.iso'; Caminho = "$perfil\Downloads\instalador.iso"; Pasta = "$perfil\Downloads"; Tamanho = [long]2.4GB; Data = (Get-Date).AddDays(-20); Nuvem = $false }
        )
        Escondidos = @(
            [pscustomobject]@{ Tipo = 'docker'; Icone = 'hard_drive_20_regular'; Titulo = 'Docker (disco virtual)'; Texto = 'Imagens e containers do Docker. O disco não diminui sozinho.'; Caminho = "$perfil\AppData\Local\Docker"; Tamanho = [long]22GB; Data = (Get-Date).AddDays(-60); Extra = $null; Incompleta = $false }
            [pscustomobject]@{ Tipo = 'cache'; Icone = 'apps_20_regular'; Titulo = 'Cache de programação: npm'; Texto = 'Pacotes baixados por ferramentas de programação. Elas baixam de novo quando precisar.'; Caminho = "$perfil\AppData\Local\npm-cache"; Tamanho = [long]4.3GB; Data = $null; Extra = $null; Incompleta = $false }
        )
        Programas = @(
            @{ Nome = 'Corrida Lunar'; Tipo = 'Steam'; AppId = '1'; Tamanho = [long]96GB; Caminho = 'C:\Jogos' }
            @{ Nome = 'Editor de Vídeo Exemplo'; Tipo = 'Programa'; Tamanho = [long]14GB; Caminho = '' }
        )
    }
}
# Modo = @{Id;Nome;Icone;Marcado;Resumo}

function New-TelaDesempenho([hashtable]$Dados) {
    $aplicar = New-Botao 'Aplicar' -Principal
    $aplicar.Tag = $Dados
    $aplicar.add_Click({
        $d = $this.Tag
        $modo = $d.Modos | Where-Object Marcado | Select-Object -First 1
        # os modos sempre passam pela revisão antes de aplicar
        Show-Confirmacao -Titulo "Aplicar o modo $($modo.Nome)?" -Texto $modo.Resumo -Acao 'Aplicar' -Origem $this -Argumento @{ Dados = $d; Modo = $modo } -AoConfirmar {
            param($c) Invoke-Acao $c.Dados 'AplicarModo' $c.Modo
        }
    })
    New-Cabecalho 'Desempenho' @($aplicar)

    New-Colunas @(foreach ($m in $Dados.Modos) {
        $c = New-CartaoModo $m.Nome -Icone $m.Icone -Marcado:([bool]$m.Marcado)
        Set-Dica $c $m.Resumo
        $c.Tag = @{ Modo = $m; Dados = $Dados }
        $c.add_Checked({ foreach ($x in $this.Tag.Dados.Modos) { $x.Marcado = $x.Id -eq $this.Tag.Modo.Id } })
        $c
    })
    New-Secao 'Ajustes'
    New-Grupo -Principais @(foreach ($t in $Dados.Principais) { New-LinhaTarefa $t $Dados }) -Extras @(foreach ($t in $Dados.Extras) { New-LinhaTarefa $t $Dados })
}
# Equipamento = @{Id;Icone;Texto;Botao}

function New-TelaJogos([hashtable]$Dados) {
    $otimizar = New-Botao 'Otimizar' -Principal
    $otimizar.Tag = $Dados
    $otimizar.add_Click({
        $texto = if ($this.Tag.Resumo) { $this.Tag.Resumo } else { 'Aplica o modo Jogos. Dá para desfazer no Histórico.' }
        Show-Confirmacao -Titulo 'Otimizar para jogos?' -Texto $texto -Acao 'Otimizar' -Origem $this -Argumento $this.Tag -AoConfirmar {
            param($d) Invoke-Acao $d 'Otimizar'
        }
    })
    New-Cabecalho 'Jogos' @($otimizar)

    New-Lista @(foreach ($e in $Dados.Equipamento) {
        $b = $null
        if ($e.Botao) {
            $b = New-Botao $e.Botao
            Set-Nome $b "$($e.Botao): $($e.Texto)"
            $b.Tag = @{ Item = $e; Dados = $Dados }
            $b.add_Click({ Invoke-Acao $this.Tag.Dados 'Equipamento' $this.Tag.Item })
        }
        New-Linha -Icone $e.Icone -Texto $e.Texto -Direita $b
    })
    New-Secao 'Ajustes'
    New-Grupo -Principais @(foreach ($t in $Dados.Principais) { New-LinhaTarefa $t $Dados }) -Extras @(foreach ($t in $Dados.Extras) { New-LinhaTarefa $t $Dados })
}

function New-TelaWindows([hashtable]$Dados) {
    New-Cabecalho 'Windows'
    $primeiro = $true
    foreach ($s in @('Privacidade', $Dados.Privacidade), @('Dia a dia', $Dados.DiaADia)) {
        $titulo = New-Secao $s[0]
        if ($primeiro) { $titulo.Margin = '0,0,0,8'; $primeiro = $false }
        $titulo
        New-Grupo -Principais @(foreach ($t in $s[1].Principais) { New-LinhaTarefa $t $Dados }) -Extras @(foreach ($t in $s[1].Extras) { New-LinhaTarefa $t $Dados })
    }
}
#   Acoes = @{AtualizarTodos;Desinstalar;Instalar;AlternarInicializacao} }
# Programa = @{Nome;Marca;Tamanho;Marcado;Ligado;Memoria;Dica}

function Get-IconeDoPrograma($Programa) {
    if ($Programa.Marca) { New-Marca $Programa.Marca } else { New-Icone 'apps_20_regular' }
}

# Também usada no Início
function New-LinhaInicializacao($Programa, $Dados) {
    $chave = New-Chave $Programa.Nome -Ligada:([bool]$Programa.Ligado)
    $chave.Tag = @{ Item = $Programa; Dados = $Dados }
    # a ação recebe a chave: a de verdade a devolve ao lugar até o Windows confirmar
    $chave.add_Click({ $t = $this.Tag; $t.Item.Ligado = [bool]$this.IsChecked; Invoke-Acao $t.Dados 'AlternarInicializacao' $t.Item $t.Item.Ligado $this })
    New-Linha -Icone (Get-IconeDoPrograma $Programa) -Texto $Programa.Nome -Direita $chave
}

function Update-BotaoInstalar($Botao) {
    $n = @($Botao.Tag.Catalogo | Where-Object Marcado).Count
    $texto = if ($n) { "Instalar ($n)" } else { 'Instalar' }
    $Botao.Content.Children[0].Text = $texto
    Set-Nome $Botao $texto
    $Botao.IsEnabled = $n -gt 0
    $Botao.Opacity = if ($n) { 1 } else { 0.4 }
}

function New-AbaInstalar([hashtable]$Dados) {
    $instalar = New-Botao 'Instalar' -Principal
    $instalar.Tag = $Dados
    $instalar.HorizontalAlignment = 'Right'; $instalar.Margin = '0,10,0,0'
    Update-BotaoInstalar $instalar
    $instalar.add_Click({ Invoke-Acao $this.Tag 'Instalar' @($this.Tag.Catalogo | Where-Object Marcado) })

    $busca = New-Busca 'Pesquisar programa'
    $lista = New-ListaAosPoucos $Dados.Catalogo -Contexto @{ Botao = $instalar; Busca = $busca.Texto } -Linha {
        param($p, $c)
        $caixa = New-Caixa $p.Nome -Marcada:([bool]$p.Marcado)
        $caixa.Tag = @{ Item = $p; Botao = $c.Botao }
        $caixa.add_Click({ $t = $this.Tag; $t.Item.Marcado = [bool]$this.IsChecked; Update-BotaoInstalar $t.Botao })
        $direita = $caixa
        if ($p.Instalado) {
            $direita = New-Object Windows.Controls.StackPanel
            $direita.Orientation = 'Horizontal'
            $ja = New-Texto 'Instalado' -Tamanho 12 -Cor 'Texto2'
            $ja.Margin = '0,0,14,0'
            [void]$direita.Children.Add($ja); [void]$direita.Children.Add($caixa)
        }
        $linha = New-Linha -Icone (Get-IconeDoPrograma $p) -Texto $p.Nome -Dica $p.Dica -Direita $direita
        Set-Dica $caixa $p.Dica
        $linha.Uid = $p.Nome
        # quem chega depois de a pessoa ter digitado já entra filtrado
        if ($p.Nome.IndexOf($c.Busca.Text, [StringComparison]::CurrentCultureIgnoreCase) -lt 0) { $linha.Visibility = 'Collapsed' }
        $linha
    }
    $busca.Texto.Tag = $busca.Texto.Tag   # o texto de exemplo continua em Tag
    $busca.Texto.Resources['lista'] = $lista.Child
    $busca.Texto.add_TextChanged({
        foreach ($l in $this.Resources['lista'].Children) {
            $l.Visibility = if ($l.Uid.IndexOf($this.Text, [StringComparison]::CurrentCultureIgnoreCase) -ge 0) { 'Visible' } else { 'Collapsed' }
        }
    })
    $busca.Quadro
    $lista
    $instalar
}

function New-TelaProgramas([hashtable]$Dados) {
    $direita = @()
    if ($Dados.Atualizacoes) {
        # quando não se sabe quantos têm versão nova, o botão não inventa um número
        $b = New-Botao "Atualizar $(if ($Dados.Atualizacoes -is [bool]) { 'todos' } else { $Dados.Atualizacoes })" -Principal
        $b.Tag = $Dados
        $b.add_Click({ Invoke-Acao $this.Tag 'AtualizarTodos' })
        $direita = @($b)
    }
    New-Cabecalho 'Programas' $direita

    $instalados = New-ListaAosPoucos $Dados.Instalados -Contexto $Dados -Linha {
        param($p, $Dados)
        $d = New-Object Windows.Controls.StackPanel
        $d.Orientation = 'Horizontal'
        $tam = New-Texto $p.Tamanho -Tamanho 12 -Cor 'Texto2'
        $tam.Margin = '0,0,14,0'
        $x = New-Botao '' -Icone 'delete_20_regular' -Dica 'Desinstalar'
        Set-Nome $x "Desinstalar $($p.Nome)"
        $x.Tag = @{ Item = $p; Dados = $Dados }
        $x.add_Click({
            Show-Confirmacao -Titulo "Desinstalar $($this.Tag.Item.Nome)?" -Texto 'Não dá para desfazer por aqui.' -Acao 'Desinstalar' -Origem $this -Argumento $this.Tag -AoConfirmar {
                param($c) Invoke-Acao $c.Dados 'Desinstalar' $c.Item
            }
        })
        [void]$d.Children.Add($tam); [void]$d.Children.Add($x)
        New-Linha -Icone (Get-IconeDoPrograma $p) -Texto $p.Nome -Direita $d
    }
    $inicializacao = New-ListaAosPoucos $Dados.Inicializacao -Contexto $Dados -Linha { param($p, $Dados) New-LinhaInicializacao $p $Dados }
    $emUso = New-ListaAosPoucos $Dados.EmUso -Contexto $Dados -Linha {
        param($p, $Dados)
        $d = New-Object Windows.Controls.StackPanel
        $d.Orientation = 'Horizontal'
        [void]$d.Children.Add((New-Texto $p.Memoria -Tamanho 12 -Cor 'Texto2'))
        # do Windows, antivírus e serviço não se encerram: nem botão têm
        if ($p.Encerravel -and $Dados.Acoes.Encerrar) {
            $x = New-Botao '' -Icone 'dismiss_circle_20_regular' -Dica 'Encerrar'
            Set-Nome $x "Encerrar $($p.Nome)"
            $x.Margin = '14,0,0,0'
            $x.Tag = @{ Item = $p; Dados = $Dados }
            $x.add_Click({
                Show-Confirmacao -Titulo "Encerrar $($this.Tag.Item.Nome)?" -Texto 'O que não foi salvo nele se perde.' -Acao 'Encerrar' -Origem $this -Argumento $this.Tag -AoConfirmar {
                    param($c) Invoke-Acao $c.Dados 'Encerrar' $c.Item
                }
            })
            [void]$d.Children.Add($x)
        }
        New-Linha -Icone (Get-IconeDoPrograma $p) -Texto $p.Nome -Direita $d
    }

    New-Abas -Nome 'Programas' -Abas @(
        @{ Nome = 'Instalados'; Itens = @($instalados) }
        @{ Nome = 'Instalar'; Itens = @(New-AbaInstalar $Dados) }
        @{ Nome = 'Ao iniciar'; Itens = @($inicializacao) }
        @{ Nome = 'Em uso'; Itens = @($emUso) })
}
# Item = @{Icone;Texto;Hora;Desfaz;Motivo;Aviso}

function New-TelaHistorico([hashtable]$Dados) {
    $restaurar = New-Botao 'Restauração'
    Set-Dica $restaurar 'Abre a Restauração do Sistema do Windows'
    $restaurar.Tag = $Dados
    $restaurar.add_Click({ Invoke-Acao $this.Tag 'Restauracao' })
    $relatorio = New-Botao 'Relatório' -Icone 'document_20_regular'
    $relatorio.Tag = $Dados
    $relatorio.add_Click({ Invoke-Acao $this.Tag 'Relatorio' })
    New-Cabecalho 'Histórico' @($restaurar, $relatorio)

    if (-not $Dados.Dias) { return New-Lista @(New-Linha -Icone 'history_20_regular' -CorIcone 'Texto2' -Texto 'Nada ainda') }
    $primeiro = $true
    foreach ($dia in $Dados.Dias) {
        $titulo = New-Secao $dia.Nome
        if ($primeiro) { $titulo.Margin = '0,0,0,8'; $primeiro = $false }
        $titulo
        New-Lista @(foreach ($h in $dia.Itens) {
            $d = New-Object Windows.Controls.StackPanel
            $d.Orientation = 'Horizontal'
            [void]$d.Children.Add((New-Texto $h.Hora -Tamanho 12 -Cor 'Texto2'))
            if ($h.Desfaz) {
                $u = New-Botao '' -Icone 'arrow_undo_20_regular' -Dica 'Desfazer'
                Set-Nome $u "Desfazer: $($h.Texto)"
                $u.Tag = @{ Item = $h; Dados = $Dados }
                $u.add_Click({
                    $texto = 'Volta ao que era antes.'
                    if ($this.Tag.Item.Aviso) { $texto += "`n`n$($this.Tag.Item.Aviso)" }
                    Show-Confirmacao -Titulo "Desfazer $($this.Tag.Item.Texto)?" -Texto $texto -Acao 'Desfazer' -Origem $this -Argumento $this.Tag -AoConfirmar {
                        param($c) Invoke-Acao $c.Dados 'Desfazer' $c.Item
                    }
                })
                $u.Margin = '14,0,0,0'
                [void]$d.Children.Add($u)
            }
            New-Linha -Icone $h.Icone -Texto $h.Texto -Detalhe $(if (-not $h.Desfaz) { $h.Motivo }) -Direita $d
        })
    }
}
#   Leitor; Acoes = @{Tema;ModoLeve;PontoRestauracao;Chocolatey;ProcurarAtualizacao;AbrirRegistros;CriarPonto;RemoverLeitor} }
# A ação de uma chave recebe também o controle, para voltar atrás se não der para gravar

function New-LinhaOpcao([string]$Icone, [string]$Nome, [string]$Dica, [bool]$Ligada, [string]$Acao, $Dados) {
    $c = New-Chave $Nome -Ligada:$Ligada
    Set-Dica $c $Dica
    $c.Tag = @{ Acao = $Acao; Dados = $Dados }
    $c.add_Click({ $t = $this.Tag; $t.Dados[$t.Acao] = [bool]$this.IsChecked; Invoke-Acao $t.Dados $t.Acao ([bool]$this.IsChecked) $this })
    New-Linha -Icone $Icone -Texto $Nome -Dica $Dica -Direita $c
}

function New-LinhaBotao([string]$Icone, [string]$Nome, [string]$Rotulo, [string]$Acao, $Dados) {
    $b = New-Botao $Rotulo
    Set-Nome $b "${Rotulo}: $Nome"
    $b.Tag = @{ Acao = $Acao; Dados = $Dados }
    $b.add_Click({ Invoke-Acao $this.Tag.Dados $this.Tag.Acao })
    New-Linha -Icone $Icone -Texto $Nome -Direita $b
}

function New-TelaConfig([hashtable]$Dados) {
    New-Cabecalho 'Configurações'
    $tema = New-Escolha 'Tema' -Atual $Dados.Tema -Opcoes @(
        @{ Id = 'windows'; Nome = 'Igual ao Windows' }, @{ Id = 'claro'; Nome = 'Claro' }, @{ Id = 'escuro'; Nome = 'Escuro' })
    $tema.Tag = $Dados
    $tema.add_SelectionChanged({ $d = $this.Tag; $d.Tema = $this.SelectedItem.Uid; Invoke-Acao $d 'Tema' $d.Tema })
    New-Lista @(
        (New-Linha -Icone 'weather_sunny_20_regular' -Texto 'Tema' -Direita $tema)
        (New-LinhaOpcao 'flash_20_regular' 'Modo leve' 'Menos movimento, para PC fraco.' $Dados.ModoLeve 'ModoLeve' $Dados)
        (New-LinhaOpcao 'arrow_undo_20_regular' 'Ponto de restauração antes de mudar' 'Cria um ponto de restauração do Windows antes de aplicar mudanças.' $Dados.PontoRestauracao 'PontoRestauracao' $Dados)
        (New-LinhaOpcao 'arrow_download_20_regular' 'Usar o Chocolatey se o winget falhar' 'O Chocolatey é outro instalador de programas, usado só quando o winget não consegue.' $Dados.Chocolatey 'Chocolatey' $Dados))
    $mais = New-Lista @(
        (New-LinhaBotao 'history_20_regular' 'Ponto de restauração' 'Criar' 'CriarPonto' $Dados)
        (New-LinhaBotao 'arrow_sync_20_regular' "Versão $($Dados.Versao)" 'Procurar atualização' 'ProcurarAtualizacao' $Dados)
        (New-LinhaBotao 'folder_20_regular' 'Registros' 'Abrir' 'AbrirRegistros' $Dados)
        if ($Dados.Leitor) { New-LinhaBotao 'temperature_20_regular' 'Leitor de temperatura' 'Remover leitor' 'RemoverLeitor' $Dados }
        (New-Linha -Icone 'info_20_regular' -Texto 'Sobre' -Direita (New-Texto 'Gratuito, com o código no GitHub' -Tamanho 12 -Cor 'Texto2')))
    $mais.Margin = '0,10,0,0'
    $mais
}
# Tudo aqui é inventado. O programa de verdade troca estes dados e ações e usa as mesmas telas.
# Descrição e aviso das tarefas são cópia dos textos de src\biblioteca (um teste confere).

$Previa = @{}

# Marcas dos programas de exemplo (o programa final usa o ícone do próprio executável)
$PreviaMarcas = @{
    Chrome  = 256, @(
        '#FFFFFF', 'M128 199.2c39.3 0 71.2-31.9 71.2-71.2S167.3 56.8 128 56.8S56.8 88.7 56.8 128s31.9 71.2 71.2 71.2'
        '#229342', 'M35.9 93Q27.9 79.2 17.2 64A128 128 0 0 0 128 256q17.7-24.8 24-35.7q12.1-21 31.4-60.3a64 64 0 0 1-110.9 0Q46.4 111.2 35.9 93'
        '#FBC116', 'M128 256A128 128 0 0 0 256 128A128 128 0 0 0 238.8 64q-36.4-3.6-53.7-3.6q-19.6 0-57.1 3.6a64 64 0 0 1 55.4 32a64 64 0 0 1 0 64z'
        '#1A73E8', 'M128 178.7c28 0 50.7-22.7 50.7-50.7s-22.7-50.7-50.7-50.7s-50.7 22.7-50.7 50.7s22.7 50.7 50.7 50.7'
        '#E33B2E', 'M128 64h110.8a128 128 0 0 0-221.7 0l55.4 96a64 64 0 0 1 55.5-96z')
    Steam   = 259, @(
        'Texto', 'M127.8 0C60.4 0 5.2 52.4 0 119l68.7 28.7a35.8 35.8 0 0 1 20.4-6.4q1 0 2 .1l30.6-44.7v-.6c0-26.9 21.7-48.8 48.4-48.8c26.7 0 48.4 21.9 48.4 48.8s-21.7 48.8-48.4 48.8c-.4 0-.7 0-1.1 0l-43.6 31.4c0 .6 0 1.2 0 1.7c0 20.2-16.3 36.6-36.3 36.6c-17.6 0-32.3-12.7-35.6-29.4L4.4 164.7c15.2 54.3 64.7 94.1 123.4 94.1c70.8 0 128.2-57.9 128.2-129.4C256 57.9 198.6 0 127.8 0M80.4 196.3l-15.7-6.6c2.8 5.9 7.6 10.8 14 13.5c13.9 5.8 29.8-.8 35.6-14.8a27.6 27.6 0 0 0 0-21c-2.8-6.8-8-12.1-14.7-14.9c-6.7-2.8-13.8-2.7-20.1-.3l16.3 6.8c10.2 4.3 15.1 16.1 10.8 26.5c-4.3 10.3-16 15.2-26.2 10.9m122-100.3c0-17.9-14.5-32.5-32.2-32.5c-17.8 0-32.2 14.6-32.2 32.5s14.5 32.5 32.2 32.5c17.8 0 32.2-14.6 32.2-32.5m-56.4-.1c0-13.5 10.8-24.4 24.2-24.4c13.4 0 24.2 10.9 24.2 24.4s-10.8 24.4-24.2 24.4c-13.4 0-24.2-10.9-24.2-24.4')
    Discord = 256, @(
        '#5865F2', 'M216.9 16.6A208.5 208.5 0 0 0 164 0c-2.3 4.1-4.9 9.6-6.8 14q-29.5-4.4-58.5 0c-1.8-4.4-4.6-9.9-6.8-14a207.8 207.8 0 0 0-52.9 16.6C5.6 67.1-3.4 116.4 1.1 165c22.2 16.6 43.7 26.6 64.8 33.2A161 161 0 0 0 79.7 175.3a136.4 136.4 0 0 1-21.8-10.6a109 109 0 0 0 5.4-4.2c42.1 19.7 87.9 19.7 129.5 0a132 132 0 0 0 5.4 4.2a136 136 0 0 1-21.9 10.7c4 8 8.6 15.7 13.9 22.8c21.1-6.6 42.6-16.6 64.8-33.2c5.3-56.3-9.1-105.1-38.1-148.4M85.5 135.1c-12.6 0-23-11.8-23-26.2s10.1-26.2 23-26.2s23.2 11.8 23 26.2c0 14.4-10.1 26.2-23 26.2m85.1 0c-12.6 0-23-11.8-23-26.2s10.1-26.2 23-26.2c12.9 0 23.2 11.8 23 26.2c0 14.4-10.1 26.2-23 26.2')
}

function New-ItemExemplo {
    param([string]$Id, [string]$Nome, [string]$Icone, [string]$Descricao, [string]$Aviso, [string]$Botao, [switch]$Ligado, [switch]$Marcado, [long]$Tamanho)
    @{ Id = $Id; Nome = $Nome; Icone = $Icone; Descricao = $Descricao; Aviso = $Aviso; Botao = $Botao; Ligado = [bool]$Ligado; Marcado = [bool]$Marcado; Tamanho = $Tamanho }
}

# ------------------------------------------------------------ simulações

function Start-VerificacaoDeExemplo([object[]]$Passos) {
    $espera = Show-Espera
    Step-VerificacaoDeExemplo @{ Passos = $Passos; N = 0; Espera = $espera }
}
function Step-VerificacaoDeExemplo($d) {
    if ($d.Espera.Visita -ne $App.Visita) { return }
    if ($d.N -ge $d.Passos.Count) { Show-Tela 'reparar'; return }
    Set-EsperaPasso $d.Espera $d.Passos[$d.N][0] $d.Passos[$d.N][1]
    $d.N++
    Start-Depois 750 { param($d) Step-VerificacaoDeExemplo $d } $d
}

# Gira, mostra o certo e volta: nada é feito de verdade
function Start-BotaoDeExemplo($Botao) {
    if ($Botao -isnot [Windows.Controls.Button]) { return }
    Set-BotaoEstado $Botao girando
    Start-Depois 1100 { param($b) Set-BotaoEstado $b feito; Start-Depois 600 { param($b) Set-BotaoEstado $b normal } $b } $Botao
}

function Start-LimpezaDeExemplo([object[]]$Itens) {
    $total = [double]($Itens | ForEach-Object { $_.Tamanho } | Measure-Object -Sum).Sum
    $espera = Show-Espera
    Set-EsperaPasso $espera 'broom_20_regular' 'Limpando'
    Start-Depois 1500 { param($d) if ($d.Visita -eq $App.Visita) { Complete-Limpeza $d.Total } } @{ Total = $total; Visita = $espera.Visita }
}

function Set-TemaDeExemplo([string]$Escolha) {
    $App.TemaEscolhido = $Escolha
    Set-Tema $(if ($Escolha -eq 'windows') { Get-TemaDoWindows } else { $Escolha })
}

# ------------------------------------------------------------ dados

function Get-ResultadosDeExemplo {
    @{ Id = 'desligamentos'; Nome = 'Desligamentos'; Icone = 'energia'; Estado = 'urgente'; Texto = 'Desligou sozinho 7 vezes'
       Dicas = @(@{ Icone = 'flash_20_regular'; Texto = 'Confira cabo, tomada e filtro de linha' }
                 @{ Icone = 'broom_20_regular'; Texto = 'Limpe a poeira das ventoinhas' }
                 @{ Icone = 'wrench_20_regular'; Texto = 'Se continuar, teste a fonte com um técnico' }) }
    @{ Id = 'som'; Nome = 'Som'; Icone = 'som'; Estado = 'atencao'; Texto = 'Som parado'; Correcao = 'iniciarsom' }
    @{ Id = 'relogio'; Nome = 'Relógio'; Icone = 'relogio'; Estado = 'atencao'; Texto = 'Relógio atrasado'; Correcao = 'timesync' }
    foreach ($o in @('internet', 'Internet'), @('disco', 'Disco'), @('impressora', 'Impressora'), @('protecao', 'Proteção')) {
        @{ Id = $o[0]; Nome = $o[1]; Icone = $o[0]; Estado = 'certo'; Texto = "$($o[1]): sem problema" }
    }
}

# Para as fotos e os testes: os quatro estados da lista e os quatro resultados de uma correção
function Get-ResultadosDeEstado {
    @{ Id = 'disco'; Nome = 'Disco'; Icone = 'disco'; Estado = 'urgente'; Texto = 'Disco com erros: faça uma cópia dos seus arquivos'; Detalhe = 'Faça backup antes de qualquer reparo' }
    @{ Id = 'reinicio'; Nome = 'Reinício'; Icone = 'reiniciar'; Estado = 'atencao'; Texto = 'O Windows está esperando reiniciar'; Correcao = 'reiniciar' }
    @{ Id = 'telasazuis'; Nome = 'Telas azuis'; Icone = 'telaazul'; Estado = 'naoverificado'; Texto = 'x'; Motivo = 'tempo' }
    @{ Id = 'protecao'; Nome = 'Proteção'; Icone = 'protecao'; Estado = 'naoverificado'; Texto = 'x'; Motivo = 'permissao' }
    @{ Id = 'internet'; Nome = 'Internet'; Icone = 'internet'; Estado = 'certo'; Texto = 'Internet funcionando' }
}
function Get-ResultadosDeCorrecao {
    @{ Id = 'som'; Nome = 'Som'; Icone = 'som'; Estado = 'atencao'; Texto = 'Som'; Feito = @{ Resultado = 'resolvido' } }
    @{ Id = 'internet'; Nome = 'Internet'; Icone = 'internet'; Estado = 'urgente'; Texto = 'Internet'; Correcao = 'limpardns'; Feito = @{ Resultado = 'naoresolveu'; Proximo = 'Confira o cabo de rede' } }
    @{ Id = 'rede'; Nome = 'Rede'; Icone = 'internet'; Estado = 'atencao'; Texto = 'Rede'; Correcao = 'netreset'; Feito = @{ Resultado = 'reiniciar' } }
    @{ Id = 'atualizacoes'; Nome = 'Atualizações'; Icone = 'atualizacoes'; Estado = 'atencao'; Texto = 'Atualizações'; Correcao = 'wureset'; Feito = @{ Resultado = 'faltatestar'; Proximo = 'Procurar atualizações' } }
}

function New-DadosDeExemplo {
    $resultados = @(Get-ResultadosDeExemplo)
    $inicializacao = @(
        @{ Nome = 'Chrome'; Marca = $PreviaMarcas.Chrome; Ligado = $true }
        @{ Nome = 'Steam'; Marca = $PreviaMarcas.Steam; Ligado = $true }
        @{ Nome = 'Discord'; Marca = $PreviaMarcas.Discord; Ligado = $true }
        @{ Nome = 'VS Code'; Ligado = $false }
        @{ Nome = 'Edge'; Ligado = $true })
    $corrigir = { param($resultado, $contexto) Start-Depois 1100 { param($c) Complete-Correcao $c @{ Resultado = 'resolvido' } } $contexto }
    $verificar = { Start-VerificacaoDeExemplo @(@('globe_20_regular', 'Internet'), @('speaker_2_20_regular', 'Som'), @('hard_drive_20_regular', 'Disco'), @('print_20_regular', 'Impressora'), @('shield_20_regular', 'Proteção')) }
    $executar = { param($item, $botao) Start-BotaoDeExemplo $botao }
    $nada = { }
    $problemas = @{ Verificar = $verificar; Corrigir = $corrigir; TentarDeNovo = $verificar; Proximo = $nada; AlternarInicializacao = $nada }

    @{
        inicio = @{
            Resultados = $resultados; Inicializacao = $inicializacao; Acoes = $problemas
            Medidores = @(
                @{ Nome = 'Processador'; Icone = 'developer_board_20_regular'; Valor = 12; Legenda = 'Ryzen 5 3600' }
                @{ Nome = 'Vídeo'; Icone = 'desktop_20_regular'; Valor = 22; Legenda = 'GTX 1660 SUPER' }
                @{ Nome = 'Memória'; Icone = 'ram_20_regular'; Valor = 49; Legenda = '7,8 de 16 GB' }
                @{ Nome = 'Disco'; Icone = 'hard_drive_20_regular'; Valor = 84; Legenda = '74 GB livres' })
            Recentes = @(
                @{ Icone = 'broom_20_regular'; Texto = '4,2 GB liberados'; Quando = 'Hoje' }
                @{ Icone = 'globe_20_regular'; Texto = 'Internet reparada'; Quando = 'Ontem' }
                @{ Icone = 'top_speed_20_regular'; Texto = 'Modo Recomendado'; Quando = '20 dez.' })
        }
        reparar = @{
            Resultados = $resultados; SemCausa = $false
            Sintomas = @(
                @{ Id = 'seminternet'; Nome = 'Sem internet'; Icone = 'globe_20_regular' }
                @{ Id = 'semsom'; Nome = 'Sem som'; Icone = 'speaker_2_20_regular' }
                @{ Id = 'naoimprime'; Nome = 'Não imprime'; Icone = 'print_20_regular' }
                @{ Id = 'naoatualiza'; Nome = 'Não atualiza'; Icone = 'arrow_sync_20_regular' }
                @{ Id = 'lento'; Nome = 'PC lento'; Icone = 'top_speed_20_regular' })
            Ferramentas = @(Get-FerramentasDeReparo)
            Acoes = @{ Verificar = $verificar; Corrigir = $corrigir; TentarDeNovo = $verificar; Proximo = $nada; ReparoCompleto = $nada; Executar = $executar
                       Sintoma = { param($s) Start-VerificacaoDeExemplo @(@($s.Icone, $s.Nome), @('wrench_20_regular', 'Verificando a causa')) } }
        }
        limpar = @{
            Acoes = @{ Limpar = { param($itens) Start-LimpezaDeExemplo $itens }; Analisar = $nada }
            Itens = @(
            (New-ItemExemplo temp 'Temporários' document_20_regular 'Limpa a pasta Temp do Windows e de todos os usuários do PC. Arquivos em uso são ignorados.' -Marcado -Tamanho 1.3GB)
            (New-ItemExemplo wucache 'Atualizações antigas' arrow_sync_20_regular 'Apaga instaladores de atualizações já baixados e o cache de Otimização de Entrega. O Windows baixa de novo se precisar.' -Marcado -Tamanho 1.1GB)
            (New-ItemExemplo browsercache 'Navegadores' globe_20_regular 'Chrome, Edge, Brave e Firefox (todos os usuários). Apaga só o cache: senhas, favoritos, histórico e logins continuam.' -Marcado -Tamanho 1GB)
            (New-ItemExemplo appcache 'Cache dos apps' apps_20_regular 'Esses apps guardam GBs de cache que só crescem. Conversas, contas e configurações não são apagadas. Feche os apps antes.' -Marcado -Tamanho 600MB)
            (New-ItemExemplo thumbcache 'Miniaturas' image_20_regular 'Apaga as miniaturas de fotos e vídeos guardadas pelo Explorador. Ele recria só as que forem abertas de novo.' -Marcado -Tamanho 100MB)
            (New-ItemExemplo dumps 'Relatórios de erro' document_error_20_regular 'Remove relatórios do Windows Error Reporting, minidumps e MEMORY.DMP de travamentos antigos.' -Marcado -Tamanho 90MB)
            (New-ItemExemplo dns 'Cache de DNS' plug_connected_20_regular 'Resolve sites que não abrem ou abrem o endereço antigo depois de mudanças na rede.' -Marcado)
            (New-ItemExemplo recycle 'Lixeira' bin_recycle_20_regular 'Esvazia a Lixeira da unidade do sistema.' 'Apaga de vez o que está na Lixeira de TODOS os usuários.' -Tamanho 1.6GB)
            (New-ItemExemplo shadercache 'Shaders dos jogos' games_20_regular 'Resolve travadinhas e gráficos bugados que aparecem depois de trocar ou atualizar o driver de vídeo.' 'Os jogos ficam com travadinhas nos primeiros minutos enquanto recriam o cache. Use depois de atualizar o driver de vídeo.' -Tamanho 320MB)
            (New-ItemExemplo driverinstallers 'Instaladores de driver' developer_board_20_regular 'Esvazia as pastas C:\NVIDIA e C:\AMD, onde ficam os arquivos extraídos na instalação do driver de vídeo. O driver instalado não é afetado.' -Tamanho 780MB)
            (New-ItemExemplo cleanmgr 'Limpeza do Windows' broom_20_regular 'Roda a Limpeza de Disco do próprio Windows com todas as opções de sistema: instalações antigas do Windows, atualizações substituídas, logs de instalação e mais.' 'Pode levar de 5 a 30 minutos. Apaga o Windows.old: depois não dá para voltar para a versão anterior do Windows.')
            (New-ItemExemplo componentcleanup 'Componentes antigos' window_20_regular 'Remove versões antigas de atualizações já instaladas. Costuma liberar alguns GB.' 'Pode levar de 5 a 20 minutos.'))
        }
        desempenho = @{
            Acoes = @{ AplicarModo = $nada; Alternar = $nada; Executar = $executar }
            Modos = @(
                @{ Id = 'Recomendado'; Nome = 'Recomendado'; Icone = 'checkmark_circle'; Marcado = $true; Resumo = 'Só o que melhora sem tirar nada que você use ou veja. Dá para desfazer no Histórico.' }
                @{ Id = 'Escritorio'; Nome = 'Escritório'; Icone = 'desktop'; Resumo = 'Para PC de trabalho: limpa e ajusta o que pesa no dia a dia. Dá para desfazer no Histórico.' }
                @{ Id = 'Jogos'; Nome = 'Jogos'; Icone = 'games'; Resumo = 'Prioriza o jogo e não mexe no que é do Xbox. Dá para desfazer no Histórico.' }
                @{ Id = 'Maximo'; Nome = 'Máximo'; Icone = 'flash'; Resumo = 'Tudo do modo Jogos, sem efeitos visuais e com energia no máximo. Gasta mais energia.' })
            Principais = @(
            (New-ItemExemplo powerplan 'Energia no máximo' flash_20_regular 'Impede que o processador fique "economizando" e travando o sistema. Faz bastante diferença em PCs fracos.' -Ligado)
            (New-ItemExemplo startupdelay 'Iniciar mais rápido' power_20_regular 'Tira o atraso artificial que o Windows coloca nos programas de inicialização e deixa os menus abrirem mais rápido.' -Ligado)
            (New-ItemExemplo browserbg 'Fechar navegadores de verdade' globe_20_regular 'Impede o Edge e o Chrome de continuarem rodando depois de fechados e de abrirem junto com o Windows (Inicialização Turbo). Economiza bastante RAM.' 'O Edge e o Chrome vão mostrar "Gerenciado pela sua organização". É normal, é assim que a configuração é aplicada.')
            (New-ItemExemplo visualfx 'Menos animações' window_20_regular 'Desliga animações, sombras e transições, mas mantém as fontes suaves para não ficar feio. Vale após sair e entrar de novo.')
            (New-ItemExemplo transparency 'Sem transparência' eye_off_20_regular 'Remove o efeito de vidro da barra de tarefas e do menu Iniciar, que pesa em placas de vídeo integradas antigas.'))
            Extras = @(
            (New-ItemExemplo gamedvr 'Sem gravação de jogos' video_20_regular 'Desliga a gravação em segundo plano do Game DVR, que consome CPU e disco à toa em PC de escritório.')
            (New-ItemExemplo services 'Sem serviços de escritório inúteis' settings_20_regular 'Serviços do Xbox, modo demonstração de loja, mapas offline e compartilhamento do Windows Media Player.' 'Não use em PC de jogos: quebra o Game Pass, o app Xbox e o login Xbox de vários jogos.')
            (New-ItemExemplo suggestions 'Sem dicas e propaganda' lightbulb_20_regular 'Impede o Windows de instalar Candy Crush & cia., mostrar propaganda no menu Iniciar e ficar dando "dicas".')
            (New-ItemExemplo bloat 'Apps pré-instalados' delete_20_regular 'Xbox, Solitaire, Clipchamp, Notícias, Dicas, Hub de Comentários, Mixed Reality, Spotify, Disney+, jogos da King etc.' 'Remove de todos os usuários. Não mexe em Calculadora, Fotos, Loja, Office, Teams nem Outlook. Não use em PC de jogos (remove o app Xbox).' -Botao Remover)
            (New-ItemExemplo backgroundapps 'Apps da Loja parados ao fechar' apps_20_regular 'Impede que apps da Microsoft Store fiquem rodando escondidos depois de fechados.' 'Pode atrasar notificações de apps da Loja (inclusive o novo Teams).')
            (New-ItemExemplo indexing 'Sem indexação da pesquisa' search_20_regular 'Desliga o serviço Windows Search, que fica lendo o disco o tempo todo.' 'A pesquisa do Outlook e do Explorador fica bem mais lenta. Use só em PC com HDD que vive com disco a 100%.')
            (New-ItemExemplo hibernate 'Sem hibernação' weather_moon_20_regular 'Apaga o hiberfil.sys e libera alguns GB no C: (o tamanho depende da RAM).' 'Desliga a hibernação e a Inicialização Rápida. Em notebook, perde a opção Hibernar.'))
        }
        jogos = @{
            Acoes = @{ Otimizar = $nada; Alternar = $nada; Executar = $executar; Equipamento = $nada }
            Equipamento = @(
                @{ Id = 'driver'; Icone = 'developer_board_20_regular'; Texto = 'GTX 1660 SUPER'; Botao = 'Baixar driver' }
                @{ Id = 'hz'; Icone = 'desktop_20_regular'; Texto = 'Monitor em 60 Hz'; Botao = 'Usar 144 Hz' }
                @{ Id = 'fps'; Icone = 'top_speed_20_regular'; Texto = 'Teste de FPS'; Botao = 'Medir' })
            Principais = @(
            (New-ItemExemplo gamemode 'Modo de Jogo' games_20_regular 'O Windows prioriza o jogo aberto e segura atualizações e notificações enquanto você joga. Reduz travadinhas.' -Ligado)
            (New-ItemExemplo gpupref 'Placa de vídeo dedicada' developer_board_20_regular 'Marca os jogos da Steam e da Epic como "Alto desempenho" nas configurações de gráficos do Windows (em notebook, impede o jogo de rodar no vídeo integrado) e liga as otimizações para jogos em janela do Windows 11.' -Ligado)
            (New-ItemExemplo mouseaccel 'Mouse sem aceleração' cursor_20_regular 'Desliga a "precisão aprimorada do ponteiro": o mesmo movimento da mão sempre gira a mesma distância. Melhora a mira em jogos de tiro.' 'O mouse vai parecer diferente no Windows nos primeiros minutos.' -Ligado)
            (New-ItemExemplo stickykeys 'Sem Teclas de Aderência' keyboard_20_regular 'Apertar Shift 5 vezes (comum em jogos) não abre mais o aviso de Teclas de Aderência e minimiza o jogo. A acessibilidade continua disponível nas Configurações.' -Ligado))
            Extras = @(
            (New-ItemExemplo hags 'GPU acelerada por hardware' desktop_20_regular 'A própria placa de vídeo gerencia sua memória. Menos latência e às vezes alguns FPS a mais; necessário para o DLSS Frame Generation.' 'Em alguns jogos competitivos (como o Valorant) pode baixar o FPS. Ligue só se for usar o DLSS Frame Generation (RTX 4000 ou mais nova). Vale após reiniciar.')
            (New-ItemExemplo gamepriority 'Prioridade para jogos' top_speed_20_regular 'Ajusta o agendador multimídia do Windows para dar mais prioridade a jogos do que a tarefas de fundo.')
            (New-ItemExemplo deliveryp2p 'Não enviar atualizações' arrow_upload_20_regular 'Impede que o Windows use sua internet para enviar atualizações para outros computadores. Evita picos de ping no meio do jogo.' 'Em empresas que usam compartilhamento de atualizações na rede local, deixe desligado.')
            (New-ItemExemplo ultimate 'Desempenho Máximo' flash_20_regular 'Plano escondido do Windows que tira até as micro-economias de energia do processador. Um passo além do Alto Desempenho.' 'Só para PC de mesa. Consome mais energia mesmo parado; em notebook acaba com a bateria.')
            (New-ItemExemplo powerthrottle 'Sem freio em segundo plano' power_20_regular 'O Windows 10/11 "freia" programas que ele acha que estão em segundo plano. Às vezes freia o jogo, o Discord ou o OBS junto.' 'Em notebook, gasta mais bateria.')
            (New-ItemExemplo nvidiadrv 'Driver NVIDIA' developer_board_20_regular 'Muda as configurações globais do Painel de Controle NVIDIA só no que não tem efeito colateral: placa sempre em velocidade máxima durante o jogo, filtragem de textura em desempenho e o monitor na taxa mais alta. Não mexe em baixa latência nem no cache (use o NVIDIA Reflex dentro do jogo).' -Botao Aplicar)
            (New-ItemExemplo amddrv 'Driver AMD' developer_board_20_regular 'Deixa o cache de shaders do driver sempre ligado, o que reduz as travadinhas quando o jogo carrega efeitos novos. Depois, aperte Alt+R e ligue o HYPR-RX (Anti-Lag + Radeon Boost), o modo de desempenho oficial da AMD.' -Botao Aplicar))
        }
        windows = @{
            Acoes = @{ Alternar = $nada; Executar = $executar }
            Privacidade = @{ Principais = @(
            (New-ItemExemplo telemetry 'Menos coleta de dados' shield_20_regular 'Desliga o serviço de coleta de dados (DiagTrack) e tarefas agendadas que pesam no PC, como o Compatibility Appraiser.' -Ligado)
            (New-ItemExemplo adsid 'Sem anúncios personalizados' megaphone_20_regular 'Impede que apps usem um identificador para mostrar propaganda personalizada.' -Ligado)
            (New-ItemExemplo websearch 'Pesquisar só no PC' search_20_regular 'A pesquisa do Iniciar passa a procurar só no PC. Fica mais rápida e não manda o que é digitado para a internet.' -Ligado)
            (New-ItemExemplo widgets 'Sem notícias na barra' news_20_regular 'Remove o painel de notícias e clima da barra de tarefas, que fica carregando conteúdo da internet.'))
                Extras = @(
            (New-ItemExemplo activity 'Sem histórico de atividades' history_20_regular 'Para de registrar e enviar tudo o que é aberto no PC (linha do tempo).')
            (New-ItemExemplo copilot 'Sem Copilot' chat_20_regular 'Esconde o Copilot da barra de tarefas via política.')
            (New-ItemExemplo recall 'Sem Recall' image_20_regular 'Impede o Windows 11 de tirar "fotos" da tela o tempo todo para a busca com IA. Só existe em PCs Copilot+, nos outros não muda nada.')
            (New-ItemExemplo cortana 'Sem Cortana' mic_20_regular 'Desliga a assistente no Windows 10, que fica carregada na memória sem ninguém usar.')
            (New-ItemExemplo feedback 'Sem pedidos de opinião' comment_20_regular 'Para os pop-ups pedindo avaliação do Windows e o uso dos dados de diagnóstico para mostrar dicas e propaganda.')) }
            DiaADia = @{ Principais = @(
            (New-ItemExemplo fileext 'Mostrar o tipo dos arquivos' document_20_regular 'Mostra o ".pdf", ".exe" no nome. Ajuda a não cair em vírus do tipo "nota_fiscal.pdf.exe" que chega por e-mail.' -Ligado)
            (New-ItemExemplo numlock 'Num Lock ao iniciar' keyboard_20_regular 'O teclado numérico já vem ligado na tela de senha e depois do login. Acaba com o "minha senha não entra".' -Ligado)
            (New-ItemExemplo thispc 'Abrir em Este Computador' folder_20_regular 'Abre mostrando os discos e pastas em vez de "Acesso rápido" / "Início".'))
                Extras = @(
            (New-ItemExemplo classicmenu 'Menu de clique direito completo' cursor_20_regular 'Volta o menu do botão direito do Windows 10, sem precisar clicar em "Mostrar mais opções".' 'Só Windows 11. Vale depois de reiniciar ou sair e entrar.')
            (New-ItemExemplo taskbarleft 'Iniciar à esquerda' window_20_regular 'Alinha a barra de tarefas à esquerda, como no Windows 10. Usuários acostumados agradecem.' 'Só Windows 11.')
            (New-ItemExemplo endtask 'Finalizar tarefa na barra' dismiss_circle_20_regular 'Clique direito num programa travado na barra de tarefas > Finalizar tarefa, sem abrir o Gerenciador de Tarefas.' 'Só Windows 11 (23H2 ou mais novo).')) }
        }
        programas = @{
            Atualizacoes = 3; Inicializacao = $inicializacao
            Acoes = @{ AtualizarTodos = $nada; Desinstalar = $nada; Instalar = $nada; AlternarInicializacao = $nada }
            Instalados = @(
                @{ Nome = 'Chrome'; Marca = $PreviaMarcas.Chrome; Tamanho = '742 MB' }
                @{ Nome = 'Steam'; Marca = $PreviaMarcas.Steam; Tamanho = '1,2 GB' }
                @{ Nome = 'Discord'; Marca = $PreviaMarcas.Discord; Tamanho = '418 MB' }
                @{ Nome = 'VS Code'; Tamanho = '386 MB' }
                @{ Nome = 'Edge'; Tamanho = '690 MB' })
            Catalogo = @(
                @{ Nome = 'Google Chrome'; Marca = $PreviaMarcas.Chrome; Dica = 'O navegador mais usado.' }
                @{ Nome = 'Mozilla Firefox'; Dica = 'Leve e focado em privacidade.' }
                @{ Nome = 'LibreOffice'; Dica = 'Pacote Office gratuito: Writer, Calc e Impress.' }
                @{ Nome = '7-Zip'; Dica = 'Abre .zip, .rar e .7z. Gratuito.' }
                @{ Nome = 'VLC'; Dica = 'Toca qualquer vídeo ou música.' }
                @{ Nome = 'AnyDesk'; Dica = 'Suporte remoto rápido.' })
            EmUso = @(
                @{ Nome = 'Chrome'; Marca = $PreviaMarcas.Chrome; Memoria = '1,8 GB' }
                @{ Nome = 'Discord'; Marca = $PreviaMarcas.Discord; Memoria = '412 MB' }
                @{ Nome = 'Steam'; Marca = $PreviaMarcas.Steam; Memoria = '268 MB' })
        }
        historico = @{
            Acoes = @{ Desfazer = $nada; Relatorio = $nada; Restauracao = $nada }
            Dias = @(
                @{ Nome = 'Hoje'; Itens = @(
                    @{ Icone = 'broom_20_regular'; Texto = '4,2 GB liberados'; Hora = '13:32' }
                    @{ Icone = 'cursor_20_regular'; Texto = 'Mouse sem aceleração'; Hora = '13:25'; Desfaz = $true }
                    @{ Icone = 'games_20_regular'; Texto = 'Modo de Jogo'; Hora = '13:25'; Desfaz = $true }) }
                @{ Nome = 'Ontem'; Itens = @(
                    @{ Icone = 'globe_20_regular'; Texto = 'Internet reparada'; Hora = '19:04' }
                    @{ Icone = 'print_20_regular'; Texto = 'Impressora destravada'; Hora = '18:47' }) })
        }
        config = @{
            Tema = $App.TemaEscolhido; ModoLeve = $false; PontoRestauracao = $true; Chocolatey = $false; Versao = '2.0 (prévia)'
            Acoes = @{
                Tema = { param($t) Set-TemaDeExemplo $t }; ModoLeve = { param($l) $App.Leve = $l -or (Test-ModoLeve) }
                PontoRestauracao = $nada; Chocolatey = $nada; ProcurarAtualizacao = $nada; AbrirRegistros = $nada; CriarPonto = $nada
            }
        }
    }
}

function Register-TelasExemplo {
    $Telas.Clear()
    $Previa.Clear()
    $dados = New-DadosDeExemplo
    foreach ($k in $dados.Keys) { $Previa[$k] = $dados[$k] }
    Register-Tela -Id inicio -Nome 'Início' -Icone home -Construir { New-TelaInicio -Dados $Previa.inicio }
    Register-Tela -Id reparar -Nome 'Reparar' -Icone wrench -Construir { New-TelaReparar -Dados $Previa.reparar }
    Register-Tela -Id limpar -Nome 'Limpar' -Icone broom -Construir { New-TelaLimpar -Dados $Previa.limpar }
    Register-Tela -Id desempenho -Nome 'Desempenho' -Icone top_speed -Construir { New-TelaDesempenho -Dados $Previa.desempenho }
    Register-Tela -Id jogos -Nome 'Jogos' -Icone games -Construir { New-TelaJogos -Dados $Previa.jogos }
    Register-Tela -Id windows -Nome 'Windows' -Icone window -Construir { New-TelaWindows -Dados $Previa.windows }
    Register-Tela -Id programas -Nome 'Programas' -Icone apps -Construir { New-TelaProgramas -Dados $Previa.programas }
    Register-Tela -Id historico -Nome 'Histórico' -Icone history -Construir { New-TelaHistorico -Dados $Previa.historico }
    Register-Tela -Id config -Nome 'Configurações' -Icone settings -Construir { New-TelaConfig -Dados $Previa.config }
}
# e aplica o resultado. Precisa do motor (src\diagnostico) carregado e das telas.

$Ligacao = @{}

# Motor = texto que cada thread carrega; Biblioteca = a biblioteca de tarefas, só para o que precisa dela
function Initialize-Ligacao {
    param([Parameter(Mandatory)][string]$Motor, [string]$Biblioteca, $Admin, [string]$Log)
    if ($Ligacao.Relogio) { $Ligacao.Relogio.Stop() }
    foreach ($t in @($Ligacao.Trabalho) + @($Ligacao.Soltos)) { if ($t) { $t.Controle.Cancelar = $true } }
    if ($null -eq $Admin) {
        $Admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    $Ligacao.Clear()
    $Ligacao.Motor = $Motor; $Ligacao.Biblioteca = $Biblioteca; $Ligacao.Admin = [bool]$Admin; $Ligacao.Log = $Log
    $Ligacao.Fila = New-Object Collections.ArrayList
    $Ligacao.Soltos = New-Object Collections.ArrayList
    $Ligacao.Resultados = [ordered]@{}   # o que a tela mostra
    $Ligacao.Motores = [ordered]@{}      # o que o motor devolveu (vai para o relatório)
    $Ligacao.Feitas = New-Object Collections.ArrayList
    # das outras telas: o que já foi lido, as leituras em curso e o passo de quem demora
    $Ligacao.Lido = @{}; $Ligacao.Lendo = @{}; $Ligacao.Passo = @{}; $Ligacao.Legenda = @{}
    $Ligacao.Config = $Global:ArquivoConfig
    $Ligacao.MedidorFps = $fpsWorker
    $Ligacao.EsperaBitLocker = 8
    $Ligacao.Instalador = $appWorker
    $Ligacao.Aba = 0
    $Ligacao.Procurador = $updateWorker
    # só quando é o .exe há arquivo para trocar (não depende do cabeçalho da 1.x)
    $exe = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    $Ligacao.Exe = if ($exe -notmatch '\\(powershell|pwsh|powershell_ise)\.exe$') { $exe }
    $Ligacao.PastaLeitor = $Global:PastaLeitor
    $Ligacao.Medidas = [ordered]@{
        Processador = @{ Nome = 'Processador'; Icone = 'developer_board_20_regular'; Valor = $null; Legenda = 'Lendo…' }
        Video       = @{ Nome = 'Vídeo'; Icone = 'desktop_20_regular'; Valor = $null; Legenda = 'Lendo…' }
        Memoria     = @{ Nome = 'Memória'; Icone = 'ram_20_regular'; Valor = $null; Legenda = 'Lendo…' }
        Disco       = @{ Nome = 'Disco'; Icone = 'hard_drive_20_regular'; Valor = $null; Legenda = 'Lendo…' }
    }
    $Ligacao.Abrir = {
        param($o)
        switch ($o) {
            'reiniciar' { Start-Process -FilePath "$env:windir\System32\shutdown.exe" -ArgumentList '/r /t 5' -WindowStyle Hidden }
            'abrirseguranca' { Start-Process 'windowsdefender:' }
            'atualizacoes' { Start-Process 'ms-settings:windowsupdate' }
            default { Start-Process $o }
        }
    }
    $relogio = New-Object Windows.Threading.DispatcherTimer
    $relogio.Interval = [TimeSpan]::FromMilliseconds(60)
    $relogio.add_Tick({ Step-Trabalhos })
    $Ligacao.Relogio = $relogio
}

# ------------------------------------------------------------ trabalho fora da thread da janela

$TrabalhoEmThread = {
    param($Biblioteca, $Motor, $Corpo, $P, $Recados, $Controle)
    try {
        if ($Biblioteca) { . ([scriptblock]::Create($Biblioteca)) }
        . ([scriptblock]::Create($Motor))
        $saida = @(& ([scriptblock]::Create($Corpo)) $P $Recados $Controle)
        $Recados.Enqueue(@{ Fim = $saida[-1] })
    } catch { $Recados.Enqueue(@{ Erro = $_.Exception.Message }) }
}.ToString()

# Verificação e reparo completo não entram duas vezes; se precisarem esperar, a tela diz
function Test-VezDe([string]$Tipo) {
    if (@($Ligacao.Trabalho) + @($Ligacao.Fila) | Where-Object { $_.Tipo -eq $Tipo }) { return $false }
    if ($Ligacao.Trabalho) { Show-Aviso 'Já tem um reparo rodando' 'Começa quando o reparo atual terminar.' }
    $true
}

# -Solto corre ao lado (leituras); os demais esperam a vez, um de cada vez
function Start-Trabalho {
    param([Parameter(Mandatory)][string]$Tipo, [Parameter(Mandatory)][scriptblock]$Corpo, [hashtable]$P = @{},
          [switch]$ComBiblioteca, [switch]$Solto, [scriptblock]$AoRecado, [scriptblock]$AoFim, $Contexto,
          [int]$Limite, [scriptblock]$AoPasso)
    $t = @{
        Tipo = $Tipo; Corpo = $Corpo.ToString(); P = $P; ComBiblioteca = [bool]$ComBiblioteca; AoRecado = $AoRecado; AoFim = $AoFim; Contexto = $Contexto
        Controle = [hashtable]::Synchronized(@{ Cancelar = $false; Parar = $false })
        Recados = New-Object Collections.Concurrent.ConcurrentQueue[object]
        Lista = @(); Feitos = @{}; Rodando = @{}; Inicio = Get-Date; Limite = $Limite; AoPasso = $AoPasso
    }
    if ($Solto) { [void]$Ligacao.Soltos.Add($t); Open-Trabalho $t }
    elseif ($Ligacao.Trabalho) { [void]$Ligacao.Fila.Add($t) }
    else { $Ligacao.Trabalho = $t; Open-Trabalho $t }
    $Ligacao.Relogio.Start()
    $t
}

function Open-Trabalho($T) {
    $T.Inicio = Get-Date
    $T.Rs = [runspacefactory]::CreateRunspace(); $T.Rs.Open()
    $T.Ps = [powershell]::Create(); $T.Ps.Runspace = $T.Rs
    $biblioteca = if ($T.ComBiblioteca) { $Ligacao.Biblioteca } else { '' }
    [void]$T.Ps.AddScript($TrabalhoEmThread)
    foreach ($a in $biblioteca, $Ligacao.Motor, $T.Corpo, $T.P, $T.Recados, $T.Controle) { [void]$T.Ps.AddArgument($a) }
    $T.Handle = $T.Ps.BeginInvoke()
}

function Test-Ocupado { [bool]($Ligacao.Trabalho -or $Ligacao.Fila.Count) }

# falha nossa vai para o registro: no .exe sem console, um aviso do PowerShell viraria caixa de mensagem
function Write-Falha([string]$Texto) {
    Write-Debug $Texto
    if ($Ligacao.Log) { try { Add-Content -LiteralPath $Ligacao.Log -Value "[$(Get-Date -Format 'HH:mm:ss')] ERRO $Texto" -Encoding UTF8 } catch {} }
}

# chamado pelo relógio, na thread da janela
function Step-Trabalhos {
    foreach ($t in @($Ligacao.Trabalho) + @($Ligacao.Soltos)) {
        if (-not $t) { continue }
        # a ordem importa: quem terminou antes de esvaziar a fila não deixa recado para trás
        $terminou = $t.Handle.IsCompleted
        $recado = $null
        while ($t.Recados.TryDequeue([ref]$recado)) {
            if ($recado.ContainsKey('Fim')) { $t.Fim = $recado.Fim }
            elseif ($recado.ContainsKey('Erro')) { $t.Erro = $recado.Erro }
            else {
                try { if ($t.AoRecado) { & $t.AoRecado $t $recado } } catch { Write-Falha "recado de $($t.Tipo): $($_.Exception.Message)" }
            }
        }
        try { if ($t.AoPasso) { & $t.AoPasso $t } } catch { Write-Falha "passo de $($t.Tipo): $($_.Exception.Message)" }
        if (-not $terminou) {
            # leitura presa no Windows não dá para interromper: larga a thread e diz que não respondeu
            if ($t.Limite -and $Ligacao.Soltos.Contains($t) -and ((Get-Date) - $t.Inicio).TotalSeconds -gt $t.Limite) {
                $Ligacao.Soltos.Remove($t)
                [void]$t.Ps.BeginStop($null, $null)
                try { if ($t.AoFim) { & $t.AoFim $t $null 'o Windows não respondeu' } } catch { Write-Falha "fim de $($t.Tipo): $($_.Exception.Message)" }
            }
            continue
        }
        $fim = $t.Fim; $erro = $t.Erro
        if ($null -eq $fim -and -not $erro) { $erro = 'o trabalho terminou sem resposta' }
        $t.Ps.Dispose(); $t.Rs.CloseAsync()
        if ($Ligacao.Soltos.Contains($t)) { $Ligacao.Soltos.Remove($t) }
        else {
            $Ligacao.Trabalho = $null
            if ($Ligacao.Fila.Count) {
                $Ligacao.Trabalho = $Ligacao.Fila[0]; $Ligacao.Fila.RemoveAt(0)
                Open-Trabalho $Ligacao.Trabalho
            }
        }
        try { if ($t.AoFim) { & $t.AoFim $t $fim $erro } } catch { Write-Falha "fim de $($t.Tipo): $($_.Exception.Message)" }
        # quem esperava a vez e tem tela de andamento aparece agora
        if ($t.Tipo -ne 'leitura' -and $Ligacao.Trabalho.Tipo -in 'verificar', 'reparo') { Update-Tela }
    }
    if ($Ligacao.Trabalho -and $Ligacao.Trabalho.Tipo -eq 'verificar') { Update-LegendaDaEspera }
    if (-not $Ligacao.Trabalho -and -not $Ligacao.Soltos.Count) { $Ligacao.Relogio.Stop() }
}

# Atende a janela até a condição valer (fotos, medida e testes)
function Wait-Janela([scriptblock]$Ate, [int]$Segundos = 60) {
    $fim = (Get-Date).AddSeconds($Segundos)
    while (-not (& $Ate) -and (Get-Date) -lt $fim) {
        $quadro = New-Object Windows.Threading.DispatcherFrame
        Start-Depois 30 { param($q) $q.Continue = $false } $quadro
        [Windows.Threading.Dispatcher]::PushFrame($quadro)
    }
}

# Redesenha Início ou Reparar, se for o que está aberto
function Update-Tela {
    if ($App.Janela -and $App.Tela -in 'inicio', 'reparar') { Show-Tela $App.Tela }
}

# ------------------------------------------------------------ verificar

function ConvertTo-ResultadoDaTela($R, [string]$Nome) {
    if ($R.Id -eq 'wmi') { $Nome = 'Windows (WMI)' }
    if (-not $Nome) { $Nome = $R.Id }
    $c = $Global:Correcoes | Where-Object { $_.Id -eq $R.Correcao } | Select-Object -First 1
    $aviso = if ($c -and $c.Confirmar) { if ($c.Aviso) { $c.Aviso } else { "$($c.Nome)?" } }
    @{ Id = $R.Id; Nome = $Nome; Icone = $R.Id; Estado = $R.Estado; Texto = $R.Texto; Detalhe = $R.Detalhe
       Correcao = $R.Correcao; Motivo = $R.Motivo; Dados = $R.Dados; Confirmar = $aviso
       # este não se entende pelo título: a explicação aparece na própria linha
       Explicacao = $(if ($R.Id -eq 'wmi') { $R.Detalhe }) }
}

# Sem -Ids é a verificação completa. -Sintoma: se nada aparecer, diz que não achou a causa.
function Start-VerificacaoReal {
    param([string[]]$Ids, [switch]$Sintoma)
    $corpo = {
        param($P, $Recados, $Controle)
        $ids = @($P.Ids | Where-Object { $_ })
        if (-not $ids) { $ids = @($Global:Verificacoes | Where-Object { -not $_.SobDemanda } | ForEach-Object Id) }
        $nomes = @{}
        foreach ($v in $Global:Verificacoes) { $nomes[$v.Id] = $v.Nome }
        $Recados.Enqueue(@{ Lista = @($Global:Verificacoes | Where-Object { $ids -contains $_.Id } | ForEach-Object { @{ Id = $_.Id; Nome = $_.Nome } }) })
        $avisar = { param($id, $fase) $Recados.Enqueue(@{ Id = $id; Fase = $fase }) }
        $todos = @()
        # a medição de lentidão roda sozinha, para as outras verificações não pesarem nela
        if ($ids -contains 'lentidao') {
            $todos += @(Invoke-Verificacoes -Ids lentidao -LimiteGeral 150 -Controle $Controle -AoMudar $avisar)
            $ids = @($ids | Where-Object { $_ -ne 'lentidao' })
        }
        if ($ids) { $todos += @(Invoke-Verificacoes -Ids $ids -Controle $Controle -AoMudar $avisar) }
        # várias consultas sem resposta são um achado; vale o conjunto todo que a tela vai mostrar
        @{ Resultados = @(Add-AchadoWmi -Resultados (@($P.Anteriores | Where-Object { $_ }) + $todos)); Rodados = @($todos | ForEach-Object Id); Nomes = $nomes }
    }
    if (-not (Test-VezDe verificar)) { return }
    $Ligacao.Erro = $null
    # o que não vai ser conferido de novo continua valendo; o achado do WMI é refeito a cada vez
    $anteriores = @(if ($Ids) { $Ligacao.Motores.Values | Where-Object { $_.Id -ne 'wmi' -and $Ids -notcontains $_.Id } })
    $null = Start-Trabalho -Tipo verificar -Corpo $corpo -P @{ Ids = $Ids; Anteriores = $anteriores } -Contexto @{ Completa = -not $Ids; Sintoma = [bool]$Sintoma } -AoRecado {
        param($t, $m)
        if ($m.Lista) { $t.Lista = $m.Lista; return }
        if ($m.Fase -eq 'fim') { $t.Feitos[$m.Id] = $true; $t.Rodando.Remove($m.Id) } else { $t.Rodando[$m.Id] = $true }
    } -AoFim {
        param($t, $fim, $erro)
        if ($erro) { $Ligacao.Erro = $erro }
        else {
            # o que não foi conferido agora mantém o que a tela já sabia (o que foi corrigido, por exemplo)
            $antes = @{}
            foreach ($k in $Ligacao.Resultados.Keys) { if ($fim.Rodados -notcontains $k) { $antes[$k] = $Ligacao.Resultados[$k] } }
            $Ligacao.Resultados.Clear(); $Ligacao.Motores.Clear()
            foreach ($r in $fim.Resultados) {
                $Ligacao.Motores[$r.Id] = $r
                $tela = ConvertTo-ResultadoDaTela $r $fim.Nomes[$r.Id]
                foreach ($c in 'Feito', 'Recolhido') { if ($antes[$r.Id].$c) { $tela[$c] = $antes[$r.Id].$c } }
                $Ligacao.Resultados[$r.Id] = $tela
            }
            $achou = @($fim.Resultados | Where-Object { $_.Estado -in 'atencao', 'urgente' -and ($fim.Rodados -contains $_.Id -or $_.Id -eq 'wmi') })
            $Ligacao.SemCausa = $t.Contexto.Sintoma -and -not $achou
            # sintoma sem problema: mostra o que ele conferiu, sem os achados antigos confundindo
            $Ligacao.Foco = if ($Ligacao.SemCausa) { @($fim.Rodados) }
        }
        Update-Tela
    }
    Show-Tela 'reparar'
}

function Update-LegendaDaEspera {
    $t = $Ligacao.Trabalho
    if (-not $Ligacao.Espera -or -not $t) { return }
    $atual = @($t.Lista | Where-Object { $t.Rodando[$_.Id] }) | Select-Object -First 1
    $texto = if ($t.Controle.Cancelar) { 'Cancelando…' }
    elseif (-not $atual) { 'Preparando…' }
    elseif ($atual.Id -eq 'lentidao') { "Medindo o PC por cerca de 1 minuto. Use normalmente… $([int]((Get-Date) - $t.Inicio).TotalSeconds) s" }
    else { "Verificando $($atual.Nome)… ($($t.Feitos.Count + 1) de $($t.Lista.Count))" }
    $Ligacao.Espera.Text = $texto
}

function New-EsperaDaVerificacao {
    New-Cabecalho 'Reparar'
    $giro = New-Girador -Tamanho 92
    $giro.Margin = '0,90,0,0'; $giro.HorizontalAlignment = 'Center'
    $legenda = New-Texto 'Preparando…' -Cor 'Texto2'
    $legenda.Margin = '0,20,0,20'; $legenda.HorizontalAlignment = 'Center'; $legenda.TextWrapping = 'Wrap'
    [Windows.Automation.AutomationProperties]::SetLiveSetting($legenda, 'Polite')
    $cancelar = New-Botao 'Cancelar'
    $cancelar.HorizontalAlignment = 'Center'
    $cancelar.add_Click({ if ($Ligacao.Trabalho) { $Ligacao.Trabalho.Controle.Cancelar = $true }; $this.IsEnabled = $false; Update-LegendaDaEspera })
    $Ligacao.Espera = $legenda
    Update-LegendaDaEspera
    $giro; $legenda; $cancelar
}

# ------------------------------------------------------------ corrigir

function Start-CorrecaoReal($Resultado, $Contexto) {
    # espaço se libera na tela Limpar do próprio TurboPC
    if ($Resultado.Correcao -eq 'limpar' -and $Telas.Contains('limpar')) { Show-Tela 'limpar'; return }
    $c = $Global:Correcoes | Where-Object { $_.Id -eq $Resultado.Correcao } | Select-Object -First 1
    if (-not $c) { Complete-CorrecaoReal $Contexto @{ Resultado = 'naoresolveu'; Texto = "Não resolveu: correção desconhecida ($($Resultado.Correcao))" }; return }
    if ($c.Tipo -eq 'abrir') {
        try { & $Ligacao.Abrir $c.Id; $feito = @{ Resultado = 'aberto'; Texto = $c.Nome } }
        catch { $feito = @{ Resultado = 'naoresolveu'; Texto = "Não deu para abrir: $($_.Exception.Message)" } }
        Complete-CorrecaoReal $Contexto $feito
        return
    }
    if (-not $Ligacao.Admin) { Complete-CorrecaoReal $Contexto @{ Resultado = 'semadmin' }; return }
    $corpo = {
        param($P)
        if ($P.Log) { $Global:TLogFile = $P.Log }
        $r = Invoke-Correcao -Id $P.Id
        @{ Id = $r.Id; Resultado = $r.Resultado; Texto = $r.Texto; Proximo = $r.Proximo }
    }
    $null = Start-Trabalho -Tipo correcao -Corpo $corpo -P @{ Id = $c.Id; Log = $Ligacao.Log } -ComBiblioteca -Contexto $Contexto -AoFim {
        param($t, $fim, $erro)
        if ($erro) { $fim = @{ Id = $t.P.Id; Resultado = 'naoresolveu'; Texto = "Não resolveu: $erro" } }
        [void]$Ligacao.Feitas.Add([pscustomobject]$fim)
        Complete-CorrecaoReal $t.Contexto $fim
        if ($Ligacao.Inicializacao) { Start-LeituraInicial }   # o reparo entra em Recente
    }
}

# Se a tela foi redesenhada no meio, o bloco antigo não existe mais: redesenha a atual
function Complete-CorrecaoReal($Contexto, $Feito) {
    $mudou = $Contexto.Visita -ne $App.Visita
    Complete-Correcao $Contexto $Feito
    if ($mudou) { Update-Tela }
}

function Invoke-ProximoReal($Resultado) {
    $f = $Resultado.Feito
    if ($f.Resultado -eq 'reiniciar') { & $Ligacao.Abrir 'reiniciar' }
    elseif ($f.Proximo -eq 'Procurar atualizações') { & $Ligacao.Abrir 'atualizacoes' }
    else { Start-VerificacaoReal -Ids @($Resultado.Id) }
}

function Start-FerramentaReal($Item, $Botao) {
    if (-not $Ligacao.Admin) { Show-Aviso 'Precisa abrir o TurboPC como administrador' "Sem isso, '$($Item.Nome)' não roda."; return }
    Set-BotaoEstado $Botao girando
    $corpo = {
        param($P)
        if ($P.Log) { $Global:TLogFile = $P.Log }
        $r = @(Invoke-TTasks -Ids $P.Id -Label "Ferramenta: $($P.Nome)" -PassThru -Historico) | Where-Object { $_.Id -eq $P.Id } | Select-Object -Last 1
        @{ Ok = [bool]$r.Ok; Mensagem = $r.Mensagem }
    }
    $null = Start-Trabalho -Tipo ferramenta -Corpo $corpo -P @{ Id = $Item.Id; Nome = $Item.Nome; Log = $Ligacao.Log } -ComBiblioteca -Contexto @{ Botao = $Botao; Nome = $Item.Nome } -AoFim {
        param($t, $fim, $erro)
        Set-BotaoEstado $t.Contexto.Botao normal
        $texto = if ($erro) { "Não terminou: $erro" } elseif ($fim.Mensagem) { $fim.Mensagem } elseif ($fim.Ok) { 'Concluído' } else { 'Não terminou' }
        Show-Aviso $t.Contexto.Nome $texto
        if ($Ligacao.Inicializacao) { Start-LeituraInicial }
    }
}

# ------------------------------------------------------------ reparo completo

function Confirm-ReparoReal {
    if (-not $Ligacao.Admin) { Show-Aviso 'Precisa abrir o TurboPC como administrador' 'Sem isso o reparo completo não roda.'; return }
    # o aviso do BitLocker vem antes de começar; sem resposta em poucos segundos, segue sem ele
    if ($Ligacao.PerguntandoBitLocker) { return }
    $Ligacao.PerguntandoBitLocker = $true
    $null = Start-Trabalho -Tipo leitura -Solto -Limite $Ligacao.EsperaBitLocker -Corpo { @{ Estado = (Get-EstadoBitLocker).Estado; Aviso = $Global:AvisoBitLocker } } -AoFim {
        param($t, $fim, $erro)
        $Ligacao.PerguntandoBitLocker = $false
        if ($App.Confirmacao) { return }
        $texto = 'Pode levar mais de 1 hora. Deixe o PC na tomada. Dá para parar entre uma etapa e outra. ' +
            'Conserta arquivos do Windows danificados; não promete deixar o PC mais rápido.'
        if ($fim.Estado -eq 'ligado') { $texto += "`n`n$($fim.Aviso)" }
        Show-Confirmacao -Titulo 'Reparo completo?' -Acao 'Começar' -AoConfirmar { Start-ReparoReal } -Texto $texto
    }
}

function Start-ReparoReal {
    $corpo = {
        param($P, $Recados, $Controle)
        if ($P.Log) { $Global:TLogFile = $P.Log }
        $avisar = { param($id, $fase, $etapa) $Recados.Enqueue(@{ Id = $id; Fase = $fase; Etapa = $etapa }) }
        Invoke-ReparoCompleto -Controle $Controle -AoMudar $avisar
    }
    if (-not (Test-VezDe reparo)) { return }
    $Ligacao.Reparo = $null
    $null = Start-Trabalho -Tipo reparo -Corpo $corpo -P @{ Log = $Ligacao.Log } -ComBiblioteca -AoRecado {
        param($t, $m)
        if ($m.Fase -eq 'fim') { $t.Feitos[$m.Id] = $m.Etapa; $t.Rodando.Remove($m.Id) } else { $t.Rodando[$m.Id] = $true }
        if ($App.Tela -eq 'reparar') { Show-Tela 'reparar' }
    } -AoFim {
        param($t, $fim, $erro)
        if ($erro) { $Ligacao.Erro = "O reparo completo parou: $erro" } else { $Ligacao.Reparo = $fim }
        Update-Tela
        if ($Ligacao.Inicializacao) { Start-LeituraInicial }
    }
    Show-Tela 'reparar'
}

function New-AndamentoDoReparo($T) {
    $parar = New-Botao 'Parar depois desta etapa'
    if ($T.Controle.Parar) { $parar.IsEnabled = $false }
    $parar.add_Click({ if ($Ligacao.Trabalho) { $Ligacao.Trabalho.Controle.Parar = $true }; $this.IsEnabled = $false })
    New-Cabecalho 'Reparo completo' @($parar)
    New-Lista @(foreach ($id in $Global:EtapasReparo.Keys) {
        New-LinhaDeEtapa $Global:EtapasReparo[$id] $T.Feitos[$id] -Rodando:([bool]$T.Rodando[$id]) })
}

# ------------------------------------------------------------ relatório

function Save-RelatorioReal {
    $corpo = {
        param($P)
        $AppVersion = $P.Versao
        $html = New-RelatorioHtml -Resultados $P.Resultados -Correcoes $P.Correcoes -Reparo $P.Reparo -Pc (Get-PcRelatorio)
        $pasta = if ($P.Pasta) { $P.Pasta } else { Get-UserDesktop }
        [void][IO.Directory]::CreateDirectory($pasta)
        $arquivo = Join-Path $pasta ('Relatorio_TurboPC_{0}.html' -f (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'))
        [IO.File]::WriteAllText($arquivo, $html, (New-Object Text.UTF8Encoding $true))
        @{ Arquivo = $arquivo }
    }
    $p = @{ Resultados = @($Ligacao.Motores.Values); Correcoes = @($Ligacao.Feitas); Reparo = $Ligacao.Reparo
            Pasta = $(if ($Ligacao.PastaRelatorio) { $Ligacao.PastaRelatorio } else { $Ligacao.Mesa }); Versao = $AppVersion }
    # a pasta de quem está logado vem da leitura inicial; sem ela, a biblioteca precisa descobrir
    $null = Start-Trabalho -Tipo relatorio -Corpo $corpo -P $p -ComBiblioteca:(-not $p.Pasta) -AoFim {
        param($t, $fim, $erro)
        if ($erro) { Show-Aviso 'Não deu para salvar o relatório' $erro; return }
        try { & $Ligacao.Abrir $fim.Arquivo } catch { Show-Aviso 'Relatório salvo' $fim.Arquivo }
    }
}

# ------------------------------------------------------------ leituras do Início

function Start-LeituraInicial {
    $corpo = {
        $lido = @{ Dominio = [bool]$Global:IsDomain }
        try { $lido.Mesa = Get-UserDesktop } catch {}
        try { $lido.Inicializacao = @{ Itens = @(Get-ProgramasDeInicializacao) } }
        catch { $lido.Inicializacao = @{ Erro = $true } }
        try { $lido.Recentes = @{ Itens = @(Get-UndoRuns | Select-Object -First 3 | ForEach-Object { @{ Texto = $_.Label; Data = [datetime]$_.Date } }) } }
        catch { $lido.Recentes = @{ Erro = $true } }
        $lido
    }
    $null = Start-Trabalho -Tipo leitura -Corpo $corpo -ComBiblioteca -Solto -Limite 60 -AoFim {
        param($t, $fim, $erro)
        if ($fim.Mesa) { $Ligacao.Mesa = $fim.Mesa }
        if ($erro) { $fim = @{ Inicializacao = @{ Erro = $true }; Recentes = @{ Erro = $true } } }
        $Ligacao.Inicializacao = $fim.Inicializacao
        $Ligacao.Recentes = $fim.Recentes
        # em PC de empresa as correções levam um aviso a mais
        if ($fim.Dominio -and -not $Global:IsDomain) { $Global:IsDomain = $true; . $CorrecaoLibrary }
        if ($App.Tela -eq 'inicio') { Show-Tela 'inicio' }
    }
}

# Lê os medidores a cada 2 s até a janela fechar. Só contadores do Windows, por nome de classe (não traduzido).
$LeituraDosMedidores = {
    param($P, $Recados, $Controle)
    # toda consulta passa pelo limite do motor (Get-Wmi): WMI parado vira "Não medido", nunca espera sem fim
    $br = [Globalization.CultureInfo]::GetCultureInfo('pt-BR')
    $cpuNome = $null; $gpuNome = $null; $ciclo = 0
    while (-not $Controle.Cancelar) {
        # depois de uma consulta presa, só tenta de novo dali a um minuto
        if ($ciclo++ % 30 -eq 0) {
            $Global:WmiMudo = $false
            if (-not $cpuNome) {
                $p = @(Get-Wmi -Demorada -Consulta { Get-CimInstance Win32_Processor -ErrorAction Stop })[0]
                if ($p) { $cpuNome = ($p.Name -replace '\(R\)|\(TM\)|CPU|Processor| @.*$', '' -replace '\s+', ' ').Trim() }
            }
            if (-not $gpuNome) {
                $gpu = @(Get-Wmi -Demorada -Consulta { Get-CimInstance Win32_VideoController -ErrorAction Stop }) |
                    Where-Object { $_ -and $_.Name -notmatch 'Remote|Virtual|Parsec|Mirage|DisplayLink|Meta ' } |
                    Sort-Object { if ($_.Name -match 'NVIDIA|Radeon|Arc') { 0 } else { 1 } } | Select-Object -First 1
                if ($gpu) { $gpuNome = ($gpu.Name -replace '\(R\)|\(TM\)|NVIDIA |AMD |GeForce ', '').Trim() }
            }
        }
        $medido = { param($valor, $legenda) @{ Valor = $valor; Legenda = $(if ($null -eq $valor) { 'Não medido' } else { $legenda }) } }
        $m = @{}
        $c = @(Get-Wmi -Consulta { Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation -Filter "Name='_Total'" -ErrorAction Stop })[0]
        $v = if ($c) { [int][math]::Min(100, $c.PercentProcessorUtility) } else { $null }
        $m.Processador = & $medido $v $(if ($cpuNome) { $cpuNome } else { 'Processador' })
        # como o Gerenciador de Tarefas: soma por motor e mostra o mais ocupado
        $soma = @{}
        foreach ($e in @(Get-Wmi -Consulta { Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -ErrorAction Stop })) {
            if ($e) { $soma[($e.Name -replace '^pid_\d+_', '')] += [double]$e.UtilizationPercentage }
        }
        $v = if ($soma.Count) { [int][math]::Min(100, ($soma.Values | Measure-Object -Maximum).Maximum) } else { $null }
        $m.Video = & $medido $v $(if ($gpuNome) { $gpuNome } else { 'Placa de vídeo' })
        $os = @(Get-Wmi -Consulta { Get-CimInstance Win32_OperatingSystem -ErrorAction Stop })[0]
        $m.Memoria = if ($os) {
            $total = $os.TotalVisibleMemorySize / 1MB; $uso = $total - $os.FreePhysicalMemory / 1MB
            & $medido ([int](100 * $uso / $total)) ([string]::Format($br, '{0:N1} de {1:N0} GB', $uso, $total))
        } else { & $medido $null }
        $d = @(Get-Wmi -Consulta { param($c) Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$c'" -ErrorAction Stop } -Argumentos $env:SystemDrive)[0]
        $m.Disco = if ($d.Size) { & $medido ([int](100 * ($d.Size - $d.FreeSpace) / $d.Size)) ([string]::Format($br, '{0:N0} GB livres', $d.FreeSpace / 1GB)) } else { & $medido $null }
        $Recados.Enqueue(@{ Medidas = $m })
        foreach ($i in 1..10) { if ($Controle.Cancelar) { break }; Start-Sleep -Milliseconds 200 }
    }
    Close-SessaoWmi
    @{}
}

function Start-Medidas {
    $null = Start-Trabalho -Tipo medidas -Corpo $LeituraDosMedidores -Solto -AoRecado { param($t, $m) Set-Medidas $m.Medidas }
}

# Troca só a fila de medidores, sem redesenhar o Início
function Set-Medidas([hashtable]$Medidas) {
    foreach ($k in @($Medidas.Keys)) {
        foreach ($c in 'Valor', 'Legenda') { $Ligacao.Medidas[$k][$c] = $Medidas[$k][$c] }
    }
    if ($App.Tela -ne 'inicio') { return }
    $pagina = $UI.Conteudo.Content
    for ($i = 0; $i -lt $pagina.Children.Count; $i++) {
        if ($pagina.Children[$i] -isnot [Windows.Controls.Primitives.UniformGrid]) { continue }
        $nova = New-Colunas @(foreach ($m in $Ligacao.Medidas.Values) { New-Medidor $m -Parado })
        $pagina.Children.RemoveAt($i); $pagina.Children.Insert($i, $nova)
        break
    }
}

# ------------------------------------------------------------ o que as telas mostram

function Get-QuandoFoi([datetime]$Data) {
    if ($Data.Date -eq (Get-Date).Date) { 'Hoje' }
    elseif ($Data.Date -eq (Get-Date).Date.AddDays(-1)) { 'Ontem' }
    else { $Data.ToString('dd MMM', [Globalization.CultureInfo]::GetCultureInfo('pt-BR')) }
}

# quem negou o administrador só lê: nada muda no PC
function Test-PodeMudar {
    if ($Ligacao.Admin) { return $true }
    Show-Aviso 'Precisa abrir o TurboPC como administrador' 'Sem isso o TurboPC só mostra: nada é mudado.'
    $false
}

# A chave volta para onde estava e só muda depois que o Windows confirmar na releitura
function Start-InicializacaoReal($Item, [bool]$Ligar, $Chave) {
    $Item.Ligado = -not $Ligar
    $Chave.IsChecked = -not $Ligar
    if (-not (Test-PodeMudar)) { return }
    $Chave.IsEnabled = $false
    $corpo = { param($P) Set-Inicializacao -Item $P.Item -Ligar $P.Ligar }
    $null = Start-Trabalho -Tipo inicializacao -Corpo $corpo -P @{ Item = $Item; Ligar = $Ligar } -ComBiblioteca -Contexto @{ Item = $Item; Chave = $Chave; Visita = $App.Visita } -AoFim {
        param($t, $fim, $erro)
        $c = $t.Contexto
        if ($erro) { $fim = @{ Resultado = 'naocomprovado'; Ligado = [bool]$c.Item.Ligado; Texto = "Não deu para mudar: $erro" } }
        $c.Item.Ligado = $fim.Ligado
        $c.Chave.IsChecked = $fim.Ligado; $c.Chave.IsEnabled = $true
        # a mesma lista aparece em Programas: os dois guardam o mesmo estado
        foreach ($i in @($Ligacao.Inicializacao.Itens) + @($Ligacao.Lido.programas.Inicializacao)) {
            if ($i -and $i.Nome -eq $c.Item.Nome -and $i.Escopo -eq $c.Item.Escopo) { $i.Ligado = $fim.Ligado }
        }
        if ($c.Visita -ne $App.Visita) { Update-Tela }
        if ($fim.Resultado -ne 'mudou') { Show-Aviso $c.Item.Nome $fim.Texto }
    }
}

# o texto do que será instalado é o do motor; nada acontece sem o "Instalar"
function Confirm-LeitorReal {
    if (-not (Test-PodeMudar)) { return }
    Show-Confirmacao -Titulo 'Medir o processador?' -Texto $Global:TextoLeitor -Acao 'Instalar' -AoConfirmar {
        $null = Start-Trabalho -Tipo leitor -Corpo { Install-LeitorTemperatura -Confirmado } -AoFim {
            param($t, $fim, $erro)
            if ($erro) { $fim = @{ Ok = $false; Texto = "Não deu para instalar o leitor: $erro" } }
            if ($fim.Ok) { Start-VerificacaoReal -Ids temperatura }
            Show-Aviso 'Leitor de temperatura' $fim.Texto
        }
    }
}

function Get-AcoesReais {
    $acoes = @{
        Verificar = { Start-VerificacaoReal }
        Sintoma = { param($s) Start-VerificacaoReal -Ids $s.Verificacoes -Sintoma }
        Corrigir = { param($r, $c) Start-CorrecaoReal $r $c }
        TentarDeNovo = { param($r) Start-VerificacaoReal -Ids @($r.Id) }
        Proximo = { param($r) Invoke-ProximoReal $r }
        ReparoCompleto = { Confirm-ReparoReal }
        Executar = { param($item, $botao) Start-FerramentaReal $item $botao }
        SalvarRelatorio = { Save-RelatorioReal }
        AlternarInicializacao = { param($item, $ligar, $chave) Start-InicializacaoReal $item $ligar $chave }
        AtivarTemperatura = { Confirm-LeitorReal }
    }
    $acoes
}

function Get-DadosDoInicio {
    $ini = $Ligacao.Inicializacao; $rec = $Ligacao.Recentes
    $programas = @($ini.Itens | Where-Object { $_ } | Sort-Object { -not $_.Ligado }, { $_.Nome })
    $recentes = @($rec.Itens | Where-Object { $_ } | ForEach-Object {
        $icone = if ($_.Texto -match '^(Correção|Ferramenta|Reparo)') { 'wrench_20_regular' } else { 'history_20_regular' }
        @{ Icone = $icone; Texto = $_.Texto; Quando = Get-QuandoFoi $_.Data } })
    @{
        Medidores = @($Ligacao.Medidas.Values)
        Resultados = @($Ligacao.Resultados.Values)
        Inicializacao = $programas
        InicializacaoAviso = if (-not $ini) { 'Lendo…' } elseif ($ini.Erro) { 'Não deu para ler' } elseif (-not $programas) { 'Nada abre junto' } else { $null }
        Recentes = $recentes
        RecentesAviso = if (-not $rec) { 'Lendo…' } elseif ($rec.Erro) { 'Não deu para ler' } elseif (-not $recentes) { 'Nada feito ainda' } else { $null }
        Acoes = Get-AcoesReais
    }
}

function Get-DadosDoReparar {
    $todos = @($Ligacao.Resultados.Values)
    if ($Ligacao.Foco) { $todos = @($todos | Where-Object { $Ligacao.Foco -contains $_.Id }) }
    # a lentidão medida tem seção própria; a não verificada fica junto das outras
    $lentidao = $todos | Where-Object { $_.Id -eq 'lentidao' -and $_.Estado -ne 'naoverificado' } | Select-Object -First 1
    @{
        Sintomas = @(Get-Sintomas)
        Resultados = @($todos | Where-Object { -not ($lentidao -and $_.Id -eq 'lentidao') })
        Lentidao = $lentidao; Reparo = $Ligacao.Reparo; Erro = $Ligacao.Erro; SemCausa = [bool]$Ligacao.SemCausa
        Ferramentas = @(Get-FerramentasDeReparo)
        Acoes = Get-AcoesReais
    }
}

function New-VistaDoReparar {
    $t = $Ligacao.Trabalho
    $Ligacao.Espera = $null
    if ($t.Tipo -eq 'verificar') { New-EsperaDaVerificacao }
    elseif ($t.Tipo -eq 'reparo') { New-AndamentoDoReparo $t }
    else { New-TelaReparar -Dados (Get-DadosDoReparar) }
}

# Só o que está ligado de verdade entra no menu
function Register-TelasReais {
    $Telas.Clear()
    Register-Tela -Id inicio -Nome 'Início' -Icone home -Construir { New-TelaInicio -Dados (Get-DadosDoInicio) }
    Register-Tela -Id reparar -Nome 'Reparar' -Icone wrench -Construir { New-VistaDoReparar }
    Register-Tela -Id limpar -Nome 'Limpar' -Icone broom -Construir { New-VistaDoLimpar }
    Register-Tela -Id desempenho -Nome 'Desempenho' -Icone top_speed -Construir { New-VistaDoDesempenho }
    Register-Tela -Id jogos -Nome 'Jogos' -Icone games -Construir { New-VistaDosJogos }
    Register-Tela -Id windows -Nome 'Windows' -Icone window -Construir { New-VistaDoWindows }
    Register-Tela -Id programas -Nome 'Programas' -Icone apps -Construir { New-VistaDosProgramas }
    Register-Tela -Id historico -Nome 'Histórico' -Icone history -Construir { New-VistaDoHistorico }
    Register-Tela -Id config -Nome 'Configurações' -Icone settings -Construir { New-VistaDaConfig }
}

# Depois que a janela existe: começa as leituras quando ela aparecer e não deixa fechar no meio de um reparo
function Connect-Janela($Janela) {
    $Janela.add_ContentRendered({
        Start-LeituraInicial; Start-Medidas
        if ($Ligacao.Exe) {
            Remove-Item -Path (Join-Path (Split-Path $Ligacao.Exe) 'TurboPC*.exe.old') -Force -ErrorAction SilentlyContinue
            Start-ProcuraDeAtualizacao -AoAbrir
        }
    })
    $Janela.add_Closing({
        param($s, $e)
        if ($Ligacao.Trabalho.Tipo -in 'correcao', 'reparo', 'ferramenta', 'leitor', 'limpeza', 'chave', 'modo', 'programa', 'desfazer', 'ponto', 'atualizacao' -and -not $Ligacao.Fechar) {
            $e.Cancel = $true
            Show-Confirmacao -Titulo 'Fechar no meio?' -Texto 'Uma mudança está rodando. Interromper pode deixar o Windows pela metade.' -Acao 'Fechar mesmo assim' -AoConfirmar {
                $Ligacao.Fechar = $true; $App.Janela.Close()
            }
        }
    })
    $Janela.add_Closed({
        $Ligacao.Relogio.Stop()
        foreach ($t in @($Ligacao.Trabalho) + @($Ligacao.Soltos)) { if ($t) { $t.Controle.Cancelar = $true } }
    })
}
# Precisa de ligacao.ps1.

# Leitura de uma tela: corre ao lado, guarda o que veio e redesenha quem a mostra
function Start-LeituraDeTela {
    param([Parameter(Mandatory)][string]$Chave, [Parameter(Mandatory)][scriptblock]$Corpo, [string[]]$Mostram = $Chave,
          [hashtable]$P = @{}, [switch]$ComBiblioteca, [int]$Limite = 90, [scriptblock]$AoRecado)
    if ($Ligacao.Lendo[$Chave]) { return }
    $Ligacao.Lendo[$Chave] = Start-Trabalho -Tipo leitura -Corpo $Corpo -P $P -ComBiblioteca:$ComBiblioteca -Solto -Limite $Limite -AoRecado $AoRecado -Contexto @{ Chave = $Chave; Mostram = $Mostram } -AoFim {
        param($t, $fim, $erro)
        $c = $t.Contexto
        $Ligacao.Lendo.Remove($c.Chave)
        $Ligacao.Lido[$c.Chave] = if ($erro) { @{ Erro = $erro } } else { $fim }
        Update-TelaAtual $c.Mostram
    }
}

function Update-TelaAtual([string[]]$Mostram) {
    if ($App.Janela -and $Mostram -contains $App.Tela) { Show-Tela $App.Tela }
}

# Joga fora o que foi lido: a próxima visita lê de novo
function Reset-Leitura([string[]]$Chaves) {
    foreach ($c in $Chaves) { $Ligacao.Lido.Remove($c) }
}

# Enquanto lê (ou se não deu), no lugar da tela
function New-TelaSemDados([string]$Titulo, [string]$Chave, $Erro) {
    New-Cabecalho $Titulo
    if (-not $Erro) { New-Lista @(New-Linha -Icone (New-Girador -Tamanho 20) -Texto 'Lendo…'); return }
    $de = New-Botao 'Tentar de novo'
    $de.Tag = $Chave
    $de.add_Click({ Reset-Leitura $this.Tag; Show-Tela $App.Tela })
    New-Lista @(New-Linha -Icone 'error_circle_20_filled' -CorIcone 'Erro' -Texto 'Não deu para ler' -Detalhe $Erro -Direita $de)
}

# Mudança no PC: espera a vez, uma de cada vez
function Start-Mudanca {
    param([string]$Tipo, [scriptblock]$Corpo, [hashtable]$P = @{}, $Contexto, [scriptblock]$AoFim, [scriptblock]$AoRecado, [scriptblock]$AoPasso)
    if ($P.Keys -notcontains 'Log') { $P.Log = $Ligacao.Log }
    $texto = "param(`$P, `$Recados, `$Controle) if (`$P.Log) { `$Global:TLogFile = `$P.Log }`r`n& {$Corpo} `$P `$Recados `$Controle"
    $null = Start-Trabalho -Tipo $Tipo -Corpo ([scriptblock]::Create($texto)) -P $P -ComBiblioteca -Contexto $Contexto -AoFim $AoFim -AoRecado $AoRecado -AoPasso $AoPasso
}

# ------------------------------------------------------------ Limpar

function Start-LeituraDaLimpeza {
    Start-LeituraDeTela -Chave limpar -ComBiblioteca -Limite 900 -AoRecado {
        param($t, $m)
        $Ligacao.Passo.limpar = "Medindo $($m.Nome)… $($m.Pct)%"
        if ($Ligacao.Legenda.limpar) { $Ligacao.Legenda.limpar.Text = $Ligacao.Passo.limpar }
    } -Corpo {
        param($P, $Recados, $Controle)
        @{ Itens = @(Get-ItensLimpeza -Controle $Controle -Progresso { param($pct, $nome) if ($nome) { $Recados.Enqueue(@{ Pct = $pct; Nome = $nome }) } }) }
    }
}

function New-Andamento([string]$Titulo, [string]$Chave, [string]$Texto, [switch]$Cancelavel) {
    New-Cabecalho $Titulo
    $giro = New-Girador -Tamanho 92
    $giro.Margin = '0,90,0,0'; $giro.HorizontalAlignment = 'Center'
    $legenda = New-Texto $(if ($Ligacao.Passo[$Chave]) { $Ligacao.Passo[$Chave] } else { $Texto }) -Cor 'Texto2'
    $legenda.Margin = '0,20,0,20'; $legenda.HorizontalAlignment = 'Center'; $legenda.TextWrapping = 'Wrap'
    [Windows.Automation.AutomationProperties]::SetLiveSetting($legenda, 'Polite')
    $Ligacao.Legenda[$Chave] = $legenda
    $giro; $legenda
    if ($Cancelavel) {
        $cancelar = New-Botao 'Cancelar'
        $cancelar.HorizontalAlignment = 'Center'
        $cancelar.Tag = $Chave
        $cancelar.add_Click({ if ($Ligacao.Lendo[$this.Tag]) { $Ligacao.Lendo[$this.Tag].Controle.Cancelar = $true }; $this.IsEnabled = $false })
        $cancelar
    }
}

function New-VistaDoLimpar {
    if ($Ligacao.Limpando) { New-Andamento 'Limpar' limpar 'Limpando…'; return }
    if ($Ligacao.Limpou) {
        New-Cabecalho 'Limpar'
        New-ResultadoDaLimpeza $Ligacao.Limpou
        return
    }
    $d = $Ligacao.Lido.limpar
    if (-not $d) { Start-LeituraDaLimpeza; New-Andamento 'Limpar' limpar 'Medindo o que dá para limpar…' -Cancelavel; return }
    if ($d.Erro) { New-TelaSemDados 'Limpar' limpar $d.Erro; return }
    New-TelaLimpar -Dados @{ Itens = $d.Itens; Acoes = @{ Limpar = { param($itens) Start-LimpezaReal $itens }; Remedir = { Restart-Limpeza } } }
}

function Restart-Limpeza { $Ligacao.Limpou = $null; $Ligacao.Passo.Remove('limpar'); Reset-Leitura limpar; Show-Tela limpar }

function Start-LimpezaReal($Itens) {
    if (-not (Test-PodeMudar)) { return }
    # o que o TurboPC não sabe medir não entra na conta: então o total é "pelo menos"
    $pelomenos = [bool]@($Itens | Where-Object { $_.Parcial -or (-not $_.Medido -and $_.Motivo -ne 'não libera espaço em disco') }).Count
    $Ligacao.Limpando = $true
    $Ligacao.Passo.limpar = 'Limpando…'
    Start-Mudanca -Tipo limpeza -P @{ Ids = @($Itens | ForEach-Object { $_.Id }) } -Contexto @{ PeloMenos = $pelomenos } -AoRecado {
        param($t, $m)
        $Ligacao.Passo.limpar = "Limpando $($m.Nome)… $($m.Pct)%"
        if ($Ligacao.Legenda.limpar) { $Ligacao.Legenda.limpar.Text = $Ligacao.Passo.limpar }
    } -Corpo {
        param($P, $Recados, $Controle)
        $r = @(Invoke-TTasks -Ids $P.Ids -Label 'Limpeza' -PassThru -Historico -OnProgress { param($pct, $nome) $Recados.Enqueue(@{ Pct = $pct; Nome = $nome }) })
        @{ Liberado = [long]$Global:TotalFreed; Falhas = @($r | Where-Object { -not $_.Ok }).Count }
    } -AoFim {
        param($t, $fim, $erro)
        $Ligacao.Limpando = $false
        $Ligacao.Passo.Remove('limpar')
        Reset-Leitura limpar, chaves, historico
        if ($erro) { Show-Aviso 'A limpeza não terminou' $erro }
        else { $Ligacao.Limpou = @{ Liberado = $fim.Liberado; Falhas = $fim.Falhas; PeloMenos = $t.Contexto.PeloMenos } }
        Update-TelaAtual limpar
        if ($Ligacao.Inicializacao) { Start-LeituraInicial }
    }
    Show-Tela limpar
}

# ------------------------------------------------------------ Desempenho, Jogos e Windows

$TelasDeAjustes = 'desempenho', 'jogos', 'windows'

# A divisão das linhas, os nomes e os textos são os das telas de exemplo (um teste compara com a biblioteca)
function Get-LayoutDosAjustes {
    if (-not $Ligacao.Layout) { $Ligacao.Layout = New-DadosDeExemplo }
    $Ligacao.Layout
}
function Get-ItensDoLayout {
    $l = Get-LayoutDosAjustes
    @($l.desempenho.Principais) + @($l.desempenho.Extras) + @($l.jogos.Principais) + @($l.jogos.Extras) +
    @($l.windows.Privacidade.Principais) + @($l.windows.Privacidade.Extras) + @($l.windows.DiaADia.Principais) + @($l.windows.DiaADia.Extras)
}

function Start-LeituraDosAjustes {
    Start-LeituraDeTela -Chave chaves -Mostram $TelasDeAjustes -ComBiblioteca -Limite 120 -P @{ Ids = @(Get-ItensDoLayout | ForEach-Object { $_.Id }) } -Corpo {
        param($P)
        $modos = @{}
        foreach ($m in @($Global:Modes.Keys)) { $modos[$m] = @(Get-ProfileIds $m) }
        $tarefas = @{}
        foreach ($t in $TTasks) { $tarefas[$t.Id] = @{ Nome = $t.Name; Aviso = $t.Warn } }
        @{ Estados = @(Get-EstadoTarefa -Ids $P.Ids); Modos = $modos; Tarefas = $tarefas }
    }
}

function Set-EstadoNoItem($Item, $Estado) {
    $Item.Estado = $Estado.Estado; $Item.Bloqueado = [bool]$Estado.Bloqueado; $Item.Motivo = $Estado.Motivo
    $Item.Ligado = $Estado.Estado -eq 'ligado'
}

# Os dados das três telas, montados uma vez por leitura
function Get-ListasDosAjustes($Lido) {
    if ($Lido.Listas) { return $Lido.Listas }
    $estados = @{}
    foreach ($e in $Lido.Estados) { $estados[$e.Id] = $e }
    $listas = New-DadosDeExemplo
    $Ligacao.Layout = $listas
    foreach ($i in Get-ItensDoLayout) {
        $e = $estados[$i.Id]
        if (-not $e) { $e = @{ Estado = 'desconhecido'; Motivo = 'Não deu para ler este ajuste' } }
        # ação com botão não é chave: só interessa saber se existe neste PC
        if ($i.Botao) { if ($e.Estado -eq 'naoaplica' -and $e.Motivo -like 'Nenhuma placa*') { Set-EstadoNoItem $i $e } }
        else { Set-EstadoNoItem $i $e }
    }
    $Lido.Listas = $listas
    $listas
}

# Revisão do modo em palavras simples, sem o que já está ligado
function Get-ResumoDoModo([string]$Modo, $Lido) {
    $ligados = @($Lido.Estados | Where-Object { $_.Estado -eq 'ligado' } | ForEach-Object { $_.Id })
    $ids = @($Lido.Modos[$Modo] | Where-Object { $_ -and $ligados -notcontains $_ })
    $nomes = @($ids | ForEach-Object { $Lido.Tarefas[$_].Nome })
    $partes = @(if ($nomes) { "Vai aplicar $($nomes.Count): $($nomes -join ', ')." } else { 'Este modo já está aplicado.' })
    $partes += @($ids | Where-Object { $Lido.Tarefas[$_].Aviso } | ForEach-Object { "$($Lido.Tarefas[$_].Nome): $($Lido.Tarefas[$_].Aviso)" })
    $partes += 'Os arquivos apagados na limpeza não voltam; os ajustes dá para desfazer no Histórico.'
    if ((Get-Preferencias -Caminho $Ligacao.Config).PontoRestauracao) { $partes += 'Antes, o Windows cria um ponto de restauração.' }
    $partes -join "`n`n"
}

function Get-AcoesDosAjustes {
    @{
        Alternar = { param($item, $ligar, $controle) Start-ChaveReal $item $ligar $controle }
        Executar = { param($item, $botao) Start-AcaoReal $item $botao }
        AplicarModo = { param($modo) Start-ModoReal $modo.Id $modo.Nome }
        Otimizar = { Start-ModoReal 'Jogos' 'Jogos' }
    }
}

# Tela que depende dos ajustes: andamento de um modo, leitura, erro ou a tela
function New-VistaDosAjustes([string]$Tela, [string]$Titulo, [scriptblock]$Montar) {
    if ($Ligacao.Aplicando -eq $Tela) { New-Andamento $Titulo modo 'Aplicando…'; return }
    $d = $Ligacao.Lido.chaves
    if (-not $d) { Start-LeituraDosAjustes; New-TelaSemDados $Titulo chaves; return }
    if ($d.Erro) { New-TelaSemDados $Titulo chaves $d.Erro; return }
    & $Montar (Get-ListasDosAjustes $d) $d
}

function New-VistaDoDesempenho {
    New-VistaDosAjustes desempenho 'Desempenho' {
        param($listas, $lido)
        foreach ($m in $listas.desempenho.Modos) { $m.Resumo = Get-ResumoDoModo $m.Id $lido }
        $listas.desempenho.Acoes = Get-AcoesDosAjustes
        New-TelaDesempenho -Dados $listas.desempenho
    }
}

function New-VistaDoWindows {
    New-VistaDosAjustes windows 'Windows' {
        param($listas)
        $listas.windows.Acoes = Get-AcoesDosAjustes
        New-TelaWindows -Dados $listas.windows
    }
}

# Troca só a linha, para a tela não voltar ao topo nem recolher o que está aberto
function Update-LinhaDeTarefa($Linha, $Item, $Dados) {
    $pai = $Linha.Parent
    if (-not $pai) { return }
    $nova = New-LinhaTarefa $Item $Dados
    $nova.BorderThickness = $Linha.BorderThickness
    $i = $pai.Children.IndexOf($Linha)
    $pai.Children.RemoveAt($i); $pai.Children.Insert($i, $nova)
}

# A chave volta para onde estava e só muda depois que Set-Chave relê o Windows
function Start-ChaveReal($Item, [bool]$Ligar, $Controle) {
    $contexto = @{ Item = $Item; Controle = $Controle; Linha = $Controle.Tag.Linha; Dados = $Controle.Tag.Dados; Visita = $App.Visita }
    if ($Controle -is [Windows.Controls.Primitives.ToggleButton]) {
        $Item.Ligado = $Item.Estado -eq 'ligado'
        $Controle.IsChecked = $Item.Ligado
    }
    if (-not (Test-PodeMudar)) { return }
    $Controle.IsEnabled = $false
    Start-Mudanca -Tipo chave -P @{ Id = $Item.Id; Ligar = $Ligar } -Contexto $contexto -Corpo {
        param($P)
        $r = Set-Chave -Id $P.Id -Ligar $P.Ligar
        @{ Feito = $r; Estado = @(Get-EstadoTarefa -Ids $P.Id)[0] }
    } -AoFim {
        param($t, $fim, $erro)
        $c = $t.Contexto
        $estado = if ($erro) { @{ Estado = 'desconhecido'; Motivo = 'Não deu para conferir se mudou' } } else { $fim.Estado }
        Set-EstadoNoItem $c.Item $estado
        foreach ($e in $Ligacao.Lido.chaves.Estados) { if ($e.Id -eq $c.Item.Id) { $e.Estado = $estado.Estado; $e.Bloqueado = $estado.Bloqueado; $e.Motivo = $estado.Motivo } }
        Reset-Leitura historico
        if ($c.Visita -eq $App.Visita) { Update-LinhaDeTarefa $c.Linha $c.Item $c.Dados } else { Update-TelaAtual $TelasDeAjustes }
        if ($erro) { Show-Aviso $c.Item.Nome "Não deu para mudar: $erro" }
        elseif ($fim.Feito.Resultado -notin 'mudou', 'jaestava') { Show-Aviso $c.Item.Nome $fim.Feito.Texto }
    }
}

# Ação com botão (remover apps, ajustar o driver)
function Start-AcaoReal($Item, $Botao) {
    if (-not (Test-PodeMudar)) { return }
    Set-BotaoEstado $Botao girando
    $ponto = (Get-Preferencias -Caminho $Ligacao.Config).PontoRestauracao
    Start-Mudanca -Tipo chave -P @{ Id = $Item.Id; Nome = $Item.Nome; Ponto = $ponto } -Contexto @{ Botao = $Botao; Nome = $Item.Nome } -Corpo {
        param($P)
        $r = @(Invoke-TTasks -Ids $P.Id -Label $P.Nome -RestorePoint:$P.Ponto -PassThru -Historico) | Where-Object { $_.Id -eq $P.Id } | Select-Object -Last 1
        @{ Ok = [bool]$r.Ok; Mensagem = $r.Mensagem }
    } -AoFim {
        param($t, $fim, $erro)
        Set-BotaoEstado $t.Contexto.Botao normal
        Reset-Leitura historico
        $texto = if ($erro) { "Não terminou: $erro" } elseif ($fim.Mensagem) { $fim.Mensagem } elseif ($fim.Ok) { 'Concluído' } else { 'Não terminou' }
        Show-Aviso $t.Contexto.Nome $texto
    }
}

# Só chega aqui depois da revisão confirmada
function Start-ModoReal([string]$Modo, [string]$Nome) {
    if (-not (Test-PodeMudar)) { return }
    $tela = $App.Tela
    $ids = @($Ligacao.Lido.chaves.Modos[$Modo])
    $ponto = (Get-Preferencias -Caminho $Ligacao.Config).PontoRestauracao
    $Ligacao.Aplicando = $tela
    $Ligacao.Passo.modo = 'Aplicando…'
    Start-Mudanca -Tipo modo -P @{ Ids = $ids; Nome = $Nome; Ponto = $ponto } -Contexto @{ Nome = $Nome } -AoRecado {
        param($t, $m)
        $Ligacao.Passo.modo = "$($m.Nome)… $($m.Pct)%"
        if ($Ligacao.Legenda.modo) { $Ligacao.Legenda.modo.Text = $Ligacao.Passo.modo }
    } -Corpo {
        param($P, $Recados)
        $r = @(Invoke-TTasks -Ids $P.Ids -Label "Modo $($P.Nome)" -RestorePoint:$P.Ponto -PassThru -Historico -OnProgress { param($pct, $passo) $Recados.Enqueue(@{ Pct = $pct; Nome = $passo }) })
        @{ Total = $r.Count; Falhas = @($r | Where-Object { -not $_.Ok }).Count }
    } -AoFim {
        param($t, $fim, $erro)
        $Ligacao.Aplicando = $null
        $Ligacao.Passo.Remove('modo')
        Reset-Leitura chaves, historico, limpar
        Update-TelaAtual $TelasDeAjustes
        $texto = if ($erro) { "Não terminou: $erro" } elseif ($fim.Falhas) { "$($fim.Falhas) de $($fim.Total) não deram certo: veja os registros." } else { 'Aplicado. Reinicie o PC para valer tudo.' }
        Show-Aviso "Modo $($t.Contexto.Nome)" $texto
        if ($Ligacao.Inicializacao) { Start-LeituraInicial }
    }
    Show-Tela $tela
}

# ------------------------------------------------------------ Jogos: equipamento e teste de FPS

function Start-LeituraDosJogos {
    Start-LeituraDeTela -Chave jogos -Corpo { Get-DadosDeJogos }
}

# A taxa do monitor não é trocada daqui: abre a tela do Windows
function Get-EquipamentoDaTela($Lido) {
    foreach ($e in $Lido.Equipamento) {
        $i = @{ Id = $e.Id; Icone = $e.Icone; Texto = $e.Texto; Botao = $e.Botao }
        if ($i.Id -eq 'hz' -and $i.Botao) { $i.Texto = "$($i.Texto) (vai até $($Lido.Monitor.HzMax) Hz)"; $i.Botao = 'Abrir configuração' }
        $i
    }
    if ($Lido.Motivo) { @{ Id = 'semplaca'; Icone = 'info_20_regular'; Texto = "Placa de vídeo não verificada: $($Lido.Motivo)"; Botao = $null } }
}

function New-VistaDosJogos {
    if ($Ligacao.Medindo) { New-Andamento 'Jogos' fps 'Preparando a medição…'; return }
    $j = $Ligacao.Lido.jogos
    if (-not $j) { Start-LeituraDosJogos }
    New-VistaDosAjustes jogos 'Jogos' {
        param($listas, $lido)
        $j = $Ligacao.Lido.jogos
        $equipamento = if (-not $j) { @{ Id = 'lendo'; Icone = 'developer_board_20_regular'; Texto = 'Lendo a placa de vídeo…'; Botao = $null } }
            elseif ($j.Erro) { @{ Id = 'erro'; Icone = 'developer_board_20_regular'; Texto = "Placa de vídeo não verificada: $($j.Erro)"; Botao = $null } }
            else { Get-EquipamentoDaTela $j }
        $acoes = Get-AcoesDosAjustes
        $acoes.Equipamento = { param($item) Invoke-Equipamento $item }
        $dados = @{ Equipamento = @($equipamento); Principais = $listas.jogos.Principais; Extras = $listas.jogos.Extras; Acoes = $acoes
                    Resumo = Get-ResumoDoModo 'Jogos' $lido }
        New-TelaJogos -Dados $dados
    }
}

function Invoke-Equipamento($Item) {
    switch ($Item.Id) {
        'driver' { & $Ligacao.Abrir $Ligacao.Lido.jogos.Placa.Link }
        'hz' { & $Ligacao.Abrir 'ms-settings:display' }
        'fps' { Confirm-FpsReal }
    }
}

function Confirm-FpsReal {
    if (-not (Test-PodeMudar)) { return }
    Show-Confirmacao -Titulo 'Medir o FPS?' -Acao 'Medir' -AoConfirmar { Start-FpsReal } -Texto (
        "Abra o jogo, num lugar que dê para repetir depois, e clique em Medir. Volte para o jogo: em 10 segundos começa a medição, de 30 segundos, com um aviso sonoro no começo e no fim.`n`n" +
        'Na primeira vez o TurboPC baixa o medidor da Intel (PresentMon), que não mexe no jogo.')
}

# O medidor é o mesmo da 1.x; o que ele informa chega pela tabela de controle do trabalho
function Start-FpsReal {
    $p = @{ Medidor = $Ligacao.MedidorFps.ToString(); Parser = (Get-Item function:Get-FpsFromCsv).ScriptBlock.Ast.Extent.Text
            Saida = Join-Path $env:TEMP "turbopc-fps-$PID.csv" }
    $Ligacao.Medindo = $true
    $Ligacao.Passo.fps = 'Preparando a medição…'
    Start-Mudanca -Tipo fps -P $p -AoPasso {
        param($t)
        if ($t.Controle.FpsStatus) { $Ligacao.Passo.fps = $t.Controle.FpsStatus; if ($Ligacao.Legenda.fps) { $Ligacao.Legenda.fps.Text = $t.Controle.FpsStatus } }
    } -Corpo {
        param($P, $Recados, $Controle)
        $null = & ([scriptblock]::Create($P.Medidor)) $Controle 10 30 $P.Saida (Find-Winget) $P.Parser
        Remove-Item -LiteralPath $P.Saida -Force -ErrorAction SilentlyContinue
        @{ Resultado = $Controle.FpsResult; Erro = $Controle.FpsError }
    } -AoFim {
        param($t, $fim, $erro)
        $Ligacao.Medindo = $false
        $Ligacao.Passo.Remove('fps')
        if (-not $erro) { $erro = $fim.Erro }
        Update-TelaAtual jogos
        if ($erro -or -not $fim.Resultado) { Show-Aviso 'Não deu para medir o FPS' "$erro"; return }
        $r = $fim.Resultado
        $antes = @(Add-FpsHistory $r | Where-Object { $_.Game -eq $r.Game }) | Select-Object -Last 1
        $texto = "$([int]$r.Avg) FPS em média, $([int]$r.Low1) no 1% mais baixo."
        if ($antes) { $texto += " Na medição anterior: $([int]$antes.Avg) FPS. Até 3% de diferença é variação normal." }
        Show-Aviso $r.Game $texto
    }
    Show-Tela jogos
}

# ------------------------------------------------------------ Programas

function Start-LeituraDosProgramas {
    Start-LeituraDeTela -Chave programas -ComBiblioteca -Limite 120 -Corpo {
        $entradas = @(Get-EntradasDesinstalacao)
        @{
            Instalados = @(Get-ProgramasInstalados -Entradas $entradas)
            Catalogo = @(Get-CatalogoDeProgramas -Instalados @($entradas | ForEach-Object { $_.DisplayName }))
            Inicializacao = @(Get-ProgramasDeInicializacao)
            EmUso = @(Get-ProgramasEmUso)
        }
    }
}

function New-VistaDosProgramas {
    if ($Ligacao.Instalando) { New-Andamento 'Programas' programa 'Preparando…'; return }
    $d = $Ligacao.Lido.programas
    if (-not $d) { Start-LeituraDosProgramas; New-TelaSemDados 'Programas' programas; return }
    if ($d.Erro) { New-TelaSemDados 'Programas' programas $d.Erro; return }
    $pecas = @(New-TelaProgramas -Dados @{
        Atualizacoes = $true; Instalados = $d.Instalados; Catalogo = $d.Catalogo; Inicializacao = $d.Inicializacao; EmUso = $d.EmUso
        Acoes = @{
            AtualizarTodos = { Confirm-Atualizar }
            Instalar = { param($lista) Confirm-Instalar $lista }
            Desinstalar = { param($item) Start-DesinstalacaoReal $item }
            Encerrar = { param($item) Start-EncerramentoReal $item }
            AlternarInicializacao = { param($item, $ligar, $chave) Start-InicializacaoReal $item $ligar $chave }
        }
    })
    # redesenhar depois de uma ação não joga a pessoa de volta para a primeira aba
    foreach ($e in $pecas) {
        if ($e -is [Windows.Controls.TabControl]) {
            $e.SelectedIndex = [int]$Ligacao.Aba
            $e.add_SelectionChanged({ if ($_.OriginalSource -eq $this) { $Ligacao.Aba = $this.SelectedIndex } })
        }
        $e
    }
}

function Confirm-Atualizar {
    if (-not (Test-PodeMudar)) { return }
    Show-Confirmacao -Titulo 'Atualizar todos os programas?' -Texto 'Feche os programas abertos antes. Pode demorar bastante e usa a internet.' -Acao 'Atualizar' -AoConfirmar {
        Start-ProgramasReal upgrade @()
    }
}

function Confirm-Instalar($Lista) {
    if (-not (Test-PodeMudar)) { return }
    $itens = @($Lista | ForEach-Object { @{ Name = $_.Nome; Winget = $_.Winget; Choco = $_.Choco; Source = $_.Source } })
    if (-not $itens) { return }
    Show-Confirmacao -Titulo "Instalar $($itens.Count) programa(s)?" -Texto "$(($itens | ForEach-Object { $_.Name }) -join ', ').`n`nPode demorar alguns minutos e usa a internet." -Acao 'Instalar' -Argumento $itens -AoConfirmar {
        param($itens) Start-ProgramasReal install $itens
    }
}

# Instalar e atualizar usam o mesmo trabalhador da 1.x (winget e, se a pessoa quiser, Chocolatey)
function Start-ProgramasReal([string]$Acao, $Itens) {
    $p = @{ Trabalhador = $Ligacao.Instalador.ToString(); Acao = $Acao; Itens = @($Itens); Choco = [bool](Get-Preferencias -Caminho $Ligacao.Config).Chocolatey }
    $Ligacao.Instalando = $true
    $Ligacao.Passo.programa = 'Preparando…'
    Start-Mudanca -Tipo programa -P $p -AoPasso {
        param($t)
        if ($t.Controle.Current) { $Ligacao.Passo.programa = $t.Controle.Current; if ($Ligacao.Legenda.programa) { $Ligacao.Legenda.programa.Text = $t.Controle.Current } }
    } -Corpo {
        param($P, $Recados, $Controle)
        $Controle.Queue = New-Object Collections.Concurrent.ConcurrentQueue[object]
        $winget = Find-Winget
        $choco = (Get-Command choco.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
        if (-not $winget -and -not ($P.Choco -and $choco)) { return @{ SemWinget = $true } }
        $null = & ([scriptblock]::Create($P.Trabalhador)) $Controle ([object[]]@($P.Itens)) $P.Acao $P.Choco $winget $choco $P.Log
        @{ Ok = [int]$Controle.AppOk; Falhas = [int]$Controle.AppFail }
    } -AoFim {
        param($t, $fim, $erro)
        $Ligacao.Instalando = $false
        $Ligacao.Passo.Remove('programa')
        Reset-Leitura programas
        Update-TelaAtual programas
        $texto = if ($erro) { "Não terminou: $erro" }
            elseif ($fim.SemWinget) { 'O winget não foi encontrado neste PC. Instale o "Instalador de Aplicativo" pela Microsoft Store.' }
            elseif ($fim.Falhas) { "$($fim.Falhas) não deu certo: veja os registros." }
            else { 'Concluído' }
        Show-Aviso 'Programas' $texto
    }
    Show-Tela programas
}

# A tela já pediu a confirmação; aqui só roda o desinstalador e confere se o programa saiu da lista
function Start-DesinstalacaoReal($Item) {
    if (-not (Test-PodeMudar)) { return }
    Start-Mudanca -Tipo programa -P @{ Nome = $Item.Nome; Como = $Item.Desinstalar } -Contexto @{ Nome = $Item.Nome } -Corpo {
        param($P)
        $comando = Get-ComandoDeDesinstalacao $P.Como
        if (-not $comando) { return @{ PeloWindows = $true } }
        Invoke-Desinstalacao $comando
        @{ Ficou = [bool](@(Get-ProgramasInstalados) | Where-Object { $_.Nome -eq $P.Nome }) }
    } -AoFim {
        param($t, $fim, $erro)
        if ($fim.PeloWindows) { & $Ligacao.Abrir 'ms-settings:appsfeatures'; Show-Aviso $t.Contexto.Nome 'Este programa se desinstala pela tela do Windows, que foi aberta.'; return }
        Reset-Leitura programas
        Update-TelaAtual programas
        $texto = if ($erro) { "Não deu para desinstalar: $erro" } elseif ($fim.Ficou) { 'O programa continua instalado. Se o desinstalador ainda estiver aberto, termine nele.' } else { 'Desinstalado' }
        Show-Aviso $t.Contexto.Nome $texto
    }
}

function Start-EncerramentoReal($Item) {
    if (-not $Item.Encerravel -or -not (Test-PodeMudar)) { return }
    Start-Mudanca -Tipo programa -P @{ Processo = $Item.Processo } -Contexto @{ Nome = $Item.Nome } -Corpo {
        param($P) @{ Abertos = Invoke-Encerramento -Processo $P.Processo }
    } -AoFim {
        param($t, $fim, $erro)
        Reset-Leitura programas
        Update-TelaAtual programas
        if ($erro) { Show-Aviso $t.Contexto.Nome "Não deu para encerrar: $erro" }
        elseif ($fim.Abertos) { Show-Aviso $t.Contexto.Nome 'Ele continua aberto.' }
    }
}

# ------------------------------------------------------------ Histórico

function Start-LeituraDoHistorico {
    Start-LeituraDeTela -Chave historico -ComBiblioteca -Corpo { Get-DiasDoHistorico }
}

function New-VistaDoHistorico {
    if ($Ligacao.Desfazendo) { New-Andamento 'Histórico' desfazer 'Desfazendo…'; return }
    $d = $Ligacao.Lido.historico
    if (-not $d) { Start-LeituraDoHistorico; New-TelaSemDados 'Histórico' historico; return }
    if ($d.Erro) { New-TelaSemDados 'Histórico' historico $d.Erro; return }
    New-TelaHistorico -Dados @{
        Dias = $d.Dias
        Acoes = @{
            Desfazer = { param($item) Start-DesfazerReal $item }
            Relatorio = {
                if ($Ligacao.Motores.Count) { Save-RelatorioReal }
                else { Show-Aviso 'Verifique o PC primeiro' 'O relatório mostra o que a verificação encontrou.' }
            }
            Restauracao = { & $Ligacao.Abrir "$env:windir\System32\rstrui.exe" }
        }
    }
}

function Start-DesfazerReal($Item) {
    if (-not (Test-PodeMudar)) { return }
    $Ligacao.Desfazendo = $true
    $Ligacao.Passo.desfazer = 'Desfazendo…'
    Start-Mudanca -Tipo desfazer -P @{ Arquivo = $Item.Arquivo } -Contexto @{ Nome = $Item.Texto } -Corpo {
        param($P)
        $null = Undo-TRun -File $P.Arquivo
        @{ Desfeito = [bool](Get-Content -LiteralPath $P.Arquivo -Raw -Encoding UTF8 | ConvertFrom-Json).Undone }
    } -AoFim {
        param($t, $fim, $erro)
        $Ligacao.Desfazendo = $false
        $Ligacao.Passo.Remove('desfazer')
        Reset-Leitura historico, chaves, programas
        Update-TelaAtual historico
        $texto = if ($erro) { "Não deu para desfazer: $erro" } elseif ($fim.Desfeito) { 'Desfeito. Reinicie o PC para valer tudo.' } else { 'Não foi desfeito: veja os registros.' }
        Show-Aviso $t.Contexto.Nome $texto
        if ($Ligacao.Inicializacao) { Start-LeituraInicial }
    }
    Show-Tela historico
}

# ------------------------------------------------------------ Configurações

function Set-TemaEscolhido([string]$Tema) {
    Set-Tema $(if ($Tema -eq 'windows') { Get-TemaDoWindows } else { $Tema })
}

# O que a pessoa escolheu vale ao abrir
function Set-PreferenciasNaJanela {
    $p = Get-Preferencias -Caminho $Ligacao.Config
    Set-TemaEscolhido $p.Tema
    if ($p.ModoLeve) { $App.Leve = $true }
}

# Grava e diz se gravou; a chave só fica onde a pessoa deixou quando o arquivo foi salvo
function Save-Escolha([string]$Nome, $Valor, $Controle) {
    if (Set-Preferencia -Nome $Nome -Valor $Valor -Caminho $Ligacao.Config) { return $true }
    if ($Controle) { $Controle.IsChecked = -not $Valor }
    Show-Aviso 'Não deu para salvar' 'A escolha vale só enquanto o TurboPC estiver aberto.'
    $false
}

function New-VistaDaConfig {
    $p = Get-Preferencias -Caminho $Ligacao.Config
    New-TelaConfig -Dados @{
        Tema = $p.Tema; ModoLeve = $p.ModoLeve; PontoRestauracao = $p.PontoRestauracao; Chocolatey = $p.Chocolatey; Versao = $AppVersion
        Leitor = [bool]($Ligacao.PastaLeitor -and (Test-Path -LiteralPath $Ligacao.PastaLeitor))
        Acoes = @{
            Tema = { param($tema) Set-TemaEscolhido $tema; $null = Save-Escolha Tema $tema }
            ModoLeve = { param($v, $c) if (Save-Escolha ModoLeve $v $c) { $App.Leve = $v -or (Test-ModoLeve) } }
            PontoRestauracao = { param($v, $c) $null = Save-Escolha PontoRestauracao $v $c }
            Chocolatey = { param($v, $c) $null = Save-Escolha Chocolatey $v $c }
            CriarPonto = { Confirm-Ponto }
            ProcurarAtualizacao = { Start-ProcuraDeAtualizacao }
            AbrirRegistros = {
                $pasta = Join-Path $env:ProgramData 'TurboPC\logs'
                if (Test-Path -LiteralPath $pasta) { & $Ligacao.Abrir $pasta } else { Show-Aviso 'Registros' 'Ainda não há registros neste PC.' }
            }
            RemoverLeitor = { Confirm-RemoverLeitor }
        }
    }
}

function Confirm-Ponto {
    if (-not (Test-PodeMudar)) { return }
    Show-Confirmacao -Titulo 'Criar um ponto de restauração?' -Texto 'O Windows guarda como o sistema está agora. Pode levar alguns minutos.' -Acao 'Criar' -AoConfirmar {
        Start-Mudanca -Tipo ponto -Corpo {
            New-TRestorePoint
            $ultimo = Get-ComputerRestorePoint -ErrorAction SilentlyContinue | ForEach-Object { $_.ConvertToDateTime($_.CreationTime) } | Sort-Object -Descending | Select-Object -First 1
            @{ Quando = $ultimo }
        } -AoFim {
            param($t, $fim, $erro)
            $texto = if (-not $erro -and $fim.Quando -and ((Get-Date) - $fim.Quando).TotalHours -lt 24) { "Há um ponto de restauração de $($fim.Quando.ToString('dd/MM HH:mm'))." }
                     else { 'Não deu para criar o ponto de restauração: veja os registros.' }
            Show-Aviso 'Ponto de restauração' $texto
        }
    }
}

# A consulta e a troca do .exe são as da 1.x; o aviso e a confirmação são desta janela.
# -AoAbrir: a conferência de quando o programa abre, calada quando não há nada novo.
function Start-ProcuraDeAtualizacao([switch]$AoAbrir) {
    if ($Ligacao.Procurando) { return }
    $Ligacao.Procurando = $true
    $p = @{ Trabalhador = $Ligacao.Procurador.ToString(); Repo = $UpdateRepo }
    $null = Start-Trabalho -Tipo leitura -Solto -Limite 40 -P $p -Contexto @{ Calada = [bool]$AoAbrir } -Corpo {
        param($P, $Recados, $Controle)
        $null = & ([scriptblock]::Create($P.Trabalhador)) $Controle $P.Repo
        @{ Info = $Controle.UpdateInfo; Erro = $Controle.UpdateError }
    } -AoFim {
        param($t, $fim, $erro)
        $Ligacao.Procurando = $false
        if ($App.Confirmacao) { return }
        $nova = $false
        try { $nova = [version]$fim.Info.Version -gt [version]$AppVersion } catch {}
        if ($nova) { Confirm-Atualizacao $fim.Info }
        elseif ($t.Contexto.Calada) { return }
        elseif ($fim.Info) { Show-Aviso 'Atualização' "Você já está na versão mais nova ($AppVersion)." }
        else { Show-Aviso 'Atualização' 'Não deu para procurar agora. Confira a internet.' }
    }
}

function Confirm-Atualizacao($Info) {
    $alvos = @(if ($Ligacao.Exe) { Get-AlvosDaAtualizacao $Info (Split-Path $Ligacao.Exe) })
    $titulo = "Versão $($Info.Version) disponível"
    # rodando pelo .ps1, ou com o arquivo renomeado, não há o que trocar: abre a página
    if (-not $alvos) {
        Show-Confirmacao -Titulo $titulo -Texto 'Abra a página para baixar.' -Acao 'Abrir a página' -Argumento $Info.Url -AoConfirmar { param($url) & $Ligacao.Abrir $url }
        return
    }
    $notas = ("$($Info.Notes)" -replace '\r', '').Trim()
    if ($notas.Length -gt 700) { $notas = $notas.Substring(0, 700) + '…' }
    $texto = "Você tem a $AppVersion. O TurboPC baixa a nova, fecha e abre de novo sozinho."
    if ($notas) { $texto += "`n`nO que mudou:`n$notas" }
    Show-Confirmacao -Titulo $titulo -Texto $texto -Acao 'Atualizar' -Argumento @{ Info = $Info; Alvos = $alvos } -AoConfirmar {
        param($c) Start-AtualizacaoReal $c.Info $c.Alvos
    }
}

function Start-AtualizacaoReal($Info, $Alvos) {
    $p = @{ Trocar = ${function:Update-Executaveis}.ToString(); Info = $Info; Alvos = @($Alvos); Baixar = "$($Ligacao.Baixar)" }
    Show-Aviso 'Atualizando' 'Baixando a versão nova. O TurboPC abre de novo quando terminar.'
    $null = Start-Trabalho -Tipo atualizacao -P $p -Corpo {
        param($P)
        $mais = @{}
        if ($P.Baixar) { $mais.Baixar = [scriptblock]::Create($P.Baixar) }
        & ([scriptblock]::Create($P.Trocar)) -Info $P.Info -Alvos $P.Alvos @mais
    } -AoFim {
        param($t, $fim, $erro)
        if ($erro) { $fim = @{ Ok = $false; Texto = $erro } }
        Close-Confirmacao
        if (-not $fim.Ok) { Show-Aviso 'A atualização não foi feita' "$($fim.Texto)`n`nO TurboPC continua na versão atual."; return }
        try { & $Ligacao.Abrir $Ligacao.Exe; $App.Janela.Close() }
        catch { Show-Aviso 'Atualizado' 'Feche o TurboPC e abra de novo.' }
    }
}

function Confirm-RemoverLeitor {
    if (-not (Test-PodeMudar)) { return }
    Show-Confirmacao -Titulo 'Remover o leitor de temperatura?' -Texto 'A temperatura do processador deixa de ser medida.' -Acao 'Remover' -AoConfirmar {
        Start-Mudanca -Tipo leitor -Corpo { Uninstall-LeitorTemperatura } -AoFim {
            param($t, $fim, $erro)
            if ($erro) { $fim = @{ Ok = $false; Texto = "Não deu para remover: $erro" } }
            Update-TelaAtual config
            Show-Aviso 'Leitor de temperatura' $fim.Texto
        }
    }
}

# o teste de FPS é o da 1.x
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

# instalar programas também
# o catálogo ($AppCatalog) fica em src\dados\base.ps1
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
# e procurar versão nova
# ---------------------------------------------------------------- atualização (releases do GitHub)
# O GitHub Actions publica os .exe a cada tag de versão.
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

function Test-VersaoNova($Info, [string]$Atual) {
    try { [version]$Info.Version -gt [version]$Atual } catch { $false }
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
        $motivo = $_.Exception.Message
        # parou no meio da troca: o antigo volta para o lugar
        foreach ($t in $done) {
            if (-not (Test-Path -LiteralPath $t.FullName) -and (Test-Path -LiteralPath "$($t.FullName).old")) { Rename-Item -LiteralPath "$($t.FullName).old" -NewName $t.Name -ErrorAction SilentlyContinue }
        }
        foreach ($t in $Alvos) { Remove-Item -LiteralPath "$($t.FullName).new" -Force -ErrorAction SilentlyContinue }
        @{ Ok = $false; Texto = $motivo }
    }
}

function Remove-SobraDeAtualizacao([string]$Pasta) {
    Remove-Item -Path (Join-Path $Pasta 'TurboPC*.exe.old') -Force -ErrorAction SilentlyContinue
}

function Find-VersaoPublicada {
    $resposta = @{}
    $null = & $updateWorker $resposta $UpdateRepo
    $resposta.UpdateInfo
}

# -Atualizar: devolve o código de saída
function Invoke-ModoAtualizar {
    param([string]$Atual, [string]$Pasta, [bool]$Compilado, [scriptblock]$Procurar = { Find-VersaoPublicada }, [scriptblock]$Baixar)
    $info = & $Procurar
    if (-not $info) { Write-Host 'Não deu para procurar atualização. Confira a internet.'; return 1 }
    if (-not (Test-VersaoNova $info $Atual)) { Write-Host "Você já está na versão mais nova ($Atual)."; return 0 }
    if (-not $Compilado) { Write-Host "Tem a versão $($info.Version): baixe em $($info.Url)"; return 0 }
    $alvos = @(Get-AlvosDaAtualizacao $info $Pasta)
    if (-not $alvos) { Write-Host 'Nenhum .exe do TurboPC desta versão está na pasta.'; return 1 }
    $mais = @{}
    if ($Baixar) { $mais.Baixar = $Baixar }
    $r = Update-Executaveis $info $alvos @mais
    if (-not $r.Ok) { Write-Host "A atualização não foi feita: $($r.Texto)"; return 1 }
    Write-Host "Atualizado para a versão $($info.Version)."
    0
}
$AcoesLibrary = {

    # Como rodar o desinstalador; $null quando a tela deve mandar a pessoa para o Windows.
    # Programa "só deste usuário" nunca roda daqui: o comando dele pode ser trocado sem administrador, e aqui há um.
    function Get-ComandoDeDesinstalacao($Como) {
        if (-not $Como -or $Como.DoUsuario) { return }
        if ($Como.Msi -and $Como.Chave -match '^\{[0-9A-Fa-f-]{36}\}$') {
            return @{ Arquivo = "$env:windir\System32\msiexec.exe"; Argumentos = "/x $($Como.Chave) /norestart" }
        }
        $linha = if ($Como.Silencioso) { $Como.Silencioso } else { $Como.Comando }
        if ($linha -match '^\s*"([^"]+)"\s*(.*)$' -or $linha -match '^\s*(.+?\.exe)(?:\s+(.*))?$') {
            return @{ Arquivo = $Matches[1]; Argumentos = "$($Matches[2])" }
        }
    }

    function Invoke-Desinstalacao($Comando) {
        $p = @{ FilePath = $Comando.Arquivo; Wait = $true }
        if ($Comando.Argumentos) { $p.ArgumentList = $Comando.Argumentos }
        Start-Process @p -ErrorAction Stop
    }

    # Só os processos desta sessão e de fora da pasta do Windows; devolve quantos continuam abertos
    function Invoke-Encerramento {
        param([Parameter(Mandatory)][string]$Processo,
              [scriptblock]$Ler = { param($n) Get-Process -Name $n -ErrorAction SilentlyContinue },
              [scriptblock]$Parar = { param($p) Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue })
        $sessao = (Get-Process -Id $PID).SessionId
        $meus = { @(& $Ler $Processo | Where-Object { $_.Id -ne $PID -and $_.SessionId -eq $sessao -and $_.Path -and $_.Path -notlike "$env:windir\*" }) }
        foreach ($p in & $meus) { & $Parar $p }
        Start-Sleep -Milliseconds 600
        @(& $meus).Count
    }
}
. $AcoesLibrary

# dados das telas: também vão como texto para as outras threads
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
    # A leitura é uma passada só pela unidade, em C#, para aguentar milhões de arquivos. Atalhos de pasta não são seguidos
    # (as pastas do OneDrive são "atalhos" de nuvem e entram), e pasta que não abre fica marcada: nunca vira zero.
    function Add-TipoVarredura {
        if ('TurboPC.Varredura' -as [type]) { return }
        Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;
namespace TurboPC {
    public class Pasta {
        public string Nome; public Pasta Pai; public Dictionary<string, Pasta> Filhas;
        public long Proprio, Total; public bool Negada, Incompleta;
    }
    public class Arquivo { public string Caminho; public long Tamanho; public DateTime Modificado; public bool SoNaNuvem; }
    public class Item { public string Nome; public string Caminho; public bool Pasta; public long Tamanho; public bool SemAcesso; public bool Incompleta; }

    public class Varredura {
        const int SoOnline = 0x441000, AtalhoAttr = 0x400, PastaAttr = 0x10;

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct Achado {
            public uint Atributos, C1, C2, A1, A2, M1, M2, TamanhoAlto, TamanhoBaixo, Marca, Reservado;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Nome;
            public uint S1, S2, S3, S4, S5, S6, S7;   // nome curto (14 letras), sem criar texto por arquivo
        }
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern IntPtr FindFirstFileExW(string nome, int nivel, out Achado dados, int busca, IntPtr filtro, int opcoes);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern bool FindNextFileW(IntPtr h, out Achado dados);
        [DllImport("kernel32.dll")] static extern bool FindClose(IntPtr h);

        public readonly Pasta Raiz = new Pasta();
        public readonly List<Arquivo> Grandes = new List<Arquivo>();
        public readonly List<string> Negadas = new List<string>();
        public long Bytes, Nuvem; public long Lidas;
        readonly string raiz; readonly long minimo;
        readonly HashSet<string> pular, nomes;
        readonly List<Pasta> todas = new List<Pasta>();
        readonly Stack<Pasta> fila = new Stack<Pasta>();
        readonly List<Thread> linhas = new List<Thread>();
        int lendo; volatile bool parar; bool somado;

        public Varredura(string caminho, long arquivoGrande, string[] pularNaRaiz, string[] nomesProcurados) {
            raiz = caminho.TrimEnd('\\'); minimo = arquivoGrande;
            pular = new HashSet<string>(pularNaRaiz, StringComparer.OrdinalIgnoreCase);
            nomes = new HashSet<string>(nomesProcurados, StringComparer.OrdinalIgnoreCase);
            Raiz.Nome = raiz; todas.Add(Raiz); fila.Push(Raiz);
        }

        static string Longo(string c) {
            if (c.StartsWith("\\\\?\\")) return c;
            if (c.StartsWith("\\\\")) return "\\\\?\\UNC\\" + c.Substring(2);
            return "\\\\?\\" + c;
        }
        // atalho de pasta de verdade; a marca de nuvem (OneDrive) não conta
        static bool Desvia(Achado a) { return (a.Atributos & AtalhoAttr) != 0 && (a.Marca & 0xFFFF0FFF) != 0x9000001A; }

        public static bool EAtalho(string caminho) {
            Achado a; IntPtr h = FindFirstFileExW(Longo(caminho.TrimEnd('\\')), 1, out a, 0, IntPtr.Zero, 0);
            if (h == new IntPtr(-1)) return false;
            FindClose(h);
            return Desvia(a);
        }

        // devolve 0, ou o erro do Windows quando a pasta não abriu ou parou no meio
        static int Percorrer(string pasta, Func<Achado, bool> fazer) {
            Achado a; IntPtr h = FindFirstFileExW(Longo(pasta) + "\\*", 1, out a, 0, IntPtr.Zero, 2);
            if (h == new IntPtr(-1)) { int e = Marshal.GetLastWin32Error(); return (e == 2 || e == 3 || e == 18) ? 0 : e; }
            try {
                do { if (a.Nome != "." && a.Nome != ".." && !fazer(a)) return 0; } while (FindNextFileW(h, out a));
                int fim = Marshal.GetLastWin32Error();
                return fim == 18 ? 0 : fim;
            } finally { FindClose(h); }
        }

        static long Tamanho(Achado a) { return ((long)a.TamanhoAlto << 32) | a.TamanhoBaixo; }

        public string Caminho(Pasta p) {
            if (p.Pai == null) return p.Nome;
            return Caminho(p.Pai) + "\\" + p.Nome;
        }

        void Ler(Pasta p) {
            string caminho = Caminho(p);
            long proprio = 0, nuvem = 0;
            var novas = new List<Pasta>();
            int erro = Percorrer(caminho, delegate(Achado a) {
                if (parar) { p.Incompleta = true; return false; }
                if (p.Pai == null && pular.Contains(a.Nome)) return true;
                if ((a.Atributos & PastaAttr) != 0) {
                    if (!Desvia(a)) { var f = new Pasta(); f.Nome = a.Nome; f.Pai = p; novas.Add(f); }
                    return true;
                }
                if ((a.Atributos & AtalhoAttr) != 0 && a.Marca == 0xA000000C) return true;
                long t = Tamanho(a);
                bool online = (a.Atributos & SoOnline) != 0;
                if (online) nuvem += t; else proprio += t;
                if (!online && (t >= minimo || nomes.Contains(a.Nome))) {
                    var g = new Arquivo(); g.Caminho = caminho + "\\" + a.Nome; g.Tamanho = t;
                    g.Modificado = DateTime.FromFileTime(((long)a.M2 << 32) | a.M1);
                    lock (Grandes) Grandes.Add(g);
                }
                return true;
            });
            p.Proprio = proprio;
            Interlocked.Add(ref Bytes, proprio); Interlocked.Add(ref Nuvem, nuvem); Interlocked.Increment(ref Lidas);
            if (erro != 0) { p.Negada = true; lock (Negadas) Negadas.Add(caminho.Length == 2 ? caminho + "\\" : caminho); }
            lock (fila) {
                if (novas.Count > 0) p.Filhas = new Dictionary<string, Pasta>(StringComparer.OrdinalIgnoreCase);
                foreach (var f in novas) { p.Filhas[f.Nome] = f; todas.Add(f); fila.Push(f); }
            }
        }

        void Trabalhar() {
            while (true) {
                Pasta p;
                lock (fila) {
                    while (fila.Count == 0 && lendo > 0 && !parar) Monitor.Wait(fila, 50);
                    if (parar || fila.Count == 0) { Monitor.PulseAll(fila); return; }
                    p = fila.Pop(); lendo++;
                }
                try { Ler(p); }
                catch (Exception) { p.Negada = true; }
                finally { lock (fila) { lendo--; Monitor.PulseAll(fila); } }
            }
        }

        public void Comecar(int quantas) {
            for (int i = 0; i < quantas; i++) {
                var t = new Thread(Trabalhar); t.IsBackground = true;   // prioridade normal: a limpeza de memória do .NET para todas as linhas, e uma linha sem vez seguraria a janela
                linhas.Add(t); t.Start();
            }
        }
        public void Parar() { parar = true; }

        // espera até "ms"; quando tudo terminou, soma as pastas de baixo para cima
        public bool Pronto(int ms) {
            var relogio = System.Diagnostics.Stopwatch.StartNew();
            foreach (var t in linhas) if (!t.Join((int)Math.Max(0, ms - relogio.ElapsedMilliseconds))) return false;
            if (somado) return true;
            somado = true;
            foreach (var p in fila) p.Incompleta = true;
            for (int i = todas.Count - 1; i >= 0; i--) {
                var p = todas[i];
                p.Total += p.Proprio;
                if (p.Negada) p.Incompleta = true;
                if (p.Pai != null) { p.Pai.Total += p.Total; if (p.Incompleta) p.Pai.Incompleta = true; }
            }
            return true;
        }

        public Pasta Achar(string caminho) {
            string c = caminho.TrimEnd('\\');
            if (c.Equals(raiz, StringComparison.OrdinalIgnoreCase)) return Raiz;
            if (!c.StartsWith(raiz + "\\", StringComparison.OrdinalIgnoreCase)) return null;
            Pasta p = Raiz;
            foreach (var nome in c.Substring(raiz.Length + 1).Split('\\')) {
                Pasta f; if (p.Filhas == null || !p.Filhas.TryGetValue(nome, out f)) return null;
                p = f;
            }
            return p;
        }

        // o que tem dentro de uma pasta, maiores primeiro: pastas já somadas, arquivos lidos na hora
        public Item[] Itens(string caminho, int maximo) {
            var lista = new List<Item>();
            Pasta p = Achar(caminho);
            if (p == null) return lista.ToArray();
            string c = Caminho(p);
            if (p.Filhas != null) foreach (var f in p.Filhas.Values) {
                var i = new Item(); i.Nome = f.Nome; i.Caminho = c + "\\" + f.Nome; i.Pasta = true;
                i.Tamanho = f.Total; i.SemAcesso = f.Negada; i.Incompleta = f.Incompleta; lista.Add(i);
            }
            Percorrer(c, delegate(Achado a) {
                if ((a.Atributos & PastaAttr) != 0 || (a.Atributos & SoOnline) != 0) return true;
                if ((a.Atributos & AtalhoAttr) != 0 && a.Marca == 0xA000000C) return true;
                var i = new Item(); i.Nome = a.Nome; i.Caminho = c + "\\" + a.Nome; i.Tamanho = Tamanho(a); lista.Add(i);
                return true;
            });
            lista.Sort(delegate(Item x, Item y) { return y.Tamanho.CompareTo(x.Tamanho); });
            // o que não deu para ler continua na lista, mesmo sem tamanho para entrar entre os maiores
            var corte = new List<Item>();
            foreach (var i in lista) if (corte.Count < maximo || i.SemAcesso) corte.Add(i);
            return corte.ToArray();
        }
    }
}
'@
    }

    function Format-TamanhoDoEspaco([double]$Bytes) {
        $br = [Globalization.CultureInfo]::GetCultureInfo('pt-BR')
        if ($Bytes -ge 1GB) { [string]::Format($br, '{0:0.0} GB', $Bytes / 1GB) } elseif ($Bytes -ge 1MB) { [string]::Format($br, '{0:0} MB', $Bytes / 1MB) } elseif ($Bytes -gt 0) { 'menos de 1 MB' } else { '0 MB' }
    }

    # Sem número quando não deu para ler; "pelo menos" quando leu só uma parte
    function Format-TamanhoDoItem($Item) {
        if ($Item.SemAcesso -and -not $Item.Tamanho) { return 'Sem acesso' }
        if ($Item.Incompleta -and -not $Item.Tamanho) { return 'Não medida' }
        if ($Item.Incompleta) { "pelo menos $(Format-TamanhoDoEspaco $Item.Tamanho)" } else { Format-TamanhoDoEspaco $Item.Tamanho }
    }

    # Arvore é a leitura de verdade ou, na prévia e nos testes, uma tabela caminho -> itens
    function Get-ItensDaPasta($Analise, [string]$Caminho, [int]$Maximo = 40) {
        if ($Analise.Arvore -is [hashtable]) { $Analise.Arvore[$Caminho] } else { $Analise.Arvore.Itens($Caminho, $Maximo) }
    }

    function Get-UnidadesFixas {
        foreach ($d in [IO.DriveInfo]::GetDrives()) {
            if ($d.DriveType -eq 'Fixed' -and $d.IsReady) { @{ Unidade = $d.Name; Livre = [long]$d.AvailableFreeSpace; Total = [long]$d.TotalSize } }
        }
    }

    function Get-PerfisDoRegistro {
        foreach ($k in Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList' -ErrorAction SilentlyContinue) {
            if ($k.PSChildName -notmatch '^S-1-(5-21|12-1)-') { continue }
            $p = [Environment]::ExpandEnvironmentVariables([string]$k.GetValue('ProfileImagePath'))
            if ($p -and (Test-Path -LiteralPath $p)) { Get-CaminhoInteiro $p }
        }
    }

    # tamanho informado pela Steam e pela Epic
    function Get-JogosInstalados {
        $steam = @(Get-ItemProperty 'Registry::HKEY_USERS\*\Software\Valve\Steam' -ErrorAction SilentlyContinue | Where-Object SteamPath | ForEach-Object SteamPath) | Select-Object -First 1
        if (-not $steam) { $steam = (Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' -ErrorAction SilentlyContinue).InstallPath }
        if ($steam -and (Test-Path "$steam\steamapps")) {
            $bibliotecas = @($steam) + @(Select-String -Path "$steam\steamapps\libraryfolders.vdf" -Pattern '"path"\s+"(.+)"' -ErrorAction SilentlyContinue |
                ForEach-Object { $_.Matches[0].Groups[1].Value -replace '\\\\', '\' })
            foreach ($b in ($bibliotecas | ForEach-Object { $_ -replace '/', '\' } | Sort-Object -Unique)) {
                foreach ($m in Get-ChildItem "$b\steamapps\appmanifest_*.acf" -ErrorAction SilentlyContinue) {
                    $t = Get-Content $m.FullName -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                    $nome = [regex]::Match($t, '"name"\s+"(.+?)"').Groups[1].Value
                    if (-not $nome -or $nome -match 'Steamworks|Redistributable') { continue }
                    @{ Nome = $nome; Tipo = 'Steam'; Tamanho = [long]('0' + [regex]::Match($t, '"SizeOnDisk"\s+"(\d+)"').Groups[1].Value)
                       AppId = [regex]::Match($t, '"appid"\s+"(\d+)"').Groups[1].Value
                       Caminho = "$b\steamapps\common\$([regex]::Match($t, '"installdir"\s+"(.+?)"').Groups[1].Value)" }
                }
            }
        }
        foreach ($m in Get-ChildItem "$env:ProgramData\Epic\EpicGamesLauncher\Data\Manifests\*.item" -ErrorAction SilentlyContinue) {
            try {
                $j = Get-Content $m.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
                @{ Nome = $j.DisplayName; Tipo = 'Epic'; Tamanho = [long]$j.InstallSize; Caminho = $j.InstallLocation }
            } catch {}
        }
    }

    # todos os programas com pasta ou tamanho informado (a lista de maiores e a proteção contra apagar usam a mesma)
    function Get-ProgramasComTamanho {
        $u = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
        Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*", "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*", "Registry::HKEY_USERS\*\$u" -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -and -not $_.SystemComponent -and -not $_.ParentKeyName -and $_.DisplayName -notmatch 'Update for|Hotfix|Security Update|Steam App \d' } |
            ForEach-Object {
                $pasta = "$($_.InstallLocation)".Trim(' "')
                $tipo = if ("$pasta $($_.DisplayName)" -match 'Riot Games|Epic Games|XboxGames|steamapps|VALORANT|League of Legends|Fortnite') { 'Jogo' } else { 'Programa' }
                @{ Nome = $_.DisplayName; Tipo = $tipo; Tamanho = [long]$_.EstimatedSize * 1KB; Caminho = $pasta }
            }
    }

    # nome de cada Linux do WSL e onde fica o disco dele, lidos do registro (sem abrir o wsl)
    function Get-DistrosWsl {
        foreach ($k in Get-ChildItem 'Registry::HKEY_USERS\*\Software\Microsoft\Windows\CurrentVersion\Lxss\*' -ErrorAction SilentlyContinue) {
            $nome = [string]$k.GetValue('DistributionName'); $base = "$($k.GetValue('BasePath'))" -replace '^\\\\\?\\', ''
            if ($nome -and $base) { @{ Nome = $nome; Pasta = $base.TrimEnd('\') } }
        }
    }

    # pontos de restauração: o Windows só informa ao administrador
    function Get-EspacoDaRestauracao([string]$Unidade) {
        try {
            $id = (Get-CimInstance Win32_Volume -Filter "DriveLetter='$($Unidade.TrimEnd('\'))'" -OperationTimeoutSec 8 -ErrorAction Stop).DeviceID
            $s = Get-CimInstance Win32_ShadowStorage -OperationTimeoutSec 8 -ErrorAction Stop | Where-Object { $_.Volume.DeviceID -eq $id } | Select-Object -First 1
            if ($s) { @{ Usado = [long]$s.UsedSpace; Limite = [double]$s.MaxSpace } }
        } catch {}
    }

    function Find-CoisasEscondidas {
        param($Varredura, [string[]]$Perfis, $Distros, $Restauracao, [long]$Oculto, [long]$Log)
        $achados = New-Object Collections.ArrayList
        $novo = { param($tipo, $icone, $titulo, $texto, $caminho, $tamanho, $data, $extra, [switch]$Incompleta)
            if ($tamanho -ge $Oculto) {
                [void]$achados.Add([pscustomobject]@{ Tipo = $tipo; Icone = $icone; Titulo = $titulo; Texto = $texto; Caminho = $caminho
                    Tamanho = [long]$tamanho; Data = $data; Extra = $extra; Incompleta = [bool]$Incompleta })
            } }
        $pasta = { param($c) $Varredura.Achar($c) }
        foreach ($p in $Perfis) {
            $l = "$p\AppData\Local"; $r = "$p\AppData\Roaming"
            $discos = @(Get-Item "$l\Docker\wsl\disk\*.vhdx", "$l\Docker\wsl\data\*.vhdx", "$l\Docker\wsl\main\*.vhdx" -Force -ErrorAction SilentlyContinue)
            if ($discos) {
                & $novo docker 'hard_drive_20_regular' 'Docker (disco virtual)' 'Imagens e containers do Docker. O disco não diminui sozinho: use Troubleshoot > Clean / Purge data no Docker Desktop, ou desinstale se não usa.' "$l\Docker" (($discos | Measure-Object Length -Sum).Sum) (($discos | Sort-Object LastWriteTime)[-1].LastWriteTime)
            }
            foreach ($v in Get-ChildItem "$l\Packages\*\LocalState\ext4.vhdx" -Force -ErrorAction SilentlyContinue) {
                $d = $Distros | Where-Object { $_.Pasta -eq $v.DirectoryName } | Select-Object -First 1
                & $novo wsl 'developer_board_20_regular' "Linux do WSL$(if ($d) { ": $($d.Nome)" })" 'Disco do Linux instalado pelo WSL. Remover apaga tudo dentro dele.' $v.DirectoryName $v.Length $v.LastWriteTime $(if ($d) { $d.Nome })
            }
            foreach ($raizVm in "$p\VirtualBox VMs", "$p\Documents\Virtual Machines", "$p\VMs") {
                foreach ($d in Get-ChildItem -LiteralPath $raizVm -Directory -Force -ErrorAction SilentlyContinue) {
                    if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                    $discos = @(Get-ChildItem -LiteralPath $d.FullName -Recurse -Force -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -match '^\.(vdi|vhdx?|vmdk|sav|vmem)$' })
                    if ($discos) {
                        & $novo vm 'desktop_20_regular' "Máquina virtual: $($d.Name)" 'Se não precisa mais dela, apague pelo próprio VirtualBox ou VMware, ou mova para um HD externo.' $d.FullName (($discos | Measure-Object Length -Sum).Sum) (($discos | Sort-Object LastWriteTime)[-1].LastWriteTime)
                    }
                }
            }
            $mc = @("$p\curseforge\minecraft", "$l\.ftba", "$r\.minecraft", "$r\PrismLauncher", "$r\.tlauncher", "$r\ATLauncher", "$r\com.modrinth.theseus", "$r\gdlauncher_next" |
                ForEach-Object { $n = & $pasta $_; if ($n) { @{ Caminho = $_; No = $n } } })
            if ($mc) {
                & $novo mc 'games_20_regular' 'Minecraft (launchers, modpacks e mundos)' 'Abra o launcher e apague os modpacks e instâncias que não joga mais.' $mc[0].Caminho (($mc | ForEach-Object { $_.No.Total } | Measure-Object -Sum).Sum) -Incompleta:([bool]@($mc | Where-Object { $_.No.Incompleta }).Count)
            }
            $caches = [ordered]@{ 'npm' = "$l\npm-cache"; 'NuGet' = "$p\.nuget\packages"; 'pip' = "$l\pip\cache"; 'Gradle' = "$p\.gradle\caches"; 'Maven' = "$p\.m2\repository"; 'Yarn' = "$l\Yarn\Cache"; 'Cargo' = "$p\.cargo\registry" }
            foreach ($c in $caches.Keys) {
                $n = & $pasta $caches[$c]
                if ($n) { & $novo cache 'apps_20_regular' "Cache de programação: $c" 'Pacotes baixados por ferramentas de programação. Elas baixam de novo quando um projeto precisar.' $caches[$c] $n.Total -Incompleta:$n.Incompleta }
            }
        }
        foreach ($g in $Varredura.Grandes) {
            foreach ($p in $Perfis) {
                if (-not $g.Caminho.StartsWith("$p\", 'OrdinalIgnoreCase')) { continue }
                $resto = $g.Caminho.Substring($p.Length + 1)
                if ($g.Tamanho -ge $Log -and $resto -match '^AppData\\(Local|Roaming)\\([^\\]+)\\.*\.(log|json|txt|etl|old|bak)$') {
                    $app = $Matches[2]
                    & $novo log 'document_error_20_regular' "Arquivo de registro gigante ($app)" "Registro de erros que o programa '$app' foi acumulando. Ele cria outro." $g.Caminho $g.Tamanho $g.Modificado
                }
                if ($resto -notmatch '^AppData\\' -and $g.Caminho -match '^(.+)\\sources\\install\.(wim|esd)$') {
                    $dir = $Matches[1]; $n = & $pasta $dir
                    if ($n) { & $novo isoext 'folder_20_regular' "Windows extraído de uma ISO: $(Split-Path $dir -Leaf)" 'Conteúdo de uma ISO do Windows já descompactado. Se você tem a ISO, isto é cópia.' $dir $n.Total }
                }
            }
        }
        if ($Restauracao) {
            $limite = if ($Restauracao.Limite -ge [long]::MaxValue / 2) { 'sem limite' } else { "limite de $(Format-TamanhoDoEspaco $Restauracao.Limite)" }
            & $novo restore 'history_20_regular' 'Pontos de restauração' "Cópias que o Windows guarda para voltar o PC no tempo ($limite). Em Proteção do Sistema dá para apagar as antigas ou baixar o limite." $null $Restauracao.Usado
        }
        $achados | Sort-Object Tamanho -Descending
    }

    # A análise inteira. $Progresso recebe um texto; $Controle.Cancelar para; passou do limite, para e avisa.
    function Get-AnaliseDeEspaco {
        param([Parameter(Mandatory)][string]$Unidade, [hashtable]$Controle, [scriptblock]$Progresso, [int]$LimiteSegundos = 600,
              [bool]$Sistema = ($Unidade.TrimEnd('\') -eq $env:SystemDrive), [string[]]$Perfis, $Jogos, $Programas, $Distros, $Restauracao,
              [long]$Grande = 500MB, [long]$Log = 300MB, [long]$Oculto = 500MB, [int]$Linhas = 2)
        $relogio = [Diagnostics.Stopwatch]::StartNew()
        Add-TipoVarredura
        $raiz = $Unidade.TrimEnd('\')
        $disco = New-Object IO.DriveInfo ([IO.Path]::GetPathRoot("$raiz\"))
        if (-not $PSBoundParameters.ContainsKey('Perfis')) { $Perfis = @(if ($Sistema) { Get-PerfisDoRegistro }) }

        $v = New-Object TurboPC.Varredura "$raiz", ([math]::Min($Grande, $Log)), ([string[]]@('System Volume Information', '$Recycle.Bin')), ([string[]]@('install.wim', 'install.esd'))
        $cancelou = [bool]$Controle.Cancelar; $estourou = $LimiteSegundos -le 0
        if ($cancelou -or $estourou) { $v.Parar() }
        $v.Comecar($Linhas)
        $usado = [double]($disco.TotalSize - $disco.TotalFreeSpace)
        do {
            $pronto = $v.Pronto(250)
            if (-not $cancelou -and $Controle.Cancelar) { $cancelou = $true; $v.Parar() }
            if (-not $estourou -and $relogio.Elapsed.TotalSeconds -ge $LimiteSegundos) { $estourou = $true; $v.Parar() }
            if ($Progresso) {
                $pct = if ($Sistema -or $raiz.Length -le 2) { " ($([math]::Min(99, [int](100 * $v.Bytes / [math]::Max(1.0, $usado))))%)" }
                $null = & $Progresso "Lendo pastas… $(Format-TamanhoDoEspaco $v.Bytes)$pct"
            }
        } while (-not $pronto)

        if (-not $PSBoundParameters.ContainsKey('Jogos')) { $Jogos = @(Get-JogosInstalados) }
        if (-not $PSBoundParameters.ContainsKey('Programas')) { $Programas = @(Get-ProgramasComTamanho) }
        if (-not $PSBoundParameters.ContainsKey('Distros')) { $Distros = @(if ($Sistema) { Get-DistrosWsl }) }
        if (-not $PSBoundParameters.ContainsKey('Restauracao')) { $Restauracao = if ($Sistema) { Get-EspacoDaRestauracao $raiz } }
        $daqui = { param($c) $c -and "$c".StartsWith("$raiz\", 'OrdinalIgnoreCase') }
        $jogosDaqui = @($Jogos | Where-Object { & $daqui $_.Caminho })
        $nomesDeJogo = @($Jogos | ForEach-Object { $_.Nome })
        $lista = @($jogosDaqui) + @($Programas | Where-Object {
            $_.Tamanho -gt 0 -and $nomesDeJogo -notcontains $_.Nome -and ((& $daqui $_.Caminho) -or ($Sistema -and -not $_.Caminho)) })
        $vistos = @{}
        $maiores = @($lista | Sort-Object { $_.Tamanho } -Descending | Where-Object { -not $vistos.ContainsKey($_.Nome) -and ($vistos[$_.Nome] = $true) } |
            Select-Object -First 20)

        # arquivos grandes: nas pastas da pessoa (ou na unidade inteira, fora a do Windows), sem programas nem jogos
        $nuvens = @(foreach ($p in $Perfis) { Get-ChildItem -LiteralPath $p -Directory -Force -Filter 'OneDrive*' -ErrorAction SilentlyContinue | ForEach-Object FullName })
        $grandes = @($v.Grandes | Where-Object {
            $c = $_.Caminho
            $_.Tamanho -ge $Grande -and $c.Substring($raiz.Length) -notmatch '\\(AppData|steamapps|SteamLibrary|Epic Games|Riot Games|XboxGames)\\' -and
            (-not $Sistema -or @($Perfis | Where-Object { $c.StartsWith("$_\", 'OrdinalIgnoreCase') }).Count)
        } | Sort-Object Tamanho -Descending | Select-Object -First 40 | ForEach-Object {
            $c = $_.Caminho
            [pscustomobject]@{ Nome = [IO.Path]::GetFileName($c); Caminho = $c; Pasta = [IO.Path]::GetDirectoryName($c); Tamanho = $_.Tamanho; Data = $_.Modificado
                               Nuvem = [bool]@($nuvens | Where-Object { $c.StartsWith("$_\", 'OrdinalIgnoreCase') }).Count }
        })

        $de = { param([string[]]$c) $s = [long]0; foreach ($x in $c) { $n = $v.Achar($x); if ($n) { $s += $n.Total } }; $s }
        $tamanhoJogos = [long]($jogosDaqui | ForEach-Object { $_.Tamanho } | Measure-Object -Sum).Sum
        $resumo = [ordered]@{}
        if ($Sistema) {
            $emProgramas = [long]($jogosDaqui | Where-Object { $_.Caminho -match '\\Program Files' } | ForEach-Object { $_.Tamanho } | Measure-Object -Sum).Sum
            $appData = & $de @($Perfis | ForEach-Object { "$_\AppData" })
            $resumo['Windows'] = & $de "$raiz\Windows"
            $resumo['Programas'] = [math]::Max([long]0, (& $de "$raiz\Program Files", "$raiz\Program Files (x86)", "$raiz\ProgramData") - $emProgramas)
            $resumo['Jogos'] = $tamanhoJogos
            $resumo['Seus arquivos'] = [math]::Max([long]0, (& $de $Perfis) - $appData)
            $resumo['Dados de programas'] = $appData
            $resumo['Arquivos do sistema'] = [long]($v.Itens($raiz, 500) | Where-Object { -not $_.Pasta -and $_.Nome -in 'pagefile.sys', 'hiberfil.sys', 'swapfile.sys' } | Measure-Object Tamanho -Sum).Sum
        } else {
            $resumo['Jogos'] = $tamanhoJogos
            $resumo['Seus arquivos e pastas'] = [math]::Max([long]0, $v.Raiz.Total - $tamanhoJogos)
        }
        $resumo['Outros'] = [math]::Max([long]0, [long]$usado - [long]($resumo.Values | Measure-Object -Sum).Sum)

        $escondidos = @(if ($Sistema) { Find-CoisasEscondidas -Varredura $v -Perfis $Perfis -Distros $Distros -Restauracao $Restauracao -Oculto $Oculto -Log $Log })

        @{
            Unidade = $Unidade; Sistema = $Sistema; Total = [long]$disco.TotalSize; Livre = [long]$disco.TotalFreeSpace; Usado = [long]$usado
            Cancelado = $cancelou; Estourou = $estourou; Parcial = [bool]($cancelou -or $estourou -or $v.Negadas.Count)
            SemAcesso = @($v.Negadas); Resumo = $resumo; Grandes = $grandes; Escondidos = $escondidos; Programas = $maiores
            Arvore = $v; Raiz = $raiz; Perfis = @($Perfis)
            # apagar nunca entra nestas pastas
            Protegidas = @(@($Programas) + @($Jogos) | ForEach-Object { "$($_.Caminho)".TrimEnd('\') } | Where-Object { $_.Length -gt 3 })
            Segundos = [math]::Round($relogio.Elapsed.TotalSeconds, 1)
        }
    }

    # ---------------------------------------------------------------- apagar (só para a Lixeira) e "só na nuvem"

    # Só nas pastas da pessoa (fora do AppData e das configurações) e, em outras unidades, fora do Windows, de programas e de jogos.
    # $Permitidos: caches e registros que a própria análise apontou, um a um.
    # nome curto (PROGRA~1) e nome comprido são a mesma pasta: tudo é comparado pelo comprido
    function Get-CaminhoInteiro([string]$Caminho) {
        if (-not $Caminho) { return }
        try { [IO.Path]::GetFullPath($Caminho) } catch { $Caminho }
    }

    function Test-PodeApagar {
        param([string]$Caminho, [string[]]$Perfis, [string]$Sistema = "$env:SystemDrive\", [string[]]$Programas, [string[]]$Permitidos, [string]$Raiz)
        try { $p = [IO.Path]::GetFullPath($Caminho).TrimEnd('\') } catch { return $false }
        if ($p.Length -le 3) { return $false }
        $Perfis = @($Perfis | ForEach-Object { "$(Get-CaminhoInteiro $_)".TrimEnd('\') } | Where-Object { $_ })
        $Programas = @($Programas | ForEach-Object { Get-CaminhoInteiro $_ })
        $Permitidos = @($Permitidos | ForEach-Object { Get-CaminhoInteiro $_ })
        $Sistema = Get-CaminhoInteiro "$($Sistema.TrimEnd('\'))\"
        if ($Raiz) { $Raiz = Get-CaminhoInteiro $Raiz }
        Add-TipoVarredura
        # um atalho no meio do caminho levaria para outro lugar
        for ($parte = $p; $parte -and $parte.Length -gt 3; $parte = [IO.Path]::GetDirectoryName($parte)) {
            if ([TurboPC.Varredura]::EAtalho($parte)) { return $false }
        }
        if ($Permitidos -contains $p) { return $true }
        foreach ($x in $Programas) {
            if (-not $x) { continue }
            $x = $x.TrimEnd('\')
            if ($p -eq $x -or $p.StartsWith("$x\", 'OrdinalIgnoreCase') -or $x.StartsWith("$p\", 'OrdinalIgnoreCase')) { return $false }
        }
        $jogos = 'steamapps|SteamLibrary|Epic Games|Riot Games|XboxGames'
        if ($p.StartsWith("$($Sistema.TrimEnd('\'))\", 'OrdinalIgnoreCase')) {
            foreach ($perfil in $Perfis) {
                if (-not $p.StartsWith("$perfil\", 'OrdinalIgnoreCase')) { continue }
                $resto = $p.Substring($perfil.Length + 1)
                $topo = $resto.Split('\')[0]
                if ($topo -match '^(AppData|NTUSER|Application Data|Local Settings|Cookies|\.)' -or $resto -match "(^|\\)($jogos)(\\|`$)") { return $false }
                # as pastas padrão ficam; o que está dentro delas pode ir
                if (-not $resto.Contains('\')) {
                    if ($topo -match '^(Desktop|Downloads|Documents|Pictures|Videos|Music|OneDrive.*|Favorites|Contacts|Links|Saved Games|Searches|3D Objects)$') { return $false }
                    return (Test-Path -LiteralPath $p -PathType Container)
                }
                return $true
            }
            return $false
        }
        if (-not $Raiz) { $Raiz = [IO.Path]::GetPathRoot($p) }
        $resto = $p.Substring([math]::Min($p.Length, $Raiz.TrimEnd('\').Length + 1))
        $fora = "Windows|Windows\.old|Program Files|Program Files \(x86\)|ProgramData|WindowsApps|System Volume Information|\`$Recycle\.Bin|Recovery|Boot|EFI|$jogos"
        if (-not $resto -or $resto -match "(^|\\)($fora)(\\|`$)" -or $resto -match '^Users\\[^\\]+(\\AppData(\\|$)|$)|^Users$') { return $false }
        if (Test-Path -LiteralPath $p -PathType Container) {
            # pasta com programa dentro, ou com pasta do Windows ou de jogos, não
            foreach ($f in Get-ChildItem -LiteralPath $p -Force -ErrorAction SilentlyContinue) {
                if (($f.PSIsContainer -and $f.Name -match "^($fora)`$") -or (-not $f.PSIsContainer -and $f.Extension -in '.exe', '.dll', '.sys')) { return $false }
            }
        } elseif ([IO.Path]::GetExtension($p) -in '.dll', '.sys') { return $false }
        $true
    }

    # quanto cabe na Lixeira desta unidade (0 = desligada). Sem ajuste próprio, o Windows usa uns 5% do disco.
    function Get-CapacidadeDaLixeira([string]$Caminho) {
        $unidade = [IO.Path]::GetPathRoot($Caminho).TrimEnd('\')
        $vol = Get-CimInstance Win32_Volume -Filter "DriveLetter='$unidade'" -OperationTimeoutSec 8 -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $vol) { return [long]0 }
        $guid = [regex]::Match($vol.DeviceID, '\{[0-9a-fA-F-]+\}').Value
        $cfg = Get-ItemProperty "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\BitBucket\Volume\$guid" -ErrorAction SilentlyContinue
        if ($cfg.NukeOnDelete -eq 1) { return [long]0 }
        if ($cfg.MaxCapacity) { return [long]$cfg.MaxCapacity * 1MB }
        [long]($vol.Capacity * 0.05)
    }

    # Nunca apaga de vez: se não cabe na Lixeira, não apaga
    function Remove-ParaLixeira {
        param([string]$Caminho, [long]$Tamanho, [hashtable]$Regra,
              [scriptblock]$Capacidade = { param($c) Get-CapacidadeDaLixeira $c },
              [scriptblock]$Apagar = {
                  param($c)
                  Add-Type -AssemblyName Microsoft.VisualBasic
                  # AllDialogs: se o Windows não conseguir usar a Lixeira, ele pergunta antes de apagar de vez
                  if (Test-Path -LiteralPath $c -PathType Container) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($c, 'AllDialogs', 'SendToRecycleBin') }
                  else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($c, 'AllDialogs', 'SendToRecycleBin') }
              })
        if (-not (Test-PodeApagar $Caminho @Regra)) { return @{ Ok = $false; Texto = 'É do Windows ou de um programa: o TurboPC não apaga.' } }
        if (-not (Test-Path -LiteralPath $Caminho)) { return @{ Ok = $false; Texto = 'Não existe mais.' } }
        if ($Tamanho -ge [long](& $Capacidade $Caminho)) {
            return @{ Ok = $false; Texto = 'Não cabe na Lixeira deste disco, então nada foi apagado. Abra o local e apague pelo Explorador, se tiver certeza.' }
        }
        try { $null = & $Apagar $Caminho } catch { return @{ Ok = $false; Texto = "Não foi possível apagar: $($_.Exception.Message)" } }
        @{ Ok = $true; Texto = 'Foi para a Lixeira.' }
    }

    # o "Liberar espaço" do OneDrive: o arquivo continua na nuvem e baixa de novo quando for aberto
    function Set-SoNaNuvem {
        param([string]$Caminho, [string[]]$Perfis,
              [scriptblock]$Rodar = { param($a) (Start-Process -FilePath "$env:windir\System32\attrib.exe" -ArgumentList $a -WindowStyle Hidden -Wait -PassThru).ExitCode })
        $dentro = @($Perfis | Where-Object { $Caminho.StartsWith("$_\OneDrive", 'OrdinalIgnoreCase') }).Count
        if (-not $dentro -or $Caminho.Contains('"') -or -not (Test-Path -LiteralPath $Caminho -PathType Leaf)) { return @{ Ok = $false; Texto = 'Só vale para arquivos do OneDrive.' } }
        if ((& $Rodar "-P +U `"$Caminho`"") -eq 0) { return @{ Ok = $true; Texto = 'Ficou só na nuvem.' } }
        @{ Ok = $false; Texto = 'Não deu certo. Confira se o OneDrive está aberto e conectado.' }
    }
}

. $DadosLibrary


# A biblioteca de tarefas consulta o PC ao carregar: fica guardada como texto e só as outras threads a rodam,
# para a janela aparecer antes de qualquer leitura
$BibliotecaCompleta = {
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
                # sem HibernateEnabled vale o padrão do Windows (HibernateEnabledDefault)
                $hib = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -ErrorAction SilentlyContinue
                if ($hib.HibernateEnabled -eq 1 -or ($null -eq $hib.HibernateEnabled -and $hib.HibernateEnabledDefault -eq 1)) { Add-UndoItem ([ordered]@{ T = 'hib' }) 'hib' }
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

}

# o motor não consulta nada ao carregar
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
        $esforco = -not $m.EmJogo -and (($null -ne $m.Cpu.Media -and $m.Cpu.Media -ge 30) -or $ms -ge 15)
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

$EstilosXaml = @'
<ResourceDictionary xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
                    xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
  <!-- Foco visível: contorno azul de 2 px, só quando se navega pelo teclado -->
  <Style x:Key="Foco">
    <Setter Property="Control.Template">
      <Setter.Value>
        <ControlTemplate>
          <Rectangle Margin="-3" StrokeThickness="2" RadiusX="11" RadiusY="11" Stroke="{DynamicResource Azul}" SnapsToDevicePixels="True"/>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <Style x:Key="Botao" TargetType="Button">
    <Setter Property="Height" Value="34"/>
    <Setter Property="MinWidth" Value="44"/>
    <Setter Property="Padding" Value="15,0"/>
    <Setter Property="Background" Value="{DynamicResource Cartao}"/>
    <Setter Property="BorderBrush" Value="{DynamicResource Borda}"/>
    <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="FocusVisualStyle" Value="{StaticResource Foco}"/>
    <Setter Property="RenderTransformOrigin" Value="0.5,0.5"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="9" Padding="{TemplateBinding Padding}" SnapsToDevicePixels="True">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
    <Style.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter Property="Opacity" Value="0.86"/></Trigger>
      <Trigger Property="IsPressed" Value="True">
        <Setter Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
      </Trigger>
    </Style.Triggers>
  </Style>
  <Style x:Key="BotaoPrincipal" TargetType="Button" BasedOn="{StaticResource Botao}">
    <Setter Property="Background" Value="{DynamicResource Azul}"/>
    <Setter Property="BorderBrush" Value="{DynamicResource Azul}"/>
    <Setter Property="Foreground" Value="{DynamicResource SobreAzul}"/>
  </Style>

  <!-- Botão só de ícone, sem fundo: barra de cima e ações da linha -->
  <Style x:Key="BotaoIcone" TargetType="Button">
    <Setter Property="Width" Value="40"/>
    <Setter Property="Height" Value="36"/>
    <Setter Property="Background" Value="Transparent"/>
    <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="FocusVisualStyle" Value="{StaticResource Foco}"/>
    <Setter Property="RenderTransformOrigin" Value="0.5,0.5"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="Fundo" Background="{TemplateBinding Background}" CornerRadius="9">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Fundo" Property="Background" Value="{DynamicResource Selecao}"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
    <Style.Triggers>
      <Trigger Property="IsPressed" Value="True">
        <Setter Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.92" ScaleY="0.92"/></Setter.Value></Setter>
      </Trigger>
    </Style.Triggers>
  </Style>

  <!-- Minimizar, maximizar e fechar, como no Windows -->
  <Style x:Key="BotaoJanela" TargetType="Button">
    <Setter Property="Width" Value="46"/>
    <Setter Property="Height" Value="44"/>
    <Setter Property="Background" Value="Transparent"/>
    <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
    <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/>
    <Setter Property="FontSize" Value="10"/>
    <Setter Property="FocusVisualStyle" Value="{StaticResource Foco}"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="Fundo" Background="{TemplateBinding Background}">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Fundo" Property="Background" Value="{DynamicResource Selecao}"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style x:Key="BotaoSair" TargetType="Button" BasedOn="{StaticResource BotaoJanela}">
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="Fundo" Background="Transparent">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True">
              <Setter TargetName="Fundo" Property="Background" Value="#C42B1C"/>
              <Setter Property="Foreground" Value="#FFFFFF"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <!-- Item do menu; Tag="s" marca a tela atual -->
  <Style x:Key="ItemMenu" TargetType="Button">
    <Setter Property="Height" Value="40"/>
    <Setter Property="Margin" Value="0,0,0,4"/>
    <Setter Property="Background" Value="Transparent"/>
    <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="FocusVisualStyle" Value="{StaticResource Foco}"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="Fundo" Background="{TemplateBinding Background}" CornerRadius="10" ClipToBounds="True">
            <ContentPresenter HorizontalAlignment="Left" VerticalAlignment="Stretch"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Fundo" Property="Background" Value="{DynamicResource Selecao}"/></Trigger>
            <Trigger Property="Tag" Value="s"><Setter TargetName="Fundo" Property="Background" Value="{DynamicResource Selecao}"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <!-- Liga e desliga; o movimento da bolinha é feito em controles.ps1 -->
  <Style x:Key="Chave" TargetType="ToggleButton">
    <Setter Property="Width" Value="40"/>
    <Setter Property="Height" Value="22"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="VerticalAlignment" Value="Center"/>
    <Setter Property="FocusVisualStyle" Value="{StaticResource Foco}"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ToggleButton">
          <Border x:Name="Trilho" CornerRadius="11" BorderThickness="1" BorderBrush="{DynamicResource Texto2}" Background="Transparent">
            <Ellipse x:Name="Bola" Width="12" Height="12" Margin="4,0,0,0" HorizontalAlignment="Left" Fill="{DynamicResource Texto2}">
              <Ellipse.RenderTransform><TranslateTransform/></Ellipse.RenderTransform>
            </Ellipse>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="Trilho" Property="Background" Value="{DynamicResource Azul}"/>
              <Setter TargetName="Trilho" Property="BorderBrush" Value="{DynamicResource Azul}"/>
              <Setter TargetName="Bola" Property="Fill" Value="{DynamicResource SobreAzul}"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <!-- Cartão clicável dos sintomas -->
  <Style x:Key="Sintoma" TargetType="Button">
    <Setter Property="Background" Value="{DynamicResource Cartao}"/>
    <Setter Property="BorderBrush" Value="{DynamicResource Linha}"/>
    <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
    <Setter Property="FontSize" Value="12"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="FocusVisualStyle" Value="{StaticResource Foco}"/>
    <Setter Property="RenderTransformOrigin" Value="0.5,0.5"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="12" Padding="6,15" SnapsToDevicePixels="True">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
    <Style.Triggers>
      <Trigger Property="IsMouseOver" Value="True">
        <Setter Property="RenderTransform"><Setter.Value><TranslateTransform Y="-2"/></Setter.Value></Setter>
      </Trigger>
      <Trigger Property="IsPressed" Value="True">
        <Setter Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.97" ScaleY="0.97"/></Setter.Value></Setter>
      </Trigger>
    </Style.Triggers>
  </Style>

  <Style TargetType="ToolTip">
    <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
    <Setter Property="FontSize" Value="13"/>
    <Setter Property="HasDropShadow" Value="True"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ToolTip">
          <Border Background="{DynamicResource Cartao}" BorderBrush="{DynamicResource Linha}" BorderThickness="1" CornerRadius="8" Padding="11,5">
            <ContentPresenter/>
          </Border>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <!-- Barra de rolagem fina -->
  <Style x:Key="Polegar" TargetType="Thumb">
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Thumb"><Border Background="{DynamicResource Borda}" CornerRadius="3" Margin="2,0"/></ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style TargetType="ScrollBar">
    <Setter Property="Width" Value="10"/>
    <Setter Property="MinWidth" Value="10"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ScrollBar">
          <Track x:Name="PART_Track" IsDirectionReversed="True" Margin="0,2">
            <Track.Thumb><Thumb Style="{StaticResource Polegar}"/></Track.Thumb>
          </Track>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <!-- Caixa de marcar -->
  <Style x:Key="Caixa" TargetType="CheckBox">
    <Setter Property="Width" Value="22"/>
    <Setter Property="Height" Value="22"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="FocusVisualStyle" Value="{StaticResource Foco}"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="CheckBox">
          <Border x:Name="Quadro" CornerRadius="7" BorderThickness="1" BorderBrush="{DynamicResource Texto2}" Background="Transparent">
            <Path x:Name="Certo" Data="M 4,9 L 8,13 L 15,5.5" Stroke="{DynamicResource SobreAzul}" StrokeThickness="1.8" Visibility="Collapsed" SnapsToDevicePixels="False"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="Quadro" Property="Background" Value="{DynamicResource Azul}"/>
              <Setter TargetName="Quadro" Property="BorderBrush" Value="{DynamicResource Azul}"/>
              <Setter TargetName="Certo" Property="Visibility" Value="Visible"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <!-- Cartão de modo: um escolhido por vez -->
  <Style x:Key="CartaoModo" TargetType="RadioButton">
    <Setter Property="Background" Value="{DynamicResource Cartao}"/>
    <Setter Property="BorderBrush" Value="{DynamicResource Linha}"/>
    <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
    <Setter Property="FontSize" Value="12"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="FocusVisualStyle" Value="{StaticResource Foco}"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="RadioButton">
          <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="12" Padding="6,15" SnapsToDevicePixels="True">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
    <Style.Triggers>
      <Trigger Property="IsChecked" Value="True"><Setter Property="BorderBrush" Value="{DynamicResource Azul}"/></Trigger>
    </Style.Triggers>
  </Style>

  <!-- Linha inteira clicável: "Mostrar mais" e "Ferramentas" -->
  <Style x:Key="BotaoLinha" TargetType="Button">
    <Setter Property="Background" Value="Transparent"/>
    <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
    <Setter Property="FocusVisualStyle" Value="{StaticResource Foco}"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="Fundo" Background="{TemplateBinding Background}" CornerRadius="10" Padding="{TemplateBinding Padding}">
            <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Fundo" Property="Background" Value="{DynamicResource Selecao}"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <!-- Abas -->
  <Style x:Key="Abas" TargetType="TabControl">
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="TabControl">
          <StackPanel KeyboardNavigation.TabNavigation="Local">
            <TabPanel IsItemsHost="True" Margin="0,0,0,12" KeyboardNavigation.TabIndex="1"/>
            <ContentPresenter ContentSource="SelectedContent" KeyboardNavigation.TabIndex="2"/>
          </StackPanel>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style x:Key="Aba" TargetType="TabItem">
    <Setter Property="Foreground" Value="{DynamicResource Texto2}"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="FocusVisualStyle" Value="{StaticResource Foco}"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="TabItem">
          <Border Background="Transparent" Padding="12,6,12,0">
            <StackPanel>
              <ContentPresenter ContentSource="Header" HorizontalAlignment="Center"/>
              <Border x:Name="Risco" Height="3" CornerRadius="1.5" Margin="0,6,0,0" Width="18" Background="Transparent"/>
            </StackPanel>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="{DynamicResource Texto}"/></Trigger>
            <Trigger Property="IsSelected" Value="True">
              <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
              <Setter TargetName="Risco" Property="Background" Value="{DynamicResource Azul}"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <!-- Campo de pesquisa; o texto de exemplo vem em Tag -->
  <Style x:Key="Busca" TargetType="TextBox">
    <Setter Property="Height" Value="36"/>
    <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
    <Setter Property="CaretBrush" Value="{DynamicResource Texto}"/>
    <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="TextBox">
          <Border x:Name="Quadro" CornerRadius="9" BorderThickness="1" BorderBrush="{DynamicResource Borda}" Background="{DynamicResource Cartao}">
            <Grid Margin="34,0,10,0">
              <TextBlock x:Name="Exemplo" Text="{TemplateBinding Tag}" Foreground="{DynamicResource Texto2}" VerticalAlignment="Center" Margin="2,0,0,0" Visibility="Collapsed" IsHitTestVisible="False"/>
              <ScrollViewer x:Name="PART_ContentHost" VerticalAlignment="Center"/>
            </Grid>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="Text" Value=""><Setter TargetName="Exemplo" Property="Visibility" Value="Visible"/></Trigger>
            <Trigger Property="IsKeyboardFocused" Value="True">
              <Setter TargetName="Quadro" Property="BorderBrush" Value="{DynamicResource Azul}"/>
              <Setter TargetName="Quadro" Property="BorderThickness" Value="2"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <!-- Caixa de escolha -->
  <Style x:Key="ItemDaEscolha" TargetType="ComboBoxItem">
    <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ComboBoxItem">
          <Border x:Name="Fundo" CornerRadius="6" Padding="10,7" Background="Transparent"><ContentPresenter/></Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Fundo" Property="Background" Value="{DynamicResource Selecao}"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style x:Key="Escolha" TargetType="ComboBox">
    <Setter Property="Height" Value="34"/>
    <Setter Property="MinWidth" Value="180"/>
    <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="FocusVisualStyle" Value="{StaticResource Foco}"/>
    <Setter Property="ItemContainerStyle" Value="{StaticResource ItemDaEscolha}"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ComboBox">
          <Grid>
            <Border CornerRadius="9" BorderThickness="1" BorderBrush="{DynamicResource Borda}" Background="{DynamicResource Cartao}"/>
            <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="12,0,32,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
            <Path Data="M 0,0 L 4,4 L 8,0" Stroke="{DynamicResource Texto2}" StrokeThickness="1.2" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0" IsHitTestVisible="False"/>
            <ToggleButton Focusable="False" Opacity="0" IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
            <Popup x:Name="PART_Popup" IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" StaysOpen="False">
              <Border Background="{DynamicResource Cartao}" BorderBrush="{DynamicResource Borda}" BorderThickness="1" CornerRadius="9" Padding="4" MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
                <ItemsPresenter KeyboardNavigation.DirectionalNavigation="Contained"/>
              </Border>
            </Popup>
          </Grid>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
</ResourceDictionary>
'@

# Desenha o conteúdo da janela em um PNG, sem pôr nada na tela
function Save-Foto([string]$Arquivo, [int]$Largura = 960, [int]$Altura = 640, [double]$Escala = 1) {
    $raiz = $App.Janela.Content
    foreach ($i in 1, 2) {
        $raiz.Measure((New-Object Windows.Size $Largura, $Altura))
        $raiz.Arrange((New-Object Windows.Rect 0, 0, $Largura, $Altura))
        $raiz.UpdateLayout()
        # as chaves só acham a bolinha depois de montadas; sem janela aberta, o ajuste é feito aqui
        $App.Janela.Dispatcher.Invoke([action]{}, [Windows.Threading.DispatcherPriority]::Background)
        Update-Chaves $raiz
    }
    $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int]($Largura * $Escala)), ([int]($Altura * $Escala)), (96 * $Escala), (96 * $Escala), ([Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($raiz)
    $png = New-Object Windows.Media.Imaging.PngBitmapEncoder
    [void]$png.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $fs = [IO.File]::Create($Arquivo)
    try { $png.Save($fs) } finally { $fs.Dispose() }
}

# Só o teclado mostra o contorno de foco, e isso exige janela ativa. Para a foto, o mesmo estilo é desenhado
# por cima do elemento, sem tirar o foco de quem está usando o PC.
function Add-FocoDeFoto($Alvo) {
    $raiz = $App.Janela.Content
    $p = $Alvo.TransformToAncestor($raiz).Transform((New-Object Windows.Point 0, 0))
    $c = New-Object Windows.Controls.Control
    $c.Style = $Alvo.FocusVisualStyle
    $c.Width = $Alvo.ActualWidth; $c.Height = $Alvo.ActualHeight
    $c.HorizontalAlignment = 'Left'; $c.VerticalAlignment = 'Top'
    $c.Margin = New-Object Windows.Thickness $p.X, $p.Y, 0, 0
    [Windows.Controls.Grid]::SetRowSpan($c, 9); [Windows.Controls.Grid]::SetColumnSpan($c, 9)
    [void]$raiz.Children.Add($c)
    $c
}

function Get-Elementos($Elemento) {
    $Elemento
    foreach ($f in [Windows.LogicalTreeHelper]::GetChildren($Elemento)) { if ($f -is [Windows.DependencyObject]) { Get-Elementos $f } }
}

function Update-Chaves($Elemento) {
    if ($Elemento -is [Windows.Controls.Primitives.ToggleButton]) {
        [void]$Elemento.ApplyTemplate(); Set-BolaDaChave $Elemento $false
    }
    for ($i = 0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($Elemento); $i++) {
        Update-Chaves ([Windows.Media.VisualTreeHelper]::GetChild($Elemento, $i))
    }
}

# Fotos e medida fora da tela: sem tomar o foco de quem está usando o PC
function Set-ForaDaTela($Janela) {
    $Janela.WindowStartupLocation = 'Manual'
    $Janela.Left = -20000; $Janela.Top = -20000
    $Janela.ShowActivated = $false; $Janela.ShowInTaskbar = $false
}

# Nada lendo: a tela já mostra o que o PC respondeu
function Wait-TelaLida([int]$Segundos = 600) {
    Wait-Janela { -not $Ligacao.Lendo.Count -and -not (Test-Ocupado) } $Segundos
}

# Fotos de todas as telas com o que este PC responde. Só leitura.
function Save-FotosReais([string]$Pasta) {
    $null = New-Janela -SemMovimento
    $fotografar = {
        param($nome)
        foreach ($tema in 'claro', 'escuro') {
            Set-Tema $tema
            Save-Foto (Join-Path $Pasta "$nome-$tema.png")
            $sobra = [math]::Ceiling($UI.Conteudo.ExtentHeight - $UI.Conteudo.ViewportHeight)
            # listas longas (programas instalados) saem até um limite
            if ($sobra -gt 0) { Save-Foto (Join-Path $Pasta "$nome-$tema-inteira.png") -Altura (640 + [math]::Min($sobra, 2400)) }
        }
    }
    & $fotografar 'inicio-ao-abrir'
    Start-LeituraInicial
    Start-Medidas
    Wait-Janela { $Ligacao.Inicializacao -and $null -ne $Ligacao.Medidas.Memoria.Valor } 60
    Show-Tela 'inicio'
    & $fotografar 'inicio-lido'

    foreach ($tela in 'limpar', 'desempenho', 'jogos', 'windows', 'programas', 'historico', 'config') {
        Show-Tela $tela
        Wait-TelaLida
        & $fotografar $tela
    }
    Show-Tela 'programas'
    foreach ($aba in @(@(1, 'instalar'), @(2, 'ao-iniciar'), @(3, 'em-uso'))) {
        $Ligacao.Aba = $aba[0]; Show-Tela 'programas'
        & $fotografar "programas-$($aba[1])"
    }
    $Ligacao.Aba = 0

    Start-VerificacaoReal
    Wait-Janela { $Ligacao.Trabalho.Feitos.Count -ge 2 -or -not (Test-Ocupado) } 90
    & $fotografar 'reparar-verificando'
    Wait-Janela { -not (Test-Ocupado) } 120
    & $fotografar 'reparar'
    Show-Tela 'inicio'
    & $fotografar 'inicio'

    Start-VerificacaoReal -Ids (Get-Sintomas | Where-Object { $_.Id -eq 'lento' }).Verificacoes -Sintoma
    Wait-Janela { -not (Test-Ocupado) } 240
    & $fotografar 'reparar-lento'
    $Ligacao.Relogio.Stop()
    foreach ($t in $Ligacao.Soltos) { $t.Controle.Cancelar = $true }
}

# Maior intervalo em que a janela ficou sem atender: um relógio na prioridade da entrada do usuário
# marca o tempo entre uma batida e outra enquanto cada tela lê o PC e se desenha
function Measure-Resposta {
    $m = @{ Maior = 0.0; Relogio = [Diagnostics.Stopwatch]::StartNew(); Batidas = 0 }
    $t = New-Object Windows.Threading.DispatcherTimer ([Windows.Threading.DispatcherPriority]::Input)
    $t.Interval = [TimeSpan]::FromMilliseconds(15)
    $t.Tag = $m
    $t.add_Tick({
        $m = $this.Tag
        $m.Maior = [math]::Max($m.Maior, $m.Relogio.Elapsed.TotalMilliseconds)
        $m.Relogio.Restart(); $m.Batidas++
    })
    Wait-Janela { -not $Ligacao.Lendo.Count -and $null -ne $Ligacao.Inicializacao } 60
    $passos = @(
        foreach ($id in 'inicio', 'limpar', 'desempenho', 'jogos', 'windows', 'programas', 'historico', 'config') {
            @{ Nome = $id; Fazer = { param($p) Show-Tela $p.Nome } }
        }
        @{ Nome = 'reparar (verificação completa)'; Fazer = { Start-VerificacaoReal } }
        @{ Nome = 'reparar (PC lento, mede por 1 minuto)'; Fazer = { Start-VerificacaoReal -Ids (Get-Sintomas | Where-Object { $_.Id -eq 'lento' }).Verificacoes -Sintoma } })
    foreach ($passo in $passos) {
        $m.Maior = 0.0; $m.Batidas = 0; $m.Relogio.Restart(); $t.Start()
        $total = [Diagnostics.Stopwatch]::StartNew()
        & $passo.Fazer $passo
        Wait-TelaLida
        # o redesenho com os dados entra na conta
        $alvoDoRedesenho = $total.Elapsed.TotalMilliseconds + 500
        Wait-Janela { $total.Elapsed.TotalMilliseconds -ge $alvoDoRedesenho } 5
        $t.Stop()
        Write-Host ('{0}: {1:n1} s, maior intervalo sem resposta {2:n0} ms em {3} batidas' -f $passo.Nome, $total.Elapsed.TotalSeconds, $m.Maior, $m.Batidas)
    }
}

if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') { throw 'Rode com: powershell -STA -File TurboPC2.ps1' }

if ($Exemplo) { Register-TelasExemplo }
else {
    $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($admin -and -not $log) {
        $pastaLog = Join-Path $env:ProgramData 'TurboPC\logs'
        New-Item -ItemType Directory -Path $pastaLog -Force | Out-Null
        $log = Join-Path $pastaLog ('TurboPC_{0}_{1}.log' -f $env:COMPUTERNAME, (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'))
    }
    $motor = @($DiagLibrary, $CorrecaoLibrary, $ReparoLibrary, $RelatorioLibrary, $DadosLibrary, $AcoesLibrary | ForEach-Object { ". {$($_.ToString())}" }) -join "`r`n"
    Initialize-Ligacao -Motor $motor -Biblioteca $BibliotecaCompleta.ToString() -Admin $admin -Log $log
    Register-TelasReais
}

if ($Foto -and -not $Exemplo) {
    $pasta = (New-Item -ItemType Directory -Path $Foto -Force).FullName
    Save-FotosReais $pasta
    Get-ChildItem $pasta -Filter *.png | ForEach-Object FullName
    return
}

if ($Foto) {
    $pasta = (New-Item -ItemType Directory -Path $Foto -Force).FullName
    $null = New-Janela -SemMovimento     # sem movimento, para cada foto sair no estado final
    $salvar = { param($nome) Save-Foto (Join-Path $pasta "$nome-$tema.png") }
    # quando a tela passa da janela, uma segunda foto mostra o conteúdo inteiro
    $salvarInteira = {
        param($nome)
        Save-Foto (Join-Path $pasta "$nome-$tema.png")
        $sobra = [math]::Ceiling($UI.Conteudo.ExtentHeight - $UI.Conteudo.ViewportHeight)
        if ($sobra -gt 0) { Save-Foto (Join-Path $pasta "$nome-$tema-inteira.png") -Altura (640 + $sobra) }
    }
    foreach ($tema in 'claro', 'escuro') {
        Register-TelasExemplo
        Set-Tema $tema
        Set-Menu $false
        foreach ($tela in @($Telas.Keys)) { Show-Tela $tela; & $salvarInteira $tela }

        Set-Menu $true
        foreach ($tela in 'inicio', 'reparar') { Show-Tela $tela; & $salvar "$tela-menu" }
        Set-Menu $false

        Show-Tela 'inicio'
        $espera = Show-Espera
        Set-EsperaPasso $espera 'globe_20_regular' 'Internet'
        & $salvar 'girador'

        Show-Tela 'inicio'
        Save-Foto (Join-Path $pasta "inicio-$tema-150.png") -Escala 1.5
        & $salvar 'foco'    # monta a tela antes de medir o elemento
        $foco = Add-FocoDeFoto $UI.Itens.reparar.Botao
        & $salvar 'foco'
        $App.Janela.Content.Children.Remove($foco)

        # seções abertas
        foreach ($tela in 'desempenho', 'jogos', 'windows') {
            Show-Tela $tela
            foreach ($b in @(Get-Elementos $UI.Conteudo.Content | Where-Object { $_ -is [Windows.Controls.Button] -and [Windows.Automation.AutomationProperties]::GetName($_) -like 'Mostrar mais*' })) { Switch-Painel $b }
            & $salvarInteira "$tela-tudo"
        }
        Show-Tela 'reparar'
        foreach ($b in @(Get-Elementos $UI.Conteudo.Content | Where-Object { $_ -is [Windows.Controls.Button] -and [Windows.Automation.AutomationProperties]::GetName($_) -match '^(Ferramentas|Ver:)' })) {
            $b.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
        }
        & $salvarInteira 'reparar-aberto'
        Show-Tela 'programas'
        $abas = Get-Elementos $UI.Conteudo.Content | Where-Object { $_ -is [Windows.Controls.TabControl] }
        foreach ($i in 1..3) { $abas.SelectedIndex = $i; & $salvarInteira "programas-aba$($i + 1)" }

        Show-Tela 'programas'
        Show-Confirmacao -Titulo 'Desinstalar Steam?' -Texto 'Não dá para desfazer por aqui.' -Acao 'Desinstalar' -AoConfirmar { }
        & $salvar 'confirmacao'
        Close-Confirmacao

        $estados = @{
            'reparar-estados'    = @{ Resultados = @(Get-ResultadosDeEstado); SemCausa = $false }
            'reparar-resultados' = @{ Resultados = @(Get-ResultadosDeCorrecao); SemCausa = $false }
            'reparar-tudocerto'  = @{ Resultados = @(Get-ResultadosDeExemplo | Where-Object { $_.Estado -eq 'certo' }); SemCausa = $false }
            'reparar-semcausa'   = @{ Resultados = @(Get-ResultadosDeExemplo | Where-Object { $_.Estado -eq 'certo' }); SemCausa = $true }
        }
        foreach ($nome in $estados.Keys) {
            foreach ($k in 'Resultados', 'SemCausa') { $Previa.reparar[$k] = $estados[$nome][$k] }
            Show-Tela 'reparar'; & $salvarInteira $nome
        }
    }
    Get-ChildItem $pasta -Filter *.png | ForEach-Object FullName
    return
}

$null = New-Janela
if (-not $Exemplo) { Set-PreferenciasNaJanela; Connect-Janela $App.Janela }
if ($Medir) {
    Set-ForaDaTela $App.Janela
    $App.Janela.add_ContentRendered({
        $inicio = [Diagnostics.Process]::GetCurrentProcess().StartTime
        Write-Host ('Janela desenhada em {0:n0} ms desde o início do processo (modo leve: {1})' -f ((Get-Date) - $inicio).TotalMilliseconds, $App.Leve)
        # a medida roda depois que o desenho terminar, na própria fila da janela
        [void]$App.Janela.Dispatcher.BeginInvoke([action]{ if (-not $Exemplo) { Measure-Resposta }; $App.Janela.Close() }, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
    })
}
$ErrorActionPreference = 'Continue'
[void]$App.Janela.ShowDialog()
}
