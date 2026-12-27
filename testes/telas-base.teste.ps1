# Base visual da 2.0: temas, ícones, controles e navegação. Não abre janela na tela e não altera o PC.
$raizTelas = Join-Path (Split-Path $PSScriptRoot) 'src\telas'
$partesTelas = 'tema', 'icones', 'controles', 'janela', 'previa'
foreach ($p in $partesTelas) { $f = Join-Path $raizTelas "$p.ps1"; if (Test-Path $f) { . $f } }
$arqEstilos = Join-Path $raizTelas 'estilos.xaml'
if (Test-Path $arqEstilos) { $EstilosXaml = [IO.File]::ReadAllText($arqEstilos) }

$chavesTema = 'Janela','Fundo','Cartao','Linha','Texto','Texto2','Azul','SobreAzul','Selecao','Borda','Erro','Alerta','Certo','Barra'
function Get-Contraste([string]$a, [string]$b) {
    $lum = foreach ($hex in $a, $b) {
        $c = foreach ($i in 1, 3, 5) {
            $v = [Convert]::ToInt32($hex.Substring($i, 2), 16) / 255
            if ($v -le 0.03928) { $v / 12.92 } else { [math]::Pow(($v + 0.055) / 1.055, 2.4) }
        }
        0.2126 * $c[0] + 0.7152 * $c[1] + 0.0722 * $c[2]
    }
    ([math]::Max($lum[0], $lum[1]) + 0.05) / ([math]::Min($lum[0], $lum[1]) + 0.05)
}

Teste 'temas tem as 14 chaves' {
    foreach ($n in 'claro', 'escuro') { Igual (($chavesTema | Sort-Object) -join ',') (((Get-Tema -Nome $n).Keys | Sort-Object) -join ',') }
}
Teste 'azul de cada tema' { Igual '#005FB8' (Get-Tema claro).Azul; Igual '#60CDFF' (Get-Tema escuro).Azul }
Teste 'contraste minimo de 4,5' {
    foreach ($n in 'claro', 'escuro') {
        $t = Get-Tema $n
        foreach ($k in 'Texto', 'Texto2', 'Erro', 'Certo') { $c = Get-Contraste $t[$k] $t.Cartao; if ($c -lt 4.5) { throw "$n $k = $c" } }
        Verdade ((Get-Contraste $t.SobreAzul $t.Azul) -ge 4.5)
    }
}
Teste 'tema do Windows e claro ou escuro' { Verdade ((Get-TemaDoWindows) -in 'claro', 'escuro') }
Teste 'modo leve sem aceleracao' { Verdade (Test-ModoLeve -Nivel 0 -Animacoes $true) }
Teste 'modo leve com animacoes desligadas' { Verdade (Test-ModoLeve -Nivel 2 -Animacoes $false) }
Teste 'com aceleracao e animacoes nao e leve' { Igual $false (Test-ModoLeve -Nivel 2 -Animacoes $true) }

Teste 'todo icone usado existe' {
    $usados = foreach ($f in Get-ChildItem $raizTelas -Filter *.ps1 | Where-Object Name -ne 'icones.ps1') {
        [regex]::Matches([IO.File]::ReadAllText($f.FullName), '\b[a-z][a-z0-9_]*_(12|20)_(regular|filled)\b') | ForEach-Object Value
    }
    Verdade (@($usados).Count -gt 20)
    $faltam = @($usados | Sort-Object -Unique | Where-Object { -not $Icones.ContainsKey($_) })
    Igual '' ($faltam -join ',')
}
Teste 'icones desenham dentro da caixa de 20' {
    foreach ($n in $Icones.Keys) {
        $b = [Windows.Media.Geometry]::Parse('F1 ' + $Icones[$n]).Bounds
        if ($b.IsEmpty -or $b.Left -lt -0.1 -or $b.Top -lt -0.1 -or $b.Right -gt 20.1 -or $b.Bottom -gt 20.1) { throw "$n fora da caixa: $b" }
    }
}
Teste 'icone desconhecido da erro' { $erro = $false; try { New-Icone 'nada_20_regular' } catch { $erro = $true }; Verdade $erro }

