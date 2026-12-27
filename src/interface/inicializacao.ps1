# [parte] Programas que abrem com o Windows
# ---------------------------------------------------------------- inicialização (startup)
# Get-StartupEntries e Set-StartupEntry ficam em src\dados\base.ps1
function Load-Startup {
    $ui.PanelStartup.Children.Clear()
    $script:StartupBoxes = @()
    $entries = @(Get-StartupEntries | Sort-Object Name)
    if (-not $entries) {
        [void]$ui.PanelStartup.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text='Nenhum programa de inicialização encontrado.'; Foreground='#8A91A3' }))
    }
    foreach ($e in $entries) {
        $x = @"
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Background="#171B24" BorderBrush="#232836" BorderThickness="1" CornerRadius="12" Padding="16,12" Margin="0,0,0,8">
  <CheckBox>
    <StackPanel>
      <StackPanel Orientation="Horizontal">
        <TextBlock Text="$(Esc $e.Name)" FontSize="14" FontWeight="SemiBold" Foreground="#F1F3F8"/>
        <Border Background="#232838" CornerRadius="6" Padding="7,1" Margin="10,0,0,0" VerticalAlignment="Center"><TextBlock Text="$(Esc $e.Scope)" FontSize="10.5" Foreground="#AEB4C2"/></Border>
      </StackPanel>
      <TextBlock Text="$(Esc $e.Command)" Foreground="#6F778A" FontSize="11.5" FontFamily="Consolas" TextTrimming="CharacterEllipsis" Margin="0,4,0,0"/>
    </StackPanel>
  </CheckBox>
</Border>
"@
        $card = [Windows.Markup.XamlReader]::Parse($x)
        $cb = $card.Child
        $cb.Style = $window.FindResource('Toggle')
        $cb.IsChecked = $e.Enabled
        $cb.Tag = $e
        $script:StartupBoxes += $cb
        [void]$ui.PanelStartup.Children.Add($card)
    }
    return $entries
}

