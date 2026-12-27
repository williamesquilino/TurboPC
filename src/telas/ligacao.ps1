# [parte] Liga Início e Reparar ao motor. O trabalho pesado roda em outra thread; a janela só recebe recados
# e aplica o resultado. Precisa do motor (src\diagnostico) carregado e das telas.

$Ligacao = @{}

# Motor = texto que cada thread carrega; Biblioteca = a biblioteca de tarefas, só para o que precisa dela
function Initialize-Ligacao {
    param([Parameter(Mandatory)][string]$Motor, [string]$Biblioteca, $Admin, [string]$Log)
    if ($Ligacao.Relogio) { $Ligacao.Relogio.Stop() }
    foreach ($t in @($Ligacao.Trabalho) + @($Ligacao.Soltos)) { if ($t) { $t.Controle.Cancelar = $true } }
    if ($null -eq $Admin) {
        $Admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    $Ligacao.Clear()
    $Ligacao.Motor = $Motor; $Ligacao.Biblioteca = $Biblioteca; $Ligacao.Admin = [bool]$Admin; $Ligacao.Log = $Log
    $Ligacao.Fila = New-Object Collections.ArrayList
    $Ligacao.Soltos = New-Object Collections.ArrayList
    $Ligacao.Resultados = [ordered]@{}   # o que a tela mostra
    $Ligacao.Motores = [ordered]@{}      # o que o motor devolveu (vai para o relatório)
    $Ligacao.Feitas = New-Object Collections.ArrayList
    # das outras telas: o que já foi lido, as leituras em curso e o passo de quem demora
    $Ligacao.Lido = @{}; $Ligacao.Lendo = @{}; $Ligacao.Passo = @{}; $Ligacao.Legenda = @{}
    $Ligacao.Config = $Global:ArquivoConfig
    $Ligacao.MedidorFps = $fpsWorker
    $Ligacao.EsperaBitLocker = 8
    $Ligacao.Instalador = $appWorker
    $Ligacao.Aba = 0
    $Ligacao.Procurador = $updateWorker
    # só quando é o .exe há arquivo para trocar (não depende do cabeçalho da 1.x)
    $exe = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    $Ligacao.Exe = if ($exe -notmatch '\\(powershell|pwsh|powershell_ise)\.exe$') { $exe }
    $Ligacao.PastaLeitor = $Global:PastaLeitor
    $Ligacao.Medidas = [ordered]@{
        Processador = @{ Nome = 'Processador'; Icone = 'developer_board_20_regular'; Valor = $null; Legenda = 'Lendo…' }
        Video       = @{ Nome = 'Vídeo'; Icone = 'desktop_20_regular'; Valor = $null; Legenda = 'Lendo…' }
        Memoria     = @{ Nome = 'Memória'; Icone = 'ram_20_regular'; Valor = $null; Legenda = 'Lendo…' }
        Disco       = @{ Nome = 'Disco'; Icone = 'hard_drive_20_regular'; Valor = $null; Legenda = 'Lendo…' }
    }
    $Ligacao.Abrir = {
        param($o)
        switch ($o) {
            'reiniciar' { Start-Process -FilePath "$env:windir\System32\shutdown.exe" -ArgumentList '/r /t 5' -WindowStyle Hidden }
            'abrirseguranca' { Start-Process 'windowsdefender:' }
            'atualizacoes' { Start-Process 'ms-settings:windowsupdate' }
            default { Start-Process $o }
        }
    }
    $relogio = New-Object Windows.Threading.DispatcherTimer
    $relogio.Interval = [TimeSpan]::FromMilliseconds(60)
    $relogio.add_Tick({ Step-Trabalhos })
    $Ligacao.Relogio = $relogio
}

# ------------------------------------------------------------ trabalho fora da thread da janela

$TrabalhoEmThread = {
    param($Biblioteca, $Motor, $Corpo, $P, $Recados, $Controle)
    try {
        if ($Biblioteca) { . ([scriptblock]::Create($Biblioteca)) }
        . ([scriptblock]::Create($Motor))
        $saida = @(& ([scriptblock]::Create($Corpo)) $P $Recados $Controle)
        $Recados.Enqueue(@{ Fim = $saida[-1] })
    } catch { $Recados.Enqueue(@{ Erro = $_.Exception.Message }) }
}.ToString()

# Verificação e reparo completo não entram duas vezes; se precisarem esperar, a tela diz
function Test-VezDe([string]$Tipo) {
    if (@($Ligacao.Trabalho) + @($Ligacao.Fila) | Where-Object { $_.Tipo -eq $Tipo }) { return $false }
    if ($Ligacao.Trabalho) { Show-Aviso 'Já tem um reparo rodando' 'Começa quando o reparo atual terminar.' }
    $true
}

# -Solto corre ao lado (leituras); os demais esperam a vez, um de cada vez
function Start-Trabalho {
    param([Parameter(Mandatory)][string]$Tipo, [Parameter(Mandatory)][scriptblock]$Corpo, [hashtable]$P = @{},
          [switch]$ComBiblioteca, [switch]$Solto, [scriptblock]$AoRecado, [scriptblock]$AoFim, $Contexto,
          [int]$Limite, [scriptblock]$AoPasso)
    $t = @{
        Tipo = $Tipo; Corpo = $Corpo.ToString(); P = $P; ComBiblioteca = [bool]$ComBiblioteca; AoRecado = $AoRecado; AoFim = $AoFim; Contexto = $Contexto
        Controle = [hashtable]::Synchronized(@{ Cancelar = $false; Parar = $false })
        Recados = New-Object Collections.Concurrent.ConcurrentQueue[object]
        Lista = @(); Feitos = @{}; Rodando = @{}; Inicio = Get-Date; Limite = $Limite; AoPasso = $AoPasso
    }
    if ($Solto) { [void]$Ligacao.Soltos.Add($t); Open-Trabalho $t }
    elseif ($Ligacao.Trabalho) { [void]$Ligacao.Fila.Add($t) }
    else { $Ligacao.Trabalho = $t; Open-Trabalho $t }
    $Ligacao.Relogio.Start()
    $t
}

function Open-Trabalho($T) {
    $T.Inicio = Get-Date
    $T.Rs = [runspacefactory]::CreateRunspace(); $T.Rs.Open()
    $T.Ps = [powershell]::Create(); $T.Ps.Runspace = $T.Rs
    $biblioteca = if ($T.ComBiblioteca) { $Ligacao.Biblioteca } else { '' }
    [void]$T.Ps.AddScript($TrabalhoEmThread)
    foreach ($a in $biblioteca, $Ligacao.Motor, $T.Corpo, $T.P, $T.Recados, $T.Controle) { [void]$T.Ps.AddArgument($a) }
    $T.Handle = $T.Ps.BeginInvoke()
}

function Test-Ocupado { [bool]($Ligacao.Trabalho -or $Ligacao.Fila.Count) }

# falha nossa vai para o registro: no .exe sem console, um aviso do PowerShell viraria caixa de mensagem
function Write-Falha([string]$Texto) {
    Write-Debug $Texto
    if ($Ligacao.Log) { try { Add-Content -LiteralPath $Ligacao.Log -Value "[$(Get-Date -Format 'HH:mm:ss')] ERRO $Texto" -Encoding UTF8 } catch {} }
}

# chamado pelo relógio, na thread da janela
function Step-Trabalhos {
    foreach ($t in @($Ligacao.Trabalho) + @($Ligacao.Soltos)) {
        if (-not $t) { continue }
        # a ordem importa: quem terminou antes de esvaziar a fila não deixa recado para trás
        $terminou = $t.Handle.IsCompleted
        $recado = $null
        while ($t.Recados.TryDequeue([ref]$recado)) {
            if ($recado.ContainsKey('Fim')) { $t.Fim = $recado.Fim }
            elseif ($recado.ContainsKey('Erro')) { $t.Erro = $recado.Erro }
            else {
                try { if ($t.AoRecado) { & $t.AoRecado $t $recado } } catch { Write-Falha "recado de $($t.Tipo): $($_.Exception.Message)" }
            }
        }
        try { if ($t.AoPasso) { & $t.AoPasso $t } } catch { Write-Falha "passo de $($t.Tipo): $($_.Exception.Message)" }
        if (-not $terminou) {
            # leitura presa no Windows não dá para interromper: larga a thread e diz que não respondeu
            if ($t.Limite -and $Ligacao.Soltos.Contains($t) -and ((Get-Date) - $t.Inicio).TotalSeconds -gt $t.Limite) {
                $Ligacao.Soltos.Remove($t)
                [void]$t.Ps.BeginStop($null, $null)
                try { if ($t.AoFim) { & $t.AoFim $t $null 'o Windows não respondeu' } } catch { Write-Falha "fim de $($t.Tipo): $($_.Exception.Message)" }
            }
            continue
        }
        $fim = $t.Fim; $erro = $t.Erro
        if ($null -eq $fim -and -not $erro) { $erro = 'o trabalho terminou sem resposta' }
        $t.Ps.Dispose(); $t.Rs.CloseAsync()
        if ($Ligacao.Soltos.Contains($t)) { $Ligacao.Soltos.Remove($t) }
        else {
            $Ligacao.Trabalho = $null
            if ($Ligacao.Fila.Count) {
                $Ligacao.Trabalho = $Ligacao.Fila[0]; $Ligacao.Fila.RemoveAt(0)
                Open-Trabalho $Ligacao.Trabalho
            }
        }
        try { if ($t.AoFim) { & $t.AoFim $t $fim $erro } } catch { Write-Falha "fim de $($t.Tipo): $($_.Exception.Message)" }
        # quem esperava a vez e tem tela de andamento aparece agora
        if ($t.Tipo -ne 'leitura' -and $Ligacao.Trabalho.Tipo -in 'verificar', 'reparo') { Update-Tela }
    }
    if ($Ligacao.Trabalho -and $Ligacao.Trabalho.Tipo -eq 'verificar') { Update-LegendaDaEspera }
    if (-not $Ligacao.Trabalho -and -not $Ligacao.Soltos.Count) { $Ligacao.Relogio.Stop() }
}

# Atende a janela até a condição valer (fotos, medida e testes)
function Wait-Janela([scriptblock]$Ate, [int]$Segundos = 60) {
    $fim = (Get-Date).AddSeconds($Segundos)
    while (-not (& $Ate) -and (Get-Date) -lt $fim) {
        $quadro = New-Object Windows.Threading.DispatcherFrame
        Start-Depois 30 { param($q) $q.Continue = $false } $quadro
        [Windows.Threading.Dispatcher]::PushFrame($quadro)
    }
}

# Redesenha Início ou Reparar, se for o que está aberto
function Update-Tela {
    if ($App.Janela -and $App.Tela -in 'inicio', 'reparar') { Show-Tela $App.Tela }
}

# ------------------------------------------------------------ verificar

function ConvertTo-ResultadoDaTela($R, [string]$Nome) {
    if ($R.Id -eq 'wmi') { $Nome = 'Windows (WMI)' }
    if (-not $Nome) { $Nome = $R.Id }
    $c = $Global:Correcoes | Where-Object { $_.Id -eq $R.Correcao } | Select-Object -First 1
    $aviso = if ($c -and $c.Confirmar) { if ($c.Aviso) { $c.Aviso } else { "$($c.Nome)?" } }
    @{ Id = $R.Id; Nome = $Nome; Icone = $R.Id; Estado = $R.Estado; Texto = $R.Texto; Detalhe = $R.Detalhe
       Correcao = $R.Correcao; Motivo = $R.Motivo; Dados = $R.Dados; Confirmar = $aviso
       # este não se entende pelo título: a explicação aparece na própria linha
       Explicacao = $(if ($R.Id -eq 'wmi') { $R.Detalhe }) }
}

# Sem -Ids é a verificação completa. -Sintoma: se nada aparecer, diz que não achou a causa.
function Start-VerificacaoReal {
    param([string[]]$Ids, [switch]$Sintoma)
    $corpo = {
        param($P, $Recados, $Controle)
        $ids = @($P.Ids | Where-Object { $_ })
        if (-not $ids) { $ids = @($Global:Verificacoes | Where-Object { -not $_.SobDemanda } | ForEach-Object Id) }
        $nomes = @{}
        foreach ($v in $Global:Verificacoes) { $nomes[$v.Id] = $v.Nome }
        $Recados.Enqueue(@{ Lista = @($Global:Verificacoes | Where-Object { $ids -contains $_.Id } | ForEach-Object { @{ Id = $_.Id; Nome = $_.Nome } }) })
        $avisar = { param($id, $fase) $Recados.Enqueue(@{ Id = $id; Fase = $fase }) }
        $todos = @()
        # a medição de lentidão roda sozinha, para as outras verificações não pesarem nela
        if ($ids -contains 'lentidao') {
            $todos += @(Invoke-Verificacoes -Ids lentidao -LimiteGeral 150 -Controle $Controle -AoMudar $avisar)
            $ids = @($ids | Where-Object { $_ -ne 'lentidao' })
        }
        if ($ids) { $todos += @(Invoke-Verificacoes -Ids $ids -Controle $Controle -AoMudar $avisar) }
        # várias consultas sem resposta são um achado; vale o conjunto todo que a tela vai mostrar
        @{ Resultados = @(Add-AchadoWmi -Resultados (@($P.Anteriores | Where-Object { $_ }) + $todos)); Rodados = @($todos | ForEach-Object Id); Nomes = $nomes }
    }
    if (-not (Test-VezDe verificar)) { return }
    $Ligacao.Erro = $null
    # o que não vai ser conferido de novo continua valendo; o achado do WMI é refeito a cada vez
    $anteriores = @(if ($Ids) { $Ligacao.Motores.Values | Where-Object { $_.Id -ne 'wmi' -and $Ids -notcontains $_.Id } })
    $null = Start-Trabalho -Tipo verificar -Corpo $corpo -P @{ Ids = $Ids; Anteriores = $anteriores } -Contexto @{ Completa = -not $Ids; Sintoma = [bool]$Sintoma } -AoRecado {
        param($t, $m)
        if ($m.Lista) { $t.Lista = $m.Lista; return }
        if ($m.Fase -eq 'fim') { $t.Feitos[$m.Id] = $true; $t.Rodando.Remove($m.Id) } else { $t.Rodando[$m.Id] = $true }
    } -AoFim {
        param($t, $fim, $erro)
        if ($erro) { $Ligacao.Erro = $erro }
        else {
            # o que não foi conferido agora mantém o que a tela já sabia (o que foi corrigido, por exemplo)
            $antes = @{}
            foreach ($k in $Ligacao.Resultados.Keys) { if ($fim.Rodados -notcontains $k) { $antes[$k] = $Ligacao.Resultados[$k] } }
            $Ligacao.Resultados.Clear(); $Ligacao.Motores.Clear()
            foreach ($r in $fim.Resultados) {
                $Ligacao.Motores[$r.Id] = $r
                $tela = ConvertTo-ResultadoDaTela $r $fim.Nomes[$r.Id]
                foreach ($c in 'Feito', 'Recolhido') { if ($antes[$r.Id].$c) { $tela[$c] = $antes[$r.Id].$c } }
                $Ligacao.Resultados[$r.Id] = $tela
            }
            $achou = @($fim.Resultados | Where-Object { $_.Estado -in 'atencao', 'urgente' -and ($fim.Rodados -contains $_.Id -or $_.Id -eq 'wmi') })
            $Ligacao.SemCausa = $t.Contexto.Sintoma -and -not $achou
            # sintoma sem problema: mostra o que ele conferiu, sem os achados antigos confundindo
            $Ligacao.Foco = if ($Ligacao.SemCausa) { @($fim.Rodados) }
        }
        Update-Tela
    }
    Show-Tela 'reparar'
}

function Update-LegendaDaEspera {
    $t = $Ligacao.Trabalho
    if (-not $Ligacao.Espera -or -not $t) { return }
    $atual = @($t.Lista | Where-Object { $t.Rodando[$_.Id] }) | Select-Object -First 1
    $texto = if ($t.Controle.Cancelar) { 'Cancelando…' }
    elseif (-not $atual) { 'Preparando…' }
    elseif ($atual.Id -eq 'lentidao') { "Medindo o PC por cerca de 1 minuto. Use normalmente… $([int]((Get-Date) - $t.Inicio).TotalSeconds) s" }
    else { "Verificando $($atual.Nome)… ($($t.Feitos.Count + 1) de $($t.Lista.Count))" }
    $Ligacao.Espera.Text = $texto
}

function New-EsperaDaVerificacao {
    New-Cabecalho 'Reparar'
    $giro = New-Girador -Tamanho 92
    $giro.Margin = '0,90,0,0'; $giro.HorizontalAlignment = 'Center'
    $legenda = New-Texto 'Preparando…' -Cor 'Texto2'
    $legenda.Margin = '0,20,0,20'; $legenda.HorizontalAlignment = 'Center'; $legenda.TextWrapping = 'Wrap'
    [Windows.Automation.AutomationProperties]::SetLiveSetting($legenda, 'Polite')
    $cancelar = New-Botao 'Cancelar'
    $cancelar.HorizontalAlignment = 'Center'
    $cancelar.add_Click({ if ($Ligacao.Trabalho) { $Ligacao.Trabalho.Controle.Cancelar = $true }; $this.IsEnabled = $false; Update-LegendaDaEspera })
    $Ligacao.Espera = $legenda
    Update-LegendaDaEspera
    $giro; $legenda; $cancelar
}

# ------------------------------------------------------------ corrigir

function Start-CorrecaoReal($Resultado, $Contexto) {
    # espaço se libera na tela Limpar do próprio TurboPC
    if ($Resultado.Correcao -eq 'limpar' -and $Telas.Contains('limpar')) { Show-Tela 'limpar'; return }
    $c = $Global:Correcoes | Where-Object { $_.Id -eq $Resultado.Correcao } | Select-Object -First 1
    if (-not $c) { Complete-CorrecaoReal $Contexto @{ Resultado = 'naoresolveu'; Texto = "Não resolveu: correção desconhecida ($($Resultado.Correcao))" }; return }
    if ($c.Tipo -eq 'abrir') {
        try { & $Ligacao.Abrir $c.Id; $feito = @{ Resultado = 'aberto'; Texto = $c.Nome } }
        catch { $feito = @{ Resultado = 'naoresolveu'; Texto = "Não deu para abrir: $($_.Exception.Message)" } }
        Complete-CorrecaoReal $Contexto $feito
        return
    }
    if (-not $Ligacao.Admin) { Complete-CorrecaoReal $Contexto @{ Resultado = 'semadmin' }; return }
    $corpo = {
        param($P)
        if ($P.Log) { $Global:TLogFile = $P.Log }
        $r = Invoke-Correcao -Id $P.Id
        @{ Id = $r.Id; Resultado = $r.Resultado; Texto = $r.Texto; Proximo = $r.Proximo }
    }
    $null = Start-Trabalho -Tipo correcao -Corpo $corpo -P @{ Id = $c.Id; Log = $Ligacao.Log } -ComBiblioteca -Contexto $Contexto -AoFim {
        param($t, $fim, $erro)
        if ($erro) { $fim = @{ Id = $t.P.Id; Resultado = 'naoresolveu'; Texto = "Não resolveu: $erro" } }
        [void]$Ligacao.Feitas.Add([pscustomobject]$fim)
        Complete-CorrecaoReal $t.Contexto $fim
        if ($Ligacao.Inicializacao) { Start-LeituraInicial }   # o reparo entra em Recente
    }
}

# Se a tela foi redesenhada no meio, o bloco antigo não existe mais: redesenha a atual
function Complete-CorrecaoReal($Contexto, $Feito) {
    $mudou = $Contexto.Visita -ne $App.Visita
    Complete-Correcao $Contexto $Feito
    if ($mudou) { Update-Tela }
}

function Invoke-ProximoReal($Resultado) {
    $f = $Resultado.Feito
    if ($f.Resultado -eq 'reiniciar') { & $Ligacao.Abrir 'reiniciar' }
    elseif ($f.Proximo -eq 'Procurar atualizações') { & $Ligacao.Abrir 'atualizacoes' }
    else { Start-VerificacaoReal -Ids @($Resultado.Id) }
}

function Start-FerramentaReal($Item, $Botao) {
    if (-not $Ligacao.Admin) { Show-Aviso 'Precisa abrir o TurboPC como administrador' "Sem isso, '$($Item.Nome)' não roda."; return }
    Set-BotaoEstado $Botao girando
    $corpo = {
        param($P)
        if ($P.Log) { $Global:TLogFile = $P.Log }
        $r = @(Invoke-TTasks -Ids $P.Id -Label "Ferramenta: $($P.Nome)" -PassThru -Historico) | Where-Object { $_.Id -eq $P.Id } | Select-Object -Last 1
        @{ Ok = [bool]$r.Ok; Mensagem = $r.Mensagem }
    }
    $null = Start-Trabalho -Tipo ferramenta -Corpo $corpo -P @{ Id = $Item.Id; Nome = $Item.Nome; Log = $Ligacao.Log } -ComBiblioteca -Contexto @{ Botao = $Botao; Nome = $Item.Nome } -AoFim {
        param($t, $fim, $erro)
        Set-BotaoEstado $t.Contexto.Botao normal
        $texto = if ($erro) { "Não terminou: $erro" } elseif ($fim.Mensagem) { $fim.Mensagem } elseif ($fim.Ok) { 'Concluído' } else { 'Não terminou' }
        Show-Aviso $t.Contexto.Nome $texto
        if ($Ligacao.Inicializacao) { Start-LeituraInicial }
    }
}

# ------------------------------------------------------------ reparo completo

function Confirm-ReparoReal {
    if (-not $Ligacao.Admin) { Show-Aviso 'Precisa abrir o TurboPC como administrador' 'Sem isso o reparo completo não roda.'; return }
    # o aviso do BitLocker vem antes de começar; sem resposta em poucos segundos, segue sem ele
    if ($Ligacao.PerguntandoBitLocker) { return }
    $Ligacao.PerguntandoBitLocker = $true
    $null = Start-Trabalho -Tipo leitura -Solto -Limite $Ligacao.EsperaBitLocker -Corpo { @{ Estado = (Get-EstadoBitLocker).Estado; Aviso = $Global:AvisoBitLocker } } -AoFim {
        param($t, $fim, $erro)
        $Ligacao.PerguntandoBitLocker = $false
        if ($App.Confirmacao) { return }
        $texto = 'Pode levar mais de 1 hora. Deixe o PC na tomada. Dá para parar entre uma etapa e outra. ' +
            'Conserta arquivos do Windows danificados; não promete deixar o PC mais rápido.'
        if ($fim.Estado -eq 'ligado') { $texto += "`n`n$($fim.Aviso)" }
        Show-Confirmacao -Titulo 'Reparo completo?' -Acao 'Começar' -AoConfirmar { Start-ReparoReal } -Texto $texto
    }
}

function Start-ReparoReal {
    $corpo = {
        param($P, $Recados, $Controle)
        if ($P.Log) { $Global:TLogFile = $P.Log }
        $avisar = { param($id, $fase, $etapa) $Recados.Enqueue(@{ Id = $id; Fase = $fase; Etapa = $etapa }) }
        Invoke-ReparoCompleto -Controle $Controle -AoMudar $avisar
    }
    if (-not (Test-VezDe reparo)) { return }
    $Ligacao.Reparo = $null
    $null = Start-Trabalho -Tipo reparo -Corpo $corpo -P @{ Log = $Ligacao.Log } -ComBiblioteca -AoRecado {
        param($t, $m)
        if ($m.Fase -eq 'fim') { $t.Feitos[$m.Id] = $m.Etapa; $t.Rodando.Remove($m.Id) } else { $t.Rodando[$m.Id] = $true }
        if ($App.Tela -eq 'reparar') { Show-Tela 'reparar' }
    } -AoFim {
        param($t, $fim, $erro)
        if ($erro) { $Ligacao.Erro = "O reparo completo parou: $erro" } else { $Ligacao.Reparo = $fim }
        Update-Tela
        if ($Ligacao.Inicializacao) { Start-LeituraInicial }
    }
    Show-Tela 'reparar'
}

function New-AndamentoDoReparo($T) {
    $parar = New-Botao 'Parar depois desta etapa'
    if ($T.Controle.Parar) { $parar.IsEnabled = $false }
    $parar.add_Click({ if ($Ligacao.Trabalho) { $Ligacao.Trabalho.Controle.Parar = $true }; $this.IsEnabled = $false })
    New-Cabecalho 'Reparo completo' @($parar)
    New-Lista @(foreach ($id in $Global:EtapasReparo.Keys) {
        New-LinhaDeEtapa $Global:EtapasReparo[$id] $T.Feitos[$id] -Rodando:([bool]$T.Rodando[$id]) })
}

# ------------------------------------------------------------ relatório

function Save-RelatorioReal {
    $corpo = {
        param($P)
        $AppVersion = $P.Versao
        $html = New-RelatorioHtml -Resultados $P.Resultados -Correcoes $P.Correcoes -Reparo $P.Reparo -Pc (Get-PcRelatorio)
        $pasta = if ($P.Pasta) { $P.Pasta } else { Get-UserDesktop }
        [void][IO.Directory]::CreateDirectory($pasta)
        $arquivo = Join-Path $pasta ('Relatorio_TurboPC_{0}.html' -f (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'))
        [IO.File]::WriteAllText($arquivo, $html, (New-Object Text.UTF8Encoding $true))
        @{ Arquivo = $arquivo }
    }
    $p = @{ Resultados = @($Ligacao.Motores.Values); Correcoes = @($Ligacao.Feitas); Reparo = $Ligacao.Reparo
            Pasta = $(if ($Ligacao.PastaRelatorio) { $Ligacao.PastaRelatorio } else { $Ligacao.Mesa }); Versao = $AppVersion }
    # a pasta de quem está logado vem da leitura inicial; sem ela, a biblioteca precisa descobrir
    $null = Start-Trabalho -Tipo relatorio -Corpo $corpo -P $p -ComBiblioteca:(-not $p.Pasta) -AoFim {
        param($t, $fim, $erro)
        if ($erro) { Show-Aviso 'Não deu para salvar o relatório' $erro; return }
        try { & $Ligacao.Abrir $fim.Arquivo } catch { Show-Aviso 'Relatório salvo' $fim.Arquivo }
    }
}

# ------------------------------------------------------------ leituras do Início

function Start-LeituraInicial {
    $corpo = {
        $lido = @{ Dominio = [bool]$Global:IsDomain }
        try { $lido.Mesa = Get-UserDesktop } catch {}
        try { $lido.Inicializacao = @{ Itens = @(Get-ProgramasDeInicializacao) } }
        catch { $lido.Inicializacao = @{ Erro = $true } }
        try { $lido.Recentes = @{ Itens = @(Get-UndoRuns | Select-Object -First 3 | ForEach-Object { @{ Texto = $_.Label; Data = [datetime]$_.Date } }) } }
        catch { $lido.Recentes = @{ Erro = $true } }
        $lido
    }
    $null = Start-Trabalho -Tipo leitura -Corpo $corpo -ComBiblioteca -Solto -Limite 60 -AoFim {
        param($t, $fim, $erro)
        if ($fim.Mesa) { $Ligacao.Mesa = $fim.Mesa }
        if ($erro) { $fim = @{ Inicializacao = @{ Erro = $true }; Recentes = @{ Erro = $true } } }
        $Ligacao.Inicializacao = $fim.Inicializacao
        $Ligacao.Recentes = $fim.Recentes
        # em PC de empresa as correções levam um aviso a mais
        if ($fim.Dominio -and -not $Global:IsDomain) { $Global:IsDomain = $true; . $CorrecaoLibrary }
        if ($App.Tela -eq 'inicio') { Show-Tela 'inicio' }
    }
}

# Lê os medidores a cada 2 s até a janela fechar. Só contadores do Windows, por nome de classe (não traduzido).
$LeituraDosMedidores = {
    param($P, $Recados, $Controle)
    # toda consulta passa pelo limite do motor (Get-Wmi): WMI parado vira "Não medido", nunca espera sem fim
    $br = [Globalization.CultureInfo]::GetCultureInfo('pt-BR')
    $cpuNome = $null; $gpuNome = $null; $ciclo = 0
    while (-not $Controle.Cancelar) {
        # depois de uma consulta presa, só tenta de novo dali a um minuto
        if ($ciclo++ % 30 -eq 0) {
            $Global:WmiMudo = $false
            if (-not $cpuNome) {
                $p = @(Get-Wmi -Demorada -Consulta { Get-CimInstance Win32_Processor -ErrorAction Stop })[0]
                if ($p) { $cpuNome = ($p.Name -replace '\(R\)|\(TM\)|CPU|Processor| @.*$', '' -replace '\s+', ' ').Trim() }
            }
            if (-not $gpuNome) {
                $gpu = @(Get-Wmi -Demorada -Consulta { Get-CimInstance Win32_VideoController -ErrorAction Stop }) |
                    Where-Object { $_ -and $_.Name -notmatch 'Remote|Virtual|Parsec|Mirage|DisplayLink|Meta ' } |
                    Sort-Object { if ($_.Name -match 'NVIDIA|Radeon|Arc') { 0 } else { 1 } } | Select-Object -First 1
                if ($gpu) { $gpuNome = ($gpu.Name -replace '\(R\)|\(TM\)|NVIDIA |AMD |GeForce ', '').Trim() }
            }
        }
        $medido = { param($valor, $legenda) @{ Valor = $valor; Legenda = $(if ($null -eq $valor) { 'Não medido' } else { $legenda }) } }
        $m = @{}
        $c = @(Get-Wmi -Consulta { Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation -Filter "Name='_Total'" -ErrorAction Stop })[0]
        $v = if ($c) { [int][math]::Min(100, $c.PercentProcessorUtility) } else { $null }
        $m.Processador = & $medido $v $(if ($cpuNome) { $cpuNome } else { 'Processador' })
        # como o Gerenciador de Tarefas: soma por motor e mostra o mais ocupado
        $soma = @{}
        foreach ($e in @(Get-Wmi -Consulta { Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -ErrorAction Stop })) {
            if ($e) { $soma[($e.Name -replace '^pid_\d+_', '')] += [double]$e.UtilizationPercentage }
        }
        $v = if ($soma.Count) { [int][math]::Min(100, ($soma.Values | Measure-Object -Maximum).Maximum) } else { $null }
        $m.Video = & $medido $v $(if ($gpuNome) { $gpuNome } else { 'Placa de vídeo' })
        $os = @(Get-Wmi -Consulta { Get-CimInstance Win32_OperatingSystem -ErrorAction Stop })[0]
        $m.Memoria = if ($os) {
            $total = $os.TotalVisibleMemorySize / 1MB; $uso = $total - $os.FreePhysicalMemory / 1MB
            & $medido ([int](100 * $uso / $total)) ([string]::Format($br, '{0:N1} de {1:N0} GB', $uso, $total))
        } else { & $medido $null }
        $d = @(Get-Wmi -Consulta { param($c) Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$c'" -ErrorAction Stop } -Argumentos $env:SystemDrive)[0]
        $m.Disco = if ($d.Size) { & $medido ([int](100 * ($d.Size - $d.FreeSpace) / $d.Size)) ([string]::Format($br, '{0:N0} GB livres', $d.FreeSpace / 1GB)) } else { & $medido $null }
        $Recados.Enqueue(@{ Medidas = $m })
        foreach ($i in 1..10) { if ($Controle.Cancelar) { break }; Start-Sleep -Milliseconds 200 }
    }
    Close-SessaoWmi
    @{}
}

function Start-Medidas {
    $null = Start-Trabalho -Tipo medidas -Corpo $LeituraDosMedidores -Solto -AoRecado { param($t, $m) Set-Medidas $m.Medidas }
}

# Troca só a fila de medidores, sem redesenhar o Início
function Set-Medidas([hashtable]$Medidas) {
    foreach ($k in @($Medidas.Keys)) {
        foreach ($c in 'Valor', 'Legenda') { $Ligacao.Medidas[$k][$c] = $Medidas[$k][$c] }
    }
    if ($App.Tela -ne 'inicio') { return }
    $pagina = $UI.Conteudo.Content
    for ($i = 0; $i -lt $pagina.Children.Count; $i++) {
        if ($pagina.Children[$i] -isnot [Windows.Controls.Primitives.UniformGrid]) { continue }
        $nova = New-Colunas @(foreach ($m in $Ligacao.Medidas.Values) { New-Medidor $m -Parado })
        $pagina.Children.RemoveAt($i); $pagina.Children.Insert($i, $nova)
        break
    }
}

# ------------------------------------------------------------ o que as telas mostram

function Get-QuandoFoi([datetime]$Data) {
    if ($Data.Date -eq (Get-Date).Date) { 'Hoje' }
    elseif ($Data.Date -eq (Get-Date).Date.AddDays(-1)) { 'Ontem' }
    else { $Data.ToString('dd MMM', [Globalization.CultureInfo]::GetCultureInfo('pt-BR')) }
}

# quem negou o administrador só lê: nada muda no PC
function Test-PodeMudar {
    if ($Ligacao.Admin) { return $true }
    Show-Aviso 'Precisa abrir o TurboPC como administrador' 'Sem isso o TurboPC só mostra: nada é mudado.'
    $false
}

# A chave volta para onde estava e só muda depois que o Windows confirmar na releitura
function Start-InicializacaoReal($Item, [bool]$Ligar, $Chave) {
    $Item.Ligado = -not $Ligar
    $Chave.IsChecked = -not $Ligar
    if (-not (Test-PodeMudar)) { return }
    $Chave.IsEnabled = $false
    $corpo = { param($P) Set-Inicializacao -Item $P.Item -Ligar $P.Ligar }
    $null = Start-Trabalho -Tipo inicializacao -Corpo $corpo -P @{ Item = $Item; Ligar = $Ligar } -ComBiblioteca -Contexto @{ Item = $Item; Chave = $Chave; Visita = $App.Visita } -AoFim {
        param($t, $fim, $erro)
        $c = $t.Contexto
        if ($erro) { $fim = @{ Resultado = 'naocomprovado'; Ligado = [bool]$c.Item.Ligado; Texto = "Não deu para mudar: $erro" } }
        $c.Item.Ligado = $fim.Ligado
        $c.Chave.IsChecked = $fim.Ligado; $c.Chave.IsEnabled = $true
        # a mesma lista aparece em Programas: os dois guardam o mesmo estado
        foreach ($i in @($Ligacao.Inicializacao.Itens) + @($Ligacao.Lido.programas.Inicializacao)) {
            if ($i -and $i.Nome -eq $c.Item.Nome -and $i.Escopo -eq $c.Item.Escopo) { $i.Ligado = $fim.Ligado }
        }
        if ($c.Visita -ne $App.Visita) { Update-Tela }
        if ($fim.Resultado -ne 'mudou') { Show-Aviso $c.Item.Nome $fim.Texto }
    }
}

# o texto do que será instalado é o do motor; nada acontece sem o "Instalar"
function Confirm-LeitorReal {
    if (-not (Test-PodeMudar)) { return }
    Show-Confirmacao -Titulo 'Medir o processador?' -Texto $Global:TextoLeitor -Acao 'Instalar' -AoConfirmar {
        $null = Start-Trabalho -Tipo leitor -Corpo { Install-LeitorTemperatura -Confirmado } -AoFim {
            param($t, $fim, $erro)
            if ($erro) { $fim = @{ Ok = $false; Texto = "Não deu para instalar o leitor: $erro" } }
            if ($fim.Ok) { Start-VerificacaoReal -Ids temperatura }
            Show-Aviso 'Leitor de temperatura' $fim.Texto
        }
    }
}

function Get-AcoesReais {
    $acoes = @{
        Verificar = { Start-VerificacaoReal }
        Sintoma = { param($s) Start-VerificacaoReal -Ids $s.Verificacoes -Sintoma }
        Corrigir = { param($r, $c) Start-CorrecaoReal $r $c }
        TentarDeNovo = { param($r) Start-VerificacaoReal -Ids @($r.Id) }
        Proximo = { param($r) Invoke-ProximoReal $r }
        ReparoCompleto = { Confirm-ReparoReal }
        Executar = { param($item, $botao) Start-FerramentaReal $item $botao }
        SalvarRelatorio = { Save-RelatorioReal }
        AlternarInicializacao = { param($item, $ligar, $chave) Start-InicializacaoReal $item $ligar $chave }
        AtivarTemperatura = { Confirm-LeitorReal }
    }
    $acoes
}

function Get-DadosDoInicio {
    $ini = $Ligacao.Inicializacao; $rec = $Ligacao.Recentes
    $programas = @($ini.Itens | Where-Object { $_ } | Sort-Object { -not $_.Ligado }, { $_.Nome })
    $recentes = @($rec.Itens | Where-Object { $_ } | ForEach-Object {
        $icone = if ($_.Texto -match '^(Correção|Ferramenta|Reparo)') { 'wrench_20_regular' } else { 'history_20_regular' }
        @{ Icone = $icone; Texto = $_.Texto; Quando = Get-QuandoFoi $_.Data } })
    @{
        Medidores = @($Ligacao.Medidas.Values)
        Resultados = @($Ligacao.Resultados.Values)
        Inicializacao = $programas
        InicializacaoAviso = if (-not $ini) { 'Lendo…' } elseif ($ini.Erro) { 'Não deu para ler' } elseif (-not $programas) { 'Nada abre junto' } else { $null }
        Recentes = $recentes
        RecentesAviso = if (-not $rec) { 'Lendo…' } elseif ($rec.Erro) { 'Não deu para ler' } elseif (-not $recentes) { 'Nada feito ainda' } else { $null }
        Acoes = Get-AcoesReais
    }
}

function Get-DadosDoReparar {
    $todos = @($Ligacao.Resultados.Values)
    if ($Ligacao.Foco) { $todos = @($todos | Where-Object { $Ligacao.Foco -contains $_.Id }) }
    # a lentidão medida tem seção própria; a não verificada fica junto das outras
    $lentidao = $todos | Where-Object { $_.Id -eq 'lentidao' -and $_.Estado -ne 'naoverificado' } | Select-Object -First 1
    @{
        Sintomas = @(Get-Sintomas)
        Resultados = @($todos | Where-Object { -not ($lentidao -and $_.Id -eq 'lentidao') })
        Lentidao = $lentidao; Reparo = $Ligacao.Reparo; Erro = $Ligacao.Erro; SemCausa = [bool]$Ligacao.SemCausa
        Ferramentas = @(Get-FerramentasDeReparo)
        Acoes = Get-AcoesReais
    }
}

function New-VistaDoReparar {
    $t = $Ligacao.Trabalho
    $Ligacao.Espera = $null
    if ($t.Tipo -eq 'verificar') { New-EsperaDaVerificacao }
    elseif ($t.Tipo -eq 'reparo') { New-AndamentoDoReparo $t }
    else { New-TelaReparar -Dados (Get-DadosDoReparar) }
}

# Só o que está ligado de verdade entra no menu
function Register-TelasReais {
    $Telas.Clear()
    Register-Tela -Id inicio -Nome 'Início' -Icone home -Construir { New-TelaInicio -Dados (Get-DadosDoInicio) }
    Register-Tela -Id reparar -Nome 'Reparar' -Icone wrench -Construir { New-VistaDoReparar }
    Register-Tela -Id limpar -Nome 'Limpar' -Icone broom -Construir { New-VistaDoLimpar }
    Register-Tela -Id desempenho -Nome 'Desempenho' -Icone top_speed -Construir { New-VistaDoDesempenho }
    Register-Tela -Id jogos -Nome 'Jogos' -Icone games -Construir { New-VistaDosJogos }
    Register-Tela -Id windows -Nome 'Windows' -Icone window -Construir { New-VistaDoWindows }
    Register-Tela -Id programas -Nome 'Programas' -Icone apps -Construir { New-VistaDosProgramas }
    Register-Tela -Id historico -Nome 'Histórico' -Icone history -Construir { New-VistaDoHistorico }
    Register-Tela -Id config -Nome 'Configurações' -Icone settings -Construir { New-VistaDaConfig }
}

# Depois que a janela existe: começa as leituras quando ela aparecer e não deixa fechar no meio de um reparo
function Connect-Janela($Janela) {
    $Janela.add_ContentRendered({
        Start-LeituraInicial; Start-Medidas
        if ($Ligacao.Exe) {
            Remove-Item -Path (Join-Path (Split-Path $Ligacao.Exe) 'TurboPC*.exe.old') -Force -ErrorAction SilentlyContinue
            Start-ProcuraDeAtualizacao -AoAbrir
        }
    })
    $Janela.add_Closing({
        param($s, $e)
        if ($Ligacao.Trabalho.Tipo -in 'correcao', 'reparo', 'ferramenta', 'leitor', 'limpeza', 'chave', 'modo', 'programa', 'desfazer', 'ponto', 'atualizacao' -and -not $Ligacao.Fechar) {
            $e.Cancel = $true
            Show-Confirmacao -Titulo 'Fechar no meio?' -Texto 'Uma mudança está rodando. Interromper pode deixar o Windows pela metade.' -Acao 'Fechar mesmo assim' -AoConfirmar {
                $Ligacao.Fechar = $true; $App.Janela.Close()
            }
        }
    })
    $Janela.add_Closed({
        $Ligacao.Relogio.Stop()
        foreach ($t in @($Ligacao.Trabalho) + @($Ligacao.Soltos)) { if ($t) { $t.Controle.Cancelar = $true } }
    })
}
