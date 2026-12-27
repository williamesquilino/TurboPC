# [parte] Espaço em disco: o que ocupa a unidade. Só lê; apagar e "só na nuvem" são funções à parte, chamadas depois da confirmação.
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
