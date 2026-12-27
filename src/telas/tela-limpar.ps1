# [parte] Limpar. Dados = @{ Itens; Liberado; Acoes = @{Limpar;Analisar} }
# Item = @{Id;Nome;Icone;Descricao;Aviso;Marcado;Tamanho (bytes)}; o medido de verdade traz também Medido, Parcial e Motivo

function Format-Espaco([double]$Bytes) {
    $br = [Globalization.CultureInfo]::GetCultureInfo('pt-BR')
    if ($Bytes -ge 1GB) { [string]::Format($br, '{0:0.0} GB', $Bytes / 1GB) }
    else { [string]::Format($br, '{0:0} MB', $Bytes / 1MB) }
}

function Update-TotalDaLimpeza($Botao) {
    $marcados = @($Botao.Tag.Dados.Itens | Where-Object Marcado)
    $total = [double]($marcados | ForEach-Object { $_.Tamanho } | Measure-Object -Sum).Sum
    # parte sem medida: o total é só o que se sabe
    $incompleto = @($marcados | Where-Object { $_.Parcial -or ($_.ContainsKey('Medido') -and -not $_.Medido -and $_.Motivo -ne 'não libera espaço em disco') }).Count
    $texto = if ($total -le 0) { 'Limpar' } elseif ($incompleto) { "Limpar pelo menos $(Format-Espaco $total)" } else { "Limpar $(Format-Espaco $total)" }
    $Botao.Content.Children[0].Text = $texto
    Set-Nome $Botao $texto
    $Botao.IsEnabled = $marcados.Count -gt 0
    $Botao.Opacity = if ($marcados) { 1 } else { 0.4 }
}

# Quanto foi liberado de verdade. Feito = @{Liberado;PeloMenos;Falhas}; Remedir volta à lista
function New-ResultadoDaLimpeza($Feito) {
    $falhou = $Feito.Falhas -gt 0
    $icone = New-Icone $(if ($falhou) { 'warning_20_filled' } else { 'checkmark_circle_20_filled' }) -Tamanho 72 -Cor $(if ($falhou) { 'Alerta' } else { 'Certo' })
    $itens = @($icone)
    if ($Feito.Liberado -gt 0) {
        $itens += New-Texto "$(if ($Feito.PeloMenos) { 'Pelo menos ' })$(Format-Espaco $Feito.Liberado) liberados" -Tamanho 24 -Forte
    } else {
        $itens += New-Texto 'Limpeza concluída' -Tamanho 24 -Forte
        if ($Feito.PeloMenos) { $itens += New-Texto 'O Windows não informa quanto foi liberado' -Cor 'Texto2' }
        else { $itens += New-Texto 'Não havia espaço para liberar' -Cor 'Texto2' }
    }
    if ($falhou) { $itens += New-Texto "$($Feito.Falhas) item(ns) não terminaram: veja os registros" -Cor 'Texto2' }
    $voltar = New-Botao 'Medir de novo'
    $voltar.add_Click({ Restart-Limpeza })
    $itens += $voltar
    New-Centro $itens
    Start-Surgir $icone 350 -Crescer
}

# A ação de exemplo chama isto quando termina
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
        # a Lixeira pergunta à parte: é a única com arquivos que a pessoa talvez queira de volta
        $avisos = @($marcados | Where-Object { $_.Aviso -and $_.Id -ne 'recycle' } | ForEach-Object { "$($_.Nome): $($_.Aviso)" })
        $texto = @("Apaga: $(($marcados | ForEach-Object { $_.Nome }) -join ', '). Arquivos apagados não voltam.") + $avisos
        $c = @{ Dados = $d; Itens = $marcados; Origem = $this }
        Show-Confirmacao -Titulo 'Limpar os itens marcados?' -Texto ($texto -join "`n`n") -Acao 'Limpar' -Origem $this -Argumento $c -AoConfirmar {
            param($c)
            $lixeira = $c.Itens | Where-Object { $_.Id -eq 'recycle' }
            if (-not $lixeira) { Invoke-Acao $c.Dados 'Limpar' $c.Itens; return }
            Show-Confirmacao -Titulo 'Esvaziar a Lixeira também?' -Texto "$($lixeira.Aviso) Confira antes se não há nada que alguém queira de volta." -Acao 'Esvaziar e limpar' -Origem $c.Origem -Argumento $c -AoConfirmar {
                param($c) Invoke-Acao $c.Dados 'Limpar' $c.Itens
            }
        }
    })
    $direita = @($limpar)
    if ($Dados.Acoes.Remedir) {
        $de = New-Botao 'Medir de novo'
        $de.Tag = $Dados
        $de.add_Click({ Invoke-Acao $this.Tag 'Remedir' })
        $direita = @($de, $limpar)
    }
    New-Cabecalho 'Limpar' $direita

    New-Lista @(foreach ($item in $Dados.Itens) {
        $direita = New-Object Windows.Controls.StackPanel
        $direita.Orientation = 'Horizontal'
        # não medido nunca aparece como zero
        $medida = if ($item.ContainsKey('Medido')) {
            if (-not $item.Medido) { 'Não medido' } elseif ($item.Parcial) { "pelo menos $(Format-Espaco $item.Tamanho)" } else { Format-Espaco $item.Tamanho }
        } elseif ($item.Tamanho) { Format-Espaco $item.Tamanho }
        if ($medida) {
            $tam = New-Texto $medida -Tamanho 12 -Cor 'Texto2'
            $tam.Margin = '0,0,14,0'
            [void]$direita.Children.Add($tam)
        }
        $caixa = New-Caixa $item.Nome -Marcada:([bool]$item.Marcado)
        $caixa.Tag = @{ Item = $item; Botao = $limpar }
        $caixa.add_Click({ $t = $this.Tag; $t.Item.Marcado = [bool]$this.IsChecked; Update-TotalDaLimpeza $t.Botao })
        [void]$direita.Children.Add($caixa)
        $dica = if ($item.Aviso) { "$($item.Descricao)`n`n$($item.Aviso)" } else { $item.Descricao }
        if ($item.Motivo) { $dica += "`n`n$(if ($item.Medido) { 'Pode liberar mais' } else { 'Não medido' }): $($item.Motivo)" }
        $linha = New-Linha -Icone $item.Icone -Texto $item.Nome -Dica $dica -Direita $direita
        Set-Dica $caixa $dica
        [Windows.Automation.AutomationProperties]::SetAutomationId($linha, "tarefa:$($item.Id)")
        [Windows.Automation.AutomationProperties]::SetHelpText($linha, $dica)
        $linha
    })

    # sem a análise ligada, a linha não aparece
    if (-not $Dados.Acoes.Analisar) { return }
    $analisar = New-Botao 'Analisar'
    Set-Nome $analisar 'Analisar o espaço do disco'
    $analisar.Tag = $Dados
    $analisar.add_Click({ Invoke-Acao $this.Tag 'Analisar' })
    $espaco = New-Lista @(New-Linha -Icone 'hard_drive_20_regular' -Texto 'O que ocupa o disco' -Direita $analisar)
    $espaco.Margin = '0,10,0,0'
    $espaco
}
