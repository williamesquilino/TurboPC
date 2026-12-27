# Temperatura do processador e instalação do leitor: tudo injetado, nada é baixado, executado ou instalado

Add-Type -AssemblyName System.IO.Compression.FileSystem
$raizT = Join-Path $env:TEMP "turbopc-temp-$([guid]::NewGuid().ToString('N'))"
[void][IO.Directory]::CreateDirectory("$raizT\zip\de")
[IO.File]::WriteAllText("$raizT\zip\LibreHardwareMonitorLib.dll", 'x')
[IO.File]::WriteAllText("$raizT\zip\HidSharp.dll", 'x')
[IO.File]::WriteAllText("$raizT\zip\LibreHardwareMonitor.exe", 'x')
[IO.File]::WriteAllText("$raizT\zip\de\outra.dll", 'x')
[IO.Compression.ZipFile]::CreateFromDirectory("$raizT\zip", "$raizT\lhm.zip")

function Novo-Ambiente([hashtable]$Troca = @{}) {
    $log = New-Object Collections.ArrayList
    $mundo = @{ PawnIO = $false; Zip = "$raizT\lhm.zip"; Log = $log; Pasta = "$raizT\$([guid]::NewGuid().ToString('N'))" }
    foreach ($k in $Troca.Keys) { $mundo[$k] = $Troca[$k] }
    $mundo.P = @{
        Confirmado = $true; Pasta = $mundo.Pasta
        Baixar = { param($url, $destino)
            [void]$mundo.Log.Add("baixar $url")
            if ($url -like '*.zip') { Copy-Item $mundo.Zip $destino } else { [IO.File]::WriteAllText($destino, 'setup') }
        }.GetNewClosure()
        Executar = { param($arquivo, $argumentos)
            [void]$mundo.Log.Add("executar $(Split-Path $arquivo -Leaf) $argumentos")
            $mundo.PawnIO = $argumentos -like '-install*'
            0
        }.GetNewClosure()
        Hash = { param($arquivo) if ($arquivo -like '*.zip') { $Global:Leitor.Zip.Sha256 } else { $Global:Leitor.Setup.Sha256 } }
        Assinatura = { 'Valid' }
        PawnIOInstalado = { $mundo.PawnIO }.GetNewClosure()
        Anticheat = { }
        EhAdmin = { $true }
    }
    $mundo
}
function Instalar($m) { $p = $m.P; Install-LeitorTemperatura @p }
function Remover($m) { $p = $m.P; Uninstall-LeitorTemperatura -Pasta $p.Pasta -Executar $p.Executar -Hash $p.Hash -PawnIOInstalado $p.PawnIOInstalado -EhAdmin $p.EhAdmin }
function Executados($m) { @($m.Log | Where-Object { $_ -like 'executar*' }) }

Teste 'leitor: enderecos oficiais, versoes fixas e SHA-256 do pedido' {
    Igual 'https://github.com/namazso/PawnIO.Setup/releases/download/2.2.0/PawnIO_setup.exe' $Global:Leitor.Setup.Url
    Igual '1F519A22E47187F70A1379A48CA604981C4FCF694F4E65B734AAA74A9FBA3032' $Global:Leitor.Setup.Sha256
    Igual 'https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/releases/download/v0.9.6/LibreHardwareMonitor.zip' $Global:Leitor.Zip.Url
    Igual '086D9F1B5A99E643EDC2CFAAAC16051685B551E4C5AC0B32A57C58C0E529C001' $Global:Leitor.Zip.Sha256
    Verdade ($Global:PastaLeitor.StartsWith($env:ProgramFiles))
}

Teste 'leitor: sem -Confirmado nada acontece e o texto avisa em palavras simples' {
    $m = Novo-Ambiente; $m.P.Confirmado = $false
    $r = Instalar $m
    Verdade (-not $r.Ok); Verdade $r.PrecisaConfirmar
    foreach ($palavra in 'leitor de sensores', 'remover', 'anticheat') { Verdade ($r.Texto -match $palavra) }
    Igual 0 $m.Log.Count; Verdade (-not (Test-Path $m.Pasta))
}

