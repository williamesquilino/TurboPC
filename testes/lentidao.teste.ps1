# Lentidão e temperatura com dados simulados (nada é medido no PC)

function Avaliar([string]$Id, [hashtable]$Dados) {
    $v = $Global:Verificacoes | Where-Object { $_.Id -eq $Id }
    if (-not $v) { throw "verificação '$Id' não registrada" }
    & $v.Avaliar $Dados
}
function Ontem { (Get-Date).AddDays(-1) }
function Proc([string]$Nome, $Grupo, [double]$Cpu, [int]$Mb = 100) { @{ Nome = $Nome; Grupo = $Grupo; Cpu = $Cpu; MemoriaMB = $Mb } }
# um PC saudável e parado; cada teste troca só o que interessa ("Cpu.Media" = 45)
function Med([hashtable]$Troca = @{}) {
    $m = @{
        Segundos = 60
        Cpu = @{ Media = 6; Pico = 30; Dpc = 0.5; Interrupcao = 0.5 }
        Velocidade = @{ SobCarga = $null; Limite = $false; Motivo = $null }
        Processos = @((Proc navegador $null 3 900), (Proc svchost $null 1 200), (Proc jogo $null 1 500))
        Disco = @{ LeituraMs = 1; GravacaoMs = 2; SustentadoMs = 2; Fila = 0.1; Uso = 3 }
        Memoria = @{ TotalMB = 16000; LivreMB = 9000; Comprometido = 40; PaginasSeg = 20 }
        Eventos = @{ Disco = 0; LimiteCpu = 0 }
        Mudancas = @(); Antivirus = 1; EmJogo = $false; Build = 19045; TemTpm = $true; KbMaisNovo = 5000000
    }
    foreach ($k in $Troca.Keys) {
        $p = $k -split '\.'
        if ($p.Count -eq 1) { $m[$k] = $Troca[$k] } else { $m[$p[0]][$p[1]] = $Troca[$k] }
    }
    $m
}
function Causas([hashtable]$Troca = @{}) { , @(Get-CausasLentidao -Medicao (Med $Troca)) }
function Resumir($c) { (@($c) | ForEach-Object { "$($_.Id):$($_.Confianca)" }) -join ',' }
function Atualizacao { @(@{ Data = (Ontem); Tipo = 'atualizacao'; Nome = 'KB5000001' }) }
# caso de referência: vários serviços usando um pouco cada, disco pouco usado mas demorando
function Referencia([hashtable]$Troca = @{}) {
    $t = @{ 'Cpu.Media' = 45; 'Disco.Uso' = 5; 'Disco.SustentadoMs' = 60
            Processos = @((Proc svchost $null 9), (Proc MsMpEng antivirus 6), (Proc SearchIndexer pesquisa 6), (Proc svchost telemetria 5), (Proc TiWorker windowsupdate 4)) }
    foreach ($k in $Troca.Keys) { $t[$k] = $Troca[$k] }
    $t
}

Teste 'PC saudavel e parado nao acusa nada' { Igual '' (Resumir (Causas)) }
Teste 'PC saudavel e parado com atualizacao recente nao acusa nada' { Igual '' (Resumir (Causas @{ Mudancas = (Atualizacao) })) }
Teste 'jogando com uso alto nao acusa nada' {
    $t = @{ EmJogo = $true; 'Cpu.Media' = 92; 'Cpu.Pico' = 100; 'Velocidade.SobCarga' = 115; 'Disco.Uso' = 60; 'Disco.SustentadoMs' = 12
            'Memoria.LivreMB' = 2500; 'Memoria.Comprometido' = 80; Processos = @(Proc jogo $null 85 8000); Mudancas = (Atualizacao) }
    Igual '' (Resumir (Causas $t))
}
Teste 'clock baixo com o PC parado e normal' { Igual '' (Resumir (Causas @{ 'Cpu.Media' = 8; 'Velocidade.SobCarga' = 40; 'Velocidade.Limite' = $true })) }
Teste 'contadores nao medidos nao viram causa' {
    $vazio = @{ Cpu = $null; Velocidade = $null; Processos = $null; Disco = $null; Memoria = $null; Eventos = $null; Mudancas = $null; Antivirus = $null }
    Igual '' (Resumir (Causas $vazio))
    Igual '' (Resumir (Causas @{ 'Memoria.LivreMB' = $null; 'Memoria.Comprometido' = 99; 'Velocidade.SobCarga' = $null; 'Cpu.Media' = 80 }))
}