Teste 'as 9 telas existem' {
    Register-TelasExemplo
    Igual 'inicio,reparar,limpar,desempenho,jogos,windows,programas,historico,config' ($Telas.Keys -join ',')
    foreach ($t in $Telas.Values) { Verdade $Icones.ContainsKey("$($t.Icone)_20_regular"); Verdade $Icones.ContainsKey("$($t.Icone)_20_filled") }
}
Teste 'XAML carrega em thread STA e todas as telas montam nos dois temas' {
    $rs = [runspacefactory]::CreateRunspace(); $rs.ApartmentState = 'STA'; $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript({
        param($raiz, $partes, $estilos)
        $ErrorActionPreference = 'Stop'
        foreach ($p in $partes) { . (Join-Path $raiz "$p.ps1") }
        $EstilosXaml = $estilos
        Register-TelasExemplo
        $j = New-Janela
        foreach ($tema in 'claro', 'escuro') { Set-Tema $tema; foreach ($id in @($Telas.Keys)) { Show-Tela $id; $j.Content.UpdateLayout() } }
        $j.GetType().Name
    }).AddArgument($raizTelas).AddArgument($partesTelas).AddArgument($EstilosXaml)
    try { $r = $ps.Invoke(); if ($ps.HadErrors) { throw $ps.Streams.Error[0] }; Igual 'Window' $r[0] }
    finally { $ps.Dispose(); $rs.Dispose() }
}

Teste 'menu comeca fechado, abre com 204 e fecha com 56' {
    Register-TelasExemplo; $null = New-Janela -Leve
    Igual 56 $UI.Menu.Width
    Set-Menu $true; Igual 204 $UI.Menu.Width
    Set-Menu $false; Igual 56 $UI.Menu.Width
}
Teste 'Esc fecha o menu aberto' {
    Register-TelasExemplo; $null = New-Janela -Leve
    Set-Menu $true
    Verdade (Invoke-Tecla 'Escape'); Igual 56 $UI.Menu.Width
    Igual $false (Invoke-Tecla 'Escape')
}
Teste 'botoes so de icone tem dica e nome' {
    Register-TelasExemplo; $j = New-Janela -Leve
    function Get-Botoes($e) {
        if ($e -is [Windows.Controls.Primitives.ButtonBase]) { $e }
        foreach ($f in [Windows.LogicalTreeHelper]::GetChildren($e)) { if ($f -is [Windows.DependencyObject]) { Get-Botoes $f } }
    }
    $todos = foreach ($id in @($Telas.Keys)) { Show-Tela $id; Get-Botoes $j.Content }
    foreach ($b in $todos) {
        $nome = [Windows.Automation.AutomationProperties]::GetName($b)
        if ($b.Content -is [string]) { continue }
        if (-not $nome) { throw "botao sem nome: $($b.Name)" }
    }
    foreach ($n in 'BotaoMenu', 'BotaoTema', 'BotaoMinimizar', 'BotaoMaximizar', 'BotaoFechar') { Verdade $UI[$n].ToolTip; Verdade ([Windows.Automation.AutomationProperties]::GetName($UI[$n])) }
    $b = New-Botao '' -Icone 'delete_20_regular' -Dica 'Desinstalar'
    Igual 'Desinstalar' $b.ToolTip; Igual 'Desinstalar' ([Windows.Automation.AutomationProperties]::GetName($b))
}
Teste 'botao gira, confirma e volta ao normal' {
    $b = New-Botao 'Corrigir'; $antes = $b.Content
    Set-BotaoEstado $b girando; Igual $false $b.IsEnabled
    Set-BotaoEstado $b feito; Set-BotaoEstado $b normal
    Verdade $b.IsEnabled; Verdade ([object]::ReferenceEquals($antes, $b.Content))
}
Teste 'ponto vermelho some quando nao ha problema' {
    Register-TelasExemplo; $null = New-Janela -Leve
    Igual 'Visible' $UI.Ponto.Visibility
    Set-PontoReparar $false; Igual 'Collapsed' $UI.Ponto.Visibility
}
