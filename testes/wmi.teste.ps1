# WMI que não responde: leitura presa simulada, sem mexer no PC

# faz de conta que o WMI respondeu (ou travou), sem consultar nada
function Resposta($Dados) { @{ Respondeu = $true; Dados = $Dados } }
$presa = @{ Respondeu = $false }
function Causas-Wmi($m) { @(Get-CausasLentidao -Medicao $m) | Where-Object { $_.Id -eq 'wmi' } }

Teste 'leitura presa e abandonada no limite, e a seguinte funciona' {
    $t = [Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-ComLimite -Bloco { Start-Sleep -Seconds 20; 1 } -Segundos 1
    Verdade (-not $r.Respondeu)
    Verdade ($t.Elapsed.TotalSeconds -lt 6)
    $r = Invoke-ComLimite -Bloco { param($x) $x * 2 } -Argumentos 21 -Segundos 10
    Verdade $r.Respondeu
    Igual 42 $r.Dados[0]
}

Teste 'erro comum na leitura nao conta como WMI mudo' {
    $Global:WmiMudo = $false
    $r = Get-Wmi -Consulta { throw 'classe inexistente' }
    Igual $null $r
    Verdade (-not $Global:WmiMudo)
}

Teste 'depois de uma consulta presa, as outras nem sao tentadas' {
    $script:chamadas = 0
    function Invoke-ComLimite { $script:chamadas++; $presa }
    $Global:WmiMudo = $false
    [void](Get-Contador Win32_Qualquer 'Name' '')
    [void](Get-Contador Win32_Qualquer 'Name' '')
    Igual 1 $script:chamadas
    Verdade $Global:WmiMudo
    $Global:WmiMudo = $false
}

Teste 'consulta demorada que estoura nao condena o WMI inteiro' {
    function Invoke-ComLimite { $presa }
    $Global:WmiMudo = $false
    [void](Get-Wmi -Consulta { 1 } -Demorada)
    Verdade (-not $Global:WmiMudo)
}

Teste 'servicos por PID sem WMI, pela saida do sc' {
    $s = ConvertFrom-ScQueryex @('', 'SERVICE_NAME: DiagTrack', 'DISPLAY_NAME: qualquer: coisa', '        TYPE               : 10  WIN32_OWN_PROCESS',
        '        PID                : 4321', 'SERVICE_NAME: WSearch', '        PID                : 88', 'SERVICE_NAME: Parado', '        PID                : 0',
        'SERVICE_NAME: DoSvc', '        PID                : 88')
    Igual 'DiagTrack' ($s[4321] -join ',')
    Igual 'WSearch,DoSvc' ($s[88] -join ',')
    Verdade (-not $s.ContainsKey(0))
}

Teste 'foto de programas sem WMI serve para a mesma soma' {
    function Get-Process {
        [pscustomobject]@{ Id = 0; ProcessName = 'Idle'; TotalProcessorTime = [timespan]::FromSeconds(9); WorkingSet64 = 0 }
        [pscustomobject]@{ Id = 10; ProcessName = 'jogo'; TotalProcessorTime = [timespan]::FromSeconds(3); WorkingSet64 = 900MB }
        [pscustomobject]@{ Id = 11; ProcessName = 'protegido'; TotalProcessorTime = $null; WorkingSet64 = 5MB }
    }
    $f = Get-FotoSemWmi
    Igual 1 $f.Processos.Count
    Igual 'jogo' $f.Processos[0].Nome
    Igual 900 $f.Processos[0].MemoriaMB
    Igual 30000000 $f.Processos[0].Cpu
    Verdade ($f.Tempo -gt 0)
}

Teste 'disco sem WMI: resposta sustentada pelas gravacoes de teste' {
    $d = Get-DiscoSemWmi -Amostras (@(60) * 10) -Intervalo 2
    Igual 60 $d.SustentadoMs
    Igual 60 $d.GravacaoMs
    Igual $null $d.LeituraMs
    Verdade $d.SemWmi
    Igual $null (Get-DiscoSemWmi -Amostras @($null, $null) -Intervalo 2)
}

Teste 'gravacao de teste mede o tempo e apaga o arquivo' {
    $antes = @(Get-ChildItem $env:TEMP -Filter 'turbopc-resposta-*' -ErrorAction SilentlyContinue).Count
    $ms = Get-RespostaDisco
    Verdade ($ms -gt 0)
    Igual $antes @(Get-ChildItem $env:TEMP -Filter 'turbopc-resposta-*' -ErrorAction SilentlyContinue).Count
}

Teste 'medicao com WMI mudo ainda traz programas, disco, servicos e diz que o WMI nao respondeu' {
    function Invoke-ComLimite { $presa }
    function Get-Eventos { }
    function Get-Mudancas { }
    function Get-ServicosPorPid { @{} }
    function Get-RespostaDisco { 7 }
    $m = Get-Medicao -Segundos 4 -Intervalo 2
    Verdade $m.WmiMudo
    Verdade ($m.Processos.Count -gt 0)
    Igual 7 $m.Disco.GravacaoMs
    Igual $null $m.Cpu
    $Global:WmiMudo = $false
}

Teste 'WMI que trava no meio nao apaga o que ja foi medido' {
    $script:contadores = 0
    function Invoke-ComLimite($Bloco, $Argumentos, $Segundos) {
        $q = "$Argumentos"
        if ($q -match 'Win32_OperatingSystem' -or "$Bloco" -match 'Win32_OperatingSystem') { return Resposta ([pscustomobject]@{ TotalVisibleMemorySize = 8MB }) }
        if ($q -match 'PerfOS_Memory') {
            $script:contadores++
            if ($script:contadores -gt 1) { return $presa }
        }
        if ($q -match 'PerfOS_Memory') { return Resposta ([pscustomobject]@{ AvailableMBytes = 100; CommittedBytes = 9; CommitLimit = 10; PagesOutputPersec = 0; Timestamp_PerfTime = 1; Frequency_PerfTime = 1 }) }
        Resposta $null
    }
    function Get-Eventos { }
    function Get-Mudancas { }
    function Get-ServicosPorPid { @{} }
    function Get-RespostaDisco { 7 }
    # segunda amostra de memória responde a primeira, trava a segunda
    $script:contadores = -1
    $m = Get-Medicao -Segundos 4 -Intervalo 2
    Verdade $m.WmiMudo
    Igual 8192 $m.Memoria.TotalMB
    Igual 100 $m.Memoria.LivreMB
    $Global:WmiMudo = $false
}

Teste 'WMI mudo vira causa possivel, com reiniciar primeiro e sem mandar resetar' {
    $c = Causas-Wmi @{ WmiMudo = $true; ClientesWmi = @('programax (12 vezes)') }
    Igual 'wmi' $c.Id
    Igual 'possivel' $c.Confianca
    Igual 'Uma parte do Windows (WMI) não está respondendo' $c.Texto
    Verdade ($c.Sugestoes[0] -match '(?i)^reinicie o pc')
    Verdade (-not ($c.Sugestoes -match '(?i)reposit|resetrepository|salvagerepository'))
    Verdade ($c.Provas -match 'programax')
}

function Falhou([string]$Id, [string]$Motivo = 'tempo') { New-Resultado -Id $Id -Estado naoverificado -Texto 'Demorou demais para responder' -Motivo $Motivo }

Teste 'varias verificacoes de WMI estourando o tempo viram um achado com quais falharam' {
    $r = @(Add-AchadoWmi -Resultados @((Falhou disco), (Falhou protecao), (Falhou equipamento), (New-Resultado -Id som -Estado certo -Texto ok)) -LerClientes { 'programax (3 vezes)' })
    $w = $r | Where-Object { $_.Id -eq 'wmi' }
    Igual 'atencao' $w.Estado
    Verdade ($w.Texto -match 'WMI')
    foreach ($v in $Global:Verificacoes | Where-Object { 'disco', 'protecao', 'equipamento' -contains $_.Id }) { Verdade ($w.Detalhe.Contains($v.Nome)) }
    Verdade ($w.Detalhe -match 'programax')
    Verdade ($w.Detalhe -match '(?i)reinicie o pc')
    Igual 5 $r.Count
    Igual 5 @(Add-AchadoWmi -Resultados $r -LerClientes { }).Count
}

Teste 'uma ou duas falhas, ou falha por outro motivo, nao viram achado de WMI' {
    Igual 2 @(Add-AchadoWmi -Resultados @((Falhou disco), (Falhou protecao)) -LerClientes { }).Count
    Igual 3 @(Add-AchadoWmi -Resultados @((Falhou disco erro), (Falhou protecao permissao), (Falhou equipamento erro)) -LerClientes { }).Count
    Igual 3 @(Add-AchadoWmi -Resultados @((Falhou espaco), (Falhou relogio), (Falhou som)) -LerClientes { }).Count
}

Teste 'com a lentidao medida, o achado entra nas causas dela' {
    $l = New-Resultado -Id lentidao -Estado certo -Texto 'Não achamos a causa' -Detalhe 'x' -Dados @{ Causas = @(); Medicao = @{ WmiMudo = $false }; SemCausa = $true }
    $r = @(Add-AchadoWmi -Resultados @($l, (Falhou disco), (Falhou protecao), (Falhou equipamento)) -LerClientes { })
    Igual 4 $r.Count
    Igual 'wmi' $r[0].Dados.Causas[0].Id
    Igual 'atencao' $r[0].Estado
    Verdade (-not $r[0].Dados.SemCausa)
    Verdade ($r[0].Texto -match 'Pode ser: Uma parte do Windows')
    $disco = ($Global:Verificacoes | Where-Object { $_.Id -eq 'disco' }).Nome
    Verdade (($r[0].Dados.Causas[0].Provas -join ' ').Contains($disco))
}

Teste 'quem mais aparece no registro de falhas do WMI: nomes de programa, sem caminho nem usuario' {
    function Evento($pid_) {
        $x = "<Event><UserData><Operation_ClientFailure><User>ALGUEM</User><ClientProcessId>$pid_</ClientProcessId></Operation_ClientFailure></UserData></Event>"
        $e = New-Object psobject
        $e | Add-Member -MemberType ScriptMethod -Name ToXml -Value ([scriptblock]::Create("'$x'")) -PassThru
    }
    function Get-Eventos { Evento 10; Evento 10; Evento 20; Evento 999; Evento $PID }
    function Get-Process { [pscustomobject]@{ Id = 10; ProcessName = 'vigia' }; [pscustomobject]@{ Id = 20; ProcessName = 'outro' } }
    Igual 'vigia (2 vezes),outro (1 vez)' ((Get-ClientesWmi) -join ',')
}
