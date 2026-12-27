# Entrada final (janela 2.0 + linha de comando), versão e atualização. Nada é baixado: fontes simuladas.

$raizEntrada = Split-Path $PSScriptRoot -Parent
function Ler($p) { [IO.File]::ReadAllText((Join-Path $raizEntrada $p), [Text.Encoding]::UTF8) }
function Partes($texto, $pasta) { @([regex]::Matches($texto, "(?m)^#include ($pasta/\S+)") | ForEach-Object { $_.Groups[1].Value }) }

Teste 'entrada: a lista de partes da janela e do motor existe num lugar so' {
    $m = Ler 'src\TurboPC.main.ps1'
    Igual 0 @(Partes $m '(?:telas|dados|diagnostico|biblioteca)').Count
    Verdade ($m -match '(?m)^#janela TurboPC2\.main\.ps1')
    foreach ($p in 'biblioteca', 'diagnostico') { Verdade ($m -match "(?m)^#partes TurboPC2\.main\.ps1 $p") }
}

Teste 'entrada: o TurboPC.ps1 gerado tem todas as partes da janela, na versao 2.0.0' {
    $g = Ler 'TurboPC.ps1'
    $erros = $null; [void][Management.Automation.Language.Parser]::ParseInput($g, [ref]$null, [ref]$erros)
    Igual 0 @($erros).Count
    $janela = Ler 'src\TurboPC2.main.ps1'
    $faltam = @(foreach ($p in Partes $janela '\w+') {
        $linha = (Ler "src\$p") -split "`r?`n" | Where-Object { $_.Trim().Length -gt 25 -and $_ -notmatch '^\s*#' } | Select-Object -First 1
        if ($linha -and -not $g.Contains($linha)) { $p }
    })
    Igual '' ($faltam -join ',')
    Igual "`$AppVersion = '2.0.0'" (([regex]::Matches($g, '(?m)^\s*\$AppVersion\s*=\s*''[^\r\n]*') | ForEach-Object { $_.Value.Trim() -replace '\s+', ' ' }) -join '|')
    Verdade ($g -notmatch 'interface/(janela|painel|eventos)|x:Name="PanelStartup"')
}

Teste 'entrada: -List roda sem administrador e lista as tarefas' {
    $s = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $raizEntrada 'TurboPC.ps1') -List | Out-String
    Igual 0 $LASTEXITCODE
    Verdade ($s -match '(?m)^temp\s' -and $s -match 'Recomendado')
}

# ---------------- atualização
. (Join-Path $raizEntrada 'src\interface\atualizacao.ps1')

function PastaDeExe {
    $d = Join-Path $env:TEMP "turbopc-atu-$([guid]::NewGuid().ToString('N'))"
    [void][IO.Directory]::CreateDirectory($d)
    foreach ($n in 'TurboPC.exe', 'TurboPC-Auto-Jogos.exe', 'outro.exe') { [IO.File]::WriteAllText((Join-Path $d $n), 'velho') }
    $d
}
function Versao($v, [string]$Digest) {
    [pscustomobject]@{ Version = $v; Url = 'http://exemplo.invalid'; Notes = ''
        Assets = @('TurboPC.exe', 'TurboPC-Auto-Jogos.exe', 'TurboPC-Auto-Escritorio.exe' | ForEach-Object { [pscustomobject]@{ Name = $_; Url = "http://exemplo.invalid/$_"; Digest = $Digest } }) }
}
$baixarNovo = { param($url, $destino) [IO.File]::WriteAllText($destino, 'novo') }

Teste 'atualizacao: versao maior troca so os .exe do TurboPC que estao na pasta' {
    $d = PastaDeExe
    try {
        $sha = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes('novo'))) -replace '-'
        $info = Versao '2.1.0' "sha256:$sha"
        $alvos = @(Get-AlvosDaAtualizacao $info $d)
        Igual 'TurboPC.exe,TurboPC-Auto-Jogos.exe' (($alvos.Name | Sort-Object) -join ',')
        $r = Update-Executaveis $info $alvos -Baixar $baixarNovo
        Verdade $r.Ok
        Igual 2 $r.Trocados
        foreach ($n in $alvos.Name) { Igual 'novo' ([IO.File]::ReadAllText((Join-Path $d $n))); Igual 'velho' ([IO.File]::ReadAllText((Join-Path $d "$n.old"))) }
        Igual 'velho' ([IO.File]::ReadAllText((Join-Path $d 'outro.exe')))
        Verdade (-not (Test-Path (Join-Path $d 'TurboPC-Auto-Escritorio.exe')))
        Remove-SobraDeAtualizacao $d
        Igual 0 @(Get-ChildItem $d -Filter *.old).Count
    } finally { Remove-Item $d -Recurse -Force }
}

