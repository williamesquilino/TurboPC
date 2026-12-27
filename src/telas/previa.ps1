# [parte] Telas de exemplo: Início e Reparar iguais ao protótipo; as outras só com título.
# Tudo aqui é dado inventado. Nenhum botão lê ou muda o PC.

$PreviaProblemas = @(
    @{ Icone = 'error_circle_20_filled'; Cor = 'Erro'; Texto = 'Desligou sozinho 7 vezes'; Acao = 'Ver' }
    @{ Icone = 'speaker_2_20_regular'; Cor = 'Alerta'; Texto = 'Som parado'; Acao = 'Corrigir' }
    @{ Icone = 'history_20_regular'; Cor = 'Alerta'; Texto = 'Relógio atrasado'; Acao = 'Corrigir' }
)
$PreviaCorrigidos = @{}

# Marcas dos programas de exemplo (o programa final usa o ícone do próprio executável)
$PreviaMarcas = @{
    Chrome  = 256, @(
        '#FFFFFF', 'M128 199.2c39.3 0 71.2-31.9 71.2-71.2S167.3 56.8 128 56.8S56.8 88.7 56.8 128s31.9 71.2 71.2 71.2'
        '#229342', 'M35.9 93Q27.9 79.2 17.2 64A128 128 0 0 0 128 256q17.7-24.8 24-35.7q12.1-21 31.4-60.3a64 64 0 0 1-110.9 0Q46.4 111.2 35.9 93'
        '#FBC116', 'M128 256A128 128 0 0 0 256 128A128 128 0 0 0 238.8 64q-36.4-3.6-53.7-3.6q-19.6 0-57.1 3.6a64 64 0 0 1 55.4 32a64 64 0 0 1 0 64z'
        '#1A73E8', 'M128 178.7c28 0 50.7-22.7 50.7-50.7s-22.7-50.7-50.7-50.7s-50.7 22.7-50.7 50.7s22.7 50.7 50.7 50.7'
        '#E33B2E', 'M128 64h110.8a128 128 0 0 0-221.7 0l55.4 96a64 64 0 0 1 55.5-96z')
    Steam   = 259, @(
        '#1A1918', 'M127.8 0C60.4 0 5.2 52.4 0 119l68.7 28.7a35.8 35.8 0 0 1 20.4-6.4q1 0 2 .1l30.6-44.7v-.6c0-26.9 21.7-48.8 48.4-48.8c26.7 0 48.4 21.9 48.4 48.8s-21.7 48.8-48.4 48.8c-.4 0-.7 0-1.1 0l-43.6 31.4c0 .6 0 1.2 0 1.7c0 20.2-16.3 36.6-36.3 36.6c-17.6 0-32.3-12.7-35.6-29.4L4.4 164.7c15.2 54.3 64.7 94.1 123.4 94.1c70.8 0 128.2-57.9 128.2-129.4C256 57.9 198.6 0 127.8 0M80.4 196.3l-15.7-6.6c2.8 5.9 7.6 10.8 14 13.5c13.9 5.8 29.8-.8 35.6-14.8a27.6 27.6 0 0 0 0-21c-2.8-6.8-8-12.1-14.7-14.9c-6.7-2.8-13.8-2.7-20.1-.3l16.3 6.8c10.2 4.3 15.1 16.1 10.8 26.5c-4.3 10.3-16 15.2-26.2 10.9m122-100.3c0-17.9-14.5-32.5-32.2-32.5c-17.8 0-32.2 14.6-32.2 32.5s14.5 32.5 32.2 32.5c17.8 0 32.2-14.6 32.2-32.5m-56.4-.1c0-13.5 10.8-24.4 24.2-24.4c13.4 0 24.2 10.9 24.2 24.4s-10.8 24.4-24.2 24.4c-13.4 0-24.2-10.9-24.2-24.4')
    Discord = 256, @(
        '#5865F2', 'M216.9 16.6A208.5 208.5 0 0 0 164 0c-2.3 4.1-4.9 9.6-6.8 14q-29.5-4.4-58.5 0c-1.8-4.4-4.6-9.9-6.8-14a207.8 207.8 0 0 0-52.9 16.6C5.6 67.1-3.4 116.4 1.1 165c22.2 16.6 43.7 26.6 64.8 33.2A161 161 0 0 0 79.7 175.3a136.4 136.4 0 0 1-21.8-10.6a109 109 0 0 0 5.4-4.2c42.1 19.7 87.9 19.7 129.5 0a132 132 0 0 0 5.4 4.2a136 136 0 0 1-21.9 10.7c4 8 8.6 15.7 13.9 22.8c21.1-6.6 42.6-16.6 64.8-33.2c5.3-56.3-9.1-105.1-38.1-148.4M85.5 135.1c-12.6 0-23-11.8-23-26.2s10.1-26.2 23-26.2s23.2 11.8 23 26.2c0 14.4-10.1 26.2-23 26.2m85.1 0c-12.6 0-23-11.8-23-26.2s10.1-26.2 23-26.2c12.9 0 23.2 11.8 23 26.2c0 14.4-10.1 26.2-23 26.2')
}

