# [parte] Histórico. Dados = @{ Dias = @(@{Nome;Itens}); Acoes = @{Desfazer;Relatorio;Restauracao} }
# Item = @{Icone;Texto;Hora;Desfaz;Motivo;Aviso}

function New-TelaHistorico([hashtable]$Dados) {
    $restaurar = New-Botao 'Restauração'
    Set-Dica $restaurar 'Abre a Restauração do Sistema do Windows'
    $restaurar.Tag = $Dados
    $restaurar.add_Click({ Invoke-Acao $this.Tag 'Restauracao' })
    $relatorio = New-Botao 'Relatório' -Icone 'document_20_regular'
    $relatorio.Tag = $Dados
    $relatorio.add_Click({ Invoke-Acao $this.Tag 'Relatorio' })
    New-Cabecalho 'Histórico' @($restaurar, $relatorio)

    if (-not $Dados.Dias) { return New-Lista @(New-Linha -Icone 'history_20_regular' -CorIcone 'Texto2' -Texto 'Nada ainda') }
    $primeiro = $true
    foreach ($dia in $Dados.Dias) {
        $titulo = New-Secao $dia.Nome
        if ($primeiro) { $titulo.Margin = '0,0,0,8'; $primeiro = $false }
        $titulo
        New-Lista @(foreach ($h in $dia.Itens) {
            $d = New-Object Windows.Controls.StackPanel
            $d.Orientation = 'Horizontal'
            [void]$d.Children.Add((New-Texto $h.Hora -Tamanho 12 -Cor 'Texto2'))
            if ($h.Desfaz) {
                $u = New-Botao '' -Icone 'arrow_undo_20_regular' -Dica 'Desfazer'
                Set-Nome $u "Desfazer: $($h.Texto)"
                $u.Tag = @{ Item = $h; Dados = $Dados }
                $u.add_Click({
                    $texto = 'Volta ao que era antes.'
                    if ($this.Tag.Item.Aviso) { $texto += "`n`n$($this.Tag.Item.Aviso)" }
                    Show-Confirmacao -Titulo "Desfazer $($this.Tag.Item.Texto)?" -Texto $texto -Acao 'Desfazer' -Origem $this -Argumento $this.Tag -AoConfirmar {
                        param($c) Invoke-Acao $c.Dados 'Desfazer' $c.Item
                    }
                })
                $u.Margin = '14,0,0,0'
                [void]$d.Children.Add($u)
            }
            New-Linha -Icone $h.Icone -Texto $h.Texto -Detalhe $(if (-not $h.Desfaz) { $h.Motivo }) -Direita $d
        })
    }
}
