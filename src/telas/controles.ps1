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
    param($Icone, [string]$Texto, [string]$Dica, [Windows.UIElement]$Direita, [string]$CorIcone = 'Texto')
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
    if ($Dica) { $t.ToolTip = $Dica; $t.HorizontalAlignment = 'Left' }
    [Windows.Controls.Grid]::SetColumn($t, 1)
    [void]$g.Children.Add($t)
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
