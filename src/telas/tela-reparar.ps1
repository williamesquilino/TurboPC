# [parte] Reparar. Dados = @{ Sintomas; Resultados; SemCausa; Ferramentas;
#   Acoes = @{Verificar;Sintoma;Corrigir;TentarDeNovo;Proximo;ReparoCompleto;Executar} }
# Resultado = o do motor (Id;Estado;Texto;Detalhe;Correcao;Motivo) mais Nome;Icone;Dicas;Confirmar;Feito

function New-Aviso([string]$Icone, [string]$Cor, [string]$Titulo, [string]$Detalhe, $Botao) {
    New-Lista @(New-Linha -Icone $Icone -CorIcone $Cor -Texto $Titulo -Detalhe $Detalhe -Direita $Botao)
}

function New-TelaReparar([hashtable]$Dados) {
    $verificar = New-Botao 'Verificar' -Principal
    $verificar.Tag = $Dados
    $verificar.add_Click({ Invoke-Acao $this.Tag 'Verificar' })
    New-Cabecalho 'Reparar' @($verificar)

    New-Colunas @(foreach ($s in $Dados.Sintomas) {
        $b = New-Object Windows.Controls.Button
        $b.SetResourceReference([Windows.FrameworkElement]::StyleProperty, 'Sintoma')
        $caixa = New-Object Windows.Controls.StackPanel
        $i = New-Icone $s.Icone -Tamanho 26
        $i.HorizontalAlignment = 'Center'
        $t = New-Texto $s.Nome -Tamanho 12
        $t.HorizontalAlignment = 'Center'; $t.Margin = '0,8,0,0'
        [void]$caixa.Children.Add($i); [void]$caixa.Children.Add($t)
        $b.Content = $caixa
        Set-Nome $b $s.Nome
        $b.Tag = @{ Sintoma = $s; Dados = $Dados }
        $b.add_Click({ Invoke-Acao $this.Tag.Dados 'Sintoma' $this.Tag.Sintoma })
        $b
    })

    $todos = @($Dados.Resultados | Where-Object { $_ })
    $problemas = @(Get-Problemas $todos)
    $semLer = @($todos | Where-Object { $_.Estado -eq 'naoverificado' })
    $certos = @($todos | Where-Object { $_.Estado -eq 'certo' })

    if ($Dados.SemCausa) {
        $reparo = New-Botao 'Reparo completo'
        $reparo.Tag = $Dados
        $reparo.add_Click({ Invoke-Acao $this.Tag 'ReparoCompleto' })
        $aviso = New-Aviso 'info_20_regular' 'Texto2' 'Não achamos a causa' 'Próximo passo: reparo completo do Windows' $reparo
        $aviso.Margin = '0,22,0,0'
        $aviso
    } elseif (-not $problemas -and -not $semLer -and ($certos -or @($todos | Where-Object Recolhido))) {
        $aviso = New-Aviso 'checkmark_circle_20_filled' 'Certo' 'Tudo certo'
        $aviso.Margin = '0,22,0,0'
        $aviso
    }
    if ($problemas) { New-Secao 'Encontrado'; New-ListaDeResultados $problemas $Dados }
    if ($semLer) { New-Secao 'Não verificado'; New-ListaDeResultados $semLer $Dados }
    if ($certos) {
        New-Secao 'Sem problema'
        New-Lista @(foreach ($r in $certos) {
            $ok = New-Icone 'checkmark_circle_20_filled' -Cor 'Certo'
            Set-Nome $ok 'Sem problema'
            $linha = New-Linha -Icone (Get-IconeDaVerificacao $r.Icone) -Texto $r.Nome -Direita $ok
            $linha.ToolTip = New-Dica $r.Texto
            $linha })
    }
    Update-PontoReparar $todos

    $titulo = New-BotaoLinha 'Ferramentas' -Titulo
    $titulo.Margin = '0,18,0,6'
    $lista = New-Lista @(foreach ($t in $Dados.Ferramentas) { New-LinhaTarefa $t $Dados })
    $lista.Visibility = 'Collapsed'
    $titulo.Tag = $lista
    $titulo.add_Click({ Switch-Painel $this })
    $titulo
    $lista
}
