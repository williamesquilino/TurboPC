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
