# [parte] Entrada da janela nova (2.0). Gere com: build.ps1 -Novo. Não substitui o TurboPC.ps1.
# Uso:
#   TurboPC2.ps1                  -> abre a prévia (dados de exemplo; não lê nem muda nada no PC)
#   TurboPC2.ps1 -Foto <pasta>    -> salva PNG das telas, sem mostrar janela, e fecha
#   TurboPC2.ps1 -Medir           -> mede o tempo até a janela aparecer (fora da área visível) e fecha
#Requires -Version 5.1
param([string]$Foto, [switch]$Medir)
$ErrorActionPreference = 'Stop'

#include telas/tema.ps1
#include telas/icones.ps1
#include telas/controles.ps1
#include telas/janela.ps1
#include telas/previa.ps1

$EstilosXaml = @'
#include telas/estilos.xaml
'@

# Desenha o conteúdo da janela em um PNG, sem pôr nada na tela
function Save-Foto([string]$Arquivo, [int]$Largura = 960, [int]$Altura = 640, [double]$Escala = 1) {
    $raiz = $App.Janela.Content
    foreach ($i in 1, 2) {
        $raiz.Measure((New-Object Windows.Size $Largura, $Altura))
        $raiz.Arrange((New-Object Windows.Rect 0, 0, $Largura, $Altura))
        $raiz.UpdateLayout()
        # as chaves só acham a bolinha depois de montadas; sem janela aberta, o ajuste é feito aqui
        $App.Janela.Dispatcher.Invoke([action]{}, [Windows.Threading.DispatcherPriority]::Background)
        Update-Chaves $raiz
    }
    $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int]($Largura * $Escala)), ([int]($Altura * $Escala)), (96 * $Escala), (96 * $Escala), ([Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($raiz)
    $png = New-Object Windows.Media.Imaging.PngBitmapEncoder
    [void]$png.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $fs = [IO.File]::Create($Arquivo)
    try { $png.Save($fs) } finally { $fs.Dispose() }
}

# Só o teclado mostra o contorno de foco, e isso exige janela ativa. Para a foto, o mesmo estilo é desenhado
# por cima do elemento, sem tirar o foco de quem está usando o PC.
function Add-FocoDeFoto($Alvo) {
    $raiz = $App.Janela.Content
    $p = $Alvo.TransformToAncestor($raiz).Transform((New-Object Windows.Point 0, 0))
    $c = New-Object Windows.Controls.Control
    $c.Style = $Alvo.FocusVisualStyle
    $c.Width = $Alvo.ActualWidth; $c.Height = $Alvo.ActualHeight
    $c.HorizontalAlignment = 'Left'; $c.VerticalAlignment = 'Top'
    $c.Margin = New-Object Windows.Thickness $p.X, $p.Y, 0, 0
    [Windows.Controls.Grid]::SetRowSpan($c, 9); [Windows.Controls.Grid]::SetColumnSpan($c, 9)
    [void]$raiz.Children.Add($c)
    $c
}

function Update-Chaves($Elemento) {
    if ($Elemento -is [Windows.Controls.Primitives.ToggleButton]) {
        [void]$Elemento.ApplyTemplate(); Set-BolaDaChave $Elemento $false
    }
    for ($i = 0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($Elemento); $i++) {
        Update-Chaves ([Windows.Media.VisualTreeHelper]::GetChild($Elemento, $i))
    }
}

if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') { throw 'Rode com: powershell -STA -File TurboPC2.ps1' }

Register-TelasExemplo

if ($Foto) {
    $pasta = (New-Item -ItemType Directory -Path $Foto -Force).FullName
    $null = New-Janela -SemMovimento     # sem movimento, para cada foto sair no estado final
    foreach ($tema in 'claro', 'escuro') {
        Set-Tema $tema
        foreach ($tela in 'inicio', 'reparar') {
            foreach ($menu in 'fechado', 'aberto') {
                Set-Menu ($menu -eq 'aberto')
                Show-Tela $tela
                Save-Foto (Join-Path $pasta "$tela-$tema-$menu.png")
            }
        }
        Set-Menu $false
        Show-Tela 'inicio'
        Start-Verificacao @(, @('globe_20_regular', 'Internet'))
        Save-Foto (Join-Path $pasta "girador-$tema.png")

        Show-Tela 'inicio'
        Save-Foto (Join-Path $pasta "inicio-$tema-150.png") -Escala 1.5
        Save-Foto (Join-Path $pasta "foco-$tema.png")    # monta a tela antes de medir o elemento
        $foco = Add-FocoDeFoto $UI.Itens.reparar.Botao
        Save-Foto (Join-Path $pasta "foco-$tema.png")
        $App.Janela.Content.Children.Remove($foco)
    }
    Get-ChildItem $pasta -Filter *.png | ForEach-Object FullName
    return
}

$null = New-Janela
if ($Medir) {
    $App.Janela.WindowStartupLocation = 'Manual'
    $App.Janela.Left = -20000; $App.Janela.Top = -20000
    $App.Janela.ShowActivated = $false; $App.Janela.ShowInTaskbar = $false
    $App.Janela.add_ContentRendered({
        $inicio = [Diagnostics.Process]::GetCurrentProcess().StartTime
        Write-Host ('Janela desenhada em {0:n0} ms desde o início do processo (modo leve: {1})' -f ((Get-Date) - $inicio).TotalMilliseconds, $App.Leve)
        $App.Janela.Close()
    })
}
[void]$App.Janela.ShowDialog()