Teste 'caso de referencia: disco provavel em primeiro' {
    $c = Causas (Referencia)
    Igual 'disco' $c[0].Id
    Igual 'provavel' $c[0].Confianca
    Verdade ($c[0].Sugestoes[0] -match '(?i)backup')
    Verdade ($c[0].Provas -match '60 ms')
}
Teste 'caso de referencia com disco rapido e atualizacao ontem: nada provavel' {
    $c = Causas (Referencia @{ 'Disco.SustentadoMs' = 3; Mudancas = (Atualizacao) })
    Igual 0 @($c | Where-Object { $_.Confianca -eq 'provavel' }).Count
    Verdade (@($c | Where-Object { $_.Id -in 'update', 'mudanca' -and $_.Confianca -eq 'possivel' }).Count)
}

Teste 'disco: faixas' {
    Igual '' (Resumir (Causas @{ 'Disco.SustentadoMs' = 24 }))
    Igual 'disco:possivel' (Resumir (Causas @{ 'Disco.SustentadoMs' = 25 }))
    Igual 'disco:possivel' (Resumir (Causas @{ 'Disco.SustentadoMs' = 49 }))
    Igual 'disco:provavel' (Resumir (Causas @{ 'Disco.SustentadoMs' = 50 }))
    Igual 'disco:provavel' (Resumir (Causas @{ 'Disco.SustentadoMs' = 25; 'Eventos.Disco' = 2 }))
    Igual '' (Resumir (Causas @{ 'Disco.SustentadoMs' = 5; 'Eventos.Disco' = 2 }))
}
Teste 'pico curto de disco nao conta' {
    # 60 s em amostras de 2 s, com 4 s muito lentos
    $a = @(3) * 30; $a[10] = 800; $a[11] = 900
    Verdade ((Get-LatenciaSustentada -Amostras $a -Intervalo 2) -lt 25)
}
Teste 'latencia alta por 20 s conta' {
    $a = @(3) * 30; foreach ($i in 10..19) { $a[$i] = 60 }
    Verdade ((Get-LatenciaSustentada -Amostras $a -Intervalo 2) -ge 50)
}
Teste 'latencia sem operacoes suficientes e nao medida' {
    Igual '' (Get-LatenciaSustentada -Amostras (@($null) * 30) -Intervalo 2)
    $a = @($null) * 30; $a[3] = 500
    Igual '' (Get-LatenciaSustentada -Amostras $a -Intervalo 2)
}
Teste 'antivirus: media do grupo ou dois ativos; nunca sugere desligar' {
    Igual '' (Resumir (Causas @{ Processos = @(Proc MsMpEng antivirus 14) }))
    $c = Causas @{ Processos = @((Proc MsMpEng antivirus 10), (Proc NisSrv antivirus 5)) }
    Igual 'antivirus:provavel' (Resumir $c)
    Verdade (($c[0].Sugestoes -join ' ') -notmatch '(?i)deslig|desativ')
    $c = Causas @{ Antivirus = 2 }
    Igual 'antivirus:provavel' (Resumir $c)
    Verdade (($c[0].Sugestoes -join ' ') -notmatch '(?i)deslig|desativ')
}
Teste 'update: provavel com atualizacao em 3 dias, senao possivel' {
    $p = @(Proc TiWorker windowsupdate 10)
    Igual 'update:possivel' (Resumir (Causas @{ Processos = $p }))
    Igual 'update:provavel' (Resumir (Causas @{ Processos = $p; Mudancas = (Atualizacao) }))
    Igual '' (Resumir (Causas @{ Processos = @(Proc TiWorker windowsupdate 9) }))
}
Teste 'limitecpu: so com uso de 50% ou mais' {
    Igual '' (Resumir (Causas @{ 'Cpu.Media' = 49; 'Velocidade.SobCarga' = 60 }))
    Igual 'limitecpu:provavel' (Resumir (Causas @{ 'Cpu.Media' = 50; 'Velocidade.SobCarga' = 79 }))
    Igual '' (Resumir (Causas @{ 'Cpu.Media' = 70; 'Velocidade.SobCarga' = 80 }))
    Igual 'limitecpu:provavel' (Resumir (Causas @{ 'Cpu.Media' = 70; 'Velocidade.Limite' = $true }))
    Igual 'limitecpu:possivel' (Resumir (Causas @{ 'Cpu.Media' = 70; 'Velocidade.SobCarga' = 100; 'Eventos.LimiteCpu' = 3 }))
    Igual '' (Resumir (Causas @{ 'Eventos.LimiteCpu' = 3 }))
}
Teste 'memoria: faixas e os 3 maiores' {
    $p = @((Proc a $null 1 4000), (Proc b $null 1 3000), (Proc c $null 1 2000), (Proc d $null 1 100))
    $c = Causas @{ 'Memoria.LivreMB' = 1000; 'Memoria.Comprometido' = 95; Processos = $p }
    Igual 'memoria:provavel' (Resumir $c)
    Verdade (($c[0].Provas -join ' ') -match 'a \(.*b \(.*c \(' -and ($c[0].Provas -join ' ') -notmatch 'd \(')
    Igual 'memoria:possivel' (Resumir (Causas @{ 'Memoria.LivreMB' = 1000; 'Memoria.Comprometido' = 70; 'Memoria.PaginasSeg' = 1500 }))
    Igual '' (Resumir (Causas @{ 'Memoria.LivreMB' = 1000; 'Memoria.Comprometido' = 70 }))
    Igual '' (Resumir (Causas @{ 'Memoria.LivreMB' = 4000; 'Memoria.Comprometido' = 95 }))
}
Teste 'driver: DPC mais interrupcao de 10% ou mais' {
    Igual 'driver:provavel' (Resumir (Causas @{ 'Cpu.Dpc' = 6; 'Cpu.Interrupcao' = 4 }))
    Igual '' (Resumir (Causas @{ 'Cpu.Dpc' = 6; 'Cpu.Interrupcao' = 3 }))
}
Teste 'mudanca: so sem causa provavel, so ate 3 dias, e no maximo possivel' {
    $c = Causas @{ 'Cpu.Media' = 45; Mudancas = @(@{ Data = (Ontem); Tipo = 'programa'; Nome = 'Editor' }) }
    Igual 'mudanca:possivel' (Resumir $c)
    Verdade ($c[0].Texto -match '^Começou perto de' -and $c[0].Texto -match 'Editor')
    # memória cheia tem causa própria: sozinha não culpa o programa recente
    Igual '' (Resumir (Causas @{ 'Memoria.LivreMB' = 1000; 'Memoria.Comprometido' = 70; Mudancas = @(@{ Data = (Ontem); Tipo = 'programa'; Nome = 'Editor' }) }))
    Igual '' (Resumir (Causas @{ 'Cpu.Media' = 45; Mudancas = @(@{ Data = (Get-Date).AddDays(-4); Tipo = 'programa'; Nome = 'Editor' }) }))
    Igual 'disco:provavel' (Resumir (Causas @{ 'Disco.SustentadoMs' = 70; Mudancas = (Atualizacao) }))
}
Teste 'conhecido: exige versao, sem TPM, svchost alto e o KB' {
    $t = @{ Build = 26100; TemTpm = $false; KbMaisNovo = 5132061; Processos = @((Proc svchost $null 10), (Proc svchost pesquisa 5)) }
    Igual 'conhecido:possivel' (Resumir (Causas $t))
    foreach ($falta in @(@{ Build = 22631 }, @{ TemTpm = $true }, @{ TemTpm = $null }, @{ KbMaisNovo = 5132060 }, @{ Processos = @(Proc svchost $null 14) })) {
        $u = $t.Clone(); foreach ($k in $falta.Keys) { $u[$k] = $falta[$k] }
        Igual '' (Resumir (Causas $u))
    }
}
Teste 'provaveis vem antes das possiveis' {
    Igual 'memoria:provavel,disco:possivel' (Resumir (Causas @{ 'Disco.SustentadoMs' = 30; 'Memoria.LivreMB' = 500; 'Memoria.Comprometido' = 97 }))
}

