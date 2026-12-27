# Programa pesando, programa sem assinatura e BitLocker, com dados simulados (nada é medido no PC)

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
function Resumir($c) { (@($c) | ForEach-Object { "$($_.Id):$($_.Confianca)" }) -join ',' }
function PC([string]$Nome, [double]$Cpu, [hashtable]$Mais = @{}) {
    $p = @{ Nome = $Nome; Grupo = $null; Cpu = $Cpu; Sustentado = $Cpu; MemoriaMB = 100; Servicos = @() }
    foreach ($k in $Mais.Keys) { $p[$k] = $Mais[$k] }
    $p
}
function CausasDe([hashtable]$Troca) { , @(Get-CausasLentidao -Medicao (Med $Troca)) }
function BL($Estado = 'desligado', $Conversao = $null, $Pct = $null, $Medido = $true) {
    @{ Estado = $Estado; Conversao = $Conversao; Porcentagem = $Pct; Medido = $Medido; Motivo = $null }
}

Teste 'programa: uso alto e sustentado sem jogo mostra o nome' {
    $c = CausasDe @{ 'Cpu.Media' = 45; Processos = @((PC 'atualizador' 30)) }
    Igual 'programa:possivel' (Resumir $c)
    Verdade ($c[0].Texto -match 'atualizador')
    Verdade ($c[0].Provas[0] -match '30%')
}
Teste 'programa: metade do processador ou mais e provavel' {
    Igual 'programa:provavel' (Resumir (CausasDe @{ 'Cpu.Media' = 60; Processos = @((PC 'atualizador' 55)) }))
}
Teste 'programa: svchost diz quais servicos' {
    $c = CausasDe @{ 'Cpu.Media' = 40; Processos = @((PC 'svchost' 26 @{ Servicos = @('SysMain', 'wuteste') })) }
    Verdade ($c[0].Texto -match 'SysMain, wuteste')
}
Teste 'programa: pico curto, uso baixo, jogo ou medicao sem intervalos nao acusam' {
    Igual '' (Resumir (CausasDe @{ 'Cpu.Media' = 45; Processos = @((PC 'atualizador' 30 @{ Sustentado = 4 })) }))
    Igual '' (Resumir (CausasDe @{ 'Cpu.Media' = 25; Processos = @((PC 'atualizador' 19)) }))
    Igual '' (Resumir (CausasDe @{ 'Cpu.Media' = 45; Processos = @((PC 'atualizador' 30 @{ Sustentado = $null })) }))
    Igual '' (Resumir (CausasDe @{ EmJogo = $true; 'Cpu.Media' = 95; Processos = @((PC 'atualizador' 60)) }))
}
Teste 'programa em uso de proposito nao vira defeito, so diz quem pesa' {
    foreach ($p in (PC 'chrome' 60), (PC 'ffmpeg' 70), (PC 'MSBuild' 55), (PC 'editorqualquer' 60 @{ Janela = $true })) {
        $t = @{ 'Cpu.Media' = 75; Processos = @($p) }
        Igual '' (Resumir (CausasDe $t))
        $r = Avaliar lentidao (Med $t)
        Igual 'certo' $r.Estado
        Verdade ($r.Detalhe -match "Quem mais pesa no processador: $($p.Nome) \($($p.Cpu)%\)")
        Igual $p.Nome $r.Dados.QuemPesa[0].Nome
    }
}
Teste 'programa: antivirus e windows update ficam so na causa deles' {
    Igual 'antivirus:provavel' (Resumir (CausasDe @{ 'Cpu.Media' = 45; Processos = @((PC 'MsMpEng' 40 @{ Grupo = 'antivirus' })) }))
}
Teste 'uso total alto sem culpado visivel diz a parte nao identificada' {
    $c = CausasDe @{ 'Cpu.Media' = 90; Processos = @((PC 'a' 12), (PC 'b' 8)) }
    Igual 'programa:possivel' (Resumir $c)
    Verdade ($c[0].Texto -match 'não dá para ver')
    Verdade (($c[0].Provas -join ' ') -match '90%.*20%.*70% não identificados')
}
Teste 'uso total alto dividido entre muitos programas' {
    $c = CausasDe @{ 'Cpu.Media' = 90; Processos = @(1..6 | ForEach-Object { PC "p$_" 14 }) }
    Verdade ($c[0].Texto -match 'dividido')
    Verdade (($c[0].Provas -join ' ') -match '6% não identificados')
}
Teste 'culpado visivel com muita parte escondida informa as duas coisas' {
    $c = CausasDe @{ 'Cpu.Media' = 100; Processos = @((PC 'atualizador' 25)) }
    Verdade (($c[0].Provas -join ' ') -match '75% não identificados')
}