Teste 'leitor: instala, com os argumentos certos, so as DLL da raiz do zip' {
    $m = Novo-Ambiente
    $r = Instalar $m
    Verdade $r.Ok
    Igual 'executar PawnIO_setup.exe -install -silent' ((Executados $m) -join ';')
    Verdade (Test-Path "$($m.Pasta)\LibreHardwareMonitorLib.dll")
    Verdade (Test-Path "$($m.Pasta)\HidSharp.dll")
    Verdade (Test-Path "$($m.Pasta)\leitor.ps1")
    Verdade (-not (Test-Path "$($m.Pasta)\LibreHardwareMonitor.exe"))
    Verdade (-not (Test-Path "$($m.Pasta)\outra.dll"))
    Verdade (-not (Test-Path "$($m.Pasta)\de"))
    $antes = $m.Log.Count
    Verdade (Instalar $m).Ok
    Igual $antes $m.Log.Count
}

Teste 'leitor: hash ou assinatura que nao conferem nao rodam nada e nao deixam sobra' {
    foreach ($troca in @(@{ Hash = { 'A' * 64 } }, @{ Assinatura = { 'NotSigned' } }, @{ Baixar = { throw 'sem internet' } })) {
        $m = Novo-Ambiente
        foreach ($k in $troca.Keys) { $m.P[$k] = $troca[$k] }
        $r = Instalar $m
        Verdade (-not $r.Ok)
        Igual 0 (Executados $m).Count
        Verdade (-not (Test-Path $m.Pasta))
    }
}

Teste 'leitor: recusa sem administrador e com anticheat, ou se nao der para conferir' {
    foreach ($troca in @(@{ EhAdmin = { $false } }, @{ Anticheat = { 'vgk' } }, @{ Anticheat = { throw 'x' } })) {
        $m = Novo-Ambiente
        foreach ($k in $troca.Keys) { $m.P[$k] = $troca[$k] }
        Verdade (-not (Instalar $m).Ok)
        Igual 0 $m.Log.Count
    }
}

Teste 'leitor: anticheats reconhecidos pelo nome' {
    foreach ($n in 'vgk', 'vgc', 'FACEIT', 'FACEITService', 'EasyAntiCheat', 'EasyAntiCheat_EOS', 'BEService') { Verdade (Test-NomeAnticheat $n) }
    foreach ($n in 'PawnIO', 'vgauth', 'Steam') { Verdade (-not (Test-NomeAnticheat $n)) }
}

Teste 'leitor: PawnIO de outro programa e usado e nunca removido' {
    $m = Novo-Ambiente @{ PawnIO = $true }
    Verdade (Instalar $m).Ok
    Igual 0 (Executados $m).Count
    Verdade (-not @($m.Log | Where-Object { $_ -like '*PawnIO*' }).Count)
    $r = Remover $m
    Verdade $r.Ok; Verdade ($r.Texto -match 'outro programa')
    Igual 0 (Executados $m).Count
    Verdade (-not (Test-Path $m.Pasta))
}

Teste 'leitor: remove o que instalou e avisa do servico ate reiniciar' {
    $m = Novo-Ambiente
    [void](Instalar $m)
    $r = Remover $m
    Verdade $r.Ok; Verdade ($r.Texto -match 'reiniciar')
    Igual 'executar PawnIO_setup.exe -uninstall -silent' (Executados $m)[1]
    Verdade (-not (Test-Path $m.Pasta))
}

Teste 'leitor: se a remocao falha, a pasta fica para tentar de novo' {
    $m = Novo-Ambiente
    [void](Instalar $m)
    $m.P.Executar = { 1 }
    Verdade (-not (Remover $m).Ok)
    Verdade (Test-Path "$($m.Pasta)\PawnIO_setup.exe")
}

# ---------------- leitura

function Saida([double[]]$Temps, [string]$Nome = 'AMD Ryzen 7 5700X', $Limite) {
    "N|$Nome"
    foreach ($t in $Temps) { 'T|' + $t.ToString([Globalization.CultureInfo]::InvariantCulture) }
    if ($Limite) { "L|$Limite" }
}
function Ler-Cpu([string[]]$Linhas) { Get-TemperaturaCpu -Instalado { $true } -Ler { $Linhas }.GetNewClosure() }

Teste 'cpu: media de pelo menos 5 leituras, zero nao conta' {
    $r = Ler-Cpu (Saida 85, 86.5, 86, 86.5, 85.5, 0)
    Igual 85.9 $r.Media; Igual 5 $r.Amostras; Igual 90 $r.Limite; Verdade (-not $r.PrecisaDriver)
    Igual $null (Ler-Cpu (Saida 99, 99, 99, 99, 0, 0)).Media
    Igual $null (Ler-Cpu @()).Media
}

