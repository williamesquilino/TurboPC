# Correções e reparos. Nada aqui toca no Windows: a execução e o novo teste são sempre simulados,
# os serviços são falsos e as pastas ficam numa área temporária.

$Global:TQueue = New-Object Collections.Queue
$undoAntes = $Global:UndoDir
$area = Join-Path ([IO.Path]::GetTempPath()) ('turbopc-teste-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $area | Out-Null
$Global:UndoDir = Join-Path $area 'desfazer'

function LogOk { @($Global:TQueue.ToArray() | Where-Object { $_ -match '^\[[\d:]+\] OK ' }).Count }
function Limpo { $Global:TQueue.Clear() }
function Pasta([string]$Nome, [string]$Conteudo) {
    $p = Join-Path $area $Nome
    New-Item -ItemType Directory -Path $p -Force | Out-Null
    if ($Conteudo) { Set-Content (Join-Path $p 'marca.txt') $Conteudo }
    $p
}
function Marca([string]$Pasta) { "$(Get-Content (Join-Path $Pasta 'marca.txt'))" }
# um arquivo aberto impede renomear a pasta, como acontece com um serviço que não parou
function Travar([string]$Pasta) { [IO.File]::Open((Join-Path $Pasta 'preso.bin'), 'OpenOrCreate', 'ReadWrite', 'None') }

# ---- Invoke-Correcao
$feito = { param($id) [pscustomobject]@{ Id = $id; Ok = $true; Mensagem = 'feito' } }
function Ve([string]$Estado) { { param($id) New-Resultado -Id $id -Estado $Estado -Texto "novo teste $Estado" }.GetNewClosure() }

Teste 'novo teste certo = resolvido' {
    Igual 'resolvido' (Invoke-Correcao -Id limpardns -Executar $feito -Verificar (Ve certo)).Resultado
}
Teste 'novo teste ainda ruim = naoresolveu, com proximo passo' {
    foreach ($e in 'atencao', 'urgente') {
        $r = Invoke-Correcao -Id limpardns -Executar $feito -Verificar (Ve $e)
        Igual 'naoresolveu' $r.Resultado
        Verdade $r.Proximo
    }
}
Teste 'novo teste nao verificado ou nao se aplica = faltatestar, nunca resolvido' {
    foreach ($e in 'naoverificado', 'naoaplica') {
        Igual 'faltatestar' (Invoke-Correcao -Id printqueue -Executar $feito -Verificar (Ve $e)).Resultado
    }
}
Teste 'novo teste que falha ou nao devolve nada = faltatestar' {
    Igual 'faltatestar' (Invoke-Correcao -Id iniciarsom -Executar $feito -Verificar { throw 'x' }).Resultado
    Igual 'faltatestar' (Invoke-Correcao -Id iniciarsom -Executar $feito -Verificar { }).Resultado
}
Teste 'execucao que falha = naoresolveu sem testar' {
    $script:testou = 0
    $ver = { $script:testou++ }
    foreach ($exec in { [pscustomobject]@{ Id = 'dns'; Ok = $false; Mensagem = 'deu errado' } }, { throw 'quebrou' }, { }) {
        Igual 'naoresolveu' (Invoke-Correcao -Id limpardns -Executar $exec -Verificar $ver).Resultado
    }
    Igual 0 $script:testou
}
Teste 'executar recebe a tarefa e verificar recebe a verificacao' {
    $script:visto = @()
    $null = Invoke-Correcao -Id iniciarsom -Executar { param($id) $script:visto += $id; @{ Id = $id; Ok = $true } } `
        -Verificar { param($id) $script:visto += $id }
    Igual 'audiostart,som' ($script:visto -join ',')
}
Teste 'reset de rede pede reinicio e reset do update falta testar, sem testar na hora' {
    $script:testou = 0
    $ver = { $script:testou++ }
    Igual 'reiniciar' (Invoke-Correcao -Id netreset -Executar $feito -Verificar $ver).Resultado
    $wu = Invoke-Correcao -Id wureset -Executar $feito -Verificar $ver
    Igual 'faltatestar' $wu.Resultado
    Igual 'Procurar atualizações' $wu.Proximo
    Igual 0 $script:testou
}
function Sfc([bool]$Ok, [string]$Situacao, [string]$Mensagem = 'x') {
    { param($id) @{ Id = 'sfc'; Ok = $Ok; Situacao = $Situacao; Mensagem = $Mensagem } }.GetNewClosure()
}
$naoTesta = { throw 'nao era para testar' }
Teste 'sfc que consertou pede reinicio' {
    Igual 'reiniciar' (Invoke-Correcao -Id sfc -Executar (Sfc $true consertou) -Verificar $naoTesta).Resultado
}
Teste 'sfc sem nada danificado = falta testar, apontando outra causa' {
    $r = Invoke-Correcao -Id sfc -Executar (Sfc $true intacto) -Verificar $naoTesta
    Igual 'faltatestar' $r.Resultado
    Igual 'Os arquivos do Windows estão íntegros' $r.Texto
    Igual 'Se a tela azul voltar, a causa é outra: veja memória, temperatura e drivers' $r.Proximo
}
Teste 'sfc nunca diz resolvido' {
    foreach ($s in 'consertou', 'intacto', '', 'outra') {
        Verdade ((Invoke-Correcao -Id sfc -Executar (Sfc $true $s) -Verificar (Ve certo)).Resultado -ne 'resolvido')
    }
    Igual 'naoresolveu' (Invoke-Correcao -Id sfc -Executar (Sfc $false naoconsertou) -Verificar { }).Resultado
}
Teste 'reset de rede em parte: reiniciar, mostrando a mensagem' {
    $r = Invoke-Correcao -Id netreset -Verificar $naoTesta -Executar {
        @{ Id = 'netreset'; Ok = $true; Situacao = 'parcial'; Mensagem = 'rede refeita em parte; reinicie e verifique de novo' } }
    Igual 'reiniciar' $r.Resultado
    Igual 'rede refeita em parte; reinicie e verifique de novo' $r.Texto
}
Teste 'correcao de abrir nao executa nada' {
    $script:rodou = 0
    foreach ($id in 'limpar', 'reiniciar', 'abrirseguranca') {
        Igual 'aberto' (Invoke-Correcao -Id $id -Executar { $script:rodou++ } -Verificar { $script:rodou++ }).Resultado
    }
    Igual 0 $script:rodou
}
Teste 'correcao desconhecida e erro' {
    $erro = $false
    try { Invoke-Correcao -Id naoexiste -Executar $feito -Verificar { } } catch { $erro = $_.Exception.Message -match 'naoexiste' }
    Verdade $erro
}

# ---- catálogo
Teste 'toda correcao citada pelas verificacoes existe no catalogo' {
    $citadas = @('limpardns', 'netreset', 'iniciarsom', 'printqueue', 'wureset', 'abrirseguranca', 'timesync', 'sfc', 'limpar', 'reiniciar')
    $arquivos = Get-ChildItem (Join-Path (Split-Path $PSScriptRoot -Parent) 'src\diagnostico') -Filter verificacoes*.ps1
    $citadas += $arquivos | Select-String -Pattern "-Correcao\s+['""]?([a-z]+)" -AllMatches |
        ForEach-Object { $_.Matches } | ForEach-Object { $_.Groups[1].Value }
    $faltam = @($citadas | Sort-Object -Unique | Where-Object { @($Global:Correcoes.Id) -notcontains $_ })
    Igual '' ($faltam -join ',')
}
Teste 'toda tarefa do catalogo existe na biblioteca' {
    foreach ($c in $Global:Correcoes | Where-Object Tipo -eq 'tarefa') {
        if (@($TTasks.Id) -notcontains $c.Tarefa) { throw "tarefa $($c.Tarefa) não existe" }
    }
}
Teste 'quem pede confirmacao' {
    $sem = @($Global:Correcoes | Where-Object { -not $_.Confirmar } | ForEach-Object Id | Sort-Object)
    $esperado = 'abrirseguranca', 'iniciarsom', 'limpar', 'limpardns'
    if (-not $Global:IsDomain) { $esperado += 'timesync' }
    Igual ($esperado -join ',') ($sem -join ',')
    foreach ($c in $Global:Correcoes | Where-Object Confirmar) { Verdade $c.Aviso }
}
Teste 'audiostart e tarefa de reparo fora dos modos' {
    Igual 'Reparo' (@($TTasks | Where-Object Id -eq 'audiostart')[0].Cat)
    foreach ($m in $Global:Modes.Keys) { Verdade (($Global:Modes[$m].Ids + $Global:Modes[$m].Extras) -notcontains 'audiostart') }
}

# ---- Invoke-TTasks devolve o que aconteceu (tarefas falsas)
Teste 'Invoke-TTasks: sem PassThru nao devolve nada' {
    $TTasks = @([pscustomobject]@{ Id = 'a'; Name = 'a'; Cat = 'Teste'; Action = { 'lixo' } })
    Igual 0 @(Invoke-TTasks -Ids a).Count
}
Teste 'Invoke-TTasks: certo, erro lancado e ERRO no log' {
    $TTasks = @(
        [pscustomobject]@{ Id = 'a'; Name = 'a'; Cat = 'Teste'; Action = { Write-TLog '  pronto' 'OK' } }
        [pscustomobject]@{ Id = 'b'; Name = 'b'; Cat = 'Teste'; Action = { throw 'quebrou' } }
        [pscustomobject]@{ Id = 'c'; Name = 'c'; Cat = 'Teste'; Action = { Write-TLog '  não deu' 'ERRO' } }
    )
    $r = @(Invoke-TTasks -Ids a, b, c -PassThru -OnProgress { 'lixo' })
    Igual 'a,b,c' ($r.Id -join ',')
    Igual 'True,False,False' ($r.Ok -join ',')
    Igual 'pronto|quebrou|não deu' ($r.Mensagem -join '|')
}
Teste 'Invoke-TTasks -Historico grava a execucao mesmo sem nada para desfazer' {
    $TTasks = @([pscustomobject]@{ Id = 'a'; Name = 'Tarefa A'; Cat = 'Teste'; Action = { } })
    $Global:UndoDir = Join-Path $area 'historico'
    Invoke-TTasks -Ids a
    Igual 0 @(Get-UndoRuns).Count
    Invoke-TTasks -Ids a -Historico -Label 'Correção: teste'
    Igual 'Correção: teste' (@(Get-UndoRuns).Label -join ',')
}

Teste 'Invoke-TTasks leva a mensagem e a situacao do reparo, so da propria tarefa' {
    $TTasks = @(
        [pscustomobject]@{ Id = 'a'; Name = 'a'; Cat = 'Teste'; Action = { Write-ResultadoReparo (New-ResultadoReparo $true 'em parte' parcial WARN) } }
        [pscustomobject]@{ Id = 'b'; Name = 'b'; Cat = 'Teste'; Action = { Write-TLog 'pronto' 'OK' } }
    )
    $r = @(Invoke-TTasks -Ids a, b -PassThru)
    Igual 'True,True' ($r.Ok -join ',')
    Igual 'em parte|pronto' ($r.Mensagem -join '|')
    Igual 'parcial|' ($r.Situacao -join '|')
}

# ---- wureset
$parar = { param($s) }
$sobe = { param($s) $true }
$rodando = { param($s) @{ Rodando = $true; Desativado = $false } }

Teste 'wureset: renomeia, troca a copia antiga e religa' {
    Limpo
    $d = Pasta 'wu1' 'nova'; $null = Pasta 'wu1.old' 'antiga'
    $script:ligados = @()
    $r = Reset-WindowsUpdate -Estado $rodando -Pastas $d -Parar $parar -Iniciar { param($s) $script:ligados += $s; $true }
    Verdade $r.Ok
    Verdade (-not (Test-Path $d))
    Igual 'nova' (Marca "$d.old")
    Igual 1 @(Get-ChildItem $area -Filter 'wu1*').Count
    Igual 'wuauserv,bits,cryptsvc,msiserver' ($script:ligados -join ',')
}
Teste 'wureset: pasta que nao renomeia = sem sucesso, copia antiga intacta e servicos religados' {
    Limpo
    $d = Pasta 'wu2' 'atual'; $null = Pasta 'wu2.old' 'antiga'
    $script:ligados = 0
    $preso = Travar $d
    try { $r = Reset-WindowsUpdate -Estado $rodando -Pastas $d -Parar $parar -Iniciar { $script:ligados++; $true } }
    finally { $preso.Close() }
    Igual $false $r.Ok
    Igual 'atual' (Marca $d)
    Igual 'antiga' (Marca "$d.old")
    Igual 2 @(Get-ChildItem $area -Filter 'wu2*').Count
    Igual 4 $script:ligados
    Write-ResultadoReparo $r
    Igual 0 (LogOk)
}
Teste 'wureset: servico que nao volta = sem sucesso' {
    $d = Pasta 'wu3' 'x'
    $r = Reset-WindowsUpdate -Estado $rodando -Pastas $d -Parar $parar -Iniciar { param($s) $s -ne 'wuauserv' }
    Igual $false $r.Ok
    Verdade ($r.Mensagem -match 'wuauserv')
}
Teste 'wureset: erro ao parar ainda religa os servicos' {
    $script:ligados = 0
    $r = Reset-WindowsUpdate -Estado $rodando -Pastas (Pasta 'wu4' 'x') -Parar { throw 'não parou' } -Iniciar { $script:ligados++; $true }
    Igual $false $r.Ok
    Igual 4 $script:ligados
}
Teste 'wureset: pasta que nao existe nao apaga a copia antiga' {
    $null = Pasta 'wu5.old' 'antiga'
    $r = Reset-WindowsUpdate -Estado $rodando -Pastas (Join-Path $area 'wu5') -Parar $parar -Iniciar $sobe
    Verdade $r.Ok
    Igual 'antiga' (Marca (Join-Path $area 'wu5.old'))
}

Teste 'wureset: servico que ja estava parado pode ficar parado' {
    $estado = { param($s) @{ Rodando = $s -eq 'cryptsvc'; Desativado = $false } }
    $r = Reset-WindowsUpdate -Estado $estado -Pastas (Pasta 'wu6' 'x') -Parar $parar -Iniciar { param($s) $s -eq 'cryptsvc' }
    Verdade $r.Ok
}
Teste 'wureset: servico desativado = nem comeca' {
    $d = Pasta 'wu7' 'x'
    $script:mexeu = 0
    $estado = { param($s) @{ Rodando = $false; Desativado = $s -eq 'wuauserv' } }
    $r = Reset-WindowsUpdate -Estado $estado -Pastas $d -Parar { $script:mexeu++ } -Iniciar { $script:mexeu++; $true }
    Igual $false $r.Ok
    Verdade ($r.Mensagem -match 'Windows Update está desativado')
    Igual 0 $script:mexeu
    Igual 'x' (Marca $d)
}
Teste 'wureset: sem conseguir ler os servicos = nem comeca' {
    $d = Pasta 'wu8' 'x'
    $r = Reset-WindowsUpdate -Estado { throw 'x' } -Pastas $d -Parar $parar -Iniciar $sobe
    Igual $false $r.Ok
    Igual 'x' (Marca $d)
}
Teste 'wureset: uma pasta trocada e outra nao = refeito so em parte' {
    $a = Pasta 'wu9a' 'x'; $b = Pasta 'wu9b' 'x'
    $preso = Travar $b
    try { $r = Reset-WindowsUpdate -Estado $rodando -Pastas $a, $b -Parar $parar -Iniciar $sobe }
    finally { $preso.Close() }
    Igual $false $r.Ok
    Verdade ($r.Mensagem -match 'só em parte')
    Verdade ($r.Mensagem -notmatch 'não foi resetado')
}

# ---- leitura do CBS.log
$inicio = [datetime]'2026-12-27 10:00:00'
function SR([string]$Texto, [string]$Hora = '10:05:00') { "2026-12-27 $Hora, Info                  CSI    00000a1b [SR] $Texto" }
$verifica = (SR 'Verifying 100 components'), (SR 'Beginning Verify and Repair transaction'), (SR 'Verify complete')
$naoDeu = SR 'Cannot repair member file [l:20{10}]"utc.app.json" of Microsoft-Windows-UTC, Version = 10.0.1 in the store, hash mismatch'
$consertoAntigo = SR 'Repairing corrupted file [ml:520{260},l:46{23}]"\??\C:\Windows\System32"\[l:24{12}]"utc.app.json" from store'

Teste 'sfc: so verificacao = nada danificado' {
    $r = Get-ResultadoSfc 0 ($verifica + (SR 'Repairing 0 components') + (SR 'Repair complete'))
    Verdade $r.Ok
    Igual 'intacto' $r.Situacao
    Igual 'Os arquivos do Windows estão íntegros' $r.Mensagem
}
Teste 'sfc: linhas de reparo = consertou' {
    foreach ($l in $consertoAntigo, (SR 'Repaired file \SystemRoot\WinSxS\x.dll by copying from backup'),
        (SR 'Repairing corrupted file \??\C:\Windows\System32\x.dll from store')) {
        $r = Get-ResultadoSfc 0 ($verifica + $l)
        Verdade $r.Ok
        Igual 'consertou' $r.Situacao
    }
}
Teste 'sfc: Cannot repair = nao consertou' {
    $r = Get-ResultadoSfc 0 ($verifica + $naoDeu)
    Igual $false $r.Ok
    Igual 'naoconsertou' $r.Situacao
}
Teste 'sfc: Cannot repair seguido do conserto do mesmo arquivo vale o conserto' {
    Igual 'consertou' (Get-ResultadoSfc 0 @($naoDeu, $consertoAntigo)).Situacao
    Igual 'naoconsertou' (Get-ResultadoSfc 0 @($consertoAntigo, $naoDeu)).Situacao
    Igual 'naoconsertou' (Get-ResultadoSfc 0 @($naoDeu, (SR 'Repaired file \SystemRoot\outro.dll by copying from backup'))).Situacao
}
Teste 'sfc: sem linhas SR ou sem leitura = nao deu para confirmar' {
    foreach ($l in $null, @()) {
        $r = Get-ResultadoSfc 0 $l
        Igual $false $r.Ok
        Verdade ($r.Mensagem -match 'não deu para confirmar')
    }
}
Teste 'sfc: codigo diferente de 0 falha mesmo com o log limpo' { Igual $false (Get-ResultadoSfc 1 $verifica).Ok }

Teste 'CBS.log: so linhas SR a partir do inicio, com o arquivo aberto por outro' {
    $p = Pasta 'cbs1'
    Set-Content "$p\CBS.log" @((SR 'antiga' '09:59:59'), (SR 'nova' '10:00:00'), '2026-12-27 10:01:00, Info  CBS  sem marca', 'linha solta [SR]')
    $aberto = [IO.File]::Open("$p\CBS.log", 'Open', 'ReadWrite', 'ReadWrite')
    try { $l = @(Get-LinhasSr -Inicio $inicio.AddMilliseconds(700) -Pasta $p) } finally { $aberto.Close() }
    Igual 1 $l.Count
    Verdade ($l[0] -match 'nova')
}
Teste 'CBS.log trocado no meio: le tambem o CbsPersist' {
    $p = Pasta 'cbs2'
    Set-Content "$p\CbsPersist_20261227100500.log" (SR 'primeira' '10:01:00')
    Set-Content "$p\CbsPersist_20261201000000.log" (SR 'de outro dia' '10:02:00')
    (Get-Item "$p\CbsPersist_20261227100500.log").LastWriteTime = $inicio.AddMinutes(5)
    (Get-Item "$p\CbsPersist_20261201000000.log").LastWriteTime = $inicio.AddDays(-20)
    Set-Content "$p\CBS.log" (SR 'segunda' '10:06:00')
    $l = @(Get-LinhasSr -Inicio $inicio -Pasta $p)
    Igual 2 $l.Count
    Verdade ($l[0] -match 'primeira' -and $l[1] -match 'segunda')
}
Teste 'CBS.log: parte compactada ou leitura negada = nao deu para ler' {
    $p = Pasta 'cbs3'
    Set-Content "$p\CBS.log" (SR 'x')
    Set-Content "$p\CbsPersist_20261227100500.cab" 'x'
    (Get-Item "$p\CbsPersist_20261227100500.cab").LastWriteTime = $inicio.AddMinutes(5)
    Igual 0 @(Get-LinhasSr -Inicio $inicio -Pasta $p).Count
    $p = Pasta 'cbs4'
    Set-Content "$p\CBS.log" (SR 'x')
    $preso = [IO.File]::Open("$p\CBS.log", 'Open', 'ReadWrite', 'None')
    try { Igual 0 @(Get-LinhasSr -Inicio $inicio -Pasta $p).Count } finally { $preso.Close() }
    Igual 0 @(Get-LinhasSr -Inicio $inicio -Pasta (Join-Path $area 'semcbs')).Count
}

# ---- DISM
function Resumo([int]$Detectado, [int]$Reparado) {
    'Summary:', 'Operation: Detect and Repair ', "Total Detected Corruption:`t$Detectado", "`tCBS Manifest Corruption:`t$Detectado", "Total Repaired Corruption:`t$Reparado"
}
Teste 'dism: codigo diferente de 0 e de 3010 = falha' {
    foreach ($c in 1, -2146498529, $null) { Verdade (-not (Get-ResultadoDism $c (Resumo 0 0)).Ok) }
}
Teste 'dism: 0 le o resumo do CBS.log' {
    $r = Get-ResultadoDism 0 (Resumo 0 0); Verdade $r.Ok; Igual 'intacto' $r.Situacao
    $r = Get-ResultadoDism 0 (Resumo 2 2); Verdade $r.Ok; Igual 'consertou' $r.Situacao
    $r = Get-ResultadoDism 0 (Resumo 2 1); Igual $false $r.Ok; Igual 'naoconsertou' $r.Situacao
    Igual 'intacto' (Get-ResultadoDism 0 ((Resumo 3 1) + (Resumo 0 0))).Situacao
}
Teste 'dism: 3010 pede reinicio, e nao diz que consertou o que ficou danificado' {
    $r = Get-ResultadoDism 3010 $null
    Verdade $r.Ok; Igual 'consertou' $r.Situacao; Verdade ($r.Mensagem -match 'reinici')
    $r = Get-ResultadoDism 3010 (Resumo 2 1)
    Igual $false $r.Ok; Igual 'naoconsertou' $r.Situacao; Verdade ($r.Mensagem -match 'reinici')
}
Teste 'dism: 0 sem resumo legivel = OK com aviso, sem afirmar nada' {
    foreach ($l in $null, @(), @('Total Detected Corruption: 0'), ((Resumo 0 0) + 'Total Detected Corruption: 1')) {
        Limpo
        $r = Get-ResultadoDism 0 $l
        Verdade $r.Ok
        Igual 'semconfirmar' $r.Situacao
        Write-ResultadoReparo $r
        Igual 0 (LogOk)
        Verdade ($r.Mensagem -match 'não deu para confirmar')
    }
}
Teste 'CBS.log: resumo do DISM so desta execucao, com ou sem data na linha' {
    $p = Pasta 'cbs5'
    Set-Content "$p\CBS.log" @(
        '2026-12-27 09:00:00, Info                  CBS    =================================', 'Total Detected Corruption: 9', 'Total Repaired Corruption: 0',
        '2026-12-27 10:05:00, Info                  CBS    =================================', 'Checking System Update Readiness.', '',
        'Total Detected Corruption: 2', 'Total Repaired Corruption: 2',
        '2026-12-27 10:05:01, Info                  CBS    Total Detected Corruption: 2')
    $l = @(Get-LinhasDism -Inicio $inicio -Pasta $p)
    Igual 3 $l.Count
    Verdade (-not ($l -match ': 9'))
}

# ---- sfc, rede, fila de impressão e som
Teste 'sfc: codigo diferente de 0 nao registra sucesso' {
    Limpo
    Write-ResultadoReparo (Get-ResultadoSfc 1 $verifica)
    Igual 0 (LogOk)
    Verdade (-not (Get-ResultadoSfc -1 $verifica).Ok)
    Verdade (-not (Get-ResultadoSfc $null $verifica).Ok)
    Write-ResultadoReparo (Get-ResultadoSfc 0 $verifica)
    Igual 1 (LogOk)
}
Teste 'netreset: os dois netsh em 0 = sucesso' {
    $script:cmds = @()
    Verdade (Reset-Rede -Rodar { param($a) $script:cmds += $a; 0 }).Ok
    Igual 'winsock reset|int ip reset' ($script:cmds -join '|')
}
Teste 'netreset: int ip com 1 = feito em parte, registrado como aviso' {
    Limpo
    $r = Reset-Rede -Rodar { param($a) [int]($a -eq 'int ip reset') }
    Verdade $r.Ok
    Igual 'parcial' $r.Situacao
    Igual 'rede refeita em parte; reinicie e verifique de novo' $r.Mensagem
    Write-ResultadoReparo $r
    Igual 0 (LogOk)
    Verdade ($Global:TQueue.ToArray() -match '\] WARN ')
}
Teste 'netreset: winsock falhou = sem sucesso' {
    $r = Reset-Rede -Rodar { param($a) [int]($a -eq 'winsock reset') }
    Igual $false $r.Ok
    Verdade ($r.Mensagem -match 'reiniciar')
    $r = Reset-Rede -Rodar { 1 }
    Igual $false $r.Ok
    Verdade ($r.Mensagem -notmatch 'reiniciar')
}
Teste 'fila de impressao: vazia e servico de volta = sucesso' {
    $d = Pasta 'spool1' 'trabalho'
    $r = Clear-FilaImpressao -Pasta $d -Parar $parar -Iniciar $sobe
    Verdade $r.Ok
    Igual 0 @(Get-ChildItem $d).Count
}
Teste 'fila de impressao: trabalho preso ou servico parado = sem sucesso' {
    $d = Pasta 'spool2' 'trabalho'
    $script:ligou = 0
    $preso = Travar $d
    try { $r = Clear-FilaImpressao -Pasta $d -Parar $parar -Iniciar { $script:ligou++; $true } }
    finally { $preso.Close() }
    Igual $false $r.Ok
    Igual 1 $script:ligou
    Igual $false (Clear-FilaImpressao -Pasta (Pasta 'spool3') -Parar $parar -Iniciar { $false }).Ok
    Igual $false (Clear-FilaImpressao -Pasta (Join-Path $area 'nao-existe') -Parar $parar -Iniciar $sobe).Ok
}
Teste 'som: servico que nao inicia = sem sucesso' {
    Verdade (Start-ServicosAudio -Iniciar $sobe).Ok
    $r = Start-ServicosAudio -Iniciar { param($s) $s -ne 'Audiosrv' }
    Igual $false $r.Ok
    Verdade ($r.Mensagem -match 'Audiosrv')
}

Remove-Item $area -Recurse -Force -ErrorAction SilentlyContinue
$Global:UndoDir = $undoAntes
$Global:TQueue = $null