Teste 'indesejado: sem assinatura em pasta temporaria ou AppData' {
    foreach ($origem in 'temporaria', 'appdata') {
        $c = CausasDe @{ 'Cpu.Media' = 50; Processos = @((PC 'xyz' 40 @{ Origem = $origem; Assinado = $false; Janela = $true })) }
        Igual 'indesejado:possivel' (Resumir $c)
        Verdade ($c[0].Texto -match 'possível programa indesejado')
        Verdade (($c[0].Sugestoes -join ' ') -match '(?i)verificação completa')
        Igual 'abrirseguranca' $c[0].Correcao
        Verdade ("$($c[0].Texto) $($c[0].Provas) $($c[0].Sugestoes)" -notmatch '(?i)(?<!anti)v[íi]rus|\\')
    }
}
Teste 'indesejado: assinado, nao conferido ou fora dessas pastas nao acusa como indesejado' {
    foreach ($m in @{ Origem = 'appdata'; Assinado = $true }, @{ Origem = 'appdata'; Assinado = $null }, @{ Origem = $null; Assinado = $false }) {
        Verdade ((Resumir (CausasDe @{ 'Cpu.Media' = 50; Processos = @((PC 'xyz' 40 $m)) })) -notmatch 'indesejado')
    }
    $jogo = PC 'joguinho' 40 @{ Origem = 'appdata'; Assinado = $false; Janela = $true }
    Igual '' (Resumir (CausasDe @{ EmJogo = $true; 'Cpu.Media' = 50; Processos = @($jogo) }))
}
Teste 'origem do programa: so a categoria, nunca o caminho' {
    Igual 'temporaria' (Get-OrigemDoPrograma 'C:\Users\x\AppData\Local\Temp\a\b.exe')
    Igual 'temporaria' (Get-OrigemDoPrograma 'C:\Windows\Temp\b.exe')
    Igual 'appdata' (Get-OrigemDoPrograma 'C:\Users\x\AppData\Roaming\a\b.exe')
    Igual '' (Get-OrigemDoPrograma 'C:\Program Files\a\b.exe')
    Igual '' (Get-OrigemDoPrograma $null)
}
Teste 'dados do programa: so le os pesados e nao guarda caminho' {
    $lidos = New-Object Collections.ArrayList
    $p = @((PC 'leve' 3 @{ Ids = @(1) }), (PC 'pesado' 40 @{ Ids = @(2, 3) }))
    $r = @(Add-DadosDoPrograma $p -Ler {
        param($id) [void]$lidos.Add($id)
        @{ Caminho = $(if ($id -eq 3) { 'C:\Users\fulano\AppData\Local\x.exe' } else { 'C:\Program Files\y.exe' }); Janela = $false; Assinatura = $(if ($id -eq 3) { 'NotSigned' } else { 'Valid' }) }
    })
    Igual '2,3' ($lidos -join ',')
    Igual 'appdata' $r[1].Origem
    Igual $false $r[1].Assinado
    Verdade (-not (($r | ForEach-Object { $_.Values }) -match 'fulano'))
}
Teste 'dados do programa: assinatura ilegivel fica nao conferida' {
    $r = @(Add-DadosDoPrograma @((PC 'pesado' 40 @{ Ids = @(2) })) -Ler { @{ Caminho = 'C:\Windows\Temp\x.exe'; Janela = $false; Assinatura = 'UnknownError' } })
    Igual '' $r[0].Assinado
}

Teste 'sustentado: usa o que se manteve em dois tercos dos intervalos e separa servicos' {
    function F($t, $a, $b) { @{ Tempo = $t; Processos = @(@{ Id = 1; Nome = 'svchost'; Cpu = $a; MemoriaMB = 1 }, @{ Id = 2; Nome = 'rajada'; Cpu = $b; MemoriaMB = 1 }) } }
    $fotos = @((F 0 0 0), (F 100 30 90), (F 200 60 90), (F 300 90 90))
    $r = @(Get-ProcessosSomados -Fotos $fotos -Processadores 1 -Servicos @{ 1 = @('SysMain') })
    $s = $r | Where-Object { $_.Nome -eq 'svchost' }
    Igual 30 $s.Sustentado
    Igual 'SysMain' ($s.Servicos -join ',')
    Igual 1 ($s.Ids -join ',')
    Igual 0 ($r | Where-Object { $_.Nome -eq 'rajada' }).Sustentado
    Igual '' (@(Get-ProcessosSomados -Fotos $fotos[0..2] -Processadores 1 -Servicos @{}) | Select-Object -First 1).Sustentado
}

Teste 'criptografia: criptografando ou descriptografando, com porcentagem' {
    foreach ($a in 'criptografando', 'descriptografando') {
        $c = CausasDe @{ Bitlocker = (BL ligado $a 37) }
        Igual 'criptografia:provavel' (Resumir $c)
        Verdade ($c[0].Texto -match $a)
        Verdade (($c[0].Provas -join ' ') -match '37%')
        Verdade (($c[0].Sugestoes -join ' ') -match '(?i)chave de recuperação')
    }
    Igual '' (Resumir (CausasDe @{ Bitlocker = (BL ligado) }))
}
Teste 'criptografia sem leitura aparece como nao medida' {
    $r = Avaliar lentidao (Med @{ Bitlocker = (BL $null $null $null $false) })
    Verdade ($r.Detalhe -match 'Não medido: criptografia do disco')
}

