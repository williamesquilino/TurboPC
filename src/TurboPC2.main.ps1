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
#include telas/tela-inicio.ps1
#include telas/tela-reparar.ps1
#include telas/tela-limpar.ps1
#include telas/tela-desempenho.ps1
#include telas/tela-jogos.ps1
#include telas/tela-windows.ps1
#include telas/tela-programas.ps1
#include telas/tela-historico.ps1
#include telas/tela-config.ps1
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

function Get-Elementos($Elemento) {
    $Elemento
    foreach ($f in [Windows.LogicalTreeHelper]::GetChildren($Elemento)) { if ($f -is [Windows.DependencyObject]) { Get-Elementos $f } }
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
    $salvar = { param($nome) Save-Foto (Join-Path $pasta "$nome-$tema.png") }
    # quando a tela passa da janela, uma segunda foto mostra o conteúdo inteiro
    $salvarInteira = {
        param($nome)
        Save-Foto (Join-Path $pasta "$nome-$tema.png")
        $sobra = [math]::Ceiling($UI.Conteudo.ExtentHeight - $UI.Conteudo.ViewportHeight)
        if ($sobra -gt 0) { Save-Foto (Join-Path $pasta "$nome-$tema-inteira.png") -Altura (640 + $sobra) }
    }
    foreach ($tema in 'claro', 'escuro') {
        Register-TelasExemplo
        Set-Tema $tema
        Set-Menu $false
        foreach ($tela in @($Telas.Keys)) { Show-Tela $tela; & $salvarInteira $tela }

        Set-Menu $true
        foreach ($tela in 'inicio', 'reparar') { Show-Tela $tela; & $salvar "$tela-menu" }
        Set-Menu $false

        Show-Tela 'inicio'
        $espera = Show-Espera
        Set-EsperaPasso $espera 'globe_20_regular' 'Internet'
        & $salvar 'girador'

        Show-Tela 'inicio'
        Save-Foto (Join-Path $pasta "inicio-$tema-150.png") -Escala 1.5
        & $salvar 'foco'    # monta a tela antes de medir o elemento
        $foco = Add-FocoDeFoto $UI.Itens.reparar.Botao
        & $salvar 'foco'
        $App.Janela.Content.Children.Remove($foco)

        # seções abertas
        foreach ($tela in 'desempenho', 'jogos', 'windows') {
            Show-Tela $tela
            foreach ($b in @(Get-Elementos $UI.Conteudo.Content | Where-Object { $_ -is [Windows.Controls.Button] -and [Windows.Automation.AutomationProperties]::GetName($_) -like 'Mostrar mais*' })) { Switch-Painel $b }
            & $salvarInteira "$tela-tudo"
        }
        Show-Tela 'reparar'
        foreach ($b in @(Get-Elementos $UI.Conteudo.Content | Where-Object { $_ -is [Windows.Controls.Button] -and [Windows.Automation.AutomationProperties]::GetName($_) -match '^(Ferramentas|Ver:)' })) {
            $b.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
        }
        & $salvarInteira 'reparar-aberto'
        Show-Tela 'programas'
        $abas = Get-Elementos $UI.Conteudo.Content | Where-Object { $_ -is [Windows.Controls.TabControl] }
        foreach ($i in 1..3) { $abas.SelectedIndex = $i; & $salvarInteira "programas-aba$($i + 1)" }

        Show-Tela 'programas'
        Show-Confirmacao -Titulo 'Desinstalar Steam?' -Texto 'Não dá para desfazer por aqui.' -Acao 'Desinstalar' -AoConfirmar { }
        & $salvar 'confirmacao'
        Close-Confirmacao

        $estados = @{
            'reparar-estados'    = @{ Resultados = @(Get-ResultadosDeEstado); SemCausa = $false }
            'reparar-resultados' = @{ Resultados = @(Get-ResultadosDeCorrecao); SemCausa = $false }
            'reparar-tudocerto'  = @{ Resultados = @(Get-ResultadosDeExemplo | Where-Object { $_.Estado -eq 'certo' }); SemCausa = $false }
            'reparar-semcausa'   = @{ Resultados = @(Get-ResultadosDeExemplo | Where-Object { $_.Estado -eq 'certo' }); SemCausa = $true }
        }
        foreach ($nome in $estados.Keys) {
            foreach ($k in 'Resultados', 'SemCausa') { $Previa.reparar[$k] = $estados[$nome][$k] }
            Show-Tela 'reparar'; & $salvarInteira $nome
        }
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
