# [parte] Início. Dados = @{ Medidores; Resultados; Inicializacao; Recentes; Acoes = @{Verificar;Corrigir;TentarDeNovo;Proximo;AlternarInicializacao} }

# Valor $null = não medido: mostra traço, nunca zero
function New-Medidor($M, [switch]$Parado) {
    $c = New-Cartao
    $c.Child.Margin = '14'
    $topo = New-Object Windows.Controls.DockPanel
    $medido = $null -ne $M.Valor
    $mostra = if ($medido) { "$($M.Valor)%" } else { '–' }
    $v = New-Texto $mostra -Tamanho 19 -Forte
    [Windows.Controls.DockPanel]::SetDock($v, 'Right')
    $i = New-Icone $M.Icone -Tamanho 22
    $i.HorizontalAlignment = 'Left'
    [void]$topo.Children.Add($v); [void]$topo.Children.Add($i)
    $leg = New-Texto $M.Legenda -Tamanho 12 -Cor 'Texto2'
    $leg.Margin = '0,8,0,9'
    $barra = New-Object Windows.Controls.Grid
    $barra.Height = 4
    $parte = if ($medido) { [math]::Max(0, [math]::Min(100, $M.Valor)) } else { 0 }
    foreach ($w in $parte, (100 - $parte)) {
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
    [void]$barra.Children.Add($fundo)
    if ($parte) { [void]$barra.Children.Add($cheio) }
    if (-not $App.Leve -and -not $Parado) {
        $escala = New-Object Windows.Media.ScaleTransform 1, 1
        $cheio.RenderTransform = $escala
        Start-Animacao $escala ([Windows.Media.ScaleTransform]::ScaleXProperty) 1 700 0
    }
    foreach ($e in $topo, $leg, $barra) { [void]$c.Child.Children.Add($e) }
    Set-Nome $c "$($M.Nome): $(if ($medido) { $mostra } else { 'não medido' }), $($M.Legenda)"
    $c
}

# Resumo honesto: "Tudo certo" só quando houve verificação e nada ficou por ler
function New-AtencaoDoInicio($Dados) {
    $problemas = @(Get-Problemas $Dados.Resultados)
    if ($problemas) { return New-ListaDeResultados $problemas $Dados }
    $semLer = @($Dados.Resultados | Where-Object { $_.Estado -eq 'naoverificado' })
    $linha = if ($semLer) {
        New-Linha -Icone 'question_circle_20_regular' -CorIcone 'Texto2' -Texto "Não verificado: $($semLer.Count)"
    } elseif (@($Dados.Resultados | Where-Object { $_.Estado -eq 'certo' -or $_.Recolhido }).Count) {
        New-Linha -Icone 'checkmark_circle_20_filled' -CorIcone 'Certo' -Texto 'Tudo certo'
    } else {
        New-Linha -Icone 'info_20_regular' -CorIcone 'Texto2' -Texto 'Ainda não verificado'
    }
    New-Lista @($linha)
}

function New-TelaInicio([hashtable]$Dados) {
    $verificar = New-Botao 'Verificar' -Principal
    $verificar.Tag = $Dados
    $verificar.add_Click({ Invoke-Acao $this.Tag 'Verificar' })
    New-Cabecalho 'Início' @($verificar)
    New-Colunas @(foreach ($m in $Dados.Medidores) { New-Medidor $m })
    New-Secao 'Precisa de atenção'
    New-AtencaoDoInicio $Dados
    Update-PontoReparar $Dados.Resultados

    $esq = New-Object Windows.Controls.StackPanel
    [void]$esq.Children.Add((New-Secao 'Abrem com o Windows'))
    $programas = @($Dados.Inicializacao | Where-Object { $_ } | Select-Object -First 3)
    [void]$esq.Children.Add((New-Lista @(
        if ($Dados.InicializacaoAviso) { New-Linha -Icone 'info_20_regular' -CorIcone 'Texto2' -Texto $Dados.InicializacaoAviso }
        else {
            foreach ($p in $programas) {
                if ($Dados.Acoes.AlternarInicializacao) { New-LinhaInicializacao $p $Dados }
                # sem a ação de ligar e desligar, mostra o estado: uma chave aqui só fingiria
                else { New-Linha -Icone 'apps_20_regular' -Texto $p.Nome -Direita (New-Texto $(if ($p.Ligado) { 'Ligado' } else { 'Desligado' }) -Tamanho 12 -Cor 'Texto2') }
            }
        })))
    $dir = New-Object Windows.Controls.StackPanel
    [void]$dir.Children.Add((New-Secao 'Recente'))
    [void]$dir.Children.Add((New-Lista @(
        if ($Dados.RecentesAviso) { New-Linha -Icone 'info_20_regular' -CorIcone 'Texto2' -Texto $Dados.RecentesAviso }
        else {
            foreach ($r in @($Dados.Recentes | Where-Object { $_ })) {
                New-Linha -Icone $r.Icone -Texto $r.Texto -Direita (New-Texto $r.Quando -Tamanho 12 -Cor 'Texto2') }
        })))
    New-Colunas @($esq, $dir)
}
