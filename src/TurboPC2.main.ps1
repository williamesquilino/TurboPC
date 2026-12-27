# [parte] Entrada da janela nova (2.0). Gere com: build.ps1 -Novo. Não substitui o TurboPC.ps1.
# Uso:
#   TurboPC2.ps1                  -> pede administrador; se for negado, abre só para leitura
#   TurboPC2.ps1 -Exemplo         -> prévia com as 9 telas e dados inventados; não lê nem muda nada no PC
#   TurboPC2.ps1 -Foto <pasta>    -> salva PNG das telas, sem mostrar janela, e fecha (com ou sem -Exemplo)
#   TurboPC2.ps1 -Medir           -> fora da área visível, mede o tempo até a janela aparecer e, sem -Exemplo,
#                                    o maior intervalo sem resposta durante a verificação; depois fecha
#Requires -Version 5.1
param([string]$Foto, [switch]$Medir, [switch]$Exemplo)
$ErrorActionPreference = 'Stop'

# Fotos, medida e prévia só leem: não pedem nada
$log = $null
if (-not ($Exemplo -or $Foto -or $Medir)) {
    $ModoLeituraSeNegar = $true
#include core/elevacao.ps1
    $log = $Global:TLogFile
}

#include telas/tema.ps1
#include telas/icones.ps1
#include telas/controles.ps1
#include telas/janela.ps1
#include telas/tela-inicio.ps1
#include telas/tela-reparar.ps1
#include telas/tela-limpar.ps1
#include telas/tela-espaco.ps1
#include telas/tela-desempenho.ps1
#include telas/tela-jogos.ps1
#include telas/tela-windows.ps1
#include telas/tela-programas.ps1
#include telas/tela-historico.ps1
#include telas/tela-config.ps1
#include telas/previa.ps1
#include telas/ligacao.ps1
#include telas/ligacao-telas.ps1
# o teste de FPS é o da 1.x
#include interface/fps.ps1
# instalar programas também
#include interface/programas.ps1
# e procurar versão nova
#include interface/atualizacao.ps1
#include telas/acoes.ps1

# dados das telas: também vão como texto para as outras threads
#include dados/base.ps1
#include dados/limpeza.ps1
#include dados/jogos.ps1
#include dados/programas.ps1
#include dados/historico.ps1
#include dados/config.ps1
#include dados/espaco.ps1
#include dados/fim.ps1

$AppVersion = '2.0'

# A biblioteca de tarefas consulta o PC ao carregar: fica guardada como texto e só as outras threads a rodam,
# para a janela aparecer antes de qualquer leitura
$BibliotecaCompleta = {
#include biblioteca/base.ps1
#include biblioteca/tarefas-limpeza.ps1
#include biblioteca/tarefas-desempenho.ps1
#include biblioteca/tarefas-privacidade.ps1
#include biblioteca/tarefas-jogos.ps1
#include biblioteca/tarefas-ajustes.ps1
#include biblioteca/tarefas-reparo.ps1
#include biblioteca/modos.ps1
#include biblioteca/estado.ps1
#include biblioteca/execucao.ps1
}

# o motor não consulta nada ao carregar
#include diagnostico/base.ps1
#include diagnostico/verificacoes-sistema.ps1
#include diagnostico/verificacoes-rede-som.ps1
#include diagnostico/verificacoes-saude.ps1
#include diagnostico/temperatura-cpu.ps1
#include diagnostico/lentidao-causas.ps1
#include diagnostico/lentidao-coleta.ps1
#include diagnostico/execucao.ps1
#include diagnostico/correcoes.ps1
#include diagnostico/reparo-completo.ps1
#include diagnostico/relatorio.ps1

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

# Fotos e medida fora da tela: sem tomar o foco de quem está usando o PC
function Set-ForaDaTela($Janela) {
    $Janela.WindowStartupLocation = 'Manual'
    $Janela.Left = -20000; $Janela.Top = -20000
    $Janela.ShowActivated = $false; $Janela.ShowInTaskbar = $false
}

# Nada lendo: a tela já mostra o que o PC respondeu
function Wait-TelaLida([int]$Segundos = 600) {
    Wait-Janela { -not $Ligacao.Lendo.Count -and -not (Test-Ocupado) } $Segundos
}

# Fotos de todas as telas com o que este PC responde. Só leitura.
function Save-FotosReais([string]$Pasta) {
    $null = New-Janela -SemMovimento
    $fotografar = {
        param($nome)
        foreach ($tema in 'claro', 'escuro') {
            Set-Tema $tema
            Save-Foto (Join-Path $Pasta "$nome-$tema.png")
            $sobra = [math]::Ceiling($UI.Conteudo.ExtentHeight - $UI.Conteudo.ViewportHeight)
            # listas longas (programas instalados) saem até um limite
            if ($sobra -gt 0) { Save-Foto (Join-Path $Pasta "$nome-$tema-inteira.png") -Altura (640 + [math]::Min($sobra, 2400)) }
        }
    }
    & $fotografar 'inicio-ao-abrir'
    Start-LeituraInicial
    Start-Medidas
    Wait-Janela { $Ligacao.Inicializacao -and $null -ne $Ligacao.Medidas.Memoria.Valor } 60
    Show-Tela 'inicio'
    & $fotografar 'inicio-lido'

    foreach ($tela in 'limpar', 'desempenho', 'jogos', 'windows', 'programas', 'historico', 'config') {
        Show-Tela $tela
        Wait-TelaLida
        & $fotografar $tela
    }
    Show-Tela 'programas'
    foreach ($aba in @(@(1, 'instalar'), @(2, 'ao-iniciar'), @(3, 'em-uso'))) {
        $Ligacao.Aba = $aba[0]; Show-Tela 'programas'
        & $fotografar "programas-$($aba[1])"
    }
    $Ligacao.Aba = 0

    Start-VerificacaoReal
    Wait-Janela { $Ligacao.Trabalho.Feitos.Count -ge 2 -or -not (Test-Ocupado) } 90
    & $fotografar 'reparar-verificando'
    Wait-Janela { -not (Test-Ocupado) } 120
    & $fotografar 'reparar'
    Show-Tela 'inicio'
    & $fotografar 'inicio'

    Start-VerificacaoReal -Ids (Get-Sintomas | Where-Object { $_.Id -eq 'lento' }).Verificacoes -Sintoma
    Wait-Janela { -not (Test-Ocupado) } 240
    & $fotografar 'reparar-lento'
    $Ligacao.Relogio.Stop()
    foreach ($t in $Ligacao.Soltos) { $t.Controle.Cancelar = $true }
}

