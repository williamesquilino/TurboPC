# [parte] Reparar. Dados = @{ Sintomas; Resultados; SemCausa; Ferramentas; Erro; Lentidao; Reparo;
#   Acoes = @{Verificar;Sintoma;Corrigir;TentarDeNovo;Proximo;ReparoCompleto;Executar;SalvarRelatorio} }
# Lentidao = o resultado "lentidao" (com Dados do motor); Reparo = o que Invoke-ReparoCompleto devolveu
# Resultado = o do motor (Id;Estado;Texto;Detalhe;Correcao;Motivo) mais Nome;Icone;Dicas;Confirmar;Feito

function New-Aviso([string]$Icone, [string]$Cor, [string]$Titulo, [string]$Detalhe, $Botao) {
    New-Lista @(New-Linha -Icone $Icone -CorIcone $Cor -Texto $Titulo -Detalhe $Detalhe -Direita $Botao)
}

# Ferramentas de reparo: os textos são cópia de src\biblioteca (um teste confere)
function Get-FerramentasDeReparo {
    foreach ($f in @(
        @('optimizedisk', 'Otimizar disco', 'hard_drive', 'Detecta sozinho: faz TRIM se for SSD e desfragmenta se for HD mecânico.', 'Em HD antigo a desfragmentação pode levar mais de uma hora.'),
        @('sfc', 'Arquivos do sistema', 'shield', 'Procura e corrige arquivos do Windows corrompidos. Bom para PC com erros estranhos ou tela azul.', 'Leva de 10 a 30 minutos.'),
        @('dism', 'Imagem do Windows', 'wrench', 'Conserta a base que o SFC usa. Rode antes do SFC quando o SFC não conseguir corrigir.', 'Precisa de internet e pode levar de 15 a 40 minutos.'),
        @('chkdsk', 'Erros no disco', 'document_search', 'Analisa o sistema de arquivos do C: sem precisar reiniciar (chkdsk /scan).', ''),
        @('netreset', 'Resetar a rede', 'globe', 'Para quando a internet "está conectada" mas nada abre.', 'Precisa reiniciar. Configurações de IP fixo e VPN podem precisar ser refeitas.'),
        @('wureset', 'Windows Update', 'arrow_sync', 'Para quando as atualizações ficam travadas em 0% ou falham sempre. Recria as pastas SoftwareDistribution e catroot2 (as antigas ficam com ".old").', 'O próximo Windows Update demora mais, porque ele reconstrói o histórico.'),
        @('printqueue', 'Fila de impressão', 'print', 'Para quando um documento trava a fila e nada mais imprime. Reinicia o Spooler e limpa os trabalhos presos.', 'Cancela todas as impressões que estão na fila.'),
        @('timesync', 'Relógio', 'clock', 'Sincroniza a hora com a internet ou com o servidor da empresa. Hora errada causa erro de certificado em sites e sistemas.', ''),
        @('audiostart', 'Serviço de som', 'speaker_2', 'Para quando o PC fica sem som porque o serviço de áudio do Windows parou ou foi desligado.', ''),
        @('iconcache', 'Ícones', 'image', 'Corrige ícones em branco, trocados ou que não atualizam na área de trabalho e no Explorador.', 'Vale depois de reiniciar.'))) {
        $icone = switch ($f[2]) {
            'hard_drive' { 'hard_drive_20_regular' } 'shield' { 'shield_20_regular' } 'wrench' { 'wrench_20_regular' }
            'document_search' { 'document_search_20_regular' } 'globe' { 'globe_20_regular' } 'arrow_sync' { 'arrow_sync_20_regular' }
            'print' { 'print_20_regular' } 'clock' { 'clock_20_regular' } 'speaker_2' { 'speaker_2_20_regular' } 'image' { 'image_20_regular' }
        }
        @{ Id = $f[0]; Nome = $f[1]; Icone = $icone; Descricao = $f[3]; Aviso = $f[4]; Botao = 'Executar' }
    }
}

