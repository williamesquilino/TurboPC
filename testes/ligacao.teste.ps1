# Início e Reparar ligados ao motor, com o motor injetado: o motor é o de verdade, só as pontas
# (verificações, tarefas e leituras do PC) são de mentira. Nada lê nem muda o Windows.
$raizTelas = Join-Path (Split-Path $PSScriptRoot) 'src\telas'
foreach ($p in @('tema', 'icones', 'controles', 'janela') + @(Get-ChildItem $raizTelas -Filter tela-*.ps1 | ForEach-Object BaseName) + 'previa', 'ligacao', 'ligacao-telas') {
    $f = Join-Path $raizTelas "$p.ps1"; if (Test-Path $f) { . $f }
}
$raizInterface = Join-Path (Split-Path $raizTelas) 'interface'
. (Join-Path $raizInterface 'fps.ps1')
. (Join-Path $raizInterface 'programas.ps1')
. (Join-Path $raizInterface 'atualizacao.ps1')
$AppVersion = '2.0'
. (Join-Path $raizTelas 'acoes.ps1')
$EstilosXaml = [IO.File]::ReadAllText((Join-Path $raizTelas 'estilos.xaml'))

function Get-Arvore($Elemento) {
    $Elemento
    foreach ($f in [Windows.LogicalTreeHelper]::GetChildren($Elemento)) { if ($f -is [Windows.DependencyObject]) { Get-Arvore $f } }
}
function Get-Textos($Onde = $UI.Conteudo.Content) { @(Get-Arvore $Onde | Where-Object { $_ -is [Windows.Controls.TextBlock] } | ForEach-Object Text) }
function Get-PorNome([string]$Nome, $Onde = $UI.Conteudo.Content) {
    Get-Arvore $Onde | Where-Object { $_ -is [Windows.Controls.Primitives.ButtonBase] -and [Windows.Automation.AutomationProperties]::GetName($_) -eq $Nome } | Select-Object -First 1
}
function Push-Botao($b) { if (-not $b) { throw 'botão não encontrado' }; $b.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
function Assert-Texto([string[]]$Esperados) {
    $t = Get-Textos
    foreach ($e in $Esperados) { if ($t -notcontains $e) { throw "faltou '$e' em: $($t -join ' | ')" } }
}

# roda a fila de mensagens da janela até a condição valer
function Wait-Ate([scriptblock]$Condicao, [int]$Segundos = 20) {
    $fim = (Get-Date).AddSeconds($Segundos)
    while (-not (& $Condicao)) {
        if ((Get-Date) -gt $fim) { throw "tempo esgotado esperando: $Condicao" }
        $quadro = New-Object Windows.Threading.DispatcherFrame
        Start-Depois 30 { param($q) $q.Continue = $false } $quadro
        [Windows.Threading.Dispatcher]::PushFrame($quadro)
    }
}
function Wait-Trabalho { Wait-Ate { -not (Test-Ocupado) } }

# motor de verdade mais as trocas de cada teste
$motorReal = @($DiagLibrary, $CorrecaoLibrary, $ReparoLibrary, $RelatorioLibrary, $DadosLibrary, $AcoesLibrary | ForEach-Object { ". {$($_.ToString())}" }) -join "`r`n"
$semVerificacoes = '$Global:Verificacoes.Clear()'
function New-VerificacaoFalsa([string]$Id, [string]$Nome, [string]$Corpo, [int]$Limite = 10, [string]$Extra = '') {
    "Add-Verificacao -Id $Id -Nome '$Nome' -Icone info_20_regular -Limite $Limite $Extra -Coletar { @{ n = 1 } } -Avaliar { param(`$d) $Corpo }"
}
$quatroEstados = @(
    $semVerificacoes
    New-VerificacaoFalsa internet 'Internet' "New-Resultado -Id internet -Estado certo -Texto 'Internet funcionando'"
    New-VerificacaoFalsa som 'Som' "New-Resultado -Id som -Estado atencao -Texto 'Som parado' -Correcao iniciarsom"
    New-VerificacaoFalsa disco 'Disco' "throw 'quebrou'"
    New-VerificacaoFalsa equipamento 'Equipamento' "New-Resultado -Id equipamento -Estado naoaplica -Texto 'Sem bateria'"
) -join "`r`n"
$tudoCerto = @(
    $semVerificacoes
    New-VerificacaoFalsa internet 'Internet' "New-Resultado -Id internet -Estado certo -Texto 'Internet funcionando'"
    New-VerificacaoFalsa relogio 'Relógio' "New-Resultado -Id relogio -Estado certo -Texto 'Relógio certo'"
) -join "`r`n"

# Monta a janela ligada ao motor falso, sem mostrar nada na tela
function New-JanelaLigada([string]$Trocas = $tudoCerto, [string]$Biblioteca = '', [switch]$SemAdmin) {
    Initialize-Ligacao -Motor "$motorReal`r`n$Trocas" -Biblioteca $Biblioteca -Admin (-not $SemAdmin)
    $script:abertos = New-Object Collections.ArrayList
    $Ligacao.Abrir = { param($o) [void]$script:abertos.Add($o) }
    Register-TelasReais
    New-Janela -SemMovimento
}

Teste 'sem -Exemplo so entram as telas ligadas, sem nada inventado' {
    $null = New-JanelaLigada
    Igual 'inicio,reparar,limpar,desempenho,jogos,windows,programas,historico,config' ($Telas.Keys -join ',')
    foreach ($id in @($Telas.Keys)) { Verdade ($Telas[$id].Construir) }
    $t = Get-Textos
    Verdade ($t -contains 'Ainda não verificado')
    foreach ($inventado in 'Ryzen 5 3600', 'GTX 1660 SUPER', 'Desligou sozinho 7 vezes', 'Steam', '4,2 GB liberados') { Verdade ($t -notcontains $inventado) }
    Igual 'Collapsed' $UI.Ponto.Visibility
}
Teste 'medidor nao medido mostra traco, nunca zero' {
    $null = New-JanelaLigada
    Igual 4 @(Get-Textos | Where-Object { $_ -eq '–' }).Count
    Set-Medidas @{ Processador = @{ Valor = 0; Legenda = 'Processador de teste' }; Video = @{ Valor = $null; Legenda = 'Placa de teste' } }
    $t = Get-Textos
    Verdade ($t -contains '0%'); Verdade ($t -contains 'Processador de teste'); Verdade ($t -contains 'Placa de teste')
    Igual 3 @($t | Where-Object { $_ -eq '–' }).Count
}
Teste 'leitura inicial traz programas e recentes de verdade, com chaves' {
    $falsa = @'
function Get-StartupEntries { [pscustomobject]@{ Name = 'Programa B.lnk'; Enabled = $false; Approved = 'x' }; [pscustomobject]@{ Name = 'Programa A'; Enabled = $true; Approved = 'x' } }
function Get-UndoRuns { [pscustomobject]@{ Label = 'Correção: Acertar o relógio'; Date = (Get-Date).ToString('s') } }
'@
    $null = New-JanelaLigada "$tudoCerto`r`n$falsa"
    Start-LeituraInicial
    Wait-Ate { $null -ne $Ligacao.Inicializacao }
    Assert-Texto 'Programa A', 'Programa B', 'Correção: Acertar o relógio', 'Hoje'
    Verdade ([bool](Get-PorNome 'Programa A').IsChecked); Verdade (-not (Get-PorNome 'Programa B').IsChecked)
}
Teste 'leitura que falha nao deixa Lendo para sempre nem inventa lista vazia' {
    $null = New-JanelaLigada "$tudoCerto`r`nfunction Get-StartupEntries { throw 'x' }; function Get-UndoRuns { throw 'x' }"
    Start-LeituraInicial
    Wait-Ate { $null -ne $Ligacao.Inicializacao }
    Verdade (@(Get-Textos | Where-Object { $_ -eq 'Não deu para ler' }).Count -ge 2)
}
Teste 'verificar mostra os resultados reais em Reparar e Inicio' {
    $null = New-JanelaLigada $quatroEstados
    Push-Botao (Get-PorNome 'Verificar')
    Wait-Trabalho
    Igual 'reparar' $App.Tela
    Assert-Texto 'Encontrado', 'Som parado', 'Não verificado', 'Disco', 'Sem problema', 'Internet'
    Verdade ((Get-Textos) -notcontains 'Tudo certo'); Verdade ((Get-Textos) -notcontains 'Sem bateria')
    Igual 'Visible' $UI.Ponto.Visibility
    Show-Tela 'inicio'; Assert-Texto 'Som parado'
}
Teste 'tudo certo quando tudo foi verificado' {
    $null = New-JanelaLigada
    Start-VerificacaoReal; Wait-Trabalho
    Assert-Texto 'Tudo certo'; Igual 'Collapsed' $UI.Ponto.Visibility
    Show-Tela 'inicio'; Assert-Texto 'Tudo certo'
}
Teste 'durante a verificacao a tela mostra o passo, responde e deixa cancelar' {
    $lenta = @(
        $semVerificacoes
        New-VerificacaoFalsa internet 'Internet' "New-Resultado -Id internet -Estado certo -Texto 'ok'"
        "Add-Verificacao -Id som -Nome 'Som' -Icone info_20_regular -Limite 30 -Coletar { Start-Sleep 20; @{} } -Avaliar { New-Resultado -Id som -Estado certo -Texto 'ok' }"
    ) -join "`r`n"
    $null = New-JanelaLigada $lenta
    $relogio = [Diagnostics.Stopwatch]::StartNew()
    Start-VerificacaoReal
    Verdade ($relogio.Elapsed.TotalSeconds -lt 2)
    Wait-Ate { $Ligacao.Trabalho.Feitos.ContainsKey('internet') }
    Verdade (@(Get-Textos | Where-Object { $_ -like 'Verificando Som*' }).Count)
    Push-Botao (Get-PorNome 'Cancelar')
    Wait-Trabalho
    Verdade ($relogio.Elapsed.TotalSeconds -lt 15)
    Assert-Texto 'Não verificado', 'Som', 'Cancelado', 'Sem problema', 'Internet'
}
Teste 'motor que quebra nao deixa a tela presa' {
    $null = New-JanelaLigada "throw 'motor quebrado'"
    Start-VerificacaoReal; Wait-Trabalho
    Assert-Texto 'Não deu para verificar'
}
Teste 'sintoma roda so os seus itens e, sem problema, diz que nao achou a causa' {
    $trocas = @($tudoCerto; New-VerificacaoFalsa som 'Som' "New-Resultado -Id som -Estado atencao -Texto 'Som parado'") -join "`r`n"
    $null = New-JanelaLigada $trocas
    Show-Tela 'reparar'
    Push-Botao (Get-PorNome 'Sem internet'); Wait-Trabalho
    Assert-Texto 'Não achamos a causa', 'Internet', 'Relógio'
    Verdade ((Get-Textos) -notcontains 'Som parado'); Verdade ((Get-Textos) -notcontains 'Tudo certo')
    Verdade (Get-PorNome 'Reparo completo')
}

# ------------------------------------------------------------ correções

# cada correção com a sua verificação: o estado "consertado" fica num arquivo que a tarefa falsa cria
$marca = Join-Path $env:TEMP "tpc2-teste-$PID.marca"
function New-TrocasDeCorrecao([string]$Id, [string]$Correcao, [string]$Depois = 'certo', [string]$Ok = '$true') {
    @"
`$Global:Verificacoes.Clear()
Add-Verificacao -Id $Id -Nome '$Id' -Icone info_20_regular -Limite 10 -Coletar { @{ feito = Test-Path '$marca' } } -Avaliar {
    param(`$d)
    if (`$d.feito) { New-Resultado -Id $Id -Estado $Depois -Texto 'Depois do reparo' }
    else { New-Resultado -Id $Id -Estado atencao -Texto 'Com problema' -Correcao $Correcao }
}
function Invoke-TTasks { param([string[]]`$Ids, [string]`$Label, [switch]`$PassThru, [switch]`$Historico)
    Set-Content '$marca' (`$Ids -join ',')
    [pscustomobject]@{ Id = `$Ids[0]; Ok = $Ok; Mensagem = 'mensagem da tarefa'; Situacao = `$null } }
