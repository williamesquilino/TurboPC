# [parte] Liga as outras telas aos dados reais. Ler e mudar rodam em outra thread; a tela só muda depois da releitura.
# Precisa de ligacao.ps1.

# Leitura de uma tela: corre ao lado, guarda o que veio e redesenha quem a mostra
function Start-LeituraDeTela {
    param([Parameter(Mandatory)][string]$Chave, [Parameter(Mandatory)][scriptblock]$Corpo, [string[]]$Mostram = $Chave,
          [hashtable]$P = @{}, [switch]$ComBiblioteca, [int]$Limite = 90, [scriptblock]$AoRecado)
    if ($Ligacao.Lendo[$Chave]) { return }
    $Ligacao.Lendo[$Chave] = Start-Trabalho -Tipo leitura -Corpo $Corpo -P $P -ComBiblioteca:$ComBiblioteca -Solto -Limite $Limite -AoRecado $AoRecado -Contexto @{ Chave = $Chave; Mostram = $Mostram } -AoFim {
        param($t, $fim, $erro)
        $c = $t.Contexto
        $Ligacao.Lendo.Remove($c.Chave)
        $Ligacao.Lido[$c.Chave] = if ($erro) { @{ Erro = $erro } } else { $fim }
        Update-TelaAtual $c.Mostram
    }
}

function Update-TelaAtual([string[]]$Mostram) {
    if ($App.Janela -and $Mostram -contains $App.Tela) { Show-Tela $App.Tela }
}

# Joga fora o que foi lido: a próxima visita lê de novo
function Reset-Leitura([string[]]$Chaves) {
    foreach ($c in $Chaves) { $Ligacao.Lido.Remove($c) }
}

# Enquanto lê (ou se não deu), no lugar da tela
function New-TelaSemDados([string]$Titulo, [string]$Chave, $Erro) {
    New-Cabecalho $Titulo
    if (-not $Erro) { New-Lista @(New-Linha -Icone (New-Girador -Tamanho 20) -Texto 'Lendo…'); return }
    $de = New-Botao 'Tentar de novo'
    $de.Tag = $Chave
    $de.add_Click({ Reset-Leitura $this.Tag; Show-Tela $App.Tela })
    New-Lista @(New-Linha -Icone 'error_circle_20_filled' -CorIcone 'Erro' -Texto 'Não deu para ler' -Detalhe $Erro -Direita $de)
}

# Mudança no PC: espera a vez, uma de cada vez
function Start-Mudanca {
    param([string]$Tipo, [scriptblock]$Corpo, [hashtable]$P = @{}, $Contexto, [scriptblock]$AoFim, [scriptblock]$AoRecado)
    if ($P.Keys -notcontains 'Log') { $P.Log = $Ligacao.Log }
    $texto = "param(`$P, `$Recados, `$Controle) if (`$P.Log) { `$Global:TLogFile = `$P.Log }`r`n& {$Corpo} `$P `$Recados `$Controle"
    $null = Start-Trabalho -Tipo $Tipo -Corpo ([scriptblock]::Create($texto)) -P $P -ComBiblioteca -Contexto $Contexto -AoFim $AoFim -AoRecado $AoRecado
}

# ------------------------------------------------------------ Limpar

function Start-LeituraDaLimpeza {
    Start-LeituraDeTela -Chave limpar -ComBiblioteca -Limite 900 -AoRecado {
        param($t, $m)
        $Ligacao.Passo.limpar = "Medindo $($m.Nome)… $($m.Pct)%"
        if ($Ligacao.Legenda.limpar) { $Ligacao.Legenda.limpar.Text = $Ligacao.Passo.limpar }
    } -Corpo {
        param($P, $Recados, $Controle)
        @{ Itens = @(Get-ItensLimpeza -Controle $Controle -Progresso { param($pct, $nome) if ($nome) { $Recados.Enqueue(@{ Pct = $pct; Nome = $nome }) } }) }
    }
}

