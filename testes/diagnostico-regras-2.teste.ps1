# Regras de internet, som, impressora, atualizações e relógio, com dados simulados (nada é lido do PC)

function Avaliar([string]$Id, [hashtable]$Dados) {
    $v = $Global:Verificacoes | Where-Object { $_.Id -eq $Id }
    if (-not $v) { throw "verificação '$Id' não registrada" }
    & $v.Avaliar $Dados
}
function Resumir($r) { "$($r.Estado),$($r.Correcao)" }

function Rede([hashtable]$Troca = @{}) {
    $d = @{ Adaptador = $true; Ip = $true; Dns = $true; Saida = $true; Dominio = $false }
    foreach ($k in $Troca.Keys) { $d[$k] = $Troca[$k] }
    $d
}
function Placa([bool]$Ativo, [bool]$Fisico, [bool]$Gateway, $Ips = @()) { @{ Ativo = $Ativo; Fisico = $Fisico; Gateway = $Gateway; Ips = @($Ips) } }

Teste 'internet: tudo certo' { Igual 'certo,' (Resumir (Avaliar internet (Rede))) }
Teste 'internet: sem adaptador, sem correcao' {
    $r = Avaliar internet (Rede @{ Adaptador = $false; Ip = $false; Dns = $false; Saida = $false })
    Igual 'urgente,' (Resumir $r)
    Igual 'Nenhuma rede conectada' $r.Texto
}
Teste 'internet: aponta o endereco primeiro' {
    $r = Avaliar internet (Rede @{ Ip = $false; Dns = $false; Saida = $false })
    Igual 'urgente,netreset' (Resumir $r)
    Verdade ($r.Texto -match 'endereço')
}
Teste 'internet: falha de DNS limpa o DNS' { Igual 'urgente,limpardns' (Resumir (Avaliar internet (Rede @{ Dns = $false; Saida = $false }))) }
Teste 'internet: sem saida' { Igual 'urgente,netreset' (Resumir (Avaliar internet (Rede @{ Saida = $false }))) }
Teste 'internet: em PC de empresa nao e urgente e cita a TI' {
    $r = Avaliar internet (Rede @{ Saida = $false; Dominio = $true })
    Igual 'atencao' $r.Estado
    Verdade ($r.Detalhe -match 'TI')
}

Teste 'saida: com DNS e porta funcionando nem tenta a pagina' {
    $e = Test-SaidaInternet -Dns { $true } -Porta { $true } -Pagina { throw 'nao devia' }
    Igual 'True,True' "$($e.Dns),$($e.Saida)"
}
Teste 'saida: atras de proxy, a pagina pelo proxy do sistema vale' {
    foreach ($caso in @(@($false, $false), @($true, $false))) {
        $dns = [scriptblock]::Create("`$$($caso[0])")
        $e = Test-SaidaInternet -Dns $dns -Porta { $false } -Pagina { $true }
        Igual 'True,True' "$($e.Dns),$($e.Saida)"
    }
}
Teste 'saida: sem a pagina, continua acusando a primeira etapa' {
    $e = Test-SaidaInternet -Dns { $true } -Porta { $false } -Pagina { $false }
    Igual 'True,False' "$($e.Dns),$($e.Saida)"
    $e = Test-SaidaInternet -Dns { $false } -Porta { throw 'sem dns nao testa porta' } -Pagina { $false }
    Igual 'False,False' "$($e.Dns),$($e.Saida)"
}
Teste 'rede: so Wi-Fi conectado, adaptador virtual parado' {
    $e = Get-EstadoRede @((Placa $true $true $true '192.168.0.10'), (Placa $false $false $false))
    Igual 'True,True' "$($e.Adaptador),$($e.Ip)"
}
Teste 'rede: cabo desligado e VPN conectada' {
    $e = Get-EstadoRede @((Placa $false $true $false), (Placa $true $false $true '10.8.0.2'))
    Igual 'True,True' "$($e.Adaptador),$($e.Ip)"
}
Teste 'rede: so adaptador virtual sem rota nao conta como rede' {
    $e = Get-EstadoRede @((Placa $false $true $false), (Placa $true $false $false '192.168.56.1'))
    Igual 'False,False' "$($e.Adaptador),$($e.Ip)"
}
Teste 'rede: endereco 169.254 nao e endereco' {
    $e = Get-EstadoRede @(Placa $true $true $false '169.254.3.4', 'fe80::1')
    Igual 'True,False' "$($e.Adaptador),$($e.Ip)"
}

