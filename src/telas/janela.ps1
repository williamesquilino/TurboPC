# [parte] Janela da 2.0: barra de cima, menu, registro e troca de telas
# $EstilosXaml (o conteúdo de estilos.xaml) precisa estar definido antes de New-Janela.

$Telas = [ordered]@{}
$UI = @{}

function Register-Tela {
    param([Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][string]$Nome,
          [Parameter(Mandatory)][string]$Icone, [Parameter(Mandatory)][scriptblock]$Construir)
    $Telas[$Id] = [pscustomobject]@{ Id = $Id; Nome = $Nome; Icone = $Icone; Construir = $Construir }
}

function Show-Tela([Parameter(Mandatory)][string]$Id) {
    if (-not $Telas.Contains($Id)) { throw "Tela desconhecida: $Id" }
    $App.Visita++
    $App.Tela = $Id
    foreach ($t in $Telas.Values) {
        $item = $UI.Itens[$t.Id]
        $atual = $t.Id -eq $Id
        $item.Botao.Tag = if ($atual) { 's' } else { '' }
        $tipo = if ($atual) { 'filled' } else { 'regular' }
        $cor = if ($atual) { 'Azul' } else { 'Texto' }
        $item.Caixa.Child = New-Icone "$($t.Icone)_20_$tipo" -Cor $cor
    }
    $pagina = New-Object Windows.Controls.StackPanel
    $pagina.Margin = '30,24,30,24'
    foreach ($e in @(& $Telas[$Id].Construir)) { if ($e) { [void]$pagina.Children.Add($e) } }
    $UI.Conteudo.Content = $pagina
    $UI.Conteudo.ScrollToTop()
    Start-Surgir $pagina 320
}

function Set-Menu([bool]$Aberto) {
    $App.MenuAberto = $Aberto
    Start-Animacao $UI.Menu ([Windows.FrameworkElement]::WidthProperty) $(if ($Aberto) { 204 } else { 56 }) 340
    foreach ($item in $UI.Itens.Values) {
        Start-Animacao $item.Texto ([Windows.UIElement]::OpacityProperty) $(if ($Aberto) { 1 } else { 0 }) 200
        [Windows.Controls.ToolTipService]::SetIsEnabled($item.Botao, -not $Aberto)
    }
    $nome = if ($Aberto) { 'Fechar menu' } else { 'Abrir menu' }
    $UI.BotaoMenu.ToolTip = $nome
    Set-Nome $UI.BotaoMenu $nome
}

# Devolve $true quando a tecla foi usada
function Invoke-Tecla([string]$Tecla) {
    if ($Tecla -eq 'Escape' -and $App.Confirmacao) { Close-Confirmacao; return $true }
    if ($Tecla -eq 'Escape' -and $App.MenuAberto) { Set-Menu $false; return $true }
    $false
}

function Set-PontoReparar([bool]$Problema) {
    $UI.Ponto.Visibility = if ($Problema) { 'Visible' } else { 'Collapsed' }
}

function New-ItemDoMenu($Tela) {
    $b = New-Object Windows.Controls.Button
    $b.SetResourceReference([Windows.FrameworkElement]::StyleProperty, 'ItemMenu')
    $g = New-Object Windows.Controls.Grid
    $g.Width = 188; $g.HorizontalAlignment = 'Left'
    $caixa = New-Object Windows.Controls.Border
    $caixa.Width = 20; $caixa.Height = 20; $caixa.Margin = '10,0,0,0'; $caixa.HorizontalAlignment = 'Left'; $caixa.VerticalAlignment = 'Center'
    $texto = New-Texto $Tela.Nome
    $texto.Margin = '46,0,0,0'; $texto.Opacity = 0
    [void]$g.Children.Add($caixa)
    [void]$g.Children.Add($texto)
    if ($Tela.Id -eq 'reparar') {
        $ponto = New-Object Windows.Shapes.Ellipse
        $ponto.Width = 8; $ponto.Height = 8; $ponto.Margin = '25,6,0,0'
        $ponto.HorizontalAlignment = 'Left'; $ponto.VerticalAlignment = 'Top'
        $ponto.SetResourceReference([Windows.Shapes.Shape]::FillProperty, 'Erro')
        [void]$g.Children.Add($ponto)
        $UI.Ponto = $ponto
    }
    $b.Content = $g
    Set-Nome $b $Tela.Nome
    $b.ToolTip = $Tela.Nome
    [Windows.Controls.ToolTipService]::SetPlacement($b, 'Right')
    [Windows.Controls.ToolTipService]::SetInitialShowDelay($b, 100)
    $b.Uid = $Tela.Id
    $b.add_Click({ Show-Tela $this.Uid })
    $UI.Itens[$Tela.Id] = @{ Botao = $b; Caixa = $caixa; Texto = $texto }
    $b
}