"@
}
function Test-Correcao([string]$Trocas, [string]$Botao = 'Corrigir: Com problema', [switch]$SemAdmin) {
    Remove-Item $marca -ErrorAction SilentlyContinue
    $null = New-JanelaLigada $Trocas -SemAdmin:$SemAdmin
    Start-VerificacaoReal; Wait-Trabalho
    Push-Botao (Get-PorNome $Botao)
}

Teste 'corrigir so diz Resolvido quando o novo teste comprova' {
    Test-Correcao (New-TrocasDeCorrecao som iniciarsom)
    Wait-Trabalho
    Igual 'audiostart' (Get-Content $marca)
    Igual 'resolvido' $Ligacao.Resultados.som.Feito.Resultado
    Wait-Ate { $Ligacao.Resultados.som.Recolhido }
    Igual 'Collapsed' $UI.Ponto.Visibility
}
Teste 'problema que continua nao vira Resolvido' {
    Test-Correcao (New-TrocasDeCorrecao som iniciarsom -Depois atencao)
    Wait-Trabalho
    Assert-Texto 'Não resolveu: Depois do reparo. Reinicie o computador e confira a saída de som escolhida'
    Verdade ((Get-Textos) -notcontains 'Resolvido')
}
Teste 'tarefa que falha mostra o motivo' {
    Test-Correcao (New-TrocasDeCorrecao som iniciarsom -Ok '$false')
    Wait-Trabalho
    Assert-Texto 'Não resolveu: mensagem da tarefa. Reinicie o computador e confira a saída de som escolhida'
}
Teste 'correcao com aviso so roda depois de confirmar' {
    Test-Correcao (New-TrocasDeCorrecao impressora printqueue)
    Assert-Texto 'Com problema'
    Verdade ((Get-Textos $UI.Camada) -contains 'Cancela todas as impressões que estão na fila.')
    Verdade (-not (Test-Ocupado)); Verdade (-not (Test-Path $marca))
    Push-Botao (Get-PorNome 'Cancelar' $UI.Camada)
    Verdade (-not (Test-Path $marca))
    Push-Botao (Get-PorNome 'Corrigir: Com problema')
    Push-Botao (Get-PorNome 'Corrigir' $UI.Camada)
    Wait-Trabalho
    Igual 'printqueue' (Get-Content $marca)
}
Teste 'falta reiniciar, e reiniciar so com confirmacao' {
    Test-Correcao (New-TrocasDeCorrecao internet netreset)
    Push-Botao (Get-PorNome 'Corrigir' $UI.Camada); Wait-Trabalho
    Assert-Texto 'Aplicado. Falta reiniciar o computador'
    Push-Botao (Get-PorNome 'Reiniciar: Com problema'); Igual 0 $abertos.Count
    Push-Botao (Get-PorNome 'Reiniciar' $UI.Camada); Igual 'reiniciar' ($abertos -join ',')
}
Teste 'falta testar oferece procurar atualizacoes' {
    Test-Correcao (New-TrocasDeCorrecao atualizacoes wureset)
    Push-Botao (Get-PorNome 'Corrigir' $UI.Camada); Wait-Trabalho
    Assert-Texto 'Aplicado, falta testar'
    Push-Botao (Get-PorNome 'Procurar atualizações: Com problema'); Igual 'atualizacoes' ($abertos -join ',')
}
Teste 'correcao de abrir so abre, sem rodar tarefa' {
    Test-Correcao (New-TrocasDeCorrecao protecao abrirseguranca) -Botao 'Abrir: Com problema'
    Wait-Trabalho
    Igual 'abrirseguranca' ($abertos -join ','); Verdade (-not (Test-Path $marca))
    Assert-Texto 'Aberto no Windows'
}
Teste 'sem administrador nenhum reparo roda, e a tela diz por que' {
    Test-Correcao (New-TrocasDeCorrecao som iniciarsom) -SemAdmin
    Verdade (-not (Test-Ocupado)); Verdade (-not (Test-Path $marca))
    Assert-Texto 'Precisa abrir o TurboPC como administrador'
}
Teste 'ferramenta de reparo roda a tarefa escolhida e mostra o que aconteceu' {
    Remove-Item $marca -ErrorAction SilentlyContinue
    $null = New-JanelaLigada (New-TrocasDeCorrecao som iniciarsom)
    Show-Tela 'reparar'
    Push-Botao (Get-PorNome 'Executar: Serviço de som'); Wait-Trabalho
    Igual 'audiostart' (Get-Content $marca)
    Verdade ((Get-Textos $UI.Camada) -contains 'mensagem da tarefa')
}
Remove-Item $marca -ErrorAction SilentlyContinue

# ------------------------------------------------------------ PC lento

function New-TrocasDeLentidao([string]$Avaliar) {
    @($tudoCerto; New-VerificacaoFalsa lentidao 'Por que está lento' $Avaliar -Extra '-SobDemanda') -join "`r`n"
}
Teste 'PC lento mostra causa, provas e o que fazer' {
    $trocas = New-TrocasDeLentidao @'
New-Resultado -Id lentidao -Estado atencao -Texto 'Falta memória' -Dados @{ SemCausa = $false; Causas = @(@{ Id = 'memoria'; Confianca = 'provavel'; Texto = 'Falta memória'; Provas = @('só 200 MB livres'); Sugestoes = @('Feche o que não estiver usando'); Correcao = $null }) }
'@
    $null = New-JanelaLigada $trocas
    Show-Tela 'reparar'; Push-Botao (Get-PorNome 'PC lento'); Wait-Trabalho
    Assert-Texto 'Por que está lento', 'Falta memória', 'Provável', 'só 200 MB livres', 'Feche o que não estiver usando'
    Verdade ((Get-Textos) -notcontains 'Tudo certo')
}
Teste 'PC lento sem causa manda medir de novo quando estiver lento' {
    $trocas = New-TrocasDeLentidao "New-Resultado -Id lentidao -Estado certo -Texto 'Não achamos a causa' -Dados @{ SemCausa = `$true; Causas = @() }"
    $null = New-JanelaLigada $trocas
    Start-VerificacaoReal -Ids lentidao, internet -Sintoma; Wait-Trabalho
    Assert-Texto 'Não achamos a causa', 'Se o PC não estava lento agora, meça de novo na hora em que ele estiver'
    Verdade ((Get-Textos) -notcontains 'Tudo certo')
    Verdade (Get-PorNome 'Medir de novo')
}

# ------------------------------------------------------------ reparo completo e relatório

$etapasFalsas = @"
$tudoCerto
function Get-EtapasPadrao {
    @{
        saude  = { New-Resultado -Id disco -Estado certo -Texto 'Disco bom' }
        ponto  = { @{ Ok = `$true } }
        chkdsk = { Start-Sleep -Milliseconds 1500; @{ Ok = `$true } }
        dism   = { @{ Ok = `$true; Situacao = 'intacto'; Mensagem = 'Imagem íntegra' } }
        sfc    = { @{ Ok = `$true; Situacao = 'intacto'; Mensagem = 'Arquivos íntegros' } }
    }
}
function Get-EstadoBitLocker { @{ Estado = 'desligado' } }
"@
$cincoEtapas = 'Saúde do disco', 'Ponto de restauração', 'Verificação do disco (chkdsk)', 'Imagem do Windows (DISM)', 'Arquivos do sistema (SFC)'

