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

function New-JanelaMontada {
    Register-TelasExemplo; $j = New-Janela -SemMovimento
    $j.Content.Measure((New-Object Windows.Size 960, 640)); $j.Content.Arrange((New-Object Windows.Rect 0, 0, 960, 640)); $j.Content.UpdateLayout()
    $j
}
function Get-Caixa($Elemento, $Base) { $Elemento.TransformToAncestor($Base).TransformBounds((New-Object Windows.Rect (New-Object Windows.Size $Elemento.ActualWidth, $Elemento.ActualHeight))) }

Teste 'conteudo rola ate a borda da janela e o respiro fica no fim' {
    $j = New-JanelaMontada; Show-Tela 'reparar'; $j.Content.UpdateLayout()
    $rolagem = $UI.Conteudo
    Igual 640 (Get-Caixa $rolagem $j.Content).Bottom
    $areaVisivel = $rolagem.Template.FindName('PART_ScrollContentPresenter', $rolagem)
    Igual 640 (Get-Caixa $areaVisivel $j.Content).Bottom
    Igual 24 $rolagem.Content.Margin.Bottom
    $barra = $rolagem.Template.FindName('PART_VerticalScrollBar', $rolagem)
    Igual 45 (Get-Caixa $barra $j.Content).Top; Igual 640 (Get-Caixa $barra $j.Content).Bottom
}
Teste 'botoes da janela na mesma linha do titulo, ate a borda de cima e da direita' {
    $j = New-JanelaMontada
    $meio = { param($e) $c = Get-Caixa $e $j.Content; ($c.Top + $c.Bottom) / 2 }
    foreach ($n in 'BotaoMenu', 'BotaoTema', 'BotaoMinimizar', 'BotaoMaximizar', 'BotaoFechar') { Igual 22 (& $meio $UI[$n]) }
    foreach ($n in 'BotaoMinimizar', 'BotaoMaximizar', 'BotaoFechar') { Igual 0 (Get-Caixa $UI[$n] $j.Content).Top; Igual 44 (Get-Caixa $UI[$n] $j.Content).Height }
    Igual 960 (Get-Caixa $UI.BotaoFechar $j.Content).Right
}
Teste 'maximizada ocupa a area de trabalho, sem cobrir a barra de tarefas' {
    # pergunta à própria janela (sem mostrá-la) o tamanho máximo que ela informa ao Windows
    Register-TelasExemplo; $j = New-Janela -SemMovimento
    $j.WindowStartupLocation = 'Manual'; $j.Left = 0; $j.Top = 0
    $h = (New-Object Windows.Interop.WindowInteropHelper $j).EnsureHandle()
    if (-not ('TesteUser32' -as [type])) {
        $modulo = [AppDomain]::CurrentDomain.DefineDynamicAssembly((New-Object Reflection.AssemblyName 'TesteUser32'), 'Run').DefineDynamicModule('TesteUser32')
        $tipo = $modulo.DefineType('TesteUser32', 'Public')
        $m = $tipo.DefinePInvokeMethod('SendMessageW', 'user32.dll', 'Public,Static,PinvokeImpl', 'Standard', [IntPtr], [type[]]@([IntPtr], [int], [IntPtr], [IntPtr]), 'Winapi', 'Unicode')
        $m.SetImplementationFlags('PreserveSig')
        [void]$tipo.CreateType()
    }
    $info = [Runtime.InteropServices.Marshal]::AllocHGlobal(40)
    try {
        foreach ($i in 0..9) { [Runtime.InteropServices.Marshal]::WriteInt32($info, 4 * $i, 0) }
        [void]('TesteUser32' -as [type])::SendMessageW($h, 0x24, [IntPtr]::Zero, $info)
        $v = foreach ($p in 8, 12, 16, 20, 24, 28) { [Runtime.InteropServices.Marshal]::ReadInt32($info, $p) }
    } finally { [Runtime.InteropServices.Marshal]::FreeHGlobal($info); $j.Close() }
    $area = [Windows.SystemParameters]::WorkArea
    $escala = [Windows.Forms.Screen]::PrimaryScreen.Bounds.Width / [Windows.SystemParameters]::PrimaryScreenWidth
    $cheia = $area.Height -eq [Windows.SystemParameters]::PrimaryScreenHeight
    Igual ([math]::Round($area.Width * $escala)) $v[0]
    Igual ([math]::Round($area.Height * $escala) - [int]$cheia) $v[1]
    Igual ([math]::Round($area.X * $escala)) $v[2]
    Igual ([math]::Round($area.Y * $escala)) $v[3]
    Igual ([int](960 * $escala)) $v[4]; Igual ([int](640 * $escala)) $v[5]
}

Teste 'menu comeca fechado, abre com 204 e fecha com 56' {
    Register-TelasExemplo; $null = New-Janela -SemMovimento
    Igual 56 $UI.Menu.Width
    Set-Menu $true; Igual 204 $UI.Menu.Width
    Set-Menu $false; Igual 56 $UI.Menu.Width
}
Teste 'Esc fecha o menu aberto' {
    Register-TelasExemplo; $null = New-Janela -SemMovimento
    Set-Menu $true
    Verdade (Invoke-Tecla 'Escape'); Igual 56 $UI.Menu.Width
    Igual $false (Invoke-Tecla 'Escape')
}
Teste 'botoes so de icone tem dica e nome' {
    Register-TelasExemplo; $j = New-Janela -SemMovimento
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
    Register-TelasExemplo; $null = New-Janela -SemMovimento
    Igual 'Visible' $UI.Ponto.Visibility
    Set-PontoReparar $false; Igual 'Collapsed' $UI.Ponto.Visibility
}
