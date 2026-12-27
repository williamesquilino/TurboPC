# Junta as partes de src\ no TurboPC.ps1 e gera TurboPC.exe (interface) e TurboPC-Auto-Recomendado/Escritorio/Jogos.exe
# (sem janela), todos exigindo administrador.
# Uso: powershell -ExecutionPolicy Bypass -File build.ps1            (gera o .ps1 e compila os .exe)
#      powershell -ExecutionPolicy Bypass -File build.ps1 -SoGerar   (só gera o TurboPC.ps1)
#      powershell -ExecutionPolicy Bypass -File build.ps1 -Novo      (só gera o TurboPC2.ps1, a janela nova sozinha)
#      powershell -ExecutionPolicy Bypass -File build.ps1 -Icone     (só redesenha o TurboPC.ico)
param([switch]$SoGerar, [switch]$Novo, [switch]$Icone)
$ErrorActionPreference = 'Stop'
$root   = $PSScriptRoot
$srcDir = Join-Path $root 'src'
$nome   = if ($Novo) { 'TurboPC2' } else { 'TurboPC' }
$src    = Join-Path $root "$nome.ps1"
$out    = Join-Path $root 'dist'
$ico    = Join-Path $root 'TurboPC.ico'

# "#include caminho" puxa outra parte; a linha "# [parte] ..." do topo de cada arquivo é só descrição e fica de fora
function Expand-Part([string]$Path) {
    foreach ($line in [IO.File]::ReadAllLines($Path, [Text.Encoding]::UTF8)) {
        if ($line -match '^\s*#include\s+(\S+)\s*$') { Expand-Part (Join-Path $srcDir $Matches[1]) }
        elseif ($line -match '^#partes\s+(\S+)\s+(\S+)\s*$') {
            $pasta = $Matches[2]
            foreach ($l in [IO.File]::ReadAllLines((Join-Path $srcDir $Matches[1]), [Text.Encoding]::UTF8)) {
                if ($l -match "^\s*#include\s+($pasta/\S+)\s*$") { Expand-Part (Join-Path $srcDir $Matches[1]) }
            }
        }
        # a janela embutida usa a versão do cabeçalho, não a que ela define quando é gerada sozinha
        elseif ($line -match '^#janela\s+(\S+)\s*$') { Expand-Part (Join-Path $srcDir $Matches[1]) | Where-Object { $_ -notmatch '^\$AppVersion\s*=' } }
        elseif ($line -notmatch '^# \[parte\] ') { $line }
    }
}
# raio branco no azul de destaque das telas, chapado; PNG em 256, 48, 32 e 16 dentro do .ico
function New-Icone {
    Add-Type -AssemblyName System.Drawing
    $azul = [Drawing.Color]::FromArgb(0, 95, 184)
    $frames = foreach ($size in 256, 48, 32, 16) {
        $bmp = New-Object Drawing.Bitmap $size, $size
        $g = [Drawing.Graphics]::FromImage($bmp)
        $g.SmoothingMode = 'AntiAlias'
        $g.PixelOffsetMode = 'HighQuality'
        $g.Clear([Drawing.Color]::Transparent)
        $s = $size / 256.0
        $r = 96 * $s
        $path = New-Object Drawing.Drawing2D.GraphicsPath
        $path.AddArc(0, 0, $r, $r, 180, 90)
        $path.AddArc($size - $r, 0, $r, $r, 270, 90)
        $path.AddArc($size - $r, $size - $r, $r, $r, 0, 90)
        $path.AddArc(0, $size - $r, $r, $r, 90, 90)
        $path.CloseFigure()
        $pincel = New-Object Drawing.SolidBrush $azul
        $g.FillPath($pincel, $path)
        $raio = [Drawing.PointF[]]@(foreach ($p in @((150, 28), (62, 144), (120, 144), (102, 228), (194, 106), (134, 106))) {
            New-Object Drawing.PointF (($p[0] * $s), ($p[1] * $s)) })
        $g.FillPolygon([Drawing.Brushes]::White, $raio)
        $pincel.Dispose(); $g.Dispose()
        $ms = New-Object IO.MemoryStream
        $bmp.Save($ms, [Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        [pscustomobject]@{ Size = $size; Bytes = $ms.ToArray() }
    }
    $fs = [IO.File]::Create($ico)
    $bw = New-Object IO.BinaryWriter $fs
    $bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$frames.Count)
    $offset = 6 + 16 * $frames.Count
    foreach ($f in $frames) {
        $dim = if ($f.Size -ge 256) { 0 } else { $f.Size }
        $bw.Write([byte]$dim); $bw.Write([byte]$dim); $bw.Write([byte]0); $bw.Write([byte]0)
        $bw.Write([uint16]1); $bw.Write([uint16]32)
        $bw.Write([uint32]$f.Bytes.Length); $bw.Write([uint32]$offset)
        $offset += $f.Bytes.Length
    }
    foreach ($f in $frames) { $bw.Write($f.Bytes) }
    $bw.Close()
}
if ($Icone) { New-Icone; 'TurboPC.ico gerado'; return }

$banner = '# ARQUIVO GERADO pelo build.ps1 a partir da pasta src\. Não edite aqui: edite os arquivos em src\ e rode o build.'
$lines  = @($banner) + @(Expand-Part (Join-Path $srcDir "$nome.main.ps1"))
$text   = ($lines -join "`r`n") + "`r`n"
$errs   = $null
[void][Management.Automation.Language.Parser]::ParseInput($text, [ref]$null, [ref]$errs)
if ($errs) { throw "O $nome.ps1 gerado tem erro de sintaxe na linha $($errs[0].Extent.StartLineNumber): $($errs[0].Message)" }
# o PowerShell 5.1 precisa de UTF-8 com BOM para os acentos
[IO.File]::WriteAllText($src, $text, (New-Object Text.UTF8Encoding $true))
"$nome.ps1 gerado: $($lines.Count) linhas"
if ($SoGerar -or $Novo) { return }   # a 2.0 ainda não tem .exe
New-Item -ItemType Directory -Path $out -Force | Out-Null

New-Icone

Import-Module ps2exe
# versão vem do próprio TurboPC.ps1 ($AppVersion), para não ter dois lugares para trocar
$appVersion = [regex]::Match($text, "\`$AppVersion\s*=\s*'(\d+\.\d+\.\d+)'").Groups[1].Value
if (-not $appVersion) { throw 'Não achei $AppVersion no TurboPC.ps1' }
$common = @{
    inputFile   = $src
    iconFile    = $ico
    requireAdmin = $true
    STA         = $true
    x64         = $true
    title       = 'TurboPC'
    description = 'Otimizador para Windows 10/11'
    product     = 'TurboPC'
    version     = "$appVersion.0"
    copyright   = "(c) $(Get-Date -Format yyyy) William Silva Esquilino"
    company     = 'William Silva Esquilino'
}
Invoke-ps2exe @common -outputFile (Join-Path $out 'TurboPC.exe') -noConsole -noOutput -noError
# o nome do arquivo define o perfil do modo automático (ver início do TurboPC.ps1)
Remove-Item (Join-Path $out 'TurboPC-Auto.exe') -ErrorAction SilentlyContinue
Invoke-ps2exe @common -outputFile (Join-Path $out 'TurboPC-Auto-Recomendado.exe')
Invoke-ps2exe @common -outputFile (Join-Path $out 'TurboPC-Auto-Escritorio.exe')
Invoke-ps2exe @common -outputFile (Join-Path $out 'TurboPC-Auto-Jogos.exe')
Get-ChildItem $out -Filter *.exe | Format-Table Name, @{n='KB';e={[int]($_.Length/1KB)}} -AutoSize