# Maior intervalo em que a janela ficou sem atender: um relógio na prioridade da entrada do usuário
# marca o tempo entre uma batida e outra enquanto cada tela lê o PC e se desenha
function Measure-Resposta {
    $m = @{ Maior = 0.0; Relogio = [Diagnostics.Stopwatch]::StartNew(); Batidas = 0 }
    $t = New-Object Windows.Threading.DispatcherTimer ([Windows.Threading.DispatcherPriority]::Input)
    $t.Interval = [TimeSpan]::FromMilliseconds(15)
    $t.Tag = $m
    $t.add_Tick({
        $m = $this.Tag
        $m.Maior = [math]::Max($m.Maior, $m.Relogio.Elapsed.TotalMilliseconds)
        $m.Relogio.Restart(); $m.Batidas++
    })
    Wait-Janela { -not $Ligacao.Lendo.Count -and $null -ne $Ligacao.Inicializacao } 60
    $passos = @(
        foreach ($id in 'inicio', 'limpar', 'desempenho', 'jogos', 'windows', 'programas', 'historico', 'config') {
            @{ Nome = $id; Fazer = { param($p) Show-Tela $p.Nome } }
        }
        @{ Nome = 'reparar (verificação completa)'; Fazer = { Start-VerificacaoReal } }
        @{ Nome = 'reparar (PC lento, mede por 1 minuto)'; Fazer = { Start-VerificacaoReal -Ids (Get-Sintomas | Where-Object { $_.Id -eq 'lento' }).Verificacoes -Sintoma } })
    foreach ($passo in $passos) {
        $m.Maior = 0.0; $m.Batidas = 0; $m.Relogio.Restart(); $t.Start()
        $total = [Diagnostics.Stopwatch]::StartNew()
        & $passo.Fazer $passo
        Wait-TelaLida
        # o redesenho com os dados entra na conta
        $alvoDoRedesenho = $total.Elapsed.TotalMilliseconds + 500
        Wait-Janela { $total.Elapsed.TotalMilliseconds -ge $alvoDoRedesenho } 5
        $t.Stop()
        Write-Host ('{0}: {1:n1} s, maior intervalo sem resposta {2:n0} ms em {3} batidas' -f $passo.Nome, $total.Elapsed.TotalSeconds, $m.Maior, $m.Batidas)
    }
}

if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') { throw 'Rode com: powershell -STA -File TurboPC2.ps1' }

if ($Exemplo) { Register-TelasExemplo }
else {
    $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($admin -and -not $log) {
        $pastaLog = Join-Path $env:ProgramData 'TurboPC\logs'
        New-Item -ItemType Directory -Path $pastaLog -Force | Out-Null
        $log = Join-Path $pastaLog ('TurboPC_{0}_{1}.log' -f $env:COMPUTERNAME, (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'))
    }
    $motor = @($DiagLibrary, $CorrecaoLibrary, $ReparoLibrary, $RelatorioLibrary, $DadosLibrary, $AcoesLibrary | ForEach-Object { ". {$($_.ToString())}" }) -join "`r`n"
    Initialize-Ligacao -Motor $motor -Biblioteca $BibliotecaCompleta.ToString() -Admin $admin -Log $log
    Register-TelasReais
}

if ($Foto -and -not $Exemplo) {
    $pasta = (New-Item -ItemType Directory -Path $Foto -Force).FullName
    Save-FotosReais $pasta
    Get-ChildItem $pasta -Filter *.png | ForEach-Object FullName
    return
}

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
if (-not $Exemplo) { Set-PreferenciasNaJanela; Connect-Janela $App.Janela }
if ($Medir) {
    Set-ForaDaTela $App.Janela
    $App.Janela.add_ContentRendered({
        $inicio = [Diagnostics.Process]::GetCurrentProcess().StartTime
        Write-Host ('Janela desenhada em {0:n0} ms desde o início do processo (modo leve: {1})' -f ((Get-Date) - $inicio).TotalMilliseconds, $App.Leve)
        # a medida roda depois que o desenho terminar, na própria fila da janela
        [void]$App.Janela.Dispatcher.BeginInvoke([action]{ if (-not $Exemplo) { Measure-Resposta }; $App.Janela.Close() }, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
    })
}
$ErrorActionPreference = 'Continue'
[void]$App.Janela.ShowDialog()