function New-Andamento([string]$Titulo, [string]$Chave, [string]$Texto, [switch]$Cancelavel) {
    New-Cabecalho $Titulo
    $giro = New-Girador -Tamanho 92
    $giro.Margin = '0,90,0,0'; $giro.HorizontalAlignment = 'Center'
    $legenda = New-Texto $(if ($Ligacao.Passo[$Chave]) { $Ligacao.Passo[$Chave] } else { $Texto }) -Cor 'Texto2'
    $legenda.Margin = '0,20,0,20'; $legenda.HorizontalAlignment = 'Center'; $legenda.TextWrapping = 'Wrap'
    [Windows.Automation.AutomationProperties]::SetLiveSetting($legenda, 'Polite')
    $Ligacao.Legenda[$Chave] = $legenda
    $giro; $legenda
    if ($Cancelavel) {
        $cancelar = New-Botao 'Cancelar'
        $cancelar.HorizontalAlignment = 'Center'
        $cancelar.Tag = $Chave
        $cancelar.add_Click({ if ($Ligacao.Lendo[$this.Tag]) { $Ligacao.Lendo[$this.Tag].Controle.Cancelar = $true }; $this.IsEnabled = $false })
        $cancelar
    }
}

function New-VistaDoLimpar {
    if ($Ligacao.Limpando) { New-Andamento 'Limpar' limpar 'Limpando…'; return }
    if ($Ligacao.Limpou) {
        New-Cabecalho 'Limpar'
        New-ResultadoDaLimpeza $Ligacao.Limpou
        return
    }
    $d = $Ligacao.Lido.limpar
    if (-not $d) { Start-LeituraDaLimpeza; New-Andamento 'Limpar' limpar 'Medindo o que dá para limpar…' -Cancelavel; return }
    if ($d.Erro) { New-TelaSemDados 'Limpar' limpar $d.Erro; return }
    New-TelaLimpar -Dados @{ Itens = $d.Itens; Acoes = @{ Limpar = { param($itens) Start-LimpezaReal $itens }; Remedir = { Restart-Limpeza } } }
}

function Restart-Limpeza { $Ligacao.Limpou = $null; $Ligacao.Passo.Remove('limpar'); Reset-Leitura limpar; Show-Tela limpar }

function Start-LimpezaReal($Itens) {
    if (-not (Test-PodeMudar)) { return }
    # o que o TurboPC não sabe medir não entra na conta: então o total é "pelo menos"
    $pelomenos = [bool]@($Itens | Where-Object { $_.Parcial -or (-not $_.Medido -and $_.Motivo -ne 'não libera espaço em disco') }).Count
    $Ligacao.Limpando = $true
    $Ligacao.Passo.limpar = 'Limpando…'
    Start-Mudanca -Tipo limpeza -P @{ Ids = @($Itens | ForEach-Object { $_.Id }) } -Contexto @{ PeloMenos = $pelomenos } -AoRecado {
        param($t, $m)
        $Ligacao.Passo.limpar = "Limpando $($m.Nome)… $($m.Pct)%"
        if ($Ligacao.Legenda.limpar) { $Ligacao.Legenda.limpar.Text = $Ligacao.Passo.limpar }
    } -Corpo {
        param($P, $Recados, $Controle)
        $r = @(Invoke-TTasks -Ids $P.Ids -Label 'Limpeza' -PassThru -Historico -OnProgress { param($pct, $nome) $Recados.Enqueue(@{ Pct = $pct; Nome = $nome }) })
        @{ Liberado = [long]$Global:TotalFreed; Falhas = @($r | Where-Object { -not $_.Ok }).Count }
    } -AoFim {
        param($t, $fim, $erro)
        $Ligacao.Limpando = $false
        $Ligacao.Passo.Remove('limpar')
        Reset-Leitura limpar, chaves, historico
        if ($erro) { Show-Aviso 'A limpeza não terminou' $erro }
        else { $Ligacao.Limpou = @{ Liberado = $fim.Liberado; Falhas = $fim.Falhas; PeloMenos = $t.Contexto.PeloMenos } }
        Update-TelaAtual limpar
        if ($Ligacao.Inicializacao) { Start-LeituraInicial }
    }
    Show-Tela limpar
}

