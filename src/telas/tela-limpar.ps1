# [parte] Limpar. Dados = @{ Itens; Liberado; Acoes = @{Limpar;Analisar} }
# Item = @{Id;Nome;Icone;Descricao;Aviso;Marcado;Tamanho (bytes)}

function Format-Espaco([double]$Bytes) {
    $br = [Globalization.CultureInfo]::GetCultureInfo('pt-BR')
    if ($Bytes -ge 1GB) { [string]::Format($br, '{0:0.0} GB', $Bytes / 1GB) }
    else { [string]::Format($br, '{0:0} MB', $Bytes / 1MB) }
}

function Update-TotalDaLimpeza($Botao) {
    $marcados = @($Botao.Tag.Dados.Itens | Where-Object Marcado)
    $total = [double]($marcados | ForEach-Object { $_.Tamanho } | Measure-Object -Sum).Sum
    $texto = if ($total -gt 0) { "Limpar $(Format-Espaco $total)" } else { 'Limpar' }
    $Botao.Content.Children[0].Text = $texto
    Set-Nome $Botao $texto
    $Botao.IsEnabled = $marcados.Count -gt 0
    $Botao.Opacity = if ($marcados) { 1 } else { 0.4 }
}

# A ação Limpar chama isto quando termina
function Complete-Limpeza([double]$Liberado) {
    $icone = New-Icone 'checkmark_circle_20_filled' -Tamanho 72 -Cor 'Certo'
    $t = New-Texto "$(Format-Espaco $Liberado) liberados" -Tamanho 24 -Forte
    $quadro = New-Centro @($icone, $t)
    $UI.Conteudo.Content = $quadro
    Start-Surgir $icone 350 -Crescer
}

function New-TelaLimpar([hashtable]$Dados) {
    $limpar = New-Botao 'Limpar' -Principal
    $limpar.Tag = @{ Dados = $Dados }
    Update-TotalDaLimpeza $limpar
    $limpar.add_Click({
        $d = $this.Tag.Dados
        $marcados = @($d.Itens | Where-Object Marcado)
        $avisos = @($marcados | Where-Object Aviso | ForEach-Object { "$($_.Nome): $($_.Aviso)" })
        $rodar = { param($c) Invoke-Acao $c.Dados 'Limpar' $c.Itens }
        $c = @{ Dados = $d; Itens = $marcados }
        if ($avisos) { Show-Confirmacao -Titulo 'Limpar os itens marcados?' -Texto ($avisos -join "`n`n") -Acao 'Limpar' -Origem $this -Argumento $c -AoConfirmar $rodar }
        else { & $rodar $c }
    })
    New-Cabecalho 'Limpar' @($limpar)

    New-Lista @(foreach ($item in $Dados.Itens) {
        $direita = New-Object Windows.Controls.StackPanel
        $direita.Orientation = 'Horizontal'
        if ($item.Tamanho) {
            $tam = New-Texto (Format-Espaco $item.Tamanho) -Tamanho 12 -Cor 'Texto2'
            $tam.Margin = '0,0,14,0'
            [void]$direita.Children.Add($tam)
        }
        $caixa = New-Caixa $item.Nome -Marcada:([bool]$item.Marcado)
        $caixa.Tag = @{ Item = $item; Botao = $limpar }
        $caixa.add_Click({ $t = $this.Tag; $t.Item.Marcado = [bool]$this.IsChecked; Update-TotalDaLimpeza $t.Botao })
        [void]$direita.Children.Add($caixa)
        $dica = if ($item.Aviso) { "$($item.Descricao)`n`n$($item.Aviso)" } else { $item.Descricao }
        $linha = New-Linha -Icone $item.Icone -Texto $item.Nome -Dica $dica -Direita $direita
        Set-Dica $caixa $dica
        [Windows.Automation.AutomationProperties]::SetAutomationId($linha, "tarefa:$($item.Id)")
        [Windows.Automation.AutomationProperties]::SetHelpText($linha, $dica)
        $linha
    })

    $analisar = New-Botao 'Analisar'
    Set-Nome $analisar 'Analisar o espaço do disco'
    $analisar.Tag = $Dados
    $analisar.add_Click({ Invoke-Acao $this.Tag 'Analisar' })
    $espaco = New-Lista @(New-Linha -Icone 'hard_drive_20_regular' -Texto 'O que ocupa o disco' -Direita $analisar)
    $espaco.Margin = '0,10,0,0'
    $espaco
}