Teste 'reparo completo avisa a duracao antes e mostra as cinco etapas' {
    $null = New-JanelaLigada $etapasFalsas
    Show-Tela 'reparar'; Push-Botao (Get-PorNome 'Ferramentas'); Push-Botao (Get-PorNome 'Começar: Reparo completo')
    Wait-Ate { $App.Confirmacao }
    Verdade (-not (Test-Ocupado))
    Verdade (@(Get-Textos $UI.Camada | Where-Object { $_ -like '*mais de 1 hora*' }).Count)
    Verdade (-not (@(Get-Textos $UI.Camada) -like '*BitLocker*'))
    Push-Botao (Get-PorNome 'Começar' $UI.Camada)
    Assert-Texto $cincoEtapas
    Wait-Trabalho
    if (-not $Ligacao.Reparo) { throw "sem resultado: $($Ligacao.Erro) | $($Ligacao.Trabalho.Tipo) | $(Get-Textos)" }
    Igual 'nadaerrado' $Ligacao.Reparo.Resultado
    Assert-Texto ($cincoEtapas + 'Nada errado', 'Arquivos íntegros')
}
Teste 'reparo completo para entre etapas, sem cortar a do meio' {
    $null = New-JanelaLigada $etapasFalsas
    Start-ReparoReal
    Wait-Ate { $Ligacao.Trabalho.Feitos.ContainsKey('ponto') }
    Push-Botao (Get-PorNome 'Parar depois desta etapa')
    Wait-Trabalho
    Igual 'interrompido' $Ligacao.Reparo.Resultado
    Igual 'feito' ($Ligacao.Reparo.Etapas | Where-Object { $_.Id -eq 'chkdsk' }).Estado
    Igual 'pulado' ($Ligacao.Reparo.Etapas | Where-Object { $_.Id -eq 'sfc' }).Estado
    Assert-Texto 'Interrompido', 'Pulado'
}
Teste 'sem administrador o reparo completo nao comeca' {
    $null = New-JanelaLigada $etapasFalsas -SemAdmin
    Confirm-ReparoReal
    Verdade ((Get-Textos $UI.Camada) -contains 'Precisa abrir o TurboPC como administrador')
    Verdade (-not (Test-Ocupado))
}
Teste 'salvar relatorio grava o que foi verificado e abre o arquivo' {
    $pasta = Join-Path $env:TEMP "tpc2-relatorio-$PID"
    $null = New-JanelaLigada $quatroEstados
    Show-Tela 'reparar'; Verdade (-not (Get-PorNome 'Salvar relatório'))
    $Ligacao.PastaRelatorio = $pasta
    Start-VerificacaoReal; Wait-Trabalho
    Push-Botao (Get-PorNome 'Salvar relatório'); Wait-Trabalho
    try {
        $arquivo = @(Get-ChildItem $pasta -Filter *.html)
        Igual 1 $arquivo.Count
        Verdade ([IO.File]::ReadAllText($arquivo[0].FullName).Contains('Som parado'))
        Igual $arquivo[0].FullName ($abertos -join ',')
    } finally { Remove-Item $pasta -Recurse -Force -ErrorAction SilentlyContinue }
}
Teste 'verificar no meio de um reparo entra uma vez so na fila e avisa' {
    Remove-Item $marca -ErrorAction SilentlyContinue
    $lento = (New-TrocasDeCorrecao som iniciarsom) -replace 'function Invoke-TTasks \{ (param\([^)]*\))', 'function Invoke-TTasks { $1 Start-Sleep 2'
    $null = New-JanelaLigada $lento
    Start-VerificacaoReal; Wait-Trabalho
    Push-Botao (Get-PorNome 'Corrigir: Com problema')
    Start-VerificacaoReal; Start-VerificacaoReal
    Igual 1 $Ligacao.Fila.Count
    Verdade ((Get-Textos $UI.Camada) -contains 'Começa quando o reparo atual terminar.')
    Wait-Trabalho
    Remove-Item $marca -ErrorAction SilentlyContinue
}
Teste 'a biblioteca de verdade e o motor carregam juntos na thread' {
    Initialize-Ligacao -Motor $motorReal -Biblioteca ". {$($TaskLibrary.ToString())}" -Admin $false
    $caixa = @{}
    # só pergunta se as funções existem: nada é executado
    $null = Start-Trabalho -Tipo leitura -ComBiblioteca -Corpo {
        @{ Faltam = @('Invoke-TTasks', 'Invoke-Correcao', 'Get-EtapasPadrao', 'New-TRestorePoint', 'Get-StartupEntries', 'Get-UndoRuns', 'Get-UserDesktop', 'Get-ItensLimpeza', 'Set-Chave' | Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) }) -join ','
           Tarefas = @($TTasks).Count }
    } -Contexto $caixa -AoFim { param($t, $fim, $erro) $t.Contexto.Fim = $fim; $t.Contexto.Erro = $erro }
    Wait-Trabalho
    Igual $null $caixa.Erro
    Igual '' $caixa.Fim.Faltam
    Igual 60 $caixa.Fim.Tarefas
}
Teste 'WMI parado vira achado no topo, com a explicacao, em Reparar e no Inicio' {
    $travadas = foreach ($i in 'disco', 'protecao', 'equipamento') { "Add-Verificacao -Id $i -Nome '$i' -Icone info_20_regular -Limite 1 -Coletar { Start-Sleep 8; @{} } -Avaliar { }" }
    $trocas = @($semVerificacoes
        New-VerificacaoFalsa desligamentos 'Desligamentos' "New-Resultado -Id desligamentos -Estado urgente -Texto 'Desligou sozinho'"
        $travadas
        New-VerificacaoFalsa internet 'Internet' "New-Resultado -Id internet -Estado certo -Texto 'ok'"
        "function Get-ClientesWmi { 'programax (3 vezes)' }") -join "`r`n"
    $null = New-JanelaLigada $trocas
    Start-VerificacaoReal; Wait-Trabalho
    $titulo = 'Uma parte do Windows (WMI) não está respondendo'
    foreach ($tela in 'reparar', 'inicio') {
        Show-Tela $tela; $t = Get-Textos
        Assert-Texto $titulo
        Verdade ([array]::IndexOf($t, $titulo) -lt [array]::IndexOf($t, 'Desligou sozinho'))
        Verdade (@($t | Where-Object { $_ -like '*programax (3 vezes)*' }).Count)
    }
    # conferir outra coisa depois não apaga o achado nem o repete
    Start-VerificacaoReal -Ids internet; Wait-Trabalho
    Igual 1 @(Get-Textos | Where-Object { $_ -eq $titulo }).Count
}
Teste 'toda verificacao e todo sintoma tem icone' {
    . $DiagLibrary   # lista limpa: os testes do motor registram verificações de mentira
    foreach ($v in $Global:Verificacoes) { Verdade ((Get-IconeDaVerificacao $v.Id) -ne 'info_20_regular'); Verdade $Icones.ContainsKey((Get-IconeDaVerificacao $v.Id)) }
    foreach ($s in Get-Sintomas) { Verdade $Icones.ContainsKey($s.Icone) }
}

# ------------------------------------------------------------ administrador

