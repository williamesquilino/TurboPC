# Base do motor: resultado, resumo, eventos e execução. As coletas daqui são falsas (só dormem ou lançam erro).

function R2([string]$Id, [string]$Estado) { New-Resultado -Id $Id -Estado $Estado -Texto x }

# registra uma verificação falsa; a avaliação sempre diz "certo"
function Falsa([string]$Id, [scriptblock]$Coletar, [int]$Limite = 20, [switch]$SobDemanda) {
    Add-Verificacao -Id $Id -Nome $Id -Icone x -Limite $Limite -Coletar $Coletar -SobDemanda:$SobDemanda -Avaliar {
        param($d) New-Resultado -Id $d.Id -Estado certo -Texto x -Dados $d
    }
}
function Cronometrar([scriptblock]$Corpo) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = & $Corpo
    @{ Saida = @($r); Segundos = $sw.Elapsed.TotalSeconds }
}

Teste 'resultado tem as sete propriedades' {
    $r = New-Resultado -Id a -Estado certo -Texto x
    Igual 'Id,Estado,Texto,Detalhe,Dados,Correcao,Motivo' (@($r.PSObject.Properties.Name) -join ',')
}
Teste 'estado desconhecido e recusado' {
    $erro = $false
    try { New-Resultado -Id a -Estado talvez -Texto x } catch { $erro = $_.Exception.Message -match 'talvez' }
    Verdade $erro
}

Teste 'todas certas = tudo certo' { Verdade (Get-Resumo @((R2 a certo))).TudoCerto }
Teste 'nao verificado impede tudo certo' { Igual $false (Get-Resumo @((R2 a certo), (R2 b naoverificado))).TudoCerto }
Teste 'atencao impede tudo certo' { Igual $false (Get-Resumo @((R2 a certo), (R2 b atencao))).TudoCerto }
Teste 'nao se aplica nao impede' { Verdade (Get-Resumo @((R2 a certo), (R2 b naoaplica))).TudoCerto }
Teste 'lista vazia nao e tudo certo' { Igual $false (Get-Resumo @()).TudoCerto }
Teste 'ordem' { Igual 'u,t,n,c,x' ((Get-Resumo @((R2 x naoaplica), (R2 c certo), (R2 n naoverificado), (R2 t atencao), (R2 u urgente))).Ordenados.Id -join ',') }
Teste 'resumo conta por estado' {
    $s = Get-Resumo @((R2 u urgente), (R2 t atencao), (R2 t2 atencao), (R2 n naoverificado), (R2 c certo))
    Igual '1,2,1,1' (($s.Urgentes.Count, $s.Atencoes.Count, $s.NaoVerificados.Count, $s.Certos.Count) -join ',')
}

Teste 'sem nenhum evento devolve lista vazia' {
    $r = @(Get-Eventos -Filtro @{ LogName = 'System'; Id = 65000; StartTime = (Get-Date).AddMinutes(-1) })
    Igual 0 $r.Count
}
Teste 'erro de verdade na leitura de eventos nao vira lista vazia' {
    $erro = $false
    try { Get-Eventos -Filtro @{ LogName = 'RegistroQueNaoExiste' } } catch { $erro = $true }
    Verdade $erro
}