Teste 'cpu: sem o leitor nao le e continua precisando do driver' {
    $r = Get-TemperaturaCpu -Instalado { $false } -Ler { throw 'não era para ler' }
    Verdade $r.PrecisaDriver; Igual $null $r.Media
}

Teste 'cpu: faixas usam o limite do processador quando conhecido' {
    Igual 'certo' (Get-FaixaCpu 84.9 90); Igual 'atencao' (Get-FaixaCpu 85 90); Igual 'urgente' (Get-FaixaCpu 90 90)
    Igual 'atencao' (Get-FaixaCpu 94.9 $null); Igual 'urgente' (Get-FaixaCpu 95 $null)
    Igual 'atencao' (Get-FaixaCpu 96 100); Igual 'atencao' (Get-FaixaCpu 84 89)
    Igual 90 (Get-LimiteCpu 'AMD Ryzen 7 5700X 8-Core'); Igual 95 (Get-LimiteCpu 'AMD Ryzen 5 5600X'); Igual 89 (Get-LimiteCpu 'AMD Ryzen 7 7800X3D')
    Igual $null (Get-LimiteCpu 'Processador Qualquer')
    Igual 100 (Ler-Cpu (Saida 70, 70, 70, 70, 70 'Intel Core i5' 100)).Limite
}

function Temp-Com($Cpu) {
    $v = $Global:Verificacoes | Where-Object { $_.Id -eq 'temperatura' }
    & $v.Avaliar @{ Placa = 50; Discos = @(); LimiteCpu = @{ Flags = 0; Eventos = 0 }; Processador = $Cpu }
}

Teste 'temperatura: processador quente vira achado com o numero' {
    $r = Temp-Com (Ler-Cpu (Saida 86, 86, 86, 86, 86))
    Igual 'atencao' $r.Estado; Verdade ($r.Texto -match 'Processador quente: 86 °C'); Igual 86 $r.Dados.Processador.Media; Verdade (-not $r.Dados.PrecisaDriver)
    Igual 'urgente' (Temp-Com (Ler-Cpu (Saida 91, 91, 91, 91, 91))).Estado
    Igual 'certo' (Temp-Com (Ler-Cpu (Saida 60, 60, 60, 60, 60))).Estado
    $pouco = Temp-Com (Ler-Cpu (Saida 99, 99))
    Igual 'certo' $pouco.Estado; Igual $null $pouco.Dados.Processador
}

Teste 'limitecpu: a temperatura entra como prova, e no limite ja aponta sozinha' {
    $base = @{ Cpu = @{ Media = 70; Dpc = 0; Interrupcao = 0 }; Velocidade = @{ SobCarga = 70; Limite = $false }; Eventos = @{ Disco = 0; LimiteCpu = 0 } }
    $c = @(Get-CausasLentidao -Medicao ($base + @{ Temperatura = @{ Media = 86.4; Limite = 90 } })) | Where-Object { $_.Id -eq 'limitecpu' }
    Verdade (($c.Provas -join ' ') -match '86 °C.*limite 90')
    $base.Velocidade.SobCarga = 100
    $c = @(Get-CausasLentidao -Medicao ($base + @{ Temperatura = @{ Media = 91; Limite = 90 } })) | Where-Object { $_.Id -eq 'limitecpu' }
    Igual 'possivel' $c.Confianca
    Igual 0 @(Get-CausasLentidao -Medicao ($base + @{ Temperatura = @{ Media = 86; Limite = 90 } })).Count
    Igual 0 @(Get-CausasLentidao -Medicao ($base + @{ Temperatura = @{ Media = $null; Limite = 90 } })).Count
}

Teste 'o script do leitor e PowerShell valido' {
    $erros = $null
    [void][Management.Automation.Language.Parser]::ParseInput($Global:ScriptLeitor, [ref]$null, [ref]$erros)
    Igual 0 @($erros).Count
}

Teste 'o resolvedor de DLL do leitor nao chama comando nenhum (chamaria a si mesmo ate estourar)' {
    $ast = [Management.Automation.Language.Parser]::ParseInput($Global:ScriptLeitor, [ref]$null, [ref]$null)
    $resolvedor = $ast.Find({ param($n) $n -is [Management.Automation.Language.ScriptBlockExpressionAst] }, $true)
    Igual 0 @($resolvedor.ScriptBlock.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true)).Count
}

Remove-Item -LiteralPath $raizT -Recurse -Force -ErrorAction SilentlyContinue