function Som([bool]$Rodando = $true, [string]$Inicio = 'Automatic', $Saidas = 1) {
    @{ Servicos = @(@{ Nome = 'Audiosrv'; Rodando = $Rodando; Inicio = $Inicio }, @{ Nome = 'AudioEndpointBuilder'; Rodando = $true; Inicio = 'Automatic' }); Saidas = $Saidas }
}
Teste 'som: certo' { Igual 'certo,' (Resumir (Avaliar som (Som))) }
Teste 'som: servico parado' { Igual 'atencao,iniciarsom' (Resumir (Avaliar som (Som -Rodando $false))) }
Teste 'som: servico desativado diz que foi desligado' { Verdade ((Avaliar som (Som -Rodando $false -Inicio Disabled)).Texto -match 'desligado') }
Teste 'som: nenhuma saida, sem correcao' { Igual 'atencao,' (Resumir (Avaliar som (Som -Saidas 0))) }
Teste 'som: saidas desconhecidas nao sao problema' { Igual 'certo' (Avaliar som (Som -Saidas $null)).Estado }
Teste 'som: sem os servicos nao e certo' { Igual 'naoverificado' (Avaliar som @{ Servicos = @(); Saidas = 1 }).Estado }

function Imp($Impressoras, [bool]$Spooler = $true, [int]$Presos = 0) { @{ Impressoras = @($Impressoras); SpoolerRodando = $Spooler; TrabalhosPresos = $Presos } }
$ok = @{ Offline = $false; Erro = $false }
Teste 'impressora: sem impressora nao se aplica, mesmo com spooler parado' { Igual 'naoaplica,' (Resumir (Avaliar impressora (Imp @() -Spooler $false))) }
Teste 'impressora: certa' { Igual 'certo,' (Resumir (Avaliar impressora (Imp $ok))) }
Teste 'impressora: spooler parado' { Igual 'atencao,printqueue' (Resumir (Avaliar impressora (Imp $ok -Spooler $false))) }
Teste 'impressora: trabalho preso' { Igual 'atencao,printqueue' (Resumir (Avaliar impressora (Imp $ok -Presos 2))) }
Teste 'impressora: so offline, sem correcao' { Igual 'atencao,' (Resumir (Avaliar impressora (Imp @{ Offline = $true; Erro = $false }))) }
Teste 'impressora: erro avisado, sem correcao' { Igual 'atencao,' (Resumir (Avaliar impressora (Imp @{ Offline = $false; Erro = $true }))) }
Teste 'impressoras virtuais sao ignoradas' {
    foreach ($v in @(
        @('Microsoft Print to PDF', 'Microsoft Print To PDF', 'PORTPROMPT:'), @('Microsoft XPS Document Writer', 'Microsoft XPS Document Writer v4', 'PORTPROMPT:'),
        @('OneNote for Windows 10', 'Microsoft Software Printer Driver', 'nul:'), @('OneNote (Desktop)', 'Send to Microsoft OneNote 16 Driver', 'nul:'),
        @('Fax', 'Microsoft Shared Fax Driver', 'SHRFAX:'))) {
        Verdade (-not (Test-ImpressoraFisica -Nome $v[0] -Driver $v[1] -Porta $v[2]))
    }
    Verdade (Test-ImpressoraFisica -Nome 'HP LaserJet' -Driver 'HP Universal Printing PCL 6' -Porta 'USB001')
}