Teste 'coleta chega na avaliacao e a ordem segue o registro' {
    Falsa ok1 { @{ Id = 'ok1'; Valor = 7 } }
    Falsa ok2 { @{ Id = 'ok2'; Valor = 8 } }
    $r = @(Invoke-Verificacoes -Ids ok2, ok1)
    Igual 'ok1,ok2' ($r.Id -join ',')
    Igual '7,8' ($r.Dados.Valor -join ',')
}
Teste 'coleta usa as funcoes do motor na outra thread' {
    Falsa motor { @{ Id = 'motor'; N = @(Get-Eventos -Filtro @{ LogName = 'System'; Id = 65000 }).Count } }
    Igual 'certo' @(Invoke-Verificacoes -Ids motor)[0].Estado
}
Teste 'coleta travada vira nao verificado por tempo' {
    Falsa lenta { [Threading.Thread]::Sleep(30000); @{ Id = 'lenta' } } -Limite 1
    $m = Cronometrar { Invoke-Verificacoes -Ids lenta }
    Verdade ($m.Segundos -lt 5)
    Igual 'naoverificado' $m.Saida[0].Estado
    Igual 'tempo' $m.Saida[0].Motivo
}
Teste 'coleta travada nao segura a fila' {
    Falsa presa { [Threading.Thread]::Sleep(30000); @{ Id = 'presa' } } -Limite 1
    Falsa depois { @{ Id = 'depois' } }
    $r = @(Invoke-Verificacoes -Ids presa, depois -Paralelo 1 -LimiteGeral 15)
    Igual 'certo' $r[1].Estado
}
Teste 'limite geral encerra tudo' {
    Falsa g1 { Start-Sleep 30; @{ Id = 'g1' } }
    Falsa g2 { Start-Sleep 30; @{ Id = 'g2' } }
    $m = Cronometrar { Invoke-Verificacoes -Ids g1, g2 -Paralelo 1 -LimiteGeral 1 }
    Verdade ($m.Segundos -lt 5)
    Igual 'tempo,tempo' ($m.Saida.Motivo -join ',')
}
Teste 'erro na coleta vira nao verificado' {
    Falsa quebra { throw 'quebrou' }
    $r = @(Invoke-Verificacoes -Ids quebra)[0]
    Igual 'naoverificado' $r.Estado
    Igual 'erro' $r.Motivo
    Verdade ($r.Detalhe -match 'quebrou')
}
Teste 'erro nao terminante na coleta tambem vira nao verificado' {
    Falsa nt { Get-Item -LiteralPath 'Z:\nao\existe'; @{ Id = 'nt' } }
    Igual 'erro' @(Invoke-Verificacoes -Ids nt)[0].Motivo
}
Teste 'coleta sem resposta vira nao verificado' {
    Falsa vazia { }
    Igual 'erro' @(Invoke-Verificacoes -Ids vazia)[0].Motivo
}
Teste 'erro na avaliacao vira nao verificado' {
    Add-Verificacao -Id aval -Nome aval -Icone x -Limite 20 -Coletar { @{} } -Avaliar { param($d) throw 'conta errada' }
    Igual 'erro' @(Invoke-Verificacoes -Ids aval)[0].Motivo
}
Teste 'acesso negado vira permissao' {
    Falsa negado { throw (New-Object UnauthorizedAccessException) }
    Falsa negadoreg { [void][Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SAM\SAM'); @{ Id = 'negadoreg' } }
    Igual 'permissao,permissao' (@(Invoke-Verificacoes -Ids negado, negadoreg).Motivo -join ',')
}
Teste 'cancelar mantem o que terminou e marca o resto' {
    Falsa c1 { @{ Id = 'c1' } }
    Falsa c2 { Start-Sleep 30; @{ Id = 'c2' } }
    Falsa c3 { @{ Id = 'c3' } }
    $controle = [hashtable]::Synchronized(@{ Cancelar = $false })
    $m = Cronometrar {
        Invoke-Verificacoes -Ids c1, c2, c3 -Paralelo 1 -Controle $controle -AoMudar { param($id, $fase, $r) if ($fase -eq 'fim') { $controle.Cancelar = $true } }
    }
    Verdade ($m.Segundos -lt 5)
    Igual 'certo,naoverificado,naoverificado' ($m.Saida.Estado -join ',')
    Igual ',cancelado,cancelado' ($m.Saida.Motivo -join ',')
}
Teste 'AoMudar avisa inicio e fim' {
    Falsa aviso { @{ Id = 'aviso' } }
    $fases = New-Object Collections.ArrayList
    Invoke-Verificacoes -Ids aviso -AoMudar { param($id, $fase, $r) [void]$fases.Add("$id-$fase-$($r.Estado)") } | Out-Null
    Igual 'aviso-inicio-,aviso-fim-certo' ($fases -join ',')
}
Teste 'quatro coletas de 1 s rodam juntas' {
    foreach ($n in 1..4) { Falsa "p$n" ([scriptblock]::Create("Start-Sleep 1; @{ Id = 'p$n' }")) }
    $m = Cronometrar { Invoke-Verificacoes -Ids p1, p2, p3, p4 }
    Verdade ($m.Segundos -lt 3)
    Igual 'certo,certo,certo,certo' ($m.Saida.Estado -join ',')
}
Teste 'sem -Ids pula as sob demanda' {
    $antes = $Global:Verificacoes
    try {
        $Global:Verificacoes = New-Object Collections.ArrayList
        Falsa normal { @{ Id = 'normal' } }
        Falsa pedida { @{ Id = 'pedida' } } -SobDemanda
        Igual 'normal' (@(Invoke-Verificacoes).Id -join ',')
        Igual 'pedida' (@(Invoke-Verificacoes -Ids pedida).Id -join ',')
    } finally { $Global:Verificacoes = $antes }
}
