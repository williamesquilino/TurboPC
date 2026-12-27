# [parte] Jogos. Dados = @{ Equipamento; Principais; Extras; Acoes = @{Otimizar;Alternar;Executar;Equipamento} }
# Equipamento = @{Id;Icone;Texto;Botao}

function New-TelaJogos([hashtable]$Dados) {
    $otimizar = New-Botao 'Otimizar' -Principal
    $otimizar.Tag = $Dados
    $otimizar.add_Click({
        $texto = if ($this.Tag.Resumo) { $this.Tag.Resumo } else { 'Aplica o modo Jogos. Dá para desfazer no Histórico.' }
        Show-Confirmacao -Titulo 'Otimizar para jogos?' -Texto $texto -Acao 'Otimizar' -Origem $this -Argumento $this.Tag -AoConfirmar {
            param($d) Invoke-Acao $d 'Otimizar'
        }
    })
    New-Cabecalho 'Jogos' @($otimizar)

    New-Lista @(foreach ($e in $Dados.Equipamento) {
        $b = $null
        if ($e.Botao) {
            $b = New-Botao $e.Botao
            Set-Nome $b "$($e.Botao): $($e.Texto)"
            $b.Tag = @{ Item = $e; Dados = $Dados }
            $b.add_Click({ Invoke-Acao $this.Tag.Dados 'Equipamento' $this.Tag.Item })
        }
        New-Linha -Icone $e.Icone -Texto $e.Texto -Direita $b
    })
    New-Secao 'Ajustes'
    New-Grupo -Principais @(foreach ($t in $Dados.Principais) { New-LinhaTarefa $t $Dados }) -Extras @(foreach ($t in $Dados.Extras) { New-LinhaTarefa $t $Dados })
}