function Atu($Falhas = @(), [int]$Build = 26100, [bool]$Dominio = $false) { @{ Falhas = @($Falhas); Build = $Build; Dominio = $Dominio } }
function Falhou([string]$Pacote) { @{ Codigo = '0x80073712'; Pacote = $Pacote } }
Teste 'atualizacoes: certo' { Igual 'certo,' (Resumir (Avaliar atualizacoes (Atu))) }
Teste 'atualizacoes: duas falhas ainda nao' { Igual 'certo' (Avaliar atualizacoes (Atu @((Falhou A), (Falhou A)))).Estado }
Teste 'atualizacoes: tres falhas do mesmo pacote' {
    $r = Avaliar atualizacoes (Atu @((Falhou A), (Falhou A), (Falhou A)))
    Igual 'atencao,wureset' (Resumir $r)
    Verdade ($r.Detalhe -match '0x80073712')
}
Teste 'atualizacoes: tres pacotes diferentes nao' { Igual 'certo' (Avaliar atualizacoes (Atu @((Falhou A), (Falhou B), (Falhou C)))).Estado }
Teste 'atualizacoes: Windows 10 sem suporte cita ESU' {
    $r = Avaliar atualizacoes (Atu -Build 19045)
    Igual 'atencao,' (Resumir $r)
    Verdade ($r.Texto -match 'suporte gratuito do Windows 10 acabou')
    Verdade ($r.Detalhe -match 'ESU')
}
Teste 'atualizacoes: empresa cita a TI e nunca e urgente' {
    $r = Avaliar atualizacoes (Atu @((Falhou A), (Falhou A), (Falhou A)) -Build 19045 -Dominio $true)
    Igual 'atencao' $r.Estado
    Verdade ($r.Detalhe -match 'TI')
}
function Loja([string]$Codigo = '0x80073d02') { @{ Codigo = $Codigo; Pacote = '9PLM9XGG6VKS-OpenAI.Codex' } }
Teste 'atualizacoes: app da Store nao e falha do Windows Update' {
    $r = Avaliar atualizacoes (Atu @((Loja), (Loja), (Loja), (Loja), (Loja)))
    Igual 'certo,' (Resumir $r)
    Verdade ($r.Detalhe -match 'OpenAI\.Codex' -and $r.Detalhe -notmatch '9PLM9XGG6VKS')
    Verdade ($r.Detalhe -match 'feche o aplicativo e atualize pela Store')
}
Teste 'atualizacoes: Store com outro erro nao manda fechar o aplicativo' {
    $r = Avaliar atualizacoes (Atu @((Loja '0x80240017')))
    Igual 'certo' $r.Estado
    Verdade ($r.Detalhe -match 'Store' -and $r.Detalhe -notmatch 'feche o aplicativo')
}
Teste 'atualizacoes: Windows e driver continuam valendo ao lado da Store' {
    $r = Avaliar atualizacoes (Atu @((Loja), (Falhou 'Intel - Display - 31.0'), (Falhou 'Intel - Display - 31.0'), (Falhou 'Intel - Display - 31.0')))
    Igual 'atencao,wureset' (Resumir $r)
    Verdade ($r.Texto -match '^Uma atualização do Windows falhou 3 vezes')
    Verdade ($r.Detalhe -match 'OpenAI\.Codex')
}
Teste 'atualizacoes: sucesso depois apaga as falhas do pacote' {
    $t = [datetime]'2026-12-01'
    $eventos = @(
        @{ Id = 20; Data = $t;             Guid = 'a'; Pacote = 'A'; Codigo = '0x1' }
        @{ Id = 20; Data = $t.AddDays(1);  Guid = 'a'; Pacote = 'A'; Codigo = '0x1' }
        @{ Id = 19; Data = $t.AddDays(2);  Guid = 'a'; Pacote = 'A'; Codigo = $null }
        @{ Id = 20; Data = $t.AddDays(3);  Guid = 'a'; Pacote = 'A'; Codigo = '0x2' }
        @{ Id = 19; Data = $t;             Guid = 'b'; Pacote = 'B'; Codigo = $null }
        @{ Id = 20; Data = $t.AddDays(1);  Guid = 'b'; Pacote = 'B'; Codigo = '0x3' }
    )
    $f = @(Select-FalhasSemSucesso $eventos)
    Igual 'A:0x2,B:0x3' (($f | ForEach-Object { "$($_.Pacote):$($_.Codigo)" } | Sort-Object) -join ',')
}

function Hora($Segundos, [bool]$Dominio = $false) { @{ DiferencaSegundos = $Segundos; Dominio = $Dominio } }
Teste 'relogio: poucos segundos e certo, sem olhar o servico' { Igual 'certo,' (Resumir (Avaliar relogio (Hora 59))) }
Teste 'relogio: 60 a 299 e atencao' { Igual 'atencao,timesync' (Resumir (Avaliar relogio (Hora -60))); Igual 'atencao' (Avaliar relogio (Hora 299)).Estado }
Teste 'relogio: 300 ou mais e urgente' { Igual 'urgente,timesync' (Resumir (Avaliar relogio (Hora -300))) }
Teste 'relogio: sem medir nao e certo' { Igual 'naoverificado,' (Resumir (Avaliar relogio (Hora $null))) }
Teste 'relogio: empresa cita a TI' { Verdade ((Avaliar relogio (Hora 400 $true)).Detalhe -match 'TI') }
Teste 'relogio: diferenca desconta o tempo da resposta' {
    $t0 = [datetime]::SpecifyKind([datetime]'2026-12-27T12:00:00', 'Utc')
    # pedido levou 4 s: o servidor respondeu no meio (12:00:02), e o relógio do PC está 100 s adiantado
    Igual 100 (Get-DiferencaRelogio -Inicio $t0.AddSeconds(100) -Fim $t0.AddSeconds(104) -Data 'Sun, 27 Dec 2026 12:00:02 GMT')
}
