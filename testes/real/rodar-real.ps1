# Teste real do TurboPC em um Windows descartável: liga, limpa, repara, abre e atualiza de verdade.
# Só roda no GitHub Actions (.github\workflows\teste-real.yml), como administrador.
# Uso: testes\real\rodar-real.ps1 -Grupo chaves|limpeza|reparo|auto|janela|atualizacao [-Saida pasta]
# Sai com 1 se algo falhar e 3 se recusar rodar. "não conferido" é o que o ambiente não permitiu: não conta como passou.
param(
    [Parameter(Mandatory)][ValidateSet('chaves', 'limpeza', 'reparo', 'auto', 'janela', 'atualizacao')][string]$Grupo,
    [string]$Saida
)
if ($env:GITHUB_ACTIONS -ne 'true') {
    Write-Host 'Este teste muda o Windows de verdade: só roda no GitHub Actions, em máquina descartável. Nada foi feito.'
    exit 3
}
$ErrorActionPreference = 'Continue'
$raiz = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
if (-not $Saida) { $Saida = Join-Path $raiz 'resultado-real' }
# fora da pasta temporária, que a limpeza apaga
$Saida = (New-Item -ItemType Directory -Path $Saida -Force).FullName

$script:Notas = New-Object Collections.ArrayList
function Anotar([string]$Estado, [string]$Nome, [string]$Detalhe) {
    [void]$script:Notas.Add(@{ Estado = $Estado; Nome = $Nome; Detalhe = $Detalhe })
    Write-Host ('{0,-14} {1}{2}' -f $Estado, $Nome, $(if ($Detalhe) { " ($Detalhe)" }))
}
function Conferir([string]$Nome, $Condicao, [string]$Detalhe) { Anotar $(if ($Condicao) { 'passou' } else { 'FALHOU' }) $Nome $Detalhe }
function NaoConferido([string]$Nome, [string]$Motivo) { Anotar 'não conferido' $Nome $Motivo }

# a mesma lista de partes da janela
function Get-TextoDasPartes([string]$Pasta) {
    (Get-Content (Join-Path $raiz 'src\TurboPC2.main.ps1') -Encoding UTF8 |
        Where-Object { $_ -match "^\s*#include\s+($Pasta/\S+)\s*$" } |
        ForEach-Object { $null = $_ -match "($Pasta/\S+)"; [IO.File]::ReadAllText((Join-Path $raiz "src\$($Matches[1])"), [Text.Encoding]::UTF8) }) -join "`r`n"
}

# roda um programa com prazo: uma caixa de mensagem esquecida não pode travar o job
function Invoke-ComPrazo([string]$Arquivo, [string]$Argumentos, [int]$Segundos = 600) {
    $p = @{ FilePath = $Arquivo; PassThru = $true }
    if ($Argumentos) { $p.ArgumentList = $Argumentos }
    $proc = Start-Process @p
    $null = $proc.Handle    # sem isto o código de saída se perde
    if (-not $proc.WaitForExit(1000 * $Segundos)) { $proc.Kill(); return 'não terminou no prazo' }
    $proc.ExitCode
}
function Invoke-TurboPs1([string]$Argumentos, [int]$Segundos = 900) {
    Invoke-ComPrazo 'powershell.exe' "-NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $raiz 'TurboPC.ps1')`" $Argumentos" $Segundos
}

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'O teste real precisa de administrador.'; exit 1
}
. ([scriptblock]::Create((Get-TextoDasPartes 'biblioteca')))
. ([scriptblock]::Create((Get-TextoDasPartes 'diagnostico')))
. ([scriptblock]::Create((Get-TextoDasPartes 'dados')))
$Global:TLogFile = Join-Path $Saida "tarefas-$Grupo.log"
$servidor = ([int](Get-CimInstance Win32_OperatingSystem).ProductType) -ne 1