# ------------------------------------------------------------ Desempenho, Jogos e Windows

$TelasDeAjustes = 'desempenho', 'jogos', 'windows'

# A divisão das linhas, os nomes e os textos são os das telas de exemplo (um teste compara com a biblioteca)
function Get-LayoutDosAjustes {
    if (-not $Ligacao.Layout) { $Ligacao.Layout = New-DadosDeExemplo }
    $Ligacao.Layout
}
function Get-ItensDoLayout {
    $l = Get-LayoutDosAjustes
    @($l.desempenho.Principais) + @($l.desempenho.Extras) + @($l.jogos.Principais) + @($l.jogos.Extras) +
    @($l.windows.Privacidade.Principais) + @($l.windows.Privacidade.Extras) + @($l.windows.DiaADia.Principais) + @($l.windows.DiaADia.Extras)
}

function Start-LeituraDosAjustes {
    Start-LeituraDeTela -Chave chaves -Mostram $TelasDeAjustes -ComBiblioteca -Limite 120 -P @{ Ids = @(Get-ItensDoLayout | ForEach-Object { $_.Id }) } -Corpo {
        param($P)
        $modos = @{}
        foreach ($m in @($Global:Modes.Keys)) { $modos[$m] = @(Get-ProfileIds $m) }
        $tarefas = @{}
        foreach ($t in $TTasks) { $tarefas[$t.Id] = @{ Nome = $t.Name; Aviso = $t.Warn } }
        @{ Estados = @(Get-EstadoTarefa -Ids $P.Ids); Modos = $modos; Tarefas = $tarefas }
    }
}

function Set-EstadoNoItem($Item, $Estado) {
    $Item.Estado = $Estado.Estado; $Item.Bloqueado = [bool]$Estado.Bloqueado; $Item.Motivo = $Estado.Motivo
    $Item.Ligado = $Estado.Estado -eq 'ligado'
}

# Os dados das três telas, montados uma vez por leitura
function Get-ListasDosAjustes($Lido) {
    if ($Lido.Listas) { return $Lido.Listas }
    $estados = @{}
    foreach ($e in $Lido.Estados) { $estados[$e.Id] = $e }
    $listas = New-DadosDeExemplo
    $Ligacao.Layout = $listas
    foreach ($i in Get-ItensDoLayout) {
        $e = $estados[$i.Id]
        if (-not $e) { $e = @{ Estado = 'desconhecido'; Motivo = 'Não deu para ler este ajuste' } }
        # ação com botão não é chave: só interessa saber se existe neste PC
        if ($i.Botao) { if ($e.Estado -eq 'naoaplica' -and $e.Motivo -like 'Nenhuma placa*') { Set-EstadoNoItem $i $e } }
        else { Set-EstadoNoItem $i $e }
    }
    $Lido.Listas = $listas
    $listas
}

# Revisão do modo em palavras simples, sem o que já está ligado
function Get-ResumoDoModo([string]$Modo, $Lido) {
    $ligados = @($Lido.Estados | Where-Object { $_.Estado -eq 'ligado' } | ForEach-Object { $_.Id })
    $ids = @($Lido.Modos[$Modo] | Where-Object { $_ -and $ligados -notcontains $_ })
    $nomes = @($ids | ForEach-Object { $Lido.Tarefas[$_].Nome })
    $partes = @(if ($nomes) { "Vai aplicar $($nomes.Count): $($nomes -join ', ')." } else { 'Este modo já está aplicado.' })
    $partes += @($ids | Where-Object { $Lido.Tarefas[$_].Aviso } | ForEach-Object { "$($Lido.Tarefas[$_].Nome): $($Lido.Tarefas[$_].Aviso)" })
    $partes += 'Os arquivos apagados na limpeza não voltam; os ajustes dá para desfazer no Histórico.'
    if ((Get-Preferencias -Caminho $Ligacao.Config).PontoRestauracao) { $partes += 'Antes, o Windows cria um ponto de restauração.' }
    $partes -join "`n`n"
}

