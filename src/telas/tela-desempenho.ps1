# [parte] Desempenho. Dados = @{ Modos; Principais; Extras; Acoes = @{AplicarModo;Alternar;Executar} }
# Modo = @{Id;Nome;Icone;Marcado;Resumo}

function New-TelaDesempenho([hashtable]$Dados) {
    $aplicar = New-Botao 'Aplicar' -Principal
    $aplicar.Tag = $Dados
    $aplicar.add_Click({
        $d = $this.Tag
        $modo = $d.Modos | Where-Object Marcado | Select-Object -First 1
        # os modos sempre passam pela revisão antes de aplicar
        Show-Confirmacao -Titulo "Aplicar o modo $($modo.Nome)?" -Texto $modo.Resumo -Acao 'Aplicar' -Origem $this -Argumento @{ Dados = $d; Modo = $modo } -AoConfirmar {
            param($c) Invoke-Acao $c.Dados 'AplicarModo' $c.Modo
        }
    })
    New-Cabecalho 'Desempenho' @($aplicar)

    New-Colunas @(foreach ($m in $Dados.Modos) {
        $c = New-CartaoModo $m.Nome -Icone $m.Icone -Marcado:([bool]$m.Marcado)
        Set-Dica $c $m.Resumo
        $c.Tag = @{ Modo = $m; Dados = $Dados }
        $c.add_Checked({ foreach ($x in $this.Tag.Dados.Modos) { $x.Marcado = $x.Id -eq $this.Tag.Modo.Id } })
        $c
    })
    New-Secao 'Ajustes'
    New-Grupo -Principais @(foreach ($t in $Dados.Principais) { New-LinhaTarefa $t $Dados }) -Extras @(foreach ($t in $Dados.Extras) { New-LinhaTarefa $t $Dados })
}