# ---------------------------------------------------------------- valores crus, para comparar antes e depois
function Get-Retrato($Escritas) {
    $r = [ordered]@{}
    foreach ($e in $Escritas) {
        $v = Read-Ajuste $e
        $texto = if (-not $v.Existe) { '(não existe)' } else { @($v.Valor) -join ',' }
        if ($e.T -eq 'svc') { $texto += " atrasado=$((Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\$($e.N)" -ErrorAction SilentlyContinue).DelayedAutostart)" }
        $r[(Get-ChaveEscrita $e)] = $texto
    }
    $r
}
function Get-Diferencas($Antes, $Depois) { @($Antes.Keys | Where-Object { $Antes[$_] -cne $Depois[$_] } | ForEach-Object { "$_ era '$($Antes[$_])' e ficou '$($Depois[$_])'" }) }

# ---------------------------------------------------------------- a) chaves reversíveis
function Test-Chaves {
    foreach ($t in @($TTasks | Where-Object { $Global:ChaveCategorias -contains $_.Cat })) {
        $id = $t.Id
        $antes = @(Get-EstadoTarefa -Ids $id)[0]
        if ($antes.Estado -eq 'naoaplica' -or $antes.Bloqueado) { NaoConferido $id $antes.Motivo; continue }
        if (-not (Test-AcaoSimulavel $t)) { NaoConferido $id 'o ajuste não pode ser lido de volta'; continue }
        if ($antes.Estado -eq 'ligado') { NaoConferido $id 'já vinha ligado neste Windows: não há o que ligar nem para onde voltar'; continue }
        if ($id -eq 'hibernate') {
            $hib = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power'
            Write-Host "  hibernação: atual '$($hib.HibernateEnabled)', padrão '$($hib.HibernateEnabledDefault)', arquivo $(Test-Path -LiteralPath "$env:SystemDrive\hiberfil.sys")"
            # máquina virtual sem hibernação: não há o que religar
            if ($null -eq $hib.HibernateEnabled -and $hib.HibernateEnabledDefault -ne 1) { NaoConferido $id 'este Windows não tem hibernação'; continue }
        }
        try {
            $escritas = @(Get-EscritasDaTarefa $t)
            $original = Get-Retrato $escritas
            $liga = Set-Chave -Id $id -Ligar $true
            if ($liga.Resultado -eq 'naocomprovado') { NaoConferido "$id ligar" $liga.Texto }
            else { Conferir "$id ligar e reler" ($liga.Resultado -in 'mudou', 'parcial') "$($liga.Resultado): $($liga.Texto)" }
            $desliga = Set-Chave -Id $id -Ligar $false
            $dif = @(Get-Diferencas $original (Get-Retrato $escritas))
            # ausente com padrão ligado e 1 gravado são o mesmo estado: hibernação ligada
            if ($id -eq 'hibernate') { $dif = @($dif | Where-Object { $_ -notlike "*era '(não existe)' e ficou '1'" }) }
            Conferir "$id desfazer volta ao valor original" (-not $dif.Count) $(if ($dif.Count) { "$($desliga.Resultado); $($dif -join '; ')" })
        } catch { Conferir $id $false $_.Exception.Message }
    }
}