# Cantos arredondados pelo próprio Windows 11. No Windows 10 a borda externa fica reta.
function Set-CantoDaJanela($Alvo) {
    if ([Environment]::OSVersion.Version.Build -lt 22000) { return }
    $nome = New-Object Reflection.AssemblyName 'TurboPCDwm'
    $modulo = [AppDomain]::CurrentDomain.DefineDynamicAssembly($nome, 'Run').DefineDynamicModule('TurboPCDwm')
    $tipo = $modulo.DefineType('Dwm', 'Public')
    $metodo = $tipo.DefinePInvokeMethod('DwmSetWindowAttribute', 'dwmapi.dll', 'Public,Static,PinvokeImpl', 'Standard',
        [int], [type[]]@([IntPtr], [int], [int].MakeByRefType(), [int]), 'Winapi', 'Auto')
    $metodo.SetImplementationFlags('PreserveSig')
    $valor = 2   # DWMWCP_ROUND
    $hwnd = (New-Object Windows.Interop.WindowInteropHelper $Alvo).Handle
    [void]$tipo.CreateType()::DwmSetWindowAttribute($hwnd, 33, [ref]$valor, 4)
}

# Resposta ao WM_GETMINMAXINFO: maximizada, a janela ocupa exatamente a área de trabalho do monitor dela
function Set-LimiteMaximizado([IntPtr]$Janelinha, [IntPtr]$Info) {
    Add-Type -AssemblyName System.Windows.Forms
    $tela = [Windows.Forms.Screen]::FromHandle($Janelinha)
    $todo = $tela.Bounds; $livre = $tela.WorkingArea
    $altura = $livre.Height
    if ($livre.Height -eq $todo.Height -and $livre.Width -eq $todo.Width) { $altura-- }   # barra escondida: sobra 1 px para ela aparecer
    $escala = [Windows.Interop.HwndSource]::FromHwnd($Janelinha).CompositionTarget.TransformToDevice.M11
    # MINMAXINFO: tamanho máximo (8, 12), posição (16, 20) e tamanho mínimo (24, 28)
    $valores = @{ 8 = $livre.Width; 12 = $altura; 16 = $livre.X - $todo.X; 20 = $livre.Y - $todo.Y
                  24 = [int]($App.Janela.MinWidth * $escala); 28 = [int]($App.Janela.MinHeight * $escala) }
    foreach ($p in $valores.GetEnumerator()) { [Runtime.InteropServices.Marshal]::WriteInt32($Info, $p.Key, $p.Value) }
}

function Update-Maximizada {
    $max = $App.Janela.WindowState -eq 'Maximized'
    $nome = if ($max) { 'Restaurar' } else { 'Maximizar' }
    $UI.BotaoMaximizar.Content = [string][char]$(if ($max) { 0xE923 } else { 0xE922 })
    $UI.BotaoMaximizar.ToolTip = $nome
    Set-Nome $UI.BotaoMaximizar $nome
}

