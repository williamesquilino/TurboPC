# Regras de disco, aparelhos, proteção, programas travando, equipamento e sintomas, com dados simulados

function Avaliar([string]$Id, [hashtable]$Dados) {
    $v = $Global:Verificacoes | Where-Object { $_.Id -eq $Id }
    if (-not $v) { throw "verificação '$Id' não registrada" }
    & $v.Avaliar $Dados
}
function Resumir($r) { "$($r.Estado),$($r.Correcao)" }

function Hd([hashtable]$Troca = @{}) {
    $d = @{ Tipo = 'SSD'; Saude = 0; Desgaste = $null; ErrosLeitura = $null; ErrosEscrita = $null; Temperatura = $null }
    foreach ($k in $Troca.Keys) { $d[$k] = $Troca[$k] }
    $d
}
Teste 'disco: saudavel, contadores ausentes nao sao problema' { Igual 'certo,' (Resumir (Avaliar disco @{ Discos = @(Hd) })) }
Teste 'disco: saude ruim pede backup' {
    $r = Avaliar disco @{ Discos = @((Hd), (Hd @{ Saude = 1 })) }
    Igual 'urgente,' (Resumir $r)
    Verdade ($r.Texto -match 'backup')
}
Teste 'disco: erro nao corrigido e urgente' {
    Igual 'urgente' (Avaliar disco @{ Discos = @(Hd @{ ErrosLeitura = 3 }) }).Estado
    Igual 'urgente' (Avaliar disco @{ Discos = @(Hd @{ ErrosEscrita = 1 }) }).Estado
}
Teste 'disco: desgaste a partir de 80' {
    Igual 'certo' (Avaliar disco @{ Discos = @(Hd @{ Desgaste = 79 }) }).Estado
    Igual 'atencao' (Avaliar disco @{ Discos = @(Hd @{ Desgaste = 80 }) }).Estado
}
Teste 'disco: sem lista ou sem saude nao e certo' {
    Igual 'naoverificado' (Avaliar disco @{ Discos = @() }).Estado
    Igual 'naoverificado' (Avaliar disco @{ Discos = @(Hd @{ Saude = $null }) }).Estado
}

Teste 'valor do CIM continua numero mesmo quando o modulo do Windows troca por texto' {
    $d = New-CimInstance -ClientOnly -Namespace root\Microsoft\Windows\Storage -ClassName MSFT_PhysicalDisk -Property @{ HealthStatus = [uint16]0 }
    $d | Add-Member -MemberType ScriptProperty -Name HealthStatus -Value { 'Healthy' } -Force
    Igual 'Healthy' $d.HealthStatus
    Igual 0 (Get-ValorCim $d HealthStatus)
}

function Ap([int]$Codigo, [string]$Classe = 'Display') { @{ Classe = $Classe; Codigo = $Codigo; Nome = 'x' } }
Teste 'aparelhos: nenhum' { Igual 'certo' (Avaliar aparelhos @{ Aparelhos = @() }).Estado }
Teste 'aparelhos: desativado e desconectado nao contam' { Igual 'certo' (Avaliar aparelhos @{ Aparelhos = @((Ap 22), (Ap 45), (Ap 0)) }).Estado }
Teste 'aparelhos: erro, com quantidade e classe' {
    $r = Avaliar aparelhos @{ Aparelhos = @((Ap 43), (Ap 28 'USB'), (Ap 22)) }
    Igual 'atencao' $r.Estado
    Verdade ($r.Texto -match '^2 aparelhos')
    Verdade ($r.Texto -match 'vídeo' -and $r.Texto -match 'USB')
}