# causas com as provas e o que fazer, ou "Não achamos a causa" com a orientação de medir de novo
function New-SecaoLentidao($Item, $Dados) {
    New-Secao 'Por que está lento'
    # programa em uso de propósito não é defeito, mas a pessoa fica sabendo quem pesa
    $pesa = @($Item.Dados.QuemPesa | Where-Object { $_ })
    if ($pesa) {
        $quem = New-Lista @(New-Linha -Icone 'apps_20_regular' -Texto 'Quem mais pesa no processador' -Detalhe (($pesa | ForEach-Object { "$($_.Nome) ($([math]::Round($_.Sustentado))%)" }) -join ', '))
        $quem.Margin = '0,0,0,8'
        $quem
    }
    if ($Item.Dados.SemCausa) {
        $medir = New-Botao 'Medir de novo'
        $medir.Tag = @{ Dados = $Dados; Item = $Item }
        $medir.add_Click({ Invoke-Acao $this.Tag.Dados 'TentarDeNovo' $this.Tag.Item })
        $reparo = New-Botao 'Reparo completo'
        $reparo.Margin = '8,0,0,0'
        $reparo.Tag = $Dados
        $reparo.add_Click({ Invoke-Acao $this.Tag 'ReparoCompleto' })
        $botoes = New-Object Windows.Controls.StackPanel
        $botoes.Orientation = 'Horizontal'
        [void]$botoes.Children.Add($medir); [void]$botoes.Children.Add($reparo)
        New-Aviso 'info_20_regular' 'Texto2' 'Não achamos a causa' 'Se o PC não estava lento agora, meça de novo na hora em que ele estiver' $botoes
        return
    }
    if ($Item.Estado -in 'atencao', 'urgente') { New-ListaDeResultados @($Item) $Dados }
    foreach ($c in @($Item.Dados.Causas)) {
        $certeza = if ($c.Confianca -eq 'provavel') { 'Provável' } else { 'Possível' }
        $cartao = New-Lista @(
            New-Linha -Icone 'top_speed_20_regular' -Texto $c.Texto -Direita (New-Texto $certeza -Tamanho 12 -Cor 'Texto2')
            foreach ($p in $c.Provas) { New-Linha -Icone 'info_20_regular' -CorIcone 'Texto2' -Texto $p }
            foreach ($p in $c.Sugestoes) { New-Linha -Icone 'wrench_20_regular' -Texto $p })
        $cartao.Margin = '0,8,0,0'
        $cartao
    }
}

function New-SecaoReparo($Reparo) {
    $titulos = @{ nadaerrado = 'Nada errado'; consertado = 'Consertado'; naoconsertou = 'Não consertou'; reiniciar = 'Falta reiniciar'; interrompido = 'Interrompido'; discoruim = 'Disco com problema' }
    New-Secao 'Reparo completo'
    New-Aviso 'wrench_20_regular' 'Texto' $titulos["$($Reparo.Resultado)"] $Reparo.Proximo
    $lista = New-Lista @(foreach ($e in $Reparo.Etapas) { New-LinhaDeEtapa $Global:EtapasReparo["$($e.Id)"] $e })
    $lista.Margin = '0,8,0,0'
    $lista
}

# Etapa = o que o motor devolveu; $null = ainda na fila
function New-LinhaDeEtapa([string]$Nome, $Etapa, [switch]$Rodando) {
    if ($Rodando) {
        return New-Linha -Icone (New-Girador -Tamanho 20) -Texto $Nome -Direita (New-Texto 'Fazendo' -Tamanho 12 -Cor 'Texto2')
    }
    if (-not $Etapa) { return New-Linha -Icone 'clock_20_regular' -CorIcone 'Texto2' -Texto $Nome -Direita (New-Texto 'Aguardando' -Tamanho 12 -Cor 'Texto2') }
    $icone, $cor, $palavra = switch ($Etapa.Estado) {
        'feito' { 'checkmark_circle_20_filled', 'Certo', 'Feito' }
        'consertou' { 'checkmark_circle_20_filled', 'Certo', 'Consertou' }
        'falhou' { 'error_circle_20_filled', 'Erro', 'Falhou' }
        default { 'info_20_regular', 'Texto2', 'Pulado' }
    }
    New-Linha -Icone $icone -CorIcone $cor -Texto $Nome -Detalhe $Etapa.Texto -Direita (New-Texto $palavra -Tamanho 12 -Cor 'Texto2')
}