Teste 'resultado: disco provavel e urgente' { Igual 'urgente' (Avaliar lentidao (Med @{ 'Disco.SustentadoMs' = 60 })).Estado }
Teste 'resultado: outra provavel ou so possivel e atencao' {
    Igual 'atencao' (Avaliar lentidao (Med @{ Antivirus = 2 })).Estado
    $r = Avaliar lentidao (Med @{ 'Disco.SustentadoMs' = 30 })
    Igual 'atencao' $r.Estado
    Verdade ($r.Texto -match '(?i)pode')
}
Teste 'resultado: sem causa diz que nao achou' {
    $r = Avaliar lentidao (Med)
    Igual 'certo' $r.Estado
    Igual 'Não achamos a causa' $r.Texto
    Verdade $r.Dados.SemCausa
}
Teste 'resultado: nada medido nao e certo' { Igual 'naoverificado' (Avaliar lentidao (Med @{ Cpu = $null; Disco = $null })).Estado }
Teste 'resultado: avisa o que nao foi medido' { Verdade ((Avaliar lentidao (Med @{ Disco = $null })).Detalhe -match 'Não medido: disco') }

Teste 'lentidao e sob demanda com 90 s; temperatura entra sempre com 15 s' {
    $l = $Global:Verificacoes | Where-Object { $_.Id -eq 'lentidao' }; $t = $Global:Verificacoes | Where-Object { $_.Id -eq 'temperatura' }
    Igual 'True,90,False,15' "$($l.SobDemanda),$($l.Limite),$($t.SobDemanda),$($t.Limite)"
}
Teste 'limite geral acompanha a verificacao mais demorada' {
    Igual 60 (Get-LimiteGeral @([pscustomobject]@{ Limite = 15 }, [pscustomobject]@{ Limite = 20 }))
    Verdade ((Get-LimiteGeral @([pscustomobject]@{ Limite = 90 })) -gt 90)
}

