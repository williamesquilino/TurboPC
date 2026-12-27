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
Teste 'sfc segue o codigo de saida' {
    Igual 'resolvido' (Invoke-Correcao -Id sfc -Executar $feito -Verificar { throw 'nao era para testar' }).Resultado
    Igual 'naoresolveu' (Invoke-Correcao -Id sfc -Executar { @{ Id = 'sfc'; Ok = $false; Mensagem = 'código 1' } } -Verificar { }).Resultado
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

# ---- wureset
$parar = { param($s) }
$sobe = { param($s) $true }

Teste 'wureset: renomeia, troca a copia antiga e religa' {
    Limpo
    $d = Pasta 'wu1' 'nova'; $null = Pasta 'wu1.old' 'antiga'
    $script:ligados = @()
    $r = Reset-WindowsUpdate -Pastas $d -Parar $parar -Iniciar { param($s) $script:ligados += $s; $true }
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
    try { $r = Reset-WindowsUpdate -Pastas $d -Parar $parar -Iniciar { $script:ligados++; $true } }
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
    $r = Reset-WindowsUpdate -Pastas $d -Parar $parar -Iniciar { param($s) $s -ne 'wuauserv' }
    Igual $false $r.Ok
    Verdade ($r.Mensagem -match 'wuauserv')
}
Teste 'wureset: erro ao parar ainda religa os servicos' {
    $script:ligados = 0
    $r = Reset-WindowsUpdate -Pastas (Pasta 'wu4' 'x') -Parar { throw 'não parou' } -Iniciar { $script:ligados++; $true }
    Igual $false $r.Ok
    Igual 4 $script:ligados
}
Teste 'wureset: pasta que nao existe nao apaga a copia antiga' {
    $null = Pasta 'wu5.old' 'antiga'
    $r = Reset-WindowsUpdate -Pastas (Join-Path $area 'wu5') -Parar $parar -Iniciar $sobe
    Verdade $r.Ok
    Igual 'antiga' (Marca (Join-Path $area 'wu5.old'))
}

# ---- sfc, rede, fila de impressão e som
Teste 'sfc: codigo diferente de 0 nao registra sucesso' {
    Limpo
    Write-ResultadoReparo (Get-ResultadoSfc 1)
    Igual 0 (LogOk)
    Verdade (-not (Get-ResultadoSfc -1).Ok)
    Verdade (-not (Get-ResultadoSfc $null).Ok)
    Write-ResultadoReparo (Get-ResultadoSfc 0)
    Igual 1 (LogOk)
}
Teste 'netreset: so e sucesso com os dois netsh em 0' {
    $script:cmds = @()
    Verdade (Reset-Rede -Rodar { param($a) $script:cmds += $a; 0 }).Ok
    Igual 'winsock reset|int ip reset' ($script:cmds -join '|')
    $r = Reset-Rede -Rodar { param($a) [int]($a -eq 'int ip reset') }
    Igual $false $r.Ok
    Verdade ($r.Mensagem -match 'int ip reset')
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
