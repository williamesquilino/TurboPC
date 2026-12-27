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
    param([string]$Tipo, [scriptblock]$Corpo, [hashtable]$P = @{}, $Contexto, [scriptblock]$AoFim, [scriptblock]$AoRecado, [scriptblock]$AoPasso)
    if ($P.Keys -notcontains 'Log') { $P.Log = $Ligacao.Log }
    $texto = "param(`$P, `$Recados, `$Controle) if (`$P.Log) { `$Global:TLogFile = `$P.Log }`r`n& {$Corpo} `$P `$Recados `$Controle"
    $null = Start-Trabalho -Tipo $Tipo -Corpo ([scriptblock]::Create($texto)) -P $P -ComBiblioteca -Contexto $Contexto -AoFim $AoFim -AoRecado $AoRecado -AoPasso $AoPasso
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

# ------------------------------------------------------------ Jogos: equipamento e teste de FPS

function Start-LeituraDosJogos {
    Start-LeituraDeTela -Chave jogos -Corpo { Get-DadosDeJogos }
}

# A taxa do monitor não é trocada daqui: abre a tela do Windows
function Get-EquipamentoDaTela($Lido) {
    foreach ($e in $Lido.Equipamento) {
        $i = @{ Id = $e.Id; Icone = $e.Icone; Texto = $e.Texto; Botao = $e.Botao }
        if ($i.Id -eq 'hz' -and $i.Botao) { $i.Texto = "$($i.Texto) (vai até $($Lido.Monitor.HzMax) Hz)"; $i.Botao = 'Abrir configuração' }
        $i
    }
    if ($Lido.Motivo) { @{ Id = 'semplaca'; Icone = 'info_20_regular'; Texto = "Placa de vídeo não verificada: $($Lido.Motivo)"; Botao = $null } }
}

function New-VistaDosJogos {
    if ($Ligacao.Medindo) { New-Andamento 'Jogos' fps 'Preparando a medição…'; return }
    $j = $Ligacao.Lido.jogos
    if (-not $j) { Start-LeituraDosJogos }
    New-VistaDosAjustes jogos 'Jogos' {
        param($listas, $lido)
        $j = $Ligacao.Lido.jogos
        $equipamento = if (-not $j) { @{ Id = 'lendo'; Icone = 'developer_board_20_regular'; Texto = 'Lendo a placa de vídeo…'; Botao = $null } }
            elseif ($j.Erro) { @{ Id = 'erro'; Icone = 'developer_board_20_regular'; Texto = "Placa de vídeo não verificada: $($j.Erro)"; Botao = $null } }
            else { Get-EquipamentoDaTela $j }
        $acoes = Get-AcoesDosAjustes
        $acoes.Equipamento = { param($item) Invoke-Equipamento $item }
        $dados = @{ Equipamento = @($equipamento); Principais = $listas.jogos.Principais; Extras = $listas.jogos.Extras; Acoes = $acoes
                    Resumo = Get-ResumoDoModo 'Jogos' $lido }
        New-TelaJogos -Dados $dados
    }
}

function Invoke-Equipamento($Item) {
    switch ($Item.Id) {
        'driver' { & $Ligacao.Abrir $Ligacao.Lido.jogos.Placa.Link }
        'hz' { & $Ligacao.Abrir 'ms-settings:display' }
        'fps' { Confirm-FpsReal }
    }
}

function Confirm-FpsReal {
    if (-not (Test-PodeMudar)) { return }
    Show-Confirmacao -Titulo 'Medir o FPS?' -Acao 'Medir' -AoConfirmar { Start-FpsReal } -Texto (
        "Abra o jogo, num lugar que dê para repetir depois, e clique em Medir. Volte para o jogo: em 10 segundos começa a medição, de 30 segundos, com um aviso sonoro no começo e no fim.`n`n" +
        'Na primeira vez o TurboPC baixa o medidor da Intel (PresentMon), que não mexe no jogo.')
}