function Get-AcoesDosAjustes {
    @{
        Alternar = { param($item, $ligar, $controle) Start-ChaveReal $item $ligar $controle }
        Executar = { param($item, $botao) Start-AcaoReal $item $botao }
        AplicarModo = { param($modo) Start-ModoReal $modo.Id $modo.Nome }
        Otimizar = { Start-ModoReal 'Jogos' 'Jogos' }
    }
}

# Tela que depende dos ajustes: andamento de um modo, leitura, erro ou a tela
function New-VistaDosAjustes([string]$Tela, [string]$Titulo, [scriptblock]$Montar) {
    if ($Ligacao.Aplicando -eq $Tela) { New-Andamento $Titulo modo 'Aplicando…'; return }
    $d = $Ligacao.Lido.chaves
    if (-not $d) { Start-LeituraDosAjustes; New-TelaSemDados $Titulo chaves; return }
    if ($d.Erro) { New-TelaSemDados $Titulo chaves $d.Erro; return }
    & $Montar (Get-ListasDosAjustes $d) $d
}

function New-VistaDoDesempenho {
    New-VistaDosAjustes desempenho 'Desempenho' {
        param($listas, $lido)
        foreach ($m in $listas.desempenho.Modos) { $m.Resumo = Get-ResumoDoModo $m.Id $lido }
        $listas.desempenho.Acoes = Get-AcoesDosAjustes
        New-TelaDesempenho -Dados $listas.desempenho
    }
}

function New-VistaDoWindows {
    New-VistaDosAjustes windows 'Windows' {
        param($listas)
        $listas.windows.Acoes = Get-AcoesDosAjustes
        New-TelaWindows -Dados $listas.windows
    }
}

# Troca só a linha, para a tela não voltar ao topo nem recolher o que está aberto
function Update-LinhaDeTarefa($Linha, $Item, $Dados) {
    $pai = $Linha.Parent
    if (-not $pai) { return }
    $nova = New-LinhaTarefa $Item $Dados
    $nova.BorderThickness = $Linha.BorderThickness
    $i = $pai.Children.IndexOf($Linha)
    $pai.Children.RemoveAt($i); $pai.Children.Insert($i, $nova)
}

# A chave volta para onde estava e só muda depois que Set-Chave relê o Windows
function Start-ChaveReal($Item, [bool]$Ligar, $Controle) {
    $contexto = @{ Item = $Item; Controle = $Controle; Linha = $Controle.Tag.Linha; Dados = $Controle.Tag.Dados; Visita = $App.Visita }
    if ($Controle -is [Windows.Controls.Primitives.ToggleButton]) {
        $Item.Ligado = $Item.Estado -eq 'ligado'
        $Controle.IsChecked = $Item.Ligado
    }
    if (-not (Test-PodeMudar)) { return }
    $Controle.IsEnabled = $false
    Start-Mudanca -Tipo chave -P @{ Id = $Item.Id; Ligar = $Ligar } -Contexto $contexto -Corpo {
        param($P)
        $r = Set-Chave -Id $P.Id -Ligar $P.Ligar
        @{ Feito = $r; Estado = @(Get-EstadoTarefa -Ids $P.Id)[0] }
    } -AoFim {
        param($t, $fim, $erro)
        $c = $t.Contexto
        $estado = if ($erro) { @{ Estado = 'desconhecido'; Motivo = 'Não deu para conferir se mudou' } } else { $fim.Estado }
        Set-EstadoNoItem $c.Item $estado
        foreach ($e in $Ligacao.Lido.chaves.Estados) { if ($e.Id -eq $c.Item.Id) { $e.Estado = $estado.Estado; $e.Bloqueado = $estado.Bloqueado; $e.Motivo = $estado.Motivo } }
        Reset-Leitura historico
        if ($c.Visita -eq $App.Visita) { Update-LinhaDeTarefa $c.Linha $c.Item $c.Dados } else { Update-TelaAtual $TelasDeAjustes }
        if ($erro) { Show-Aviso $c.Item.Nome "Não deu para mudar: $erro" }
        elseif ($fim.Feito.Resultado -notin 'mudou', 'jaestava') { Show-Aviso $c.Item.Nome $fim.Feito.Texto }
    }
}