function Av([string]$Nome, [bool]$Ativo, [bool]$Atualizado = $true) { @{ Nome = $Nome; Ativo = $Ativo; Atualizado = $Atualizado } }
function Prot([hashtable]$Troca = @{}) {
    $d = @{ Antivirus = @(Av 'Windows Defender' $true); DefenderModo = 'Normal'; TempoReal = $true; IdadeAssinatura = 1; Firewall = @($true, $true, $true) }
    foreach ($k in $Troca.Keys) { $d[$k] = $Troca[$k] }
    $d
}
Teste 'protecao: certa' { Igual 'certo,' (Resumir (Avaliar protecao (Prot))) }
Teste 'protecao: nenhum antivirus ativo' { Igual 'urgente,abrirseguranca' (Resumir (Avaliar protecao (Prot @{ Antivirus = @(Av 'Windows Defender' $false); TempoReal = $false }))) }
Teste 'protecao: tempo real desligado no Defender nao e protecao' { Igual 'urgente' (Avaliar protecao (Prot @{ TempoReal = $false })).Estado }
Teste 'protecao: antivirus de terceiros com Defender passivo' {
    Igual 'certo' (Avaliar protecao (Prot @{ Antivirus = @((Av 'Windows Defender' $false), (Av 'Kaspersky' $true)); DefenderModo = 'Passive Mode'; TempoReal = $false; IdadeAssinatura = 400 })).Estado
}
Teste 'protecao: sem Central de Seguranca vale o Defender' { Igual 'certo' (Avaliar protecao (Prot @{ Antivirus = @() })).Estado }
Teste 'protecao: sem nenhuma informacao nao e certo' { Igual 'naoverificado' (Avaliar protecao (Prot @{ Antivirus = @(); DefenderModo = $null; TempoReal = $null })).Estado }
Teste 'protecao: firewall todo desligado' { Igual 'urgente' (Avaliar protecao (Prot @{ Firewall = @($false, $false, $false) })).Estado }
Teste 'protecao: um perfil de firewall ligado basta' { Igual 'certo' (Avaliar protecao (Prot @{ Firewall = @($false, $true, $false) })).Estado }
Teste 'protecao: firewall desconhecido nao e certo' { Igual 'naoverificado' (Avaliar protecao (Prot @{ Firewall = @() })).Estado }
Teste 'protecao: assinatura velha' { Igual 'atencao' (Avaliar protecao (Prot @{ IdadeAssinatura = 8 })).Estado }
Teste 'protecao: terceiro desatualizado' { Igual 'atencao' (Avaliar protecao (Prot @{ Antivirus = @(Av 'Avast Antivirus' $true $false); DefenderModo = 'Passive Mode' })).Estado }
Teste 'protecao: dois fabricantes ativos' {
    $r = Avaliar protecao (Prot @{ Antivirus = @((Av 'Windows Defender' $true), (Av 'Avast Antivirus' $true)) })
    Igual 'atencao,abrirseguranca' (Resumir $r)
    Verdade ($r.Texto -match 'Dois antivírus')
}
Teste 'protecao: dois produtos do mesmo fabricante nao' {
    Igual 'certo' (Avaliar protecao (Prot @{ Antivirus = @((Av 'Norton Security' $true), (Av 'Norton 360' $true)); DefenderModo = 'Passive Mode' })).Estado
}
Teste 'productState do antivirus' {
    $ligado = Get-EstadoAntivirus 397568; $desligado = Get-EstadoAntivirus 393472; $velho = Get-EstadoAntivirus 397584
    Igual 'True,True' "$($ligado.Ativo),$($ligado.Atualizado)"
    Igual 'False' "$($desligado.Ativo)"
    Igual 'True,False' "$($velho.Ativo),$($velho.Atualizado)"
}

function Cai([string]$Programa, [int]$Vezes) { 1..$Vezes | ForEach-Object { @{ Programa = $Programa; Data = [datetime]'2026-12-20' } } }
Teste 'travando: duas vezes nao' { Igual 'certo' (Avaliar travando @{ Falhas = @(Cai a.exe 2) }).Estado }
Teste 'travando: nenhuma' { Igual 'certo' (Avaliar travando @{ Falhas = @() }).Estado }
Teste 'travando: tres vezes cita o arquivo e a contagem, sem caminho' {
    $r = Avaliar travando @{ Falhas = @(Cai 'C:\Users\fulano\jogo.exe' 4) }
    Igual 'atencao' $r.Estado
    Verdade ($r.Texto -match 'jogo\.exe' -and $r.Texto -match '4')
    Verdade ("$($r.Texto) $($r.Detalhe) $($r.Dados.Programas.Programa)" -notmatch 'fulano')
}