function New-TelaReparar([hashtable]$Dados) {
    $verificar = New-Botao 'Verificar' -Principal
    $verificar.Tag = $Dados
    $verificar.add_Click({ Invoke-Acao $this.Tag 'Verificar' })
    $todos = @($Dados.Resultados | Where-Object { $_ })
    $botoes = @($verificar)
    if ($Dados.Acoes.SalvarRelatorio -and ($todos -or $Dados.Lentidao -or $Dados.Reparo)) {
        $salvar = New-Botao 'Salvar relatório'
        $salvar.Tag = $Dados
        $salvar.add_Click({ Invoke-Acao $this.Tag 'SalvarRelatorio' })
        $botoes = @($salvar, $verificar)
    }
    New-Cabecalho 'Reparar' $botoes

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

    if ($Dados.Erro) { $erro = New-Aviso 'error_circle_20_filled' 'Erro' 'Não deu para verificar' $Dados.Erro; $erro.Margin = '0,22,0,0'; $erro }
    if ($Dados.Lentidao) { New-SecaoLentidao $Dados.Lentidao $Dados }
    if ($Dados.Reparo) { New-SecaoReparo $Dados.Reparo }

    $problemas = @(Get-Problemas $todos)
    $semLer = @($todos | Where-Object { $_.Estado -eq 'naoverificado' })
    $certos = @($todos | Where-Object { $_.Estado -eq 'certo' })

    if ($Dados.Lentidao) { }
    elseif ($Dados.SemCausa) {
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
            # temperatura só de placa e disco não leva o certo: o processador ficou sem medir
            if ($r.Id -eq 'temperatura' -and $r.Dados -and $null -eq $r.Dados.Processador) {
                $medir = $null
                if ($Dados.Acoes.AtivarTemperatura -and $r.Dados.PrecisaDriver -ne $false) {
                    $medir = New-Botao 'Medir processador'
                    $medir.Tag = $Dados
                    $medir.add_Click({ Invoke-Acao $this.Tag 'AtivarTemperatura' })
                }
                $linha = New-Linha -Icone (Get-IconeDaVerificacao $r.Icone) -Texto $r.Nome -Detalhe 'Processador não medido' -Direita $medir
            } else {
                $ok = New-Icone 'checkmark_circle_20_filled' -Cor 'Certo'
                Set-Nome $ok 'Sem problema'
                $linha = New-Linha -Icone (Get-IconeDaVerificacao $r.Icone) -Texto $r.Nome -Direita $ok
            }
            $linha.ToolTip = New-Dica $r.Texto
            $linha })
    }
    Update-PontoReparar @($todos + $Dados.Lentidao)

    $titulo = New-BotaoLinha 'Ferramentas' -Titulo
    $titulo.Margin = '0,18,0,6'
    $comecar = New-Botao 'Começar'
    Set-Nome $comecar 'Começar: Reparo completo'
    $comecar.Tag = $Dados
    $comecar.add_Click({ Invoke-Acao $this.Tag 'ReparoCompleto' })
    $lista = New-Lista @(
        New-Linha -Icone 'wrench_20_regular' -Texto 'Reparo completo' -Detalhe 'Confere o disco e conserta os arquivos do Windows' -Direita $comecar
        foreach ($t in $Dados.Ferramentas) { New-LinhaTarefa $t $Dados })
    $lista.Visibility = 'Collapsed'
    $titulo.Tag = $lista
    $titulo.add_Click({ Switch-Painel $this })
    $titulo
    $lista
}