# Ação com botão (remover apps, ajustar o driver)
function Start-AcaoReal($Item, $Botao) {
    if (-not (Test-PodeMudar)) { return }
    Set-BotaoEstado $Botao girando
    $ponto = (Get-Preferencias -Caminho $Ligacao.Config).PontoRestauracao
    Start-Mudanca -Tipo chave -P @{ Id = $Item.Id; Nome = $Item.Nome; Ponto = $ponto } -Contexto @{ Botao = $Botao; Nome = $Item.Nome } -Corpo {
        param($P)
        $r = @(Invoke-TTasks -Ids $P.Id -Label $P.Nome -RestorePoint:$P.Ponto -PassThru -Historico) | Where-Object { $_.Id -eq $P.Id } | Select-Object -Last 1
        @{ Ok = [bool]$r.Ok; Mensagem = $r.Mensagem }
    } -AoFim {
        param($t, $fim, $erro)
        Set-BotaoEstado $t.Contexto.Botao normal
        Reset-Leitura historico
        $texto = if ($erro) { "Não terminou: $erro" } elseif ($fim.Mensagem) { $fim.Mensagem } elseif ($fim.Ok) { 'Concluído' } else { 'Não terminou' }
        Show-Aviso $t.Contexto.Nome $texto
    }
}

# Só chega aqui depois da revisão confirmada
function Start-ModoReal([string]$Modo, [string]$Nome) {
    if (-not (Test-PodeMudar)) { return }
    $tela = $App.Tela
    $ids = @($Ligacao.Lido.chaves.Modos[$Modo])
    $ponto = (Get-Preferencias -Caminho $Ligacao.Config).PontoRestauracao
    $Ligacao.Aplicando = $tela
    $Ligacao.Passo.modo = 'Aplicando…'
    Start-Mudanca -Tipo modo -P @{ Ids = $ids; Nome = $Nome; Ponto = $ponto } -Contexto @{ Nome = $Nome } -AoRecado {
        param($t, $m)
        $Ligacao.Passo.modo = "$($m.Nome)… $($m.Pct)%"
        if ($Ligacao.Legenda.modo) { $Ligacao.Legenda.modo.Text = $Ligacao.Passo.modo }
    } -Corpo {
        param($P, $Recados)
        $r = @(Invoke-TTasks -Ids $P.Ids -Label "Modo $($P.Nome)" -RestorePoint:$P.Ponto -PassThru -Historico -OnProgress { param($pct, $passo) $Recados.Enqueue(@{ Pct = $pct; Nome = $passo }) })
        @{ Total = $r.Count; Falhas = @($r | Where-Object { -not $_.Ok }).Count }
    } -AoFim {
        param($t, $fim, $erro)
        $Ligacao.Aplicando = $null
        $Ligacao.Passo.Remove('modo')
        Reset-Leitura chaves, historico, limpar
        Update-TelaAtual $TelasDeAjustes
        $texto = if ($erro) { "Não terminou: $erro" } elseif ($fim.Falhas) { "$($fim.Falhas) de $($fim.Total) não deram certo: veja os registros." } else { 'Aplicado. Reinicie o PC para valer tudo.' }
        Show-Aviso "Modo $($t.Contexto.Nome)" $texto
        if ($Ligacao.Inicializacao) { Start-LeituraInicial }
    }
    Show-Tela $tela
}