Teste 'negar a elevacao segue em modo leitura; sem negar, a 1.x continua saindo' {
    $arquivo = Join-Path (Split-Path $raizTelas) 'core\elevacao.ps1'
    $filho = Join-Path $env:TEMP "tpc2-elev-$PID.ps1"
    $corpo = "function Start-Process { throw 'negado' }`r`n`$ModoLeituraSeNegar = `$args[0] -eq 'leitura'`r`n" + [IO.File]::ReadAllText($arquivo) + "`r`n'seguiu:' + `$ModoLeitura"
    [IO.File]::WriteAllText($filho, $corpo, (New-Object Text.UTF8Encoding $true))
    try {
        if (([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { return }
        $sim = powershell -NoProfile -ExecutionPolicy Bypass -File $filho leitura 6>$null
        Verdade ($sim -contains 'seguiu:True')
        $nao = powershell -NoProfile -ExecutionPolicy Bypass -File $filho nada 6>$null
        Verdade (-not (@($nao) -like 'seguiu*'))
    } finally { Remove-Item $filho -ErrorAction SilentlyContinue }
}

# ------------------------------------------------------------ temperatura

$temperaturaSemCpu = @(
    $semVerificacoes
    New-VerificacaoFalsa temperatura 'Temperatura' "New-Resultado -Id temperatura -Estado certo -Texto 'Temperatura normal: disco 40' -Dados @{ Processador = `$null }"
    New-VerificacaoFalsa internet 'Internet' "New-Resultado -Id internet -Estado certo -Texto 'ok'"
) -join "`r`n"
Teste 'temperatura sem o processador nao leva marca de certo e diz o que faltou' {
    $null = New-JanelaLigada $temperaturaSemCpu
    Start-VerificacaoReal; Wait-Trabalho
    Assert-Texto 'Temperatura', 'Processador não medido'
    Igual 1 @(Get-Arvore $UI.Conteudo.Content | Where-Object { $_ -is [Windows.FrameworkElement] -and [Windows.Automation.AutomationProperties]::GetName($_) -eq 'Sem problema' }).Count
}
Teste 'medir processador pede confirmacao, instala fora da janela e confere de novo' {
    $env:TPC2_LEITOR = Join-Path $env:TEMP "tpc2-leitor-$PID"; Remove-Item $env:TPC2_LEITOR -ErrorAction SilentlyContinue
    $falso = "function Install-LeitorTemperatura { param([switch]`$Confirmado) Set-Content -LiteralPath `$env:TPC2_LEITOR -Value `"`$Confirmado`"; @{ Ok = `$true; Texto = 'Leitor instalado' } }"
    $null = New-JanelaLigada "$temperaturaSemCpu`r`n$falso"
    Start-VerificacaoReal; Wait-Trabalho
    Push-Botao (Get-PorNome 'Medir processador')
    Verdade ((Get-Textos $UI.Camada) -contains $Global:TextoLeitor)
    Verdade (-not (Test-Path $env:TPC2_LEITOR))
    Push-Botao (Get-PorNome 'Instalar' $UI.Camada)
    Wait-Trabalho
    Igual 'True' (Get-Content $env:TPC2_LEITOR)
    Verdade ((Get-Textos $UI.Camada) -contains 'Leitor instalado')
    Remove-Item $env:TPC2_LEITOR -ErrorAction SilentlyContinue
}
Teste 'com o leitor ja instalado nao ha botao de medir' {
    $trocas = $temperaturaSemCpu.Replace('Processador = $null', 'Processador = $null; PrecisaDriver = $false')
    $null = New-JanelaLigada $trocas
    Start-VerificacaoReal; Wait-Trabalho
    Assert-Texto 'Processador não medido'
    Verdade (-not (Get-PorNome 'Medir processador'))
}
Teste 'sem administrador o leitor nao e instalado' {
    $null = New-JanelaLigada $temperaturaSemCpu -SemAdmin
    Start-VerificacaoReal; Wait-Trabalho
    Push-Botao (Get-PorNome 'Medir processador')
    Verdade ((Get-Textos $UI.Camada) -contains 'Precisa abrir o TurboPC como administrador')
}

# ------------------------------------------------------------ inicialização, relatório, limpar, medidores

$entradas = @'
$Global:Marca = $env:TPC2_MARCA
function Get-StartupEntries { [pscustomobject]@{ Name = 'Programa A'; Enabled = -not (Test-Path $Global:Marca); Approved = 'x' } }
function Set-StartupEntry($e, $ligar) { Start-Sleep -Milliseconds 300; if (-not $ligar) { Set-Content -LiteralPath $Global:Marca -Value 1 } }
function Get-UndoRuns { }
'@
Teste 'chave de abrir com o Windows so muda depois de reler' {
    $env:TPC2_MARCA = Join-Path $env:TEMP "tpc2-ini-$PID"; Remove-Item $env:TPC2_MARCA -ErrorAction SilentlyContinue
    $null = New-JanelaLigada "$tudoCerto`r`n$entradas"
    Start-LeituraInicial; Wait-Ate { $null -ne $Ligacao.Inicializacao }
    $c = Get-PorNome 'Programa A'
    $c.IsChecked = $false; Push-Botao $c
    Verdade ([bool]$c.IsChecked); Verdade (-not $c.IsEnabled)
    Wait-Trabalho
    Verdade (-not (Get-PorNome 'Programa A').IsChecked)
    Remove-Item $env:TPC2_MARCA -ErrorAction SilentlyContinue
}
Teste 'gravacao que nao pega deixa a chave onde estava e avisa' {
    $env:TPC2_MARCA = Join-Path $env:TEMP "tpc2-ini2-$PID"; Remove-Item $env:TPC2_MARCA -ErrorAction SilentlyContinue
    $null = New-JanelaLigada "$tudoCerto`r`n$entradas`r`nfunction Set-StartupEntry { }"
    Start-LeituraInicial; Wait-Ate { $null -ne $Ligacao.Inicializacao }
    $c = Get-PorNome 'Programa A'; $c.IsChecked = $false; Push-Botao $c
    Wait-Trabalho
    Verdade ([bool](Get-PorNome 'Programa A').IsChecked)
    Verdade (@(Get-Textos $UI.Camada | Where-Object { $_ -like 'Não mudou*' }).Count)
}
Teste 'sem administrador a chave nao grava' {
    $env:TPC2_MARCA = Join-Path $env:TEMP "tpc2-ini3-$PID"; Remove-Item $env:TPC2_MARCA -ErrorAction SilentlyContinue
    $null = New-JanelaLigada "$tudoCerto`r`n$entradas" -SemAdmin
    Start-LeituraInicial; Wait-Ate { $null -ne $Ligacao.Inicializacao }
    $c = Get-PorNome 'Programa A'; $c.IsChecked = $false; Push-Botao $c
    Verdade (-not (Test-Ocupado)); Verdade ([bool]$c.IsChecked)
    Verdade ((Get-Textos $UI.Camada) -contains 'Precisa abrir o TurboPC como administrador')
}
Teste 'relatorio vai para a Area de Trabalho de quem esta logado' {
    $pasta = Join-Path $env:TEMP "tpc2-mesa-$PID"
    $env:TPC2_MESA = $pasta
    $null = New-JanelaLigada "$quatroEstados`r`nfunction Get-UserDesktop { `$env:TPC2_MESA }; function Get-StartupEntries { }; function Get-UndoRuns { }"
    Start-LeituraInicial; Wait-Ate { $null -ne $Ligacao.Inicializacao }
    Igual $pasta $Ligacao.Mesa
    Start-VerificacaoReal; Wait-Trabalho
    Push-Botao (Get-PorNome 'Salvar relatório'); Wait-Trabalho
    try { Igual 1 @(Get-ChildItem $pasta -Filter *.html).Count } finally { Remove-Item $pasta -Recurse -Force -ErrorAction SilentlyContinue }
}
Teste 'Limpar vai para a tela do TurboPC, nao para o Windows' {
    $trocas = @($semVerificacoes; New-VerificacaoFalsa espaco 'Espaço' "New-Resultado -Id espaco -Estado atencao -Texto 'Pouco espaço' -Correcao limpar") -join "`r`n"
    $null = New-JanelaLigada $trocas
    $Telas.limpar.Construir = { New-Cabecalho 'Limpar de teste' }
    Start-VerificacaoReal; Wait-Trabalho
    Push-Botao (Get-PorNome 'Limpar: Pouco espaço')
    Igual 'limpar' $App.Tela
    Igual 0 $abertos.Count
}
Teste 'WMI parado nos medidores mostra Nao medido, nunca Lendo para sempre' {
    $null = New-JanelaLigada "$tudoCerto`r`nfunction Invoke-ComLimite { @{ Respondeu = `$false } }"
    Start-Medidas
    Wait-Ate { $Ligacao.Medidas.Memoria.Legenda -ne 'Lendo…' }
    foreach ($m in $Ligacao.Medidas.Values) { Igual 'Não medido' $m.Legenda; Igual $null $m.Valor }
    Verdade ((Get-Textos) -notcontains 'Lendo…' -or -not $Ligacao.Inicializacao)
    foreach ($t in $Ligacao.Soltos) { $t.Controle.Cancelar = $true }
}
Teste 'leitura que nao volta estoura o limite e avisa' {
    $null = New-JanelaLigada
    $caixa = @{}
    $null = Start-Trabalho -Tipo leitura -Solto -Limite 1 -Corpo { Start-Sleep 30; @{} } -Contexto $caixa -AoFim { param($t, $fim, $erro) $t.Contexto.Erro = $erro }
    Wait-Ate { $caixa.ContainsKey('Erro') } 10
    Igual 'o Windows não respondeu' $caixa.Erro
    Igual 0 $Ligacao.Soltos.Count
}

# ------------------------------------------------------------ Limpar

function Get-Lido([string]$Chave) { Wait-Ate { $Ligacao.Lido.ContainsKey($Chave) } 30 }
$env:TPC2_FEITO = Join-Path $env:TEMP "tpc2-feito-$PID"
function Get-Feito { if (Test-Path $env:TPC2_FEITO) { @(Get-Content $env:TPC2_FEITO) } else { @() } }
function Reset-Feito { Remove-Item $env:TPC2_FEITO -ErrorAction SilentlyContinue }

$limpezaFalsa = @'
function Get-ItensLimpeza { param($Progresso, $Controle)
    & $Progresso 50 'Temporários'
    @{ Id = 'temp'; Nome = 'Temporários'; Icone = 'document_20_regular'; Descricao = 'd'; Aviso = ''; Marcado = $true; Tamanho = 1GB; Medido = $true; Parcial = $false; Motivo = $null }
    @{ Id = 'wucache'; Nome = 'Atualizações antigas'; Icone = 'arrow_sync_20_regular'; Descricao = 'd'; Aviso = ''; Marcado = $true; Tamanho = 200MB; Medido = $true; Parcial = $true; Motivo = 'há pastas fechadas' }
    @{ Id = 'cleanmgr'; Nome = 'Limpeza do Windows'; Icone = 'broom_20_regular'; Descricao = 'd'; Aviso = 'demora'; Marcado = $false; Tamanho = $null; Medido = $false; Parcial = $false; Motivo = 'o Windows decide' }
    @{ Id = 'recycle'; Nome = 'Lixeira'; Icone = 'bin_recycle_20_regular'; Descricao = 'd'; Aviso = 'Apaga de vez.'; Marcado = $true; Tamanho = 0; Medido = $true; Parcial = $false; Motivo = $null }
}
function Invoke-TTasks { param($Ids, $Label, [switch]$PassThru, [switch]$Historico, $OnProgress, [switch]$RestorePoint)
    Add-Content $env:TPC2_FEITO ($Ids -join ',')
    $Global:TotalFreed = [long](700MB)
    foreach ($i in $Ids) { [pscustomobject]@{ Id = $i; Ok = $true; Mensagem = 'ok' } }
}
'@
function New-JanelaDeLimpar([switch]$SemAdmin) {
    Reset-Feito
    $null = New-JanelaLigada "$tudoCerto`r`n$limpezaFalsa" -SemAdmin:$SemAdmin
    Show-Tela 'limpar'; Get-Lido limpar
}

Teste 'limpar mostra o medido, o pelo menos e o nao medido, nunca zero no lugar' {
    New-JanelaDeLimpar
    Assert-Texto '1,0 GB', 'pelo menos 200 MB', 'Não medido', '0 MB', 'Limpar pelo menos 1,2 GB'
    Verdade (Get-PorNome 'O que ocupa espaço')
}
Teste 'limpar confirma, pergunta a parte pela Lixeira e mostra o liberado de verdade' {
    New-JanelaDeLimpar
    Push-Botao (Get-PorNome 'Limpar pelo menos 1,2 GB')
    Push-Botao (Get-PorNome 'Limpar' $UI.Camada)
    Verdade ((Get-Textos $UI.Camada) -contains 'Esvaziar a Lixeira também?')
    Igual 0 @(Get-Feito).Count
    Push-Botao (Get-PorNome 'Esvaziar e limpar' $UI.Camada)
    Wait-Trabalho
    Igual 'temp,wucache,recycle' (Get-Feito)
    Assert-Texto 'Pelo menos 700 MB liberados'
}
Teste 'cancelar na Lixeira nao limpa nada' {
    New-JanelaDeLimpar
    Push-Botao (Get-PorNome 'Limpar pelo menos 1,2 GB')
    Push-Botao (Get-PorNome 'Limpar' $UI.Camada)
    Push-Botao (Get-PorNome 'Cancelar' $UI.Camada)
    Verdade (-not (Test-Ocupado)); Igual 0 @(Get-Feito).Count
}
Teste 'sem administrador nao limpa' {
    New-JanelaDeLimpar -SemAdmin
    Push-Botao (Get-PorNome 'Limpar pelo menos 1,2 GB')
    Push-Botao (Get-PorNome 'Limpar' $UI.Camada)
    Push-Botao (Get-PorNome 'Esvaziar e limpar' $UI.Camada)
    Verdade (-not (Test-Ocupado)); Igual 0 @(Get-Feito).Count
    Verdade ((Get-Textos $UI.Camada) -contains 'Precisa abrir o TurboPC como administrador')
}
Teste 'a medicao mostra progresso e cancelar chega a quem mede' {
    $lenta = @'
function Get-ItensLimpeza { param($Progresso, $Controle)
    & $Progresso 10 'Navegadores'
    while (-not $Controle.Cancelar) { Start-Sleep -Milliseconds 50 }
    @{ Id = 'temp'; Nome = 'Temporários'; Icone = 'document_20_regular'; Descricao = 'd'; Marcado = $true; Tamanho = $null; Medido = $false; Parcial = $false; Motivo = 'cancelado' }
}
'@
    $null = New-JanelaLigada "$tudoCerto`r`n$lenta"
    Show-Tela 'limpar'
    Wait-Ate { (Get-Textos) -contains 'Medindo Navegadores… 10%' }
    Push-Botao (Get-PorNome 'Cancelar')
    Get-Lido limpar
    Assert-Texto 'Não medido', 'Limpar'
}

# ------------------------------------------------------------ Desempenho e Windows

$ajustesFalsos = @'
$Global:Modes = [ordered]@{ Recomendado = @{ Ids = @('powerplan', 'startupdelay', 'temp') } }
function Get-ProfileIds($m) { @($Global:Modes[$m].Ids) }
$TTasks = @(
    @{ Id = 'powerplan'; Name = 'Energia no máximo'; Warn = '' }
    @{ Id = 'startupdelay'; Name = 'Iniciar mais rápido'; Warn = '' }
    @{ Id = 'temp'; Name = 'Temporários'; Warn = '' })
function Get-EstadoTarefa { param([string[]]$Ids)
    foreach ($id in $Ids) {
        $e = @{ Id = $id; Estado = 'desligado'; Bloqueado = $false; Motivo = $null }
        if ($id -eq 'startupdelay') { $e.Estado = 'ligado' }
        if ($id -eq 'visualfx') { $e.Estado = 'parcial' }
        if ($id -eq 'transparency') { $e.Estado = 'desconhecido'; $e.Motivo = 'Sem como ler' }
        if ($id -eq 'browserbg') { $e.Bloqueado = $true; $e.Motivo = 'Política da empresa' }
        if ($id -eq 'powerplan' -and (Get-Content $env:TPC2_FEITO -ErrorAction SilentlyContinue) -contains 'powerplan=True') { $e.Estado = 'ligado' }
        $e
    }
}
function Set-Chave { param($Id, [bool]$Ligar)
    Start-Sleep -Milliseconds 300; Add-Content $env:TPC2_FEITO "$Id=$Ligar"
    if ($Id -eq 'visualfx') { return @{ Id = $Id; Resultado = 'naomudou'; Estado = 'parcial'; Texto = 'O Windows continua como antes' } }
    @{ Id = $Id; Resultado = 'mudou'; Estado = 'ligado'; Texto = 'Agora está ligado' }
}
function Invoke-TTasks { param($Ids, $Label, [switch]$PassThru, [switch]$Historico, $OnProgress, [switch]$RestorePoint)
    Add-Content $env:TPC2_FEITO "$Label|$($Ids -join ',')|$([bool]$RestorePoint)"
    foreach ($i in $Ids) { [pscustomobject]@{ Id = $i; Ok = $true; Mensagem = 'ok' } }
}
'@
function New-JanelaDeAjustes([switch]$SemAdmin) {
    Reset-Feito
    $null = New-JanelaLigada "$tudoCerto`r`n$ajustesFalsos" -SemAdmin:$SemAdmin
    $Ligacao.Config = Join-Path $env:TEMP "tpc2-config-$PID.json"; Remove-Item $Ligacao.Config -ErrorAction SilentlyContinue
    Show-Tela 'desempenho'; Get-Lido chaves
}

Teste 'chaves mostram o estado lido; parcial, desconhecido e bloqueado tem aparencia e motivo proprios' {
    New-JanelaDeAjustes
    Verdade (-not (Get-PorNome 'Energia no máximo').IsChecked)
    Verdade ([bool](Get-PorNome 'Iniciar mais rápido').IsChecked)
    Assert-Texto 'Parcial', 'Não verificado', 'Bloqueado'
    Verdade (-not (Get-PorNome 'Fechar navegadores de verdade').IsEnabled)
    $b = Get-PorNome 'Ligar: Sem transparência'
    Verdade ($b.ToolTip.Text -like '*Sem como ler*')
    Verdade (-not (Get-PorNome 'Sem transparência'))
}
Teste 'chave so muda de posicao depois da releitura' {
    New-JanelaDeAjustes
    $c = Get-PorNome 'Energia no máximo'
    $c.IsChecked = $true; Push-Botao $c
    Verdade (-not $c.IsChecked); Verdade (-not $c.IsEnabled)
    Wait-Trabalho
    Verdade ([bool](Get-PorNome 'Energia no máximo').IsChecked)
    Igual 'powerplan=True' (Get-Feito)
}
Teste 'chave que nao pega fica como estava e avisa' {
    New-JanelaDeAjustes
    $c = Get-PorNome 'Menos animações'; $c.IsChecked = $true; Push-Botao $c
    Wait-Trabalho
    Verdade (-not (Get-PorNome 'Menos animações').IsChecked)
    Verdade ((Get-Textos $UI.Camada) -contains 'O Windows continua como antes')
}
Teste 'modo passa pela revisao em palavras simples e usa o ponto de restauracao da preferencia' {
    New-JanelaDeAjustes
    Push-Botao (Get-PorNome 'Aplicar')
    $texto = (Get-Textos $UI.Camada) -join ' '
    Verdade ($texto -like '*Vai aplicar 2: Energia no máximo, Temporários.*')
    Verdade ($texto -like '*ponto de restauração*')
    Igual 0 @(Get-Feito).Count
    Push-Botao (Get-PorNome 'Aplicar' $UI.Camada)
    Wait-Trabalho
    Igual 'Modo Recomendado|powerplan,startupdelay,temp|True' (Get-Feito)
}
Teste 'com a preferencia desligada o modo nao cria ponto' {
    New-JanelaDeAjustes
    $null = Set-Preferencia -Nome PontoRestauracao -Valor $false -Caminho $Ligacao.Config
    Reset-Leitura chaves; Show-Tela 'desempenho'; Get-Lido chaves
    Push-Botao (Get-PorNome 'Aplicar')
    Verdade (((Get-Textos $UI.Camada) -join ' ') -notlike '*ponto de restauração*')
    Push-Botao (Get-PorNome 'Aplicar' $UI.Camada); Wait-Trabalho
    Verdade ((Get-Feito) -like '*|False')
    Remove-Item $Ligacao.Config -ErrorAction SilentlyContinue
}
Teste 'sem administrador nem chave nem modo mudam nada' {
    New-JanelaDeAjustes -SemAdmin
    $c = Get-PorNome 'Energia no máximo'; $c.IsChecked = $true; Push-Botao $c
    Verdade (-not (Test-Ocupado)); Verdade (-not $c.IsChecked)
    Close-Confirmacao
    Push-Botao (Get-PorNome 'Aplicar'); Push-Botao (Get-PorNome 'Aplicar' $UI.Camada)
    Verdade (-not (Test-Ocupado)); Igual 0 @(Get-Feito).Count
}
Teste 'Windows usa a mesma leitura' {
    New-JanelaDeAjustes
    Show-Tela 'windows'
    Assert-Texto 'Menos coleta de dados', 'Mostrar o tipo dos arquivos'
}

# ------------------------------------------------------------ Jogos

$videoFalso = @'
function Read-Video { @{ Placas = @([pscustomobject]@{ Name = 'NVIDIA GeForce Teste'; DriverVersion = '1'; CurrentRefreshRate = 60; CurrentHorizontalResolution = 1920; CurrentVerticalResolution = 1080 })
                         Modos = @([pscustomobject]@{ HorizontalResolution = 1920; VerticalResolution = 1080; RefreshRate = 144 }) } }
'@
function New-JanelaDeJogos([string]$Video = $videoFalso) {
    Reset-Feito
    $null = New-JanelaLigada "$tudoCerto`r`n$ajustesFalsos`r`nfunction Find-Winget { }`r`n$Video"
    $Ligacao.Config = Join-Path $env:TEMP "tpc2-config-$PID.json"
    Show-Tela 'jogos'; Get-Lido chaves; Get-Lido jogos
}
Teste 'jogos mostra placa e monitor lidos; a taxa abre o Windows e nao troca sozinho' {
    New-JanelaDeJogos
    Assert-Texto 'NVIDIA GeForce Teste', 'Monitor em 60 Hz (vai até 144 Hz)', 'Teste de FPS'
    Push-Botao (Get-PorNome 'Abrir configuração: Monitor em 60 Hz (vai até 144 Hz)')
    Push-Botao (Get-PorNome 'Baixar driver: NVIDIA GeForce Teste')
    Igual 'ms-settings:display' $abertos[0]
    Verdade ($abertos[1] -like 'http*')
    Igual 0 @(Get-Feito).Count
}
Teste 'video que nao responde aparece como nao verificado, sem botao de driver' {
    New-JanelaDeJogos 'function Read-Video { }'
    Verdade (@(Get-Textos | Where-Object { $_ -like 'Placa de vídeo não verificada*' }).Count)
    Assert-Texto 'Teste de FPS'
}
Teste 'teste de FPS confirma, mede fora da janela com o medidor injetado e guarda o historico' {
    New-JanelaDeJogos
    $arquivoAntes = $Global:FpsFile
    $Global:FpsFile = Join-Path $env:TEMP "tpc2-fps-$PID.json"; Remove-Item $Global:FpsFile -ErrorAction SilentlyContinue
    try {
        $Ligacao.MedidorFps = { param($sync, $Delay, $Seconds) $sync.FpsStatus = "Medindo de mentira $Seconds s"; Start-Sleep -Milliseconds 500
            $sync.FpsResult = [pscustomobject]@{ Game = 'JogoTeste'; Avg = 120.0; Low1 = 90.0; Date = (Get-Date).ToString('s') } }
        Push-Botao (Get-PorNome 'Medir: Teste de FPS')
        Verdade (-not (Test-Ocupado))
        Push-Botao (Get-PorNome 'Medir' $UI.Camada)
        Wait-Ate { (Get-Textos) -contains 'Medindo de mentira 30 s' }
        Wait-Trabalho
        Assert-Texto 'Teste de FPS'
        Verdade ((Get-Textos $UI.Camada) -contains '120 FPS em média, 90 no 1% mais baixo.')
        Igual 1 @(Get-FpsHistory).Count
    } finally { Remove-Item $Global:FpsFile -ErrorAction SilentlyContinue; $Global:FpsFile = $arquivoAntes }
}

# ------------------------------------------------------------ BitLocker e quem pesa

Teste 'com o BitLocker ligado o aviso aparece antes de comecar o reparo completo' {
    $null = New-JanelaLigada "$etapasFalsas`r`nfunction Get-EstadoBitLocker { @{ Estado = 'ligado' } }"
    Confirm-ReparoReal
    Wait-Ate { $App.Confirmacao }
    Verdade (@(Get-Textos $UI.Camada | Where-Object { $_.Contains($Global:AvisoBitLocker) }).Count)
    Verdade (-not (Test-Ocupado))
}
Teste 'BitLocker que nao responde nao trava o comeco do reparo' {
    $null = New-JanelaLigada "$etapasFalsas`r`nfunction Get-EstadoBitLocker { Start-Sleep 20 }"
    $Ligacao.EsperaBitLocker = 1
    Confirm-ReparoReal; Confirm-ReparoReal
    Wait-Ate { $App.Confirmacao } 10
    Verdade (Get-PorNome 'Começar' $UI.Camada)
}
Teste 'lentidao mostra as causas novas e quem mais pesa, com texto que quebra em vez de cortar' {
    $longo = 'Um programa indesejado está usando o processador o tempo todo e esta frase é comprida de propósito para quebrar em mais de uma linha'
    $trocas = @($semVerificacoes
        New-VerificacaoFalsa lentidao 'Lentidão' "New-Resultado -Id lentidao -Estado atencao -Texto '$longo' -Dados @{ SemCausa = `$false; Causas = @(@{ Id = 'indesejado'; Confianca = 'provavel'; Texto = '$longo'; Provas = @('$longo'); Sugestoes = @('$longo') }); QuemPesa = @(@{ Nome = 'ProgramaPesado'; Sustentado = 61.4 }) }") -join "`r`n"
    $null = New-JanelaLigada $trocas
    Start-VerificacaoReal; Wait-Trabalho
    Assert-Texto 'Quem mais pesa no processador', 'ProgramaPesado (61%)', $longo
    foreach ($t in Get-Arvore $UI.Conteudo.Content | Where-Object { $_ -is [Windows.Controls.TextBlock] -and $_.Text -eq $longo }) { Igual 'Wrap' $t.TextWrapping }
}

# ------------------------------------------------------------ Programas

$programasFalsos = @'
function Get-EntradasDesinstalacao {
    if (-not (@(Get-Content $env:TPC2_FEITO -ErrorAction SilentlyContinue) -like 'desinstalou*')) { [pscustomobject]@{ DisplayName = 'Programa Teste'; UninstallString = '"C:\x\un.exe" /S'; PSPath = 'HKLM' } }
    [pscustomobject]@{ DisplayName = 'Só Meu'; UninstallString = 'C:\y\un.exe'; PSPath = 'Microsoft.PowerShell.Core\Registry::HKEY_CURRENT_USER\x' }
}
function Get-ProgramasEmUso {
    @{ Nome = 'Editor'; Processo = 'editor'; Memoria = '100 MB'; Encerravel = $true }
    @{ Nome = 'Do Windows'; Processo = 'svchost'; Memoria = '90 MB'; Encerravel = $false }
}
function Get-StartupEntries { }
function Find-Winget { 'winget-falso' }
function Invoke-Desinstalacao($c) { Add-Content $env:TPC2_FEITO "desinstalou $($c.Arquivo) $($c.Argumentos)" }
function Invoke-Encerramento { param($Processo) Add-Content $env:TPC2_FEITO "encerrou $Processo"; 0 }
'@
function New-JanelaDeProgramas([switch]$SemAdmin) {
    Reset-Feito
    $null = New-JanelaLigada "$tudoCerto`r`n$programasFalsos" -SemAdmin:$SemAdmin
    $Ligacao.Config = Join-Path $env:TEMP "tpc2-config-$PID.json"; Remove-Item $Ligacao.Config -ErrorAction SilentlyContinue
    $Ligacao.Instalador = { param($sync, $apps, $action) Add-Content $env:TPC2_FEITO "$action $(($apps | ForEach-Object { $_.Name }) -join ',')"; $sync.AppOk = 1; $sync.AppFail = 0 }
    Show-Tela 'programas'; Get-Lido programas
}
Teste 'programas: o que nao e encerravel nao tem botao, e encerrar confirma' {
    New-JanelaDeProgramas
    Verdade (-not (Get-PorNome 'Encerrar Do Windows'))
    Push-Botao (Get-PorNome 'Encerrar Editor')
    Igual 0 @(Get-Feito).Count
    Push-Botao (Get-PorNome 'Encerrar' $UI.Camada); Wait-Trabalho
    Igual 'encerrou editor' (Get-Feito)
}
Teste 'desinstalar confirma, roda o desinstalador e confere a lista' {
    New-JanelaDeProgramas
    Push-Botao (Get-PorNome 'Desinstalar Programa Teste')
    Igual 0 @(Get-Feito).Count
    Push-Botao (Get-PorNome 'Desinstalar' $UI.Camada); Wait-Trabalho
    Igual 'desinstalou C:\x\un.exe /S' (Get-Feito)
    Verdade ((Get-Textos $UI.Camada) -contains 'Desinstalado')
}
Teste 'programa so do usuario nunca roda elevado: abre a tela do Windows' {
    New-JanelaDeProgramas
    Push-Botao (Get-PorNome 'Desinstalar Só Meu'); Push-Botao (Get-PorNome 'Desinstalar' $UI.Camada); Wait-Trabalho
    Igual 0 @(Get-Feito).Count
    Igual 'ms-settings:appsfeatures' ($abertos -join ',')
}
Teste 'instalar e atualizar confirmam e usam o trabalhador injetado' {
    New-JanelaDeProgramas
    $achar = { Get-Arvore $UI.Conteudo.Content | Where-Object { $_ -is [Windows.Controls.CheckBox] -and [Windows.Automation.AutomationProperties]::GetName($_) -eq 'VLC' } }
    # o catálogo é comprido e entra aos poucos
    Wait-Ate { & $achar } 10
    $caixa = & $achar
    $caixa.IsChecked = $true; Push-Botao $caixa
    Push-Botao (Get-PorNome 'Instalar (1)'); Igual 0 @(Get-Feito).Count
    Push-Botao (Get-PorNome 'Instalar' $UI.Camada); Wait-Trabalho
    Igual 'install VLC' (Get-Feito)
    Close-Confirmacao; Reset-Feito; Get-Lido programas
    Push-Botao (Get-PorNome 'Atualizar todos'); Push-Botao (Get-PorNome 'Atualizar' $UI.Camada); Wait-Trabalho
    Igual 'upgrade ' (Get-Feito)
}
Teste 'sem administrador programas nao muda nada' {
    New-JanelaDeProgramas -SemAdmin
    Push-Botao (Get-PorNome 'Desinstalar Programa Teste'); Push-Botao (Get-PorNome 'Desinstalar' $UI.Camada)
    Verdade (-not (Test-Ocupado)); Igual 0 @(Get-Feito).Count
}
Teste 'comando de desinstalacao: msi, aspas, sem aspas e o que fica para o Windows' {
    $msi = Get-ComandoDeDesinstalacao @{ Msi = $true; Chave = '{12345678-1234-1234-1234-123456789012}' }
    Verdade ($msi.Arquivo -like '*msiexec.exe'); Verdade ($msi.Argumentos -like '/x {1234*')
    $a = Get-ComandoDeDesinstalacao @{ Comando = 'C:\Program Files\X y\un.exe /a b' }
    Igual 'C:\Program Files\X y\un.exe' $a.Arquivo; Igual '/a b' $a.Argumentos
    Verdade (-not (Get-ComandoDeDesinstalacao @{ Comando = 'x.exe'; DoUsuario = $true }))
    Verdade (-not (Get-ComandoDeDesinstalacao @{ Comando = 'rundll32 coisa' }))
}
Teste 'encerrar so mexe nos processos da sessao e de fora do Windows' {
    $s = (Get-Process -Id $PID).SessionId
    $parados = New-Object Collections.ArrayList
    $lista = @([pscustomobject]@{ Id = 1001; SessionId = $s; Path = 'C:\Apps\a.exe' }, [pscustomobject]@{ Id = 1002; SessionId = $s + 1; Path = 'C:\Apps\a.exe' },
               [pscustomobject]@{ Id = 1003; SessionId = $s; Path = "$env:windir\a.exe" }, [pscustomobject]@{ Id = $PID; SessionId = $s; Path = 'C:\Apps\a.exe' })
    $null = Invoke-Encerramento -Processo 'a' -Ler { $lista } -Parar { param($p) [void]$parados.Add($p.Id) }
    Igual '1001' ($parados -join ',')
}

# ------------------------------------------------------------ Histórico

$historicoFalso = @'
function Get-DiasDoHistorico {
    @{ Dias = @(@{ Nome = 'Hoje'; Itens = @(
        @{ Icone = 'games_20_regular'; Texto = 'Modo de Jogo'; Hora = '10:00'; Desfaz = $true; Aviso = 'Um ajuste fica como está.'; Arquivo = "$env:TPC2_FEITO.json" }
        @{ Icone = 'broom_20_regular'; Texto = 'Limpeza'; Hora = '09:00'; Desfaz = $false; Motivo = 'Não há o que desfazer' }) }) }
}
function Undo-TRun { param($File) Add-Content $env:TPC2_FEITO "desfez $(Split-Path $File -Leaf)"; Set-Content -LiteralPath $File -Value '{"Undone":"2026-01-01T00:00:00"}' }
function Get-UndoRuns { }
'@
function New-JanelaDeHistorico([switch]$SemAdmin) {
    Reset-Feito
    $null = New-JanelaLigada "$tudoCerto`r`n$historicoFalso" -SemAdmin:$SemAdmin
    Show-Tela 'historico'; Get-Lido historico
}
Teste 'historico desfaz com confirmacao e diz o motivo quando nao da' {
    New-JanelaDeHistorico
    Assert-Texto 'Hoje', 'Não há o que desfazer'
    Verdade (-not (Get-PorNome 'Desfazer: Limpeza'))
    Push-Botao (Get-PorNome 'Desfazer: Modo de Jogo')
    Verdade (((Get-Textos $UI.Camada) -join ' ') -like '*Um ajuste fica como está.*')
    Igual 0 @(Get-Feito).Count
    Push-Botao (Get-PorNome 'Desfazer' $UI.Camada); Wait-Trabalho
    Verdade ((Get-Feito) -like 'desfez *')
    Verdade ((Get-Textos $UI.Camada) -contains 'Desfeito. Reinicie o PC para valer tudo.')
    Remove-Item "$env:TPC2_FEITO.json" -ErrorAction SilentlyContinue
}
Teste 'sem administrador nao desfaz; restauracao abre a do Windows; relatorio pede verificacao' {
    New-JanelaDeHistorico -SemAdmin
    Push-Botao (Get-PorNome 'Desfazer: Modo de Jogo'); Push-Botao (Get-PorNome 'Desfazer' $UI.Camada)
    Verdade (-not (Test-Ocupado)); Igual 0 @(Get-Feito).Count
    Close-Confirmacao
    Push-Botao (Get-PorNome 'Restauração'); Verdade ($abertos[0] -like '*rstrui.exe')
    Push-Botao (Get-PorNome 'Relatório'); Verdade ((Get-Textos $UI.Camada) -contains 'Verifique o PC primeiro')
}

# ------------------------------------------------------------ Configurações

function New-JanelaDeConfig([string]$Trocas = $tudoCerto, [switch]$SemAdmin) {
    Reset-Feito
    $null = New-JanelaLigada $Trocas -SemAdmin:$SemAdmin
    $Ligacao.Config = Join-Path $env:TEMP "tpc2-config-$PID.json"; Remove-Item $Ligacao.Config -ErrorAction SilentlyContinue
    $Ligacao.PastaLeitor = Join-Path $env:TEMP "tpc2-sem-leitor-$PID"
    Show-Tela 'config'
}
Teste 'configuracoes gravam a escolha e valem ao abrir' {
    New-JanelaDeConfig
    $c = Get-PorNome 'Usar o Chocolatey se o winget falhar'; $c.IsChecked = $true; Push-Botao $c
    Igual $true (Get-Preferencias -Caminho $Ligacao.Config).Chocolatey
    $null = Set-Preferencia -Nome Tema -Valor escuro -Caminho $Ligacao.Config
    Set-PreferenciasNaJanela
    Igual 'escuro' $App.Tema
    Remove-Item $Ligacao.Config -ErrorAction SilentlyContinue
}
Teste 'escolha que nao grava volta atras e avisa' {
    New-JanelaDeConfig
    $Ligacao.Config = "$env:windir\System32\drivers\etc\hosts\config.json"
    $c = Get-PorNome 'Usar o Chocolatey se o winget falhar'; $c.IsChecked = $true; Push-Botao $c
    Verdade (-not $c.IsChecked)
    Verdade ((Get-Textos $UI.Camada) -contains 'Não deu para salvar')
}
Teste 'procurar atualizacao usa a consulta injetada e so abre a pagina depois de confirmar' {
    New-JanelaDeConfig
    $Ligacao.Procurador = { param($sync, $Repo) $sync.UpdateInfo = [pscustomobject]@{ Version = '9.0'; Url = 'https://exemplo.invalid/versao' } }
    Push-Botao (Get-PorNome "Procurar atualização: Versão $AppVersion")
    Wait-Ate { $App.Confirmacao }
    Igual 0 $abertos.Count
    Push-Botao (Get-PorNome 'Abrir a página' $UI.Camada)
    Igual 'https://exemplo.invalid/versao' ($abertos -join ',')
}
Teste 'remover leitor so aparece com o leitor, confirma e roda fora da janela' {
    New-JanelaDeConfig "$tudoCerto`r`nfunction Uninstall-LeitorTemperatura { Add-Content `$env:TPC2_FEITO 'removeu'; @{ Ok = `$true; Texto = 'Leitor removido.' } }"
    Verdade (-not (Get-PorNome 'Remover leitor: Leitor de temperatura'))
    $Ligacao.PastaLeitor = $env:TEMP; Show-Tela 'config'
    Push-Botao (Get-PorNome 'Remover leitor: Leitor de temperatura')
    Igual 0 @(Get-Feito).Count
    Push-Botao (Get-PorNome 'Remover' $UI.Camada); Wait-Trabalho
    Igual 'removeu' (Get-Feito)
    Verdade ((Get-Textos $UI.Camada) -contains 'Leitor removido.')
}
Teste 'ponto de restauracao pede confirmacao e nao cria sem administrador' {
    New-JanelaDeConfig -SemAdmin
    Push-Botao (Get-PorNome 'Criar: Ponto de restauração')
    Verdade (-not (Test-Ocupado))
    Verdade ((Get-Textos $UI.Camada) -contains 'Precisa abrir o TurboPC como administrador')
}

# ------------------------------------------------------------ atualização no .exe

$lancamento = { param($sync, $Repo) $sync.UpdateInfo = [pscustomobject]@{ Version = '9.0'; Url = 'https://exemplo.invalid/versao'; Notes = 'Coisas novas'
    Assets = @([pscustomobject]@{ Name = 'TurboPC.exe'; Url = 'https://exemplo.invalid/TurboPC.exe'; Digest = '' }) } }
function New-PastaDoExe {
    $pasta = Join-Path $env:TEMP "tpc2-exe-$PID"; Remove-Item $pasta -Recurse -Force -ErrorAction SilentlyContinue
    $null = New-Item -ItemType Directory $pasta
    Set-Content (Join-Path $pasta 'TurboPC.exe') 'velho'
    $pasta
}
Teste 'no exe a atualizacao avisa, confirma, troca o arquivo e abre de novo' {
    $pasta = New-PastaDoExe
    try {
        New-JanelaDeConfig
        $Ligacao.Exe = Join-Path $pasta 'TurboPC.exe'; $Ligacao.Procurador = $lancamento
        $Ligacao.Baixar = { param($url, $destino) Set-Content -LiteralPath $destino 'novo' }
        Start-ProcuraDeAtualizacao -AoAbrir
        Wait-Ate { $App.Confirmacao }
        Verdade (((Get-Textos $UI.Camada) -join ' ') -like '*Coisas novas*')
        Igual 'velho' (Get-Content $Ligacao.Exe)
        Push-Botao (Get-PorNome 'Atualizar' $UI.Camada)
        Wait-Trabalho
        Igual 'novo' (Get-Content $Ligacao.Exe)
        Igual 'velho' (Get-Content "$($Ligacao.Exe).old")
        Igual $Ligacao.Exe ($abertos -join ',')
    } finally { Remove-Item $pasta -Recurse -Force -ErrorAction SilentlyContinue }
}
Teste 'download que falha deixa o exe atual e avisa' {
    $pasta = New-PastaDoExe
    try {
        New-JanelaDeConfig
        $Ligacao.Exe = Join-Path $pasta 'TurboPC.exe'; $Ligacao.Procurador = $lancamento
        $Ligacao.Baixar = { throw 'sem internet' }
        Start-ProcuraDeAtualizacao; Wait-Ate { $App.Confirmacao }
        Push-Botao (Get-PorNome 'Atualizar' $UI.Camada); Wait-Trabalho
        Igual 'velho' (Get-Content $Ligacao.Exe)
        Verdade ((Get-Textos $UI.Camada) -contains 'A atualização não foi feita')
        Igual 0 $abertos.Count
    } finally { Remove-Item $pasta -Recurse -Force -ErrorAction SilentlyContinue }
}
Teste 'arquivo diferente do publicado nao e trocado' {
    $pasta = New-PastaDoExe
    try {
        $info = @{ Assets = @([pscustomobject]@{ Name = 'TurboPC.exe'; Url = 'x'; Digest = 'sha256:' + ('0' * 64) }) }
        $r = Update-Executaveis -Info $info -Alvos @(Get-AlvosDaAtualizacao $info $pasta) -Baixar { param($u, $d) Set-Content -LiteralPath $d 'outro' }
        Igual $false $r.Ok
        Igual 'velho' (Get-Content (Join-Path $pasta 'TurboPC.exe'))
        Verdade (-not (Test-Path (Join-Path $pasta 'TurboPC.exe.new')))
    } finally { Remove-Item $pasta -Recurse -Force -ErrorAction SilentlyContinue }
}
Teste 'telas e dados nao dependem de $PSScriptRoot, $PSCommandPath nem escrevem no console' {
    $src = Split-Path $raizTelas
    Igual '' (@(Get-ChildItem (Join-Path $src 'telas'), (Join-Path $src 'dados') -Filter *.ps1 | Select-String -Pattern '\$PSScriptRoot|\$PSCommandPath|Write-Host|Write-Warning' | ForEach-Object { "$($_.Filename):$($_.LineNumber)" }) -join ' ')
}


# ------------------------------------------------------------ O que ocupa espaço

# o motor de espaço é de mentira: a tela recebe um resultado pronto e nada é apagado
$espacoFalso = @'
function Get-UnidadesFixas { @{ Unidade = 'C:\'; Livre = 40GB; Total = 200GB }; @{ Unidade = 'D:\'; Livre = 500GB; Total = 900GB } }
function Get-AnaliseDeEspaco { param($Unidade, $Controle, $Progresso, $LimiteSegundos)
    & $Progresso 'Lendo pastas… 3 GB'
    if ($env:TPC2_LENTO) { while (-not $Controle.Cancelar) { Start-Sleep -Milliseconds 30 } }
    $arvore = @{
        'C:' = @(@{ Nome = 'Users'; Caminho = 'C:\Users'; Pasta = $true; Tamanho = [long]90GB; SemAcesso = $false; Incompleta = $false }
                 @{ Nome = 'Fechada'; Caminho = 'C:\Fechada'; Pasta = $true; Tamanho = [long]0; SemAcesso = $true; Incompleta = $true })
        'C:\Users' = @(@{ Nome = 'Ana'; Caminho = 'C:\Users\Ana'; Pasta = $true; Tamanho = [long]90GB; SemAcesso = $false; Incompleta = $false }) }
    @{ Unidade = $Unidade; Sistema = $true; Total = [long]200GB; Livre = [long]40GB; Usado = [long]160GB; Cancelado = [bool]$Controle.Cancelar; Estourou = $false
       Parcial = $true; SemAcesso = @('C:\Fechada'); Resumo = [ordered]@{ Windows = [long]30GB; Outros = [long]0 }; Raiz = 'C:'; Perfis = @('C:\Users\Ana'); Protegidas = @(); Segundos = 3; Arvore = $arvore
       Grandes = @([pscustomobject]@{ Nome = 'ferias.mp4'; Caminho = 'C:\Users\Ana\Videos\ferias.mp4'; Pasta = 'C:\Users\Ana\Videos'; Tamanho = [long]4GB; Data = (Get-Date).AddDays(-400); Nuvem = $false })
       Escondidos = @([pscustomobject]@{ Tipo = 'cache'; Icone = 'apps_20_regular'; Titulo = 'Cache de programação: npm'; Texto = 'Pacotes.'; Caminho = 'C:\Users\Ana\AppData\Local\npm-cache'; Tamanho = [long]2GB; Data = $null; Extra = $null; Incompleta = $false })
       Programas = @(@{ Nome = 'Jogo X'; Tipo = 'Steam'; AppId = '10'; Tamanho = [long]60GB; Caminho = 'C:\Jogos\x' }, @{ Nome = 'Editor'; Tipo = 'Programa'; Tamanho = [long]1GB; Caminho = '' }) }
}
function Remove-ParaLixeira { param($Caminho, $Tamanho, $Regra) Add-Content $env:TPC2_FEITO "lixeira $Caminho"; @{ Ok = $true; Texto = 'Foi para a Lixeira.' } }
function Test-PodeApagar { param($Caminho, $Perfis, $Sistema, $Programas, $Permitidos) $Caminho -like 'C:\Users\Ana\*' }
'@
function Wait-Analise { Wait-Ate { -not $Espaco.Rodando } }
function Open-Espaco([switch]$SemAdmin) {
    Reset-Feito; $Espaco.Clear()
    $null = New-JanelaLigada "$tudoCerto`r`n$limpezaFalsa`r`n$espacoFalso" -SemAdmin:$SemAdmin
    Show-Tela 'limpar'; Get-Lido limpar
    $script:abertosNoExplorador = New-Object Collections.ArrayList
    $Espaco.Explorar = { param($a) [void]$script:abertosNoExplorador.Add($a) }
    Push-Botao (Get-PorNome 'O que ocupa espaço')
}

Teste 'espaco: a linha abre a analise, e Voltar devolve a tela Limpar' {
    Open-Espaco; Wait-Analise
    Assert-Texto 'O que ocupa espaço', 'ferias.mp4', 'Users', 'Sem acesso', 'Jogo X'
    Verdade (@(Get-Textos) -match 'Não deu para abrir 1 pasta')
    Push-Botao (Get-PorNome 'Voltar para Limpar')
    Verdade (Get-PorNome 'O que ocupa espaço')
}
Teste 'espaco: mostra o andamento e cancelar chega a quem analisa' {
    $env:TPC2_LENTO = '1'
    try {
        Open-Espaco
        Wait-Ate { (Get-Textos) -contains 'Lendo pastas… 3 GB' }
        Push-Botao (Get-PorNome 'Cancelar')
        Wait-Analise
        Verdade (@(Get-Textos) -match 'cancelada')
    } finally { $env:TPC2_LENTO = '' }
}
Teste 'espaco: entra na pasta e volta um nivel' {
    Open-Espaco; Wait-Analise
    Push-Botao (Get-PorNome 'Ver o que tem em Users')
    Assert-Texto 'Ana'
    Push-Botao (Get-PorNome 'Pasta de cima')
    Assert-Texto 'Users'
}
Teste 'espaco: abrir local usa o Explorador, sem mudar nada' {
    Open-Espaco; Wait-Analise
    Push-Botao (Get-PorNome 'Abrir local de ferias.mp4')
    Igual '/select,"C:\Users\Ana\Videos\ferias.mp4"' ($script:abertosNoExplorador -join '|')
}
Teste 'espaco: apagar pede confirmacao e so entao manda para a Lixeira' {
    Open-Espaco; Wait-Analise
    Push-Botao (Get-PorNome 'Apagar ferias.mp4')
    Verdade (@(Get-Textos $UI.Camada) -match 'Lixeira')
    Igual 0 @(Get-Feito).Count
    Push-Botao (Get-PorNome 'Mandar para a Lixeira' $UI.Camada)
    Wait-Trabalho
    Igual 'lixeira C:\Users\Ana\Videos\ferias.mp4' (Get-Feito)
    Verdade (@(Get-Textos) -notcontains 'ferias.mp4')
}
Teste 'espaco: onde nao pode apagar nao ha botao, e sem administrador nada e apagado' {
    Open-Espaco -SemAdmin; Wait-Analise
    Verdade (-not (Get-PorNome 'Apagar Users'))
    Push-Botao (Get-PorNome 'Apagar ferias.mp4')
    Verdade ((Get-Textos $UI.Camada) -contains 'Precisa abrir o TurboPC como administrador')
    Igual 0 @(Get-Feito).Count
}
Teste 'espaco: jogo da Steam desinstala pela Steam, programa leva a tela Programas' {
    Open-Espaco; Wait-Analise
    Push-Botao (Get-PorNome 'Desinstalar Jogo X')
    Igual 'steam://uninstall/10' ($script:abertosNoExplorador -join '|')
    Push-Botao (Get-PorNome 'Desinstalar Editor')
    Igual 'programas' $App.Tela
}