# O medidor é o mesmo da 1.x; o que ele informa chega pela tabela de controle do trabalho
function Start-FpsReal {
    $p = @{ Medidor = $Ligacao.MedidorFps.ToString(); Parser = (Get-Item function:Get-FpsFromCsv).ScriptBlock.Ast.Extent.Text
            Saida = Join-Path $env:TEMP "turbopc-fps-$PID.csv" }
    $Ligacao.Medindo = $true
    $Ligacao.Passo.fps = 'Preparando a medição…'
    Start-Mudanca -Tipo fps -P $p -AoPasso {
        param($t)
        if ($t.Controle.FpsStatus) { $Ligacao.Passo.fps = $t.Controle.FpsStatus; if ($Ligacao.Legenda.fps) { $Ligacao.Legenda.fps.Text = $t.Controle.FpsStatus } }
    } -Corpo {
        param($P, $Recados, $Controle)
        $null = & ([scriptblock]::Create($P.Medidor)) $Controle 10 30 $P.Saida (Find-Winget) $P.Parser
        Remove-Item -LiteralPath $P.Saida -Force -ErrorAction SilentlyContinue
        @{ Resultado = $Controle.FpsResult; Erro = $Controle.FpsError }
    } -AoFim {
        param($t, $fim, $erro)
        $Ligacao.Medindo = $false
        $Ligacao.Passo.Remove('fps')
        if (-not $erro) { $erro = $fim.Erro }
        Update-TelaAtual jogos
        if ($erro -or -not $fim.Resultado) { Show-Aviso 'Não deu para medir o FPS' "$erro"; return }
        $r = $fim.Resultado
        $antes = @(Add-FpsHistory $r | Where-Object { $_.Game -eq $r.Game }) | Select-Object -Last 1
        $texto = "$([int]$r.Avg) FPS em média, $([int]$r.Low1) no 1% mais baixo."
        if ($antes) { $texto += " Na medição anterior: $([int]$antes.Avg) FPS. Até 3% de diferença é variação normal." }
        Show-Aviso $r.Game $texto
    }
    Show-Tela jogos
}

# ------------------------------------------------------------ Programas

function Start-LeituraDosProgramas {
    Start-LeituraDeTela -Chave programas -ComBiblioteca -Limite 120 -Corpo {
        $entradas = @(Get-EntradasDesinstalacao)
        @{
            Instalados = @(Get-ProgramasInstalados -Entradas $entradas)
            Catalogo = @(Get-CatalogoDeProgramas -Instalados @($entradas | ForEach-Object { $_.DisplayName }))
            Inicializacao = @(Get-ProgramasDeInicializacao)
            EmUso = @(Get-ProgramasEmUso)
        }
    }
}

function New-VistaDosProgramas {
    if ($Ligacao.Instalando) { New-Andamento 'Programas' programa 'Preparando…'; return }
    $d = $Ligacao.Lido.programas
    if (-not $d) { Start-LeituraDosProgramas; New-TelaSemDados 'Programas' programas; return }
    if ($d.Erro) { New-TelaSemDados 'Programas' programas $d.Erro; return }
    $pecas = @(New-TelaProgramas -Dados @{
        Atualizacoes = $true; Instalados = $d.Instalados; Catalogo = $d.Catalogo; Inicializacao = $d.Inicializacao; EmUso = $d.EmUso
        Acoes = @{
            AtualizarTodos = { Confirm-Atualizar }
            Instalar = { param($lista) Confirm-Instalar $lista }
            Desinstalar = { param($item) Start-DesinstalacaoReal $item }
            Encerrar = { param($item) Start-EncerramentoReal $item }
            AlternarInicializacao = { param($item, $ligar, $chave) Start-InicializacaoReal $item $ligar $chave }
        }
    })
    # redesenhar depois de uma ação não joga a pessoa de volta para a primeira aba
    foreach ($e in $pecas) {
        if ($e -is [Windows.Controls.TabControl]) {
            $e.SelectedIndex = [int]$Ligacao.Aba
            $e.add_SelectionChanged({ if ($_.OriginalSource -eq $this) { $Ligacao.Aba = $this.SelectedIndex } })
        }
        $e
    }
}