# ---------------------------------------------------------------- b) limpeza com arquivos plantados
function New-Arquivo([string]$Caminho, [int]$Bytes) {
    [void][IO.Directory]::CreateDirectory((Split-Path $Caminho -Parent))
    [IO.File]::WriteAllBytes($Caminho, (New-Object byte[] $Bytes))
}
function Test-Limpeza {
    $ids = 'temp', 'browsercache', 'thumbcache', 'dumps'
    Invoke-TTasks -Ids $ids -Label 'Teste real: esvaziar antes'
    $local = $env:LOCALAPPDATA
    $chrome = "$local\Google\Chrome\User Data\Default"
    $lixo = [ordered]@{
        "$env:windir\Temp\tpc-real\a.bin"                        = 8MB
        "$env:TEMP\tpc-real\b.bin"                               = 6MB
        "$chrome\Cache\tpc-real.bin"                             = 5MB
        "$local\Microsoft\Windows\Explorer\thumbcache_9999.db"   = 3MB
        "$env:windir\Minidump\tpc-real.dmp"                      = 2MB
    }
    $ficam = @(
        "$env:USERPROFILE\Documents\tpc-pessoal.txt", "$env:USERPROFILE\Downloads\tpc-baixado.zip",
        "$chrome\Bookmarks", "$chrome\Login Data", "$env:USERPROFILE\Documents\tpc-atalho\guardado.txt")
    foreach ($c in $lixo.Keys) { New-Arquivo $c $lixo[$c] }
    foreach ($c in $ficam) { New-Arquivo $c 1MB }
    # atalho de pasta dentro do Temp apontando para os documentos: a limpeza não pode entrar nele
    [void][IO.Directory]::CreateDirectory("$env:TEMP\tpc-real\sub")
    cmd.exe /c "mklink /J `"$env:TEMP\tpc-real\sub\atalho`" `"$env:USERPROFILE\Documents\tpc-atalho`"" | Out-Null
    $emUso = "$env:TEMP\tpc-real\em-uso.bin"
    New-Arquivo $emUso 4MB
    $aberto = [IO.File]::Open($emUso, 'Open', 'Read', 'None')
    try {
        $esperado = [long]0; foreach ($v in $lixo.Values) { $esperado += $v }
        $medido = [long]0
        foreach ($i in Get-ItensLimpeza -Tarefas @($TTasks | Where-Object { $ids -contains $_.Id })) { if ($i.Medido) { $medido += $i.Tamanho } }
        Conferir 'o tamanho medido antes inclui o que foi plantado' ($medido -ge $esperado) "medido $medido, plantado $esperado"
        Invoke-TTasks -Ids $ids -Label 'Teste real: limpeza'
        $liberado = [long]$Global:TotalFreed
        foreach ($c in $lixo.Keys) { Conferir "sumiu: $(Split-Path $c -Leaf)" (-not (Test-Path -LiteralPath $c)) }
        foreach ($c in $ficam) { Conferir "ficou: $(Split-Path $c -Leaf)" (Test-Path -LiteralPath $c) }
        Conferir 'ficou: arquivo em uso' (Test-Path -LiteralPath $emUso)
        # o próprio Windows pode criar um temporário no meio: 2 MB de folga para cima
        Conferir 'o total liberado bate com o que foi plantado' ($liberado -ge $esperado -and $liberado -le $esperado + 2MB) "liberado $liberado, plantado $esperado"
    } finally { $aberto.Dispose() }
}