function New-Marca([string]$Nome) {
    $lado, $partes = $PreviaMarcas[$Nome]
    $tela = New-Object Windows.Controls.Canvas
    $tela.Width = 256; $tela.Height = $lado
    for ($i = 0; $i -lt $partes.Count; $i += 2) {
        $p = New-Object Windows.Shapes.Path
        $p.Fill = [Windows.Media.BrushConverter]::new().ConvertFromString($partes[$i])
        $p.Data = [Windows.Media.Geometry]::Parse('F1 ' + $partes[$i + 1])
        [void]$tela.Children.Add($p)
    }
    $v = New-Object Windows.Controls.Viewbox
    $v.Width = 24; $v.Height = 24; $v.Child = $tela
    $v
}

# ------------------------------------------------------------ montagem comum

function New-Cabecalho([string]$Titulo, $Direita) {
    $g = New-Object Windows.Controls.DockPanel
    $g.MinHeight = 38; $g.Margin = '0,0,0,20'
    if ($Direita) {
        [Windows.Controls.DockPanel]::SetDock($Direita, 'Right')
        $Direita.VerticalAlignment = 'Center'
        [void]$g.Children.Add($Direita)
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

function New-Medidor([string]$Icone, [int]$Valor, [string]$Legenda, [string]$Nome) {
    $c = New-Cartao
    $c.Child.Margin = '14'
    $topo = New-Object Windows.Controls.DockPanel
    $v = New-Texto "$Valor%" -Tamanho 19 -Forte
    [Windows.Controls.DockPanel]::SetDock($v, 'Right')
    $i = New-Icone $Icone -Tamanho 22
    $i.HorizontalAlignment = 'Left'
    [void]$topo.Children.Add($v); [void]$topo.Children.Add($i)
    $leg = New-Texto $Legenda -Tamanho 12 -Cor 'Texto2'
    $leg.Margin = '0,8,0,9'
    $barra = New-Object Windows.Controls.Grid
    $barra.Height = 4
    foreach ($w in $Valor, (100 - $Valor)) {
        $col = New-Object Windows.Controls.ColumnDefinition
        $col.Width = New-Object Windows.GridLength $w, 'Star'
        [void]$barra.ColumnDefinitions.Add($col)
    }
    $fundo = New-Object Windows.Controls.Border
    $fundo.CornerRadius = 2; [Windows.Controls.Grid]::SetColumnSpan($fundo, 2)
    $fundo.SetResourceReference([Windows.Controls.Border]::BackgroundProperty, 'Barra')
    $cheio = New-Object Windows.Controls.Border
    $cheio.CornerRadius = 2
    $cheio.SetResourceReference([Windows.Controls.Border]::BackgroundProperty, 'Azul')
    [void]$barra.Children.Add($fundo); [void]$barra.Children.Add($cheio)
    if (-not $App.Leve) {
        $escala = New-Object Windows.Media.ScaleTransform 1, 1
        $cheio.RenderTransform = $escala
        Start-Animacao $escala ([Windows.Media.ScaleTransform]::ScaleXProperty) 1 700 0
    }
    foreach ($e in $topo, $leg, $barra) { [void]$c.Child.Children.Add($e) }
    Set-Nome $c "${Nome}: $Valor%, $Legenda"
    $c
}

# ------------------------------------------------------------ problemas

function New-LinhaProblema($Problema) {
    $b = New-Botao $Problema.Acao
    $b.Uid = $Problema.Texto
    Set-Nome $b "$($Problema.Acao): $($Problema.Texto)"
    $linha = New-Linha -Icone $Problema.Icone -CorIcone $Problema.Cor -Texto $Problema.Texto -Direita $b
    $bloco = New-Object Windows.Controls.StackPanel
    [void]$bloco.Children.Add($linha)
    if ($Problema.Acao -eq 'Ver') {
        $det = New-Object Windows.Controls.StackPanel
        foreach ($d in @('flash_20_regular', 'Confira cabo, tomada e filtro de linha'),
                       @('broom_20_regular', 'Limpe a poeira das ventoinhas'),
                       @('wrench_20_regular', 'Se continuar, teste a fonte com um técnico')) {
            [void]$det.Children.Add((New-Linha -Icone $d[0] -Texto $d[1]))
        }
        $det.Visibility = 'Collapsed'
        [void]$bloco.Children.Add($det)
        $b.Tag = $det
        $b.add_Click({
            $det = $this.Tag
            $abrir = $det.Visibility -ne 'Visible'
            if ($abrir) { Set-Recolhido $det $false; $rotulo = 'Fechar' }
            else { $det.Visibility = 'Collapsed'; $rotulo = 'Ver' }
            $this.Content.Children[0].Text = $rotulo
            Set-Nome $this "${rotulo}: $($this.Uid)"
        })
    } else {
        $b.Tag = $bloco
        $b.add_Click({
            Set-BotaoEstado $this girando
            Start-Depois 1100 {
                param($d)
                if ($d.Visita -ne $App.Visita) { return }
                Set-BotaoEstado $d.Botao feito
                Start-Depois 600 {
                    param($d)
                    if ($d.Visita -ne $App.Visita) { return }
                    $PreviaCorrigidos[$d.Botao.Uid] = $true
                    Set-Recolhido $d.Botao.Tag $true
                    if (@($PreviaProblemas | Where-Object { -not $PreviaCorrigidos[$_.Texto] }).Count -eq 0) { Set-PontoReparar $false }
                } $d
            } @{ Botao = $this; Visita = $App.Visita }
        })
    }
    $bloco
}

function New-ListaProblemas {
    $abertos = @($PreviaProblemas | Where-Object { -not $PreviaCorrigidos[$_.Texto] })
    if (-not $abertos) { return New-Lista @(New-Linha -Icone 'checkmark_circle_20_filled' -CorIcone 'Certo' -Texto 'Tudo certo') }
    $c = New-Cartao
    foreach ($p in $abertos) { [void]$c.Child.Children.Add((New-LinhaProblema $p)) }
    $c.Child.Children[0].Children[0].BorderThickness = '0'
    $c
}

# ------------------------------------------------------------ verificação com o girador

# Mostra um passo de cada vez no centro da tela e, no fim, abre Reparar
function Show-PassoDaVerificacao($d) {
    if ($d.Visita -ne $App.Visita) { return }
    if ($d.N -ge $d.Passos.Count) { Show-Tela 'reparar'; return }
    $icone, $texto = $d.Passos[$d.N]
    $d.Circulo.Children[$d.Circulo.Children.Count - 1].Child = $i = New-Icone $icone -Tamanho 34
    Start-Surgir $i 300 -Crescer
    $d.Legenda.Text = $texto
    $d.N++
    Start-Depois 750 { param($d) Show-PassoDaVerificacao $d } $d
}

function New-TelaDeEspera {
    $caixa = New-Object Windows.Controls.StackPanel
    $caixa.VerticalAlignment = 'Center'; $caixa.HorizontalAlignment = 'Center'
    $circulo = New-Girador -Tamanho 92
    $centro = New-Object Windows.Controls.Border
    $centro.Width = 34; $centro.Height = 34
    [void]$circulo.Children.Add($centro)
    $legenda = New-Texto '' -Cor 'Texto2'
    $legenda.HorizontalAlignment = 'Center'; $legenda.Margin = '0,20,0,0'
    [Windows.Automation.AutomationProperties]::SetLiveSetting($legenda, 'Polite')
    [void]$caixa.Children.Add($circulo); [void]$caixa.Children.Add($legenda)
    $quadro = New-Object Windows.Controls.Grid
    # acompanha a altura visível: fica no meio da janela sem criar barra de rolagem
    [void]$quadro.SetBinding([Windows.FrameworkElement]::HeightProperty, (New-Object Windows.Data.Binding 'ViewportHeight' -Property @{ Source = $UI.Conteudo }))
    [void]$quadro.Children.Add($caixa)
    @{ Quadro = $quadro; Circulo = $circulo; Legenda = $legenda }
}

function Start-Verificacao([object[]]$Passos) {
    $App.Visita++
    $t = New-TelaDeEspera
    $UI.Conteudo.Content = $t.Quadro
    $UI.Conteudo.ScrollToTop()
    Start-Surgir $t.Quadro 300
    Show-PassoDaVerificacao @{ Passos = $Passos; N = 0; Visita = $App.Visita; Circulo = $t.Circulo; Legenda = $t.Legenda }
}

function New-BotaoVerificar {
    $b = New-Botao 'Verificar' -Principal
    $b.add_Click({
        Start-Verificacao @(
            @('globe_20_regular', 'Internet'), @('speaker_2_20_regular', 'Som'), @('hard_drive_20_regular', 'Disco'),
            @('print_20_regular', 'Impressora'), @('shield_20_regular', 'Proteção'))
    })
    $b
}

# ------------------------------------------------------------ telas

function New-TelaInicio {
    New-Cabecalho 'Início' (New-BotaoVerificar)
    New-Colunas @(
        (New-Medidor 'developer_board_20_regular' 12 'Ryzen 5 3600' 'Processador'),
        (New-Medidor 'desktop_20_regular' 22 'GTX 1660 SUPER' 'Vídeo'),
        (New-Medidor 'ram_20_regular' 49 '7,8 de 16 GB' 'Memória'),
        (New-Medidor 'hard_drive_20_regular' 84 '74 GB livres' 'Disco'))
    New-Secao 'Precisa de atenção'
    New-ListaProblemas

    $esq = New-Object Windows.Controls.StackPanel
    [void]$esq.Children.Add((New-Secao 'Abrem com o Windows'))
    [void]$esq.Children.Add((New-Lista @(foreach ($n in 'Chrome', 'Steam', 'Discord') {
        New-Linha -Icone (New-Marca $n) -Texto $n -Direita (New-Chave $n -Ligada) })))
    $dir = New-Object Windows.Controls.StackPanel
    [void]$dir.Children.Add((New-Secao 'Recente'))
    [void]$dir.Children.Add((New-Lista @(
        foreach ($r in @('broom_20_regular', '4,2 GB liberados', 'Hoje'), @('globe_20_regular', 'Internet reparada', 'Ontem'), @('top_speed_20_regular', 'Modo Recomendado', '20 dez.')) {
            New-Linha -Icone $r[0] -Texto $r[1] -Direita (New-Texto $r[2] -Tamanho 12 -Cor 'Texto2') })))
    New-Colunas @($esq, $dir)
}

function New-TelaReparar {
    New-Cabecalho 'Reparar' (New-BotaoVerificar)
    New-Colunas @(foreach ($q in @('globe_20_regular', 'Sem internet'), @('speaker_2_20_regular', 'Sem som'), @('print_20_regular', 'Não imprime'), @('arrow_sync_20_regular', 'Não atualiza'), @('top_speed_20_regular', 'PC lento')) {
        $b = New-Object Windows.Controls.Button
        $b.SetResourceReference([Windows.FrameworkElement]::StyleProperty, 'Sintoma')
        $caixa = New-Object Windows.Controls.StackPanel
        $i = New-Icone $q[0] -Tamanho 26
        $i.HorizontalAlignment = 'Center'
        $t = New-Texto $q[1] -Tamanho 12
        $t.HorizontalAlignment = 'Center'; $t.Margin = '0,8,0,0'
        [void]$caixa.Children.Add($i); [void]$caixa.Children.Add($t)
        $b.Content = $caixa
        Set-Nome $b $q[1]
        $b.Tag = $q
        $b.add_Click({ Start-Verificacao @($this.Tag, @('wrench_20_regular', 'Verificando a causa')) })
        $b
    })
    New-Secao 'Encontrado'
    New-ListaProblemas
    New-Secao 'Sem problema'
    New-Lista @(foreach ($o in @('globe_20_regular', 'Internet'), @('hard_drive_20_regular', 'Disco'), @('print_20_regular', 'Impressora'), @('shield_20_regular', 'Proteção')) {
        $ok = New-Icone 'checkmark_circle_20_filled' -Cor 'Certo'
        Set-Nome $ok 'Sem problema'
        New-Linha -Icone $o[0] -Texto $o[1] -Direita $ok })
}

function Register-TelasExemplo {
    $Telas.Clear()
    $PreviaCorrigidos.Clear()
    Register-Tela -Id inicio -Nome 'Início' -Icone home -Construir { New-TelaInicio }
    Register-Tela -Id reparar -Nome 'Reparar' -Icone wrench -Construir { New-TelaReparar }
    Register-Tela -Id limpar -Nome 'Limpar' -Icone broom -Construir { New-Cabecalho 'Limpar' }
    Register-Tela -Id desempenho -Nome 'Desempenho' -Icone top_speed -Construir { New-Cabecalho 'Desempenho' }
    Register-Tela -Id jogos -Nome 'Jogos' -Icone games -Construir { New-Cabecalho 'Jogos' }
    Register-Tela -Id windows -Nome 'Windows' -Icone window -Construir { New-Cabecalho 'Windows' }
    Register-Tela -Id programas -Nome 'Programas' -Icone apps -Construir { New-Cabecalho 'Programas' }
    Register-Tela -Id historico -Nome 'Histórico' -Icone history -Construir { New-Cabecalho 'Histórico' }
    Register-Tela -Id config -Nome 'Configurações' -Icone settings -Construir { New-Cabecalho 'Configurações' }
}