Teste 'contador parado ou ausente e nao medido' {
    Igual '' (Get-Razao 100 100 5 5)
    Igual '' (Get-Razao $null $null 1 2)
    Igual 2 (Get-Razao 10 30 0 10)
}
Teste 'grupo do processo e dos servicos do svchost' {
    Igual 'antivirus' (Get-GrupoProcesso MsMpEng @())
    Igual 'windowsupdate' (Get-GrupoProcesso svchost @('wuauserv'))
    Igual 'windowsupdate' (Get-GrupoProcesso TiWorker @())
    Igual 'pesquisa' (Get-GrupoProcesso svchost @('WSearch'))
    Igual 'telemetria' (Get-GrupoProcesso svchost @('DiagTrack'))
    Igual '' (Get-GrupoProcesso chrome @())
}
Teste 'cpu por processo: soma por nome e grupo, conta quem nasceu no meio' {
    function Foto($t, $lista) { @{ Tempo = $t; Processos = $lista } }
    function P($id, $nome, $cpu) { @{ Id = $id; Nome = $nome; Cpu = $cpu; MemoriaMB = 10 } }
    # 100 unidades de tempo, 2 processadores: 20 unidades de CPU = 10%
    $fotos = @((Foto 0 @((P 1 'svchost' 100), (P 2 'svchost#1' 50))), (Foto 100 @((P 1 'svchost' 120), (P 2 'svchost#1' 70), (P 3 'novo' 30))))
    $r = @(Get-ProcessosSomados -Fotos $fotos -Processadores 2 -Servicos @{})
    Igual 'svchost:20' (($r | Where-Object { $_.Nome -eq 'svchost' } | ForEach-Object { "$($_.Nome):$($_.Cpu)" }) -join ',')
    Igual 15 ($r | Where-Object { $_.Nome -eq 'novo' }).Cpu
}