# ---------------------------------------------------------------- c) reparo completo
function Get-LinhasSfc([datetime]$Desde) {
    Get-Content "$env:windir\Logs\CBS\CBS.log" -ErrorAction SilentlyContinue | Where-Object {
        $_ -match '^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d).*\[SR\]' -and [datetime]$Matches[1] -ge $Desde.AddSeconds(-5) }
}
function Test-Reparo {
    $inicio = Get-Date
    $r = Invoke-ReparoCompleto -AoMudar { param($id, $fase, $etapa) Write-Host "  $id $fase $($etapa.Estado) $($etapa.Texto)" }
    $e = @{}; foreach ($x in $r.Etapas) { $e[$x.Id] = $x }
    Conferir 'as cinco etapas foram registradas' (@($r.Etapas).Count -eq 5) "resultado $($r.Resultado)"

    if ($e.saude.Estado -eq 'feito') { Conferir 'saúde do disco' $true $e.saude.Texto } else { NaoConferido 'saúde do disco' "disco virtual: $($e.saude.Texto)" }
    if ($e.ponto.Estado -eq 'feito') { Conferir 'ponto de restauração' $true }
    elseif ($servidor) { NaoConferido 'ponto de restauração' 'o Windows Server não tem Proteção do Sistema' }
    else { Conferir 'ponto de restauração' $false $e.ponto.Texto }

    # cada etapa é conferida por fora, sem usar a leitura do TurboPC
    $sr = @(Get-LinhasSfc $inicio)
    # prova: o que o Windows escreveu, sem as linhas de rotina
    $sr | Where-Object { $_ -notmatch 'Verifying|Verify complete|Beginning Verify' } | Set-Content (Join-Path $Saida 'sfc-cbs.txt') -Encoding UTF8
    $semConserto = @($sr | Where-Object { $_ -match 'Cannot repair member file' }).Count
    $consertados = @($sr | Where-Object { $_ -match 'Repairing file|Repairing corrupted file|Repaired file' }).Count
    $esperado = if ($semConserto) { 'falhou' } elseif ($consertados) { 'consertou' } else { 'feito' }
    if ($sr.Count) { Conferir 'SFC classificado como o CBS.log mostra' ($e.sfc.Estado -eq $esperado) "TurboPC: $($e.sfc.Estado) - $($e.sfc.Texto); CBS.log: $semConserto sem conserto, $consertados consertados" }
    else { NaoConferido 'SFC' "o CBS.log não tem linhas desta execução; TurboPC: $($e.sfc.Estado) - $($e.sfc.Texto)" }

    $saudeDism = & "$env:windir\System32\dism.exe" /Online /English /Cleanup-Image /CheckHealth | Out-String
    $sadia = $saudeDism -match 'No component store corruption detected'
    Conferir 'DISM classificado conforme a imagem ficou' (($e.dism.Estado -in 'feito', 'consertou') -eq $sadia) "TurboPC: $($e.dism.Estado) - $($e.dism.Texto); CheckHealth sem corrupção: $sadia"

    & "$env:windir\System32\chkdsk.exe" $env:SystemDrive /scan | Out-Null
    $codigo = $LASTEXITCODE
    Conferir 'chkdsk classificado como o código de saída' (($e.chkdsk.Estado -eq 'feito') -eq ($codigo -eq 0)) "TurboPC: $($e.chkdsk.Estado); código $codigo"

    $estados = @($e.chkdsk.Estado, $e.dism.Estado, $e.sfc.Estado)
    $possiveis = if ($estados -contains 'falhou') { @('naoconsertou') }
                 elseif ($estados -contains 'consertou') { @('consertado', 'reiniciar', 'naoconsertou') }
                 else { @('nadaerrado') }
    Conferir 'resultado final combina com as etapas' ($r.Resultado -in $possiveis) "$($r.Resultado): $($r.Proximo)"
}