function New-Janela {
    param([switch]$SemMovimento)
    $App.Leve = [bool]$SemMovimento -or (Test-ModoLeve)
    $App.MenuAberto = $false
    $App.Confirmacao = $null
    $UI.Clear()
    $UI.Itens = @{}
    $xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        xmlns:shell="clr-namespace:System.Windows.Shell;assembly=PresentationFramework"
        Title="TurboPC" Width="1040" Height="700" MinWidth="960" MinHeight="640" WindowStartupLocation="CenterScreen"
        Background="{DynamicResource Janela}" Foreground="{DynamicResource Texto}"
        FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="14"
        UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <shell:WindowChrome.WindowChrome>
    <shell:WindowChrome CaptionHeight="44" ResizeBorderThickness="6" GlassFrameThickness="0,0,0,1" CornerRadius="0" UseAeroCaptionButtons="False"/>
  </shell:WindowChrome.WindowChrome>
  <Grid x:Name="Raiz" Background="{DynamicResource Janela}">
    <Grid.RowDefinitions><RowDefinition Height="44"/><RowDefinition Height="*"/></Grid.RowDefinitions>
    <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
    <DockPanel Grid.ColumnSpan="2" LastChildFill="True">
      <StackPanel x:Name="BotoesJanela" DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BotaoMinimizar" shell:WindowChrome.IsHitTestVisibleInChrome="True"/>
        <Button x:Name="BotaoMaximizar" shell:WindowChrome.IsHitTestVisibleInChrome="True"/>
        <Button x:Name="BotaoFechar" shell:WindowChrome.IsHitTestVisibleInChrome="True"/>
      </StackPanel>
      <Button x:Name="BotaoTema" DockPanel.Dock="Right" Margin="0,0,8,0" shell:WindowChrome.IsHitTestVisibleInChrome="True"/>
      <Button x:Name="BotaoMenu" DockPanel.Dock="Left" Margin="8,0,0,0" shell:WindowChrome.IsHitTestVisibleInChrome="True"/>
      <TextBlock Text="TurboPC" FontSize="12" Margin="10,0,0,0" VerticalAlignment="Center"/>
    </DockPanel>
    <DockPanel x:Name="Menu" Grid.Row="1" Width="56" ClipToBounds="True" LastChildFill="True"
               KeyboardNavigation.DirectionalNavigation="Cycle" AutomationProperties.Name="Menu">
      <StackPanel x:Name="MenuFim" DockPanel.Dock="Bottom" Margin="8,0,8,6"/>
      <StackPanel x:Name="MenuItens" Margin="8,4,8,0"/>
    </DockPanel>
    <Border Grid.Row="1" Grid.Column="1" CornerRadius="14,0,0,0" BorderThickness="1,1,0,0"
            Background="{DynamicResource Fundo}" BorderBrush="{DynamicResource Linha}">
      <ScrollViewer x:Name="Conteudo" VerticalScrollBarVisibility="Auto" Focusable="False"/>
    </Border>
    <Grid x:Name="Camada" Grid.Row="1" Grid.ColumnSpan="2" Panel.ZIndex="10" Visibility="Collapsed"/>
  </Grid>
</Window>
'@
    $j = [Windows.Markup.XamlReader]::Parse($xaml)
    $App.Janela = $j
    foreach ($n in 'Raiz', 'Camada', 'Menu', 'MenuItens', 'MenuFim', 'Conteudo', 'BotaoMenu', 'BotaoTema', 'BotaoMinimizar', 'BotaoMaximizar', 'BotaoFechar') {
        $UI[$n] = $j.FindName($n)
    }
    Set-Tema (Get-TemaDoWindows)
    $j.Resources.MergedDictionaries.Add([Windows.Markup.XamlReader]::Parse($EstilosXaml))

    $UI.BotaoMenu.SetResourceReference([Windows.FrameworkElement]::StyleProperty, 'BotaoIcone')
    $UI.BotaoTema.SetResourceReference([Windows.FrameworkElement]::StyleProperty, 'BotaoIcone')
    $UI.BotaoMenu.Content = New-Icone 'navigation_20_regular'
    $UI.BotaoTema.ToolTip = 'Trocar tema'; Set-Nome $UI.BotaoTema 'Trocar tema'
    $UI.BotaoMenu.add_Click({ Set-Menu (-not $App.MenuAberto) })
    $UI.BotaoTema.add_Click({ Set-Tema $(if ($App.Tema -eq 'claro') { 'escuro' } else { 'claro' }) })

    foreach ($def in @('BotaoMinimizar', 'BotaoJanela', 0xE921, 'Minimizar'), @('BotaoMaximizar', 'BotaoJanela', 0xE922, 'Maximizar'), @('BotaoFechar', 'BotaoSair', 0xE8BB, 'Fechar')) {
        $b = $UI[$def[0]]
        $b.SetResourceReference([Windows.FrameworkElement]::StyleProperty, $def[1])
        $b.Content = [string][char]$def[2]
        $b.ToolTip = $def[3]
        Set-Nome $b $def[3]
    }
    $UI.BotaoMinimizar.add_Click({ $App.Janela.WindowState = 'Minimized' })
    $UI.BotaoMaximizar.add_Click({ $App.Janela.WindowState = if ($App.Janela.WindowState -eq 'Maximized') { 'Normal' } else { 'Maximized' } })
    $UI.BotaoFechar.add_Click({ $App.Janela.Close() })
    $j.add_StateChanged({ Update-Maximizada })
    $j.add_SourceInitialized({
        $h = (New-Object Windows.Interop.WindowInteropHelper $this).Handle
        [Windows.Interop.HwndSource]::FromHwnd($h).AddHook([Windows.Interop.HwndSourceHook] {
            param([IntPtr]$hwnd, [int]$msg, [IntPtr]$wParam, [IntPtr]$lParam, [ref]$handled)
            if ($msg -eq 0x24) { Set-LimiteMaximizado $hwnd $lParam; $handled.Value = $true }
            [IntPtr]::Zero
        })
        Set-CantoDaJanela $this
    })
    $j.add_PreviewKeyDown({ param($s, $e) if (Invoke-Tecla "$($e.Key)") { $e.Handled = $true } })

    foreach ($t in $Telas.Values) {
        $item = New-ItemDoMenu $t
        if ($t.Id -eq 'config') { [void]$UI.MenuFim.Children.Add($item) } else { [void]$UI.MenuItens.Children.Add($item) }
    }
    Set-Menu $false
    Show-Tela 'inicio'
    $j
}