function Temp($Placa = $null, $Discos = @()) { @{ Placa = $Placa; Discos = @($Discos); LimiteCpu = @{ Flags = 0; Eventos = 0 } } }
Teste 'temperatura: faixas da placa' {
    Igual 'certo' (Avaliar temperatura (Temp 84)).Estado
    Igual 'atencao' (Avaliar temperatura (Temp 85)).Estado
    Igual 'urgente' (Avaliar temperatura (Temp 92)).Estado
}
Teste 'temperatura: SSD a partir de 70' {
    Igual 'certo' (Avaliar temperatura (Temp $null @{ Tipo = 'SSD'; Temperatura = 69 })).Estado
    Igual 'atencao' (Avaliar temperatura (Temp $null @{ Tipo = 'SSD'; Temperatura = 70 })).Estado
}
Teste 'temperatura: nada lido nao e certo' { Igual 'naoverificado' (Avaliar temperatura (Temp $null @{ Tipo = 'SSD'; Temperatura = $null })).Estado }
Teste 'temperatura: nao afirma nada sobre o processador' {
    $r = Avaliar temperatura (Temp 50)
    Verdade ($r.Dados.PrecisaDriver -and $null -eq $r.Dados.Processador)
    Verdade ("$($r.Texto) $($r.Detalhe)" -notmatch '(?i)processador|cpu')
}

Teste 'troca: conta o que e gravado no disco, pela mediana (rajada nao conta)' {
    Igual 0 (Get-Mediana @(0, 0, 0, 7000, 0, 0))
    Igual 400 (Get-Mediana @(300, 400, 500))
    Igual '' (Get-Mediana @())
    Igual '' (Resumir (Causas @{ 'Memoria.LivreMB' = 1000; 'Memoria.Comprometido' = 84; 'Memoria.PaginasSeg' = 0; EmJogo = $true }))
    Igual 'memoria:possivel' (Resumir (Causas @{ 'Memoria.LivreMB' = 1000; 'Memoria.Comprometido' = 84; 'Memoria.PaginasSeg' = 300 }))
}
Teste 'jogo aberto: processo de pasta de jogo que esta pesando' {
    Verdade (Test-JogoNaLista -Processos @(Proc javaw $null 4 6000) -DeJogos @('javaw'))
    Verdade (-not (Test-JogoNaLista -Processos @(Proc wallpaper $null 1 200) -DeJogos @('wallpaper')))
    Verdade (-not (Test-JogoNaLista -Processos @(Proc chrome $null 9 2000) -DeJogos @('javaw')))
    Verdade ('C:\x\curseforge\minecraft\runtime\javaw.exe' -match $Global:PastasDeJogo)
}
Teste 'mudanca: driver temporario de medidor nao conta e servico nao vira manchete' {
    foreach ($n in 'MpKsl1234', 'cpuz161') { Verdade ($n -match $Global:ServicosPassageiros) }
    Verdade ('Spooler' -notmatch $Global:ServicosPassageiros)
    $c = Causas @{ 'Cpu.Media' = 45; Mudancas = @(@{ Data = (Get-Date); Tipo = 'serviço'; Nome = 'ajudante' }, @{ Data = (Ontem); Tipo = 'programa'; Nome = 'Editor' }) }
    Verdade ($c[0].Texto -match 'Editor')
}

Teste 'temperatura NVIDIA: inteiro, decimal, duas placas e texto de erro' {
    Igual 72 (ConvertFrom-TemperaturaNvidia "72`r`n")
    Igual 71 (ConvertFrom-TemperaturaNvidia "71.30`r`n")
    Igual 80 (ConvertFrom-TemperaturaNvidia "65`n80.2`n")
    Verdade ($null -eq (ConvertFrom-TemperaturaNvidia '[N/A]'))
}
Teste 'medicao informa os segundos pedidos' { Igual 4 (Get-Medicao -Segundos 4 -Intervalo 2).Segundos }