# ---------------------------------------------------------------- d) sem janela
function Get-Registros { @(Get-ChildItem $Global:UndoDir -Filter *.json -ErrorAction SilentlyContinue | ForEach-Object FullName) }
function Test-Auto {
    $modo = $Global:Modes.Recomendado.Ids
    $tarefas = @($TTasks | Where-Object { $modo -contains $_.Id -and (Test-AcaoSimulavel $_) })
    $escritas = @(foreach ($t in $tarefas) { Get-EscritasDaTarefa $t })
    $original = Get-Retrato $escritas
    $antes = Get-Registros

    $saida = Invoke-TurboPs1 '-Auto -NoPause -NoRestorePoint'
    Conferir '-Auto termina com 0' ($saida -eq 0) "saída $saida"
    $novos = @(Get-Registros | Where-Object { $antes -notcontains $_ })
    Conferir '-Auto guarda um registro de desfazer' ($novos.Count -eq 1) "$($novos.Count) registro(s)"
    foreach ($t in $tarefas) {
        $x = @(Get-EstadoTarefa -Ids $t.Id)[0]
        if ($x.Estado -in 'ligado', 'parcial') { Conferir "-Auto aplicou $($t.Id)" $true $x.Estado }
        elseif ($x.Estado -eq 'desligado') { Conferir "-Auto aplicou $($t.Id)" $false $x.Estado }
        elseif ($t.Cat -ne 'Limpeza') { NaoConferido "-Auto aplicou $($t.Id)" "$($x.Estado): $($x.Motivo)" }
    }
    if ($novos.Count) {
        Undo-TRun -File $novos[0]
        $dif = @(Get-Diferencas $original (Get-Retrato $escritas))
        Conferir 'desfazer o -Auto volta tudo ao valor original' (-not $dif.Count) ($dif -join '; ')
    }

    $lista = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $raiz 'TurboPC.ps1') -List | Out-String
    Conferir '-List lista as tarefas' ($LASTEXITCODE -eq 0 -and $lista -match '(?m)^temp\s')

    $html = Join-Path $Saida 'verificar.html'
    $saida = Invoke-TurboPs1 "-Verificar -Saida `"$html`""
    Conferir '-Verificar sai com 0, 1 ou 2' ($saida -in 0, 1, 2) "saída $saida"
    Conferir '-Saida grava o relatório' ((Test-Path -LiteralPath $html) -and (Get-Content -LiteralPath $html -Raw) -match '(?i)<html')
}

# ---------------------------------------------------------------- e) .exe compilado
function Save-FotoDaJanela([IntPtr]$Janela, [string]$Arquivo) {
    Add-Type -AssemblyName System.Drawing
    if (-not ('TesteReal.Win' -as [type])) {
        Add-Type -Namespace TesteReal -Name Win -MemberDefinition @"
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
[DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
public struct RECT { public int Left, Top, Right, Bottom; }
"@
    }
    $r = New-Object TesteReal.Win+RECT
    [void][TesteReal.Win]::GetWindowRect($Janela, [ref]$r)
    $largura = $r.Right - $r.Left; $altura = $r.Bottom - $r.Top
    if ($largura -le 0 -or $altura -le 0) { return }
    $foto = New-Object Drawing.Bitmap $largura, $altura
    $g = [Drawing.Graphics]::FromImage($foto)
    $dc = $g.GetHdc()
    [void][TesteReal.Win]::PrintWindow($Janela, $dc, 2)
    $g.ReleaseHdc($dc); $g.Dispose()
    $foto.Save($Arquivo)
    # foto de uma cor só não prova que a janela desenhou
    $cores = @{}
    foreach ($x in 1..19) { foreach ($y in 1..19) { $cores[$foto.GetPixel([int]($x * $largura / 20), [int]($y * $altura / 20)).ToArgb()] = 1 } }
    $foto.Dispose()
    $cores.Count -gt 1
}
function Test-Janela {
    $dist = Join-Path $raiz 'dist'
    $exe = Join-Path $dist 'TurboPC.exe'
    if (-not (Test-Path $exe)) { Conferir 'TurboPC.exe compilado' $false 'rode build.ps1 antes'; return }

    $p = Start-Process -FilePath $exe -PassThru
    $null = $p.Handle
    $relogio = [Diagnostics.Stopwatch]::StartNew()
    do { Start-Sleep -Milliseconds 500; $p.Refresh() } until ($p.HasExited -or $p.MainWindowHandle -ne 0 -or $relogio.Elapsed.TotalSeconds -gt 90)
    if (-not [Environment]::UserInteractive -and $p.MainWindowHandle -eq 0) { NaoConferido 'janela do TurboPC.exe' 'a sessão não tem área de trabalho' }
    else {
        Conferir 'TurboPC.exe abre a janela' ($p.MainWindowHandle -ne 0) ("{0:n1} s" -f $relogio.Elapsed.TotalSeconds)
        if ($p.MainWindowHandle -ne 0) {
            Start-Sleep -Seconds 20
            $p.Refresh()
            Conferir 'é a janela do TurboPC, não uma caixa de erro' ($p.MainWindowTitle -eq 'TurboPC') "título '$($p.MainWindowTitle)'"
            Conferir 'a janela responde' $p.Responding
            $desenhou = Save-FotoDaJanela $p.MainWindowHandle (Join-Path $Saida 'janela.png')
            if ($desenhou) { Conferir 'foto da janela' $true 'janela.png' } else { NaoConferido 'foto da janela' 'o ambiente devolveu uma imagem vazia' }
            [void]$p.CloseMainWindow()
            Conferir 'a janela fecha e o programa termina' ($p.WaitForExit(30000))
        }
    }
    if (-not $p.HasExited) { $p.Kill() }

    $html = Join-Path $Saida 'verificar-exe.html'
    $saida = Invoke-ComPrazo $exe "-Verificar -Saida `"$html`""
    Conferir 'TurboPC.exe -Verificar -Saida' ($saida -in 0, 1, 2 -and (Test-Path -LiteralPath $html)) "saída $saida"

    # o nome do arquivo escolhe o modo
    foreach ($modo in 'Jogos', 'Escritorio', 'Recomendado') {
        $antes = Get-Registros
        $saida = Invoke-ComPrazo (Join-Path $dist "TurboPC-Auto-$modo.exe") '-NoPause -NoRestorePoint' 900
        $novos = @(Get-Registros | Where-Object { $antes -notcontains $_ })
        $rotulo = if ($novos.Count) { (Get-Content $novos[0] -Raw -Encoding UTF8 | ConvertFrom-Json).Label }
        Conferir "TurboPC-Auto-$modo.exe aplica o modo do nome" ($saida -eq 0 -and $rotulo -eq "Automático: $modo") "saída $saida; registro '$rotulo'"
        if ($novos.Count) { Undo-TRun -File $novos[0] }
        Start-Sleep -Seconds 2    # o nome do registro de desfazer vai até o segundo
    }
}