function Pc([hashtable]$Troca = @{}) {
    $pente = @{ GB = 8; Velocidade = 3200; Configurada = 3200; Fabricante = 'A' }
    $d = @{ MemoriaGB = 16; Pentes = @($pente, $pente); DiscoSistema = 'SSD'; BateriaPct = $null; DriverVideoDias = 30; VideoBasico = $false; Hz = 144; HzMax = 144; Inicializacao = 3 }
    foreach ($k in $Troca.Keys) { $d[$k] = $Troca[$k] }
    $d
}
Teste 'equipamento: certo, sem bateria nem placa dedicada' { Igual 'certo' (Avaliar equipamento (Pc @{ DriverVideoDias = $null })).Estado }
Teste 'equipamento: HD mecanico e pouca memoria sao atencao; sem driver de video e urgente' {
    Igual 'atencao' (Avaliar equipamento (Pc @{ DiscoSistema = 'HDD' })).Estado
    Igual 'atencao' (Avaliar equipamento (Pc @{ MemoriaGB = 3 })).Estado
    Igual 'urgente' (Avaliar equipamento (Pc @{ VideoBasico = $true })).Estado
}
Teste 'equipamento: limites de atencao do Painel' {
    foreach ($t in @(@{ MemoriaGB = 6 }, @{ BateriaPct = 59 }, @{ DriverVideoDias = 366 }, @{ Hz = 60 }, @{ Inicializacao = 9 })) {
        Igual 'atencao' (Avaliar equipamento (Pc $t)).Estado
    }
    foreach ($t in @(@{ MemoriaGB = 8 }, @{ BateriaPct = 60 }, @{ DriverVideoDias = 365 }, @{ Inicializacao = 8 }, @{ Hz = $null; HzMax = $null })) {
        Igual 'certo' (Avaliar equipamento (Pc $t)).Estado
    }
}
Teste 'equipamento: junta tudo numa lista' {
    $r = Avaliar equipamento (Pc @{ DiscoSistema = 'HDD'; MemoriaGB = 6; Hz = 60 })
    Igual 3 @($r.Dados.Itens).Count
    Verdade ($r.Texto -match 'mais 2')
}
Teste 'equipamento: pentes diferentes sao so informacao' {
    $r = Avaliar equipamento (Pc @{ Pentes = @(@{ GB = 8; Velocidade = 3200; Configurada = 3200; Fabricante = 'A' }, @{ GB = 8; Velocidade = 3600; Configurada = 3600; Fabricante = 'B' }) })
    Igual 'certo' $r.Estado
    Igual 'info' (@($r.Dados.Itens)[0].Estado)
}
Teste 'equipamento: fabricante que o pente nao informa nao conta como diferente' {
    foreach ($vazio in 'Unknown', '', '0000', 'Undefined') {
        $r = Avaliar equipamento (Pc @{ Pentes = @(@{ GB = 8; Velocidade = 2400; Configurada = 2400; Fabricante = 'A' }, @{ GB = 8; Velocidade = 2400; Configurada = 2400; Fabricante = $vazio }) })
        Igual 0 @($r.Dados.Itens).Count
    }
}
Teste 'equipamento: memoria abaixo da velocidade do pente' {
    Igual 'atencao' (Avaliar equipamento (Pc @{ Pentes = @(@{ GB = 8; Velocidade = 3200; Configurada = 2133; Fabricante = 'A' }) })).Estado
    Igual 'certo' (Avaliar equipamento (Pc @{ Pentes = @(@{ GB = 8; Velocidade = 0; Configurada = $null; Fabricante = 'A' }) })).Estado
}

Teste 'sintomas na ordem, com as verificacoes' {
    $s = @(Get-Sintomas)
    Igual 'seminternet,semsom,naoimprime,naoatualiza,lento,esquentando' ($s.Id -join ',')
    Igual 'internet,relogio|som,aparelhos|impressora,internet|atualizacoes,espaco,internet,reinicio|lentidao,temperatura,disco,espaco,equipamento,reinicio,atualizacoes|temperatura,lentidao' (($s | ForEach-Object { $_.Verificacoes -join ',' }) -join '|')
    foreach ($x in $s) { Verdade ($x.Nome -and $x.Icone) }
}
Teste 'as dez estao registradas, com limite de 15 s' {
    foreach ($id in 'internet', 'som', 'impressora', 'atualizacoes', 'disco', 'aparelhos', 'protecao', 'relogio', 'travando', 'equipamento') {
        $v = $Global:Verificacoes | Where-Object { $_.Id -eq $id }
        Verdade ($v -and -not $v.SobDemanda -and $v.Nome -and $v.Icone -and $v.Limite -eq 15)
    }
}