Teste 'atualizacao: arquivo diferente do publicado ou download que falha nao troca nada' {
    foreach ($caso in @{ Digest = "sha256:$('0' * 64)"; Baixar = $baixarNovo }, @{ Digest = ''; Baixar = { param($url, $destino) if ($url -match 'Jogos') { throw 'caiu a rede' } [IO.File]::WriteAllText($destino, 'novo') } }) {
        $d = PastaDeExe
        try {
            $info = Versao '2.1.0' $caso.Digest
            $r = Update-Executaveis $info @(Get-AlvosDaAtualizacao $info $d) -Baixar $caso.Baixar
            Verdade (-not $r.Ok)
            Verdade $r.Texto
            Igual 'velho,velho' ((@('TurboPC.exe', 'TurboPC-Auto-Jogos.exe') | ForEach-Object { [IO.File]::ReadAllText((Join-Path $d $_)) }) -join ',')
            Igual 0 @(Get-ChildItem $d -Filter *.new).Count
        } finally { Remove-Item $d -Recurse -Force }
    }
}

Teste 'atualizacao: so e nova se o numero for maior' {
    Verdade (Test-VersaoNova (Versao '2.0.1') '2.0.0')
    Verdade (Test-VersaoNova (Versao '10.0.0') '2.0.0')
    foreach ($v in '2.0.0', '1.11.0', 'x', '') { Verdade (-not (Test-VersaoNova (Versao $v) '2.0.0')) }
    Verdade (-not (Test-VersaoNova $null '2.0.0'))
}

Teste 'atualizacao: codigo de saida 0 quando atualiza ou ja esta em dia, 1 quando nao consegue' {
    $d = PastaDeExe
    try {
        function Write-Host { }
        Igual 0 (Invoke-ModoAtualizar -Atual '2.0.0' -Pasta $d -Compilado $true -Procurar { Versao '2.0.0' })
        Igual 1 (Invoke-ModoAtualizar -Atual '2.0.0' -Pasta $d -Compilado $true -Procurar { $null })
        Igual 1 (Invoke-ModoAtualizar -Atual '2.0.0' -Pasta $d -Compilado $true -Procurar { Versao '2.1.0' } -Baixar { throw 'x' })
        Igual 0 (Invoke-ModoAtualizar -Atual '2.0.0' -Pasta $d -Compilado $true -Procurar { Versao '2.1.0' } -Baixar $baixarNovo)
        Igual 'novo' ([IO.File]::ReadAllText((Join-Path $d 'TurboPC.exe')))
    } finally { Remove-Item $d -Recurse -Force }
}

Teste 'icone: quatro tamanhos, azul chapado das telas e raio branco' {
    Add-Type -AssemblyName System.Drawing
    $b = [IO.File]::ReadAllBytes((Join-Path $raizEntrada 'TurboPC.ico'))
    Igual 4 ([BitConverter]::ToUInt16($b, 4))
    $tamanhos = foreach ($i in 0..3) {
        $e = 6 + 16 * $i
        $ms = New-Object IO.MemoryStream (, [byte[]]$b[([BitConverter]::ToUInt32($b, $e + 12))..([BitConverter]::ToUInt32($b, $e + 12) + [BitConverter]::ToUInt32($b, $e + 8) - 1)])
        $bmp = New-Object Drawing.Bitmap $ms
        $bmp.Width
        $cores = @{}
        foreach ($x in 0..($bmp.Width - 1)) { foreach ($y in 0..($bmp.Height - 1)) { $p = $bmp.GetPixel($x, $y); if ($p.A -eq 255) { $cores["$($p.R),$($p.G),$($p.B)"]++ } } }
        $duas = @($cores.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 2 | ForEach-Object Key | Sort-Object)
        Igual '0,95,184|255,255,255' ($duas -join '|')
        $bmp.Dispose(); $ms.Dispose()
    }
    Igual '256,48,32,16' ($tamanhos -join ',')
}

Teste 'teste real: recusa rodar fora do GitHub Actions' {
    $antes = $env:GITHUB_ACTIONS
    try {
        foreach ($v in $null, 'false', '1') {
            $env:GITHUB_ACTIONS = $v
            $s = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'real\rodar-real.ps1') -Grupo chaves 2>&1 | Out-String
            Igual 3 $LASTEXITCODE
            Verdade ($s -match 'só roda no GitHub Actions')
        }
    } finally { $env:GITHUB_ACTIONS = $antes }
}

Teste 'atualização: troca que falha no meio devolve o .exe antigo' {
    $texto = [IO.File]::ReadAllText((Join-Path $raiz 'src\interface\atualizacao.ps1'), [Text.Encoding]::UTF8)
    . ([scriptblock]::Create($texto))
    $pasta = Join-Path ([IO.Path]::GetTempPath()) "tpc-troca-$PID"
    $null = New-Item -ItemType Directory -Path $pasta -Force
    try {
        [IO.File]::WriteAllText("$pasta\TurboPC.exe", 'antigo')
        # o arquivo novo some antes da troca: a segunda renomeação falha
        $info = @{ Assets = @([pscustomobject]@{ Name = 'TurboPC.exe'; Url = 'x'; Digest = '' }) }
        $r = Update-Executaveis $info @(Get-Item "$pasta\TurboPC.exe") -Baixar { param($url, $destino) }
        Igual $false $r.Ok
        Verdade $r.Texto
        Igual 'antigo' ([IO.File]::ReadAllText("$pasta\TurboPC.exe"))
    } finally { Remove-Item -LiteralPath $pasta -Recurse -Force -ErrorAction SilentlyContinue }
}