# ---------------------------------------------------------------- f) atualização, com fonte local
function Test-Atualizacao {
    $novo = Join-Path $raiz 'dist\TurboPC.exe'
    if (-not (Test-Path $novo)) { Conferir 'TurboPC.exe compilado' $false 'rode build.ps1 antes'; return }
    $porta = 8765
    $pasta = (New-Item -ItemType Directory -Path (Join-Path $raiz 'resultado-real-atualizacao') -Force).FullName
    $fonte = (New-Item -ItemType Directory -Path (Join-Path $pasta 'fonte') -Force).FullName
    $instalado = (New-Item -ItemType Directory -Path (Join-Path $pasta 'instalado') -Force).FullName

    # a versão antiga é o mesmo programa com número menor e a fonte trocada na compilação: o .exe publicado não tem essa porta
    $texto = [IO.File]::ReadAllText((Join-Path $raiz 'TurboPC.ps1'), [Text.Encoding]::UTF8)
    $api = 'https://api.github.com/repos/$Repo/releases/latest'
    Conferir 'o ponto de troca da fonte existe' ($texto.Contains($api))
    $texto = ($texto -replace '(?m)^\$AppVersion\s*=\s*''[\d.]+''', '$AppVersion = ''0.0.1''').Replace($api, "http://localhost:$porta/latest.json")
    $velhoPs1 = Join-Path $pasta 'velho.ps1'
    [IO.File]::WriteAllText($velhoPs1, $texto, (New-Object Text.UTF8Encoding $true))
    $exe = Join-Path $instalado 'TurboPC.exe'
    Import-Module ps2exe
    Invoke-ps2exe -inputFile $velhoPs1 -outputFile $exe -noConsole -noOutput -noError -requireAdmin -STA -x64 -version '0.0.1.0' | Out-Null
    Copy-Item $exe (Join-Path $pasta 'velho.exe') -Force
    Copy-Item $novo (Join-Path $fonte 'TurboPC.exe') -Force

    $servidorWeb = Start-Job -ArgumentList $fonte, $porta -ScriptBlock {
        param($fonte, $porta)
        $h = New-Object Net.HttpListener
        $h.Prefixes.Add("http://localhost:$porta/")
        $h.Start()
        while ($h.IsListening) {
            $c = $h.GetContext()
            $arquivo = Join-Path $fonte $c.Request.Url.AbsolutePath.TrimStart('/')
            if (Test-Path -LiteralPath $arquivo -PathType Leaf) {
                $bytes = [IO.File]::ReadAllBytes($arquivo)
                if ($arquivo -like '*.json') { $c.Response.ContentType = 'application/json' }
                $c.Response.OutputStream.Write($bytes, 0, $bytes.Length)
            } else { $c.Response.StatusCode = 404 }
            $c.Response.Close()
        }
    }
    function Publicar([string]$Digest) {
        @{ tag_name = 'v2.0.0'; body = ''; html_url = "http://localhost:$porta/"
           assets = @(@{ name = 'TurboPC.exe'; browser_download_url = "http://localhost:$porta/TurboPC.exe"; size = (Get-Item $novo).Length; digest = $Digest }) } |
            ConvertTo-Json -Depth 4 | Set-Content (Join-Path $fonte 'latest.json') -Encoding ASCII
    }
    try {
        Start-Sleep -Seconds 3
        $hashVelho = (Get-FileHash $exe).Hash
        $hashNovo = (Get-FileHash $novo).Hash

        Publicar "sha256:$('0' * 64)"
        $saida = Invoke-ComPrazo $exe '-Atualizar' 180
        Conferir 'arquivo diferente do publicado não troca nada' ($saida -eq 1 -and (Get-FileHash $exe).Hash -eq $hashVelho) "saída $saida"

        Publicar "sha256:$hashNovo"
        $saida = Invoke-ComPrazo $exe '-Atualizar' 180
        Conferir 'a versão menor reconhece a maior e atualiza' ($saida -eq 0) "saída $saida"
        Conferir 'o arquivo foi trocado' ((Get-FileHash $exe).Hash -eq $hashNovo) "versão $((Get-Item $exe).VersionInfo.FileVersion)"
        Conferir 'o antigo fica como .old até a próxima abertura' (Test-Path "$exe.old")
        $saida = Invoke-ComPrazo $exe '-List' 180
        Conferir 'o novo abre e apaga o .old' ($saida -eq 0 -and -not (Test-Path "$exe.old")) "saída $saida"
    } finally { Stop-Job $servidorWeb; Remove-Job $servidorWeb -Force }
}