Teste 'bitlocker: volumes lidos com admin' {
    function V($l, $c, $p = 100) { @{ Letra = $l; Conversao = $c; Porcentagem = $p } }
    $e = ConvertTo-EstadoBitLocker -Volumes @((V 'C:' 1), (V 'D:' 0)) -Unidade 'C:'
    Igual 'ligado||True' "$($e.Estado)|$($e.Conversao)|$($e.Medido)"
    Igual 'desligado' (ConvertTo-EstadoBitLocker -Volumes @((V 'C:' 0 0)) -Unidade 'C:').Estado
    $e = ConvertTo-EstadoBitLocker -Volumes @((V 'C:' 2 41)) -Unidade 'C:'
    Igual 'ligado|criptografando|41' "$($e.Estado)|$($e.Conversao)|$($e.Porcentagem)"
    Igual 'descriptografando' (ConvertTo-EstadoBitLocker -Volumes @((V 'C:' 3 80)) -Unidade 'C:').Conversao
    Igual '' (ConvertTo-EstadoBitLocker -Volumes @((V 'C:' 4 80)) -Unidade 'C:').Conversao
}
Teste 'bitlocker: sem admin vale a informacao do Explorador, sem porcentagem' {
    $e = ConvertTo-EstadoBitLocker -Volumes $null -Protecao 2 -Unidade 'C:' -Motivo permissao
    Igual 'desligado|True' "$($e.Estado)|$($e.Medido)"
    $e = ConvertTo-EstadoBitLocker -Volumes $null -Protecao 3 -Unidade 'C:' -Motivo permissao
    Igual 'ligado|False|' "$($e.Estado)|$($e.Medido)|$($e.Conversao)"
    $e = ConvertTo-EstadoBitLocker -Volumes $null -Protecao $null -Unidade 'C:' -Motivo tempo
    Igual '|False|tempo' "$($e.Estado)|$($e.Medido)|$($e.Motivo)"
}
Teste 'bitlocker: leitura presa vira nao medido' {
    $e = Get-EstadoBitLocker -LerVolumes { @{ Respondeu = $false } } -LerProtecao { @{ Respondeu = $false } }
    Igual '|False|tempo' "$($e.Estado)|$($e.Medido)|$($e.Motivo)"
}
Teste 'verificacao bitlocker: ligado avisa da chave, desligado e nao medido' {
    $r = Avaliar bitlocker (BL ligado)
    Igual 'certo' $r.Estado
    Verdade ($r.Texto -match '(?i)ligado')
    Verdade ($r.Detalhe -match '(?i)chave de recuperação.*BIOS.*Modo de Segurança.*fora do Windows')
    $r = Avaliar bitlocker (BL desligado)
    Verdade ($r.Estado -eq 'certo' -and $r.Texto -match 'desligado' -and -not $r.Detalhe)
    $e = BL $null $null $null $false; $e.Motivo = 'permissao'
    $r = Avaliar bitlocker $e
    Igual 'naoverificado|permissao' "$($r.Estado)|$($r.Motivo)"
}
Teste 'nenhum codigo do motor pede a chave de recuperacao' {
    $texto = (Get-ChildItem (Join-Path $PSScriptRoot '..\src\diagnostico\*.ps1') | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join ''
    Verdade ($texto -notmatch 'GetKeyProtector|Get-BitLockerVolume|RecoveryPassword|NumericalPassword|manage-bde')
}
Teste 'sugestao de mexer na BIOS leva o aviso quando o BitLocker esta ligado' {
    $t = @{ Build = 26100; TemTpm = $false; KbMaisNovo = 5132061; Processos = @((PC 'svchost' 18)); Bitlocker = (BL ligado) }
    Verdade ((((CausasDe $t) | Where-Object { $_.Id -eq 'conhecido' }).Sugestoes -join ' ') -match '(?i)chave de recuperação')
    $t.Bitlocker = BL desligado
    Verdade ((((CausasDe $t) | Where-Object { $_.Id -eq 'conhecido' }).Sugestoes -join ' ') -notmatch '(?i)recuperação')
}
Teste 'reparo completo traz o aviso so com o BitLocker ligado' {
    foreach ($estado in 'ligado', 'desligado') {
        $e = @{ saude = { New-Resultado -Id disco -Estado certo -Texto 'bom' }; ponto = { @{ Ok = $true } }
                chkdsk = { @{ Ok = $false } }; dism = { @{ Ok = $true; Situacao = 'intacto' } }; sfc = { @{ Ok = $true; Situacao = 'intacto' } }
 }
        $e.bitlocker = if ($estado -eq 'ligado') { { @{ Estado = 'ligado' } } } else { { @{ Estado = 'desligado' } } }
        $r = Invoke-ReparoCompleto -Etapas $e
        Igual ($estado -eq 'ligado') ($r.Proximo -match '(?i)chave de recuperação')
        Igual 5 @($r.Etapas).Count
    }
}
