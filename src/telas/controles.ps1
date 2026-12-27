# [parte] Peças das telas: ícone, botão, chave, cartão, linha, girador e movimento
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