# ----------------------------------------------------------------
try {
    switch ($Grupo) {
        'chaves' { Test-Chaves } 'limpeza' { Test-Limpeza } 'reparo' { Test-Reparo }
        'auto' { Test-Auto } 'janela' { Test-Janela } 'atualizacao' { Test-Atualizacao }
    }
} catch { Conferir "grupo $Grupo interrompido" $false "$($_.Exception.Message) em $($_.InvocationInfo.ScriptLineNumber)" }

$passou = @($script:Notas | Where-Object { $_.Estado -eq 'passou' }).Count
$falhou = @($script:Notas | Where-Object { $_.Estado -eq 'FALHOU' })
$nao = @($script:Notas | Where-Object { $_.Estado -eq 'não conferido' })
$resumo = @("## Teste real: $Grupo", '', "$passou passaram, $($falhou.Count) falharam, $($nao.Count) não conferidos", '', '| Resultado | O quê | Detalhe |', '|---|---|---|') +
    @($script:Notas | ForEach-Object { "| $($_.Estado) | $($_.Nome) | $($_.Detalhe -replace '\|', '/' -replace '\s+', ' ') |" })
$resumo | Set-Content (Join-Path $Saida "resultado-$Grupo.md") -Encoding UTF8
if ($env:GITHUB_STEP_SUMMARY) { $resumo | Add-Content $env:GITHUB_STEP_SUMMARY -Encoding UTF8 }
foreach ($n in $nao) { Write-Host "::warning::não conferido: $($n.Nome) - $($n.Detalhe)" }
foreach ($n in $falhou) { Write-Host "::error::falhou: $($n.Nome) - $($n.Detalhe)" }
Write-Host "$passou passaram, $($falhou.Count) falharam, $($nao.Count) não conferidos"
# grupo em que nada passou não pode sair verde
if ($falhou.Count -or -not $passou) { exit 1 }
exit 0