function Confirm-Atualizar {
    if (-not (Test-PodeMudar)) { return }
    Show-Confirmacao -Titulo 'Atualizar todos os programas?' -Texto 'Feche os programas abertos antes. Pode demorar bastante e usa a internet.' -Acao 'Atualizar' -AoConfirmar {
        Start-ProgramasReal upgrade @()
    }
}

function Confirm-Instalar($Lista) {
    if (-not (Test-PodeMudar)) { return }
    $itens = @($Lista | ForEach-Object { @{ Name = $_.Nome; Winget = $_.Winget; Choco = $_.Choco; Source = $_.Source } })
    if (-not $itens) { return }
    Show-Confirmacao -Titulo "Instalar $($itens.Count) programa(s)?" -Texto "$(($itens | ForEach-Object { $_.Name }) -join ', ').`n`nPode demorar alguns minutos e usa a internet." -Acao 'Instalar' -Argumento $itens -AoConfirmar {
        param($itens) Start-ProgramasReal install $itens
    }
}

# Instalar e atualizar usam o mesmo trabalhador da 1.x (winget e, se a pessoa quiser, Chocolatey)
function Start-ProgramasReal([string]$Acao, $Itens) {
    $p = @{ Trabalhador = $Ligacao.Instalador.ToString(); Acao = $Acao; Itens = @($Itens); Choco = [bool](Get-Preferencias -Caminho $Ligacao.Config).Chocolatey }
    $Ligacao.Instalando = $true
    $Ligacao.Passo.programa = 'Preparando…'
    Start-Mudanca -Tipo programa -P $p -AoPasso {
        param($t)
        if ($t.Controle.Current) { $Ligacao.Passo.programa = $t.Controle.Current; if ($Ligacao.Legenda.programa) { $Ligacao.Legenda.programa.Text = $t.Controle.Current } }
    } -Corpo {
        param($P, $Recados, $Controle)
        $Controle.Queue = New-Object Collections.Concurrent.ConcurrentQueue[object]
        $winget = Find-Winget
        $choco = (Get-Command choco.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
        if (-not $winget -and -not ($P.Choco -and $choco)) { return @{ SemWinget = $true } }
        $null = & ([scriptblock]::Create($P.Trabalhador)) $Controle ([object[]]@($P.Itens)) $P.Acao $P.Choco $winget $choco $P.Log
        @{ Ok = [int]$Controle.AppOk; Falhas = [int]$Controle.AppFail }
    } -AoFim {
        param($t, $fim, $erro)
        $Ligacao.Instalando = $false
        $Ligacao.Passo.Remove('programa')
        Reset-Leitura programas
        Update-TelaAtual programas
        $texto = if ($erro) { "Não terminou: $erro" }
            elseif ($fim.SemWinget) { 'O winget não foi encontrado neste PC. Instale o "Instalador de Aplicativo" pela Microsoft Store.' }
            elseif ($fim.Falhas) { "$($fim.Falhas) não deu certo: veja os registros." }
            else { 'Concluído' }
        Show-Aviso 'Programas' $texto
    }
    Show-Tela programas
}

# A tela já pediu a confirmação; aqui só roda o desinstalador e confere se o programa saiu da lista
function Start-DesinstalacaoReal($Item) {
    if (-not (Test-PodeMudar)) { return }
    Start-Mudanca -Tipo programa -P @{ Nome = $Item.Nome; Como = $Item.Desinstalar } -Contexto @{ Nome = $Item.Nome } -Corpo {
        param($P)
        $comando = Get-ComandoDeDesinstalacao $P.Como
        if (-not $comando) { return @{ PeloWindows = $true } }
        Invoke-Desinstalacao $comando
        @{ Ficou = [bool](@(Get-ProgramasInstalados) | Where-Object { $_.Nome -eq $P.Nome }) }
    } -AoFim {
        param($t, $fim, $erro)
        if ($fim.PeloWindows) { & $Ligacao.Abrir 'ms-settings:appsfeatures'; Show-Aviso $t.Contexto.Nome 'Este programa se desinstala pela tela do Windows, que foi aberta.'; return }
        Reset-Leitura programas
        Update-TelaAtual programas
        $texto = if ($erro) { "Não deu para desinstalar: $erro" } elseif ($fim.Ficou) { 'O programa continua instalado. Se o desinstalador ainda estiver aberto, termine nele.' } else { 'Desinstalado' }
        Show-Aviso $t.Contexto.Nome $texto
    }
}

function Start-EncerramentoReal($Item) {
    if (-not $Item.Encerravel -or -not (Test-PodeMudar)) { return }
    Start-Mudanca -Tipo programa -P @{ Processo = $Item.Processo } -Contexto @{ Nome = $Item.Nome } -Corpo {
        param($P) @{ Abertos = Invoke-Encerramento -Processo $P.Processo }
    } -AoFim {
        param($t, $fim, $erro)
        Reset-Leitura programas
        Update-TelaAtual programas
        if ($erro) { Show-Aviso $t.Contexto.Nome "Não deu para encerrar: $erro" }
        elseif ($fim.Abertos) { Show-Aviso $t.Contexto.Nome 'Ele continua aberto.' }
    }
}

# ------------------------------------------------------------ Histórico

function Start-LeituraDoHistorico {
    Start-LeituraDeTela -Chave historico -ComBiblioteca -Corpo { Get-DiasDoHistorico }
}

function New-VistaDoHistorico {
    if ($Ligacao.Desfazendo) { New-Andamento 'Histórico' desfazer 'Desfazendo…'; return }
    $d = $Ligacao.Lido.historico
    if (-not $d) { Start-LeituraDoHistorico; New-TelaSemDados 'Histórico' historico; return }
    if ($d.Erro) { New-TelaSemDados 'Histórico' historico $d.Erro; return }
    New-TelaHistorico -Dados @{
        Dias = $d.Dias
        Acoes = @{
            Desfazer = { param($item) Start-DesfazerReal $item }
            Relatorio = {
                if ($Ligacao.Motores.Count) { Save-RelatorioReal }
                else { Show-Aviso 'Verifique o PC primeiro' 'O relatório mostra o que a verificação encontrou.' }
            }
            Restauracao = { & $Ligacao.Abrir "$env:windir\System32\rstrui.exe" }
        }
    }
}

function Start-DesfazerReal($Item) {
    if (-not (Test-PodeMudar)) { return }
    $Ligacao.Desfazendo = $true
    $Ligacao.Passo.desfazer = 'Desfazendo…'
    Start-Mudanca -Tipo desfazer -P @{ Arquivo = $Item.Arquivo } -Contexto @{ Nome = $Item.Texto } -Corpo {
        param($P)
        $null = Undo-TRun -File $P.Arquivo
        @{ Desfeito = [bool](Get-Content -LiteralPath $P.Arquivo -Raw -Encoding UTF8 | ConvertFrom-Json).Undone }
    } -AoFim {
        param($t, $fim, $erro)
        $Ligacao.Desfazendo = $false
        $Ligacao.Passo.Remove('desfazer')
        Reset-Leitura historico, chaves, programas
        Update-TelaAtual historico
        $texto = if ($erro) { "Não deu para desfazer: $erro" } elseif ($fim.Desfeito) { 'Desfeito. Reinicie o PC para valer tudo.' } else { 'Não foi desfeito: veja os registros.' }
        Show-Aviso $t.Contexto.Nome $texto
        if ($Ligacao.Inicializacao) { Start-LeituraInicial }
    }
    Show-Tela historico
}

# ------------------------------------------------------------ Configurações

function Set-TemaEscolhido([string]$Tema) {
    Set-Tema $(if ($Tema -eq 'windows') { Get-TemaDoWindows } else { $Tema })
}

# O que a pessoa escolheu vale ao abrir
function Set-PreferenciasNaJanela {
    $p = Get-Preferencias -Caminho $Ligacao.Config
    Set-TemaEscolhido $p.Tema
    if ($p.ModoLeve) { $App.Leve = $true }
}

# Grava e diz se gravou; a chave só fica onde a pessoa deixou quando o arquivo foi salvo
function Save-Escolha([string]$Nome, $Valor, $Controle) {
    if (Set-Preferencia -Nome $Nome -Valor $Valor -Caminho $Ligacao.Config) { return $true }
    if ($Controle) { $Controle.IsChecked = -not $Valor }
    Show-Aviso 'Não deu para salvar' 'A escolha vale só enquanto o TurboPC estiver aberto.'
    $false
}

function New-VistaDaConfig {
    $p = Get-Preferencias -Caminho $Ligacao.Config
    New-TelaConfig -Dados @{
        Tema = $p.Tema; ModoLeve = $p.ModoLeve; PontoRestauracao = $p.PontoRestauracao; Chocolatey = $p.Chocolatey; Versao = $AppVersion
        Leitor = [bool]($Ligacao.PastaLeitor -and (Test-Path -LiteralPath $Ligacao.PastaLeitor))
        Acoes = @{
            Tema = { param($tema) Set-TemaEscolhido $tema; $null = Save-Escolha Tema $tema }
            ModoLeve = { param($v, $c) if (Save-Escolha ModoLeve $v $c) { $App.Leve = $v -or (Test-ModoLeve) } }
            PontoRestauracao = { param($v, $c) $null = Save-Escolha PontoRestauracao $v $c }
            Chocolatey = { param($v, $c) $null = Save-Escolha Chocolatey $v $c }
            CriarPonto = { Confirm-Ponto }
            ProcurarAtualizacao = { Start-ProcuraDeAtualizacao }
            AbrirRegistros = {
                $pasta = Join-Path $env:ProgramData 'TurboPC\logs'
                if (Test-Path -LiteralPath $pasta) { & $Ligacao.Abrir $pasta } else { Show-Aviso 'Registros' 'Ainda não há registros neste PC.' }
            }
            RemoverLeitor = { Confirm-RemoverLeitor }
        }
    }
}

function Confirm-Ponto {
    if (-not (Test-PodeMudar)) { return }
    Show-Confirmacao -Titulo 'Criar um ponto de restauração?' -Texto 'O Windows guarda como o sistema está agora. Pode levar alguns minutos.' -Acao 'Criar' -AoConfirmar {
        Start-Mudanca -Tipo ponto -Corpo {
            New-TRestorePoint
            $ultimo = Get-ComputerRestorePoint -ErrorAction SilentlyContinue | ForEach-Object { $_.ConvertToDateTime($_.CreationTime) } | Sort-Object -Descending | Select-Object -First 1
            @{ Quando = $ultimo }
        } -AoFim {
            param($t, $fim, $erro)
            $texto = if (-not $erro -and $fim.Quando -and ((Get-Date) - $fim.Quando).TotalHours -lt 24) { "Há um ponto de restauração de $($fim.Quando.ToString('dd/MM HH:mm'))." }
                     else { 'Não deu para criar o ponto de restauração: veja os registros.' }
            Show-Aviso 'Ponto de restauração' $texto
        }
    }
}

# A consulta e a troca do .exe são as da 1.x; o aviso e a confirmação são desta janela.
# -AoAbrir: a conferência de quando o programa abre, calada quando não há nada novo.
function Start-ProcuraDeAtualizacao([switch]$AoAbrir) {
    if ($Ligacao.Procurando) { return }
    $Ligacao.Procurando = $true
    $p = @{ Trabalhador = $Ligacao.Procurador.ToString(); Repo = $UpdateRepo }
    $null = Start-Trabalho -Tipo leitura -Solto -Limite 40 -P $p -Contexto @{ Calada = [bool]$AoAbrir } -Corpo {
        param($P, $Recados, $Controle)
        $null = & ([scriptblock]::Create($P.Trabalhador)) $Controle $P.Repo
        @{ Info = $Controle.UpdateInfo; Erro = $Controle.UpdateError }
    } -AoFim {
        param($t, $fim, $erro)
        $Ligacao.Procurando = $false
        if ($App.Confirmacao) { return }
        $nova = $false
        try { $nova = [version]$fim.Info.Version -gt [version]$AppVersion } catch {}
        if ($nova) { Confirm-Atualizacao $fim.Info }
        elseif ($t.Contexto.Calada) { return }
        elseif ($fim.Info) { Show-Aviso 'Atualização' "Você já está na versão mais nova ($AppVersion)." }
        else { Show-Aviso 'Atualização' 'Não deu para procurar agora. Confira a internet.' }
    }
}

function Confirm-Atualizacao($Info) {
    $alvos = @(if ($Ligacao.Exe) { Get-AlvosDaAtualizacao $Info (Split-Path $Ligacao.Exe) })
    $titulo = "Versão $($Info.Version) disponível"
    # rodando pelo .ps1, ou com o arquivo renomeado, não há o que trocar: abre a página
    if (-not $alvos) {
        Show-Confirmacao -Titulo $titulo -Texto 'Abra a página para baixar.' -Acao 'Abrir a página' -Argumento $Info.Url -AoConfirmar { param($url) & $Ligacao.Abrir $url }
        return
    }
    $notas = ("$($Info.Notes)" -replace '\r', '').Trim()
    if ($notas.Length -gt 700) { $notas = $notas.Substring(0, 700) + '…' }
    $texto = "Você tem a $AppVersion. O TurboPC baixa a nova, fecha e abre de novo sozinho."
    if ($notas) { $texto += "`n`nO que mudou:`n$notas" }
    Show-Confirmacao -Titulo $titulo -Texto $texto -Acao 'Atualizar' -Argumento @{ Info = $Info; Alvos = $alvos } -AoConfirmar {
        param($c) Start-AtualizacaoReal $c.Info $c.Alvos
    }
}

function Start-AtualizacaoReal($Info, $Alvos) {
    $p = @{ Trocar = ${function:Update-Executaveis}.ToString(); Info = $Info; Alvos = @($Alvos); Baixar = "$($Ligacao.Baixar)" }
    Show-Aviso 'Atualizando' 'Baixando a versão nova. O TurboPC abre de novo quando terminar.'
    $null = Start-Trabalho -Tipo atualizacao -P $p -Corpo {
        param($P)
        $mais = @{}
        if ($P.Baixar) { $mais.Baixar = [scriptblock]::Create($P.Baixar) }
        & ([scriptblock]::Create($P.Trocar)) -Info $P.Info -Alvos $P.Alvos @mais
    } -AoFim {
        param($t, $fim, $erro)
        if ($erro) { $fim = @{ Ok = $false; Texto = $erro } }
        Close-Confirmacao
        if (-not $fim.Ok) { Show-Aviso 'A atualização não foi feita' "$($fim.Texto)`n`nO TurboPC continua na versão atual."; return }
        try { & $Ligacao.Abrir $Ligacao.Exe; $App.Janela.Close() }
        catch { Show-Aviso 'Atualizado' 'Feche o TurboPC e abra de novo.' }
    }
}

function Confirm-RemoverLeitor {
    if (-not (Test-PodeMudar)) { return }
    Show-Confirmacao -Titulo 'Remover o leitor de temperatura?' -Texto 'A temperatura do processador deixa de ser medida.' -Acao 'Remover' -AoConfirmar {
        Start-Mudanca -Tipo leitor -Corpo { Uninstall-LeitorTemperatura } -AoFim {
            param($t, $fim, $erro)
            if ($erro) { $fim = @{ Ok = $false; Texto = "Não deu para remover: $erro" } }
            Update-TelaAtual config
            Show-Aviso 'Leitor de temperatura' $fim.Texto
        }
    }
}

