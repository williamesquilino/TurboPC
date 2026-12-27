# [parte] Dados das telas da 2.0: início do scriptblock e o que a 1.x também usa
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
