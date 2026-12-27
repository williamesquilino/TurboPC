# Reparo completo. Todas as etapas são simuladas: nada de ponto de restauração, chkdsk, DISM ou SFC.

$script:Ordem = New-Object Collections.ArrayList
function Etapa([string]$Id, $Devolve) {
    { [void]$script:Ordem.Add($Id); $Devolve }.GetNewClosure()
}
$bom = { @{ Ok = $true } }
# etapas que dão certo; $Troca substitui as que o teste quiser
function Etapas([hashtable]$Troca = @{}) {
    $script:Ordem.Clear()
    $e = @{}
    foreach ($id in 'saude', 'ponto', 'chkdsk', 'dism', 'sfc') {
        $valor = if ($Troca.ContainsKey($id)) { $Troca[$id] }
                 elseif ($id -eq 'saude') { New-Resultado -Id disco -Estado certo -Texto 'Disco sem avisos' }
                 elseif ($id -in 'dism', 'sfc') { @{ Ok = $true; Situacao = 'intacto'; Mensagem = 'íntegros' } }
                 else { @{ Ok = $true } }
        $o = $script:Ordem
        $e[$id] = { [void]$o.Add($id); if ($valor -is [scriptblock]) { & $valor } else { $valor } }.GetNewClosure()
    }
    $e
}
function Estados($r) { ($r.Etapas | ForEach-Object { $_.Estado }) -join ',' }

Teste 'tudo certo: ordem das etapas e nada errado' {
    $r = Invoke-ReparoCompleto -Etapas (Etapas)
    Igual 'saude,ponto,chkdsk,dism,sfc' ($script:Ordem -join ',')
    Igual 'saude,ponto,chkdsk,dism,sfc' ($r.Etapas.Id -join ',')
    Igual 'feito,feito,feito,feito,feito' (Estados $r)
    Igual 'nadaerrado' $r.Resultado
}
Teste 'disco ruim: pede backup e nada mais roda' {
    $r = Invoke-ReparoCompleto -Etapas (Etapas @{ saude = (New-Resultado -Id disco -Estado urgente -Texto 'faça backup') })
    Igual 'saude' ($script:Ordem -join ',')
    Igual 'discoruim' $r.Resultado
    Igual 'falhou,pulado,pulado,pulado,pulado' (Estados $r)
    Verdade ($r.Proximo -match 'backup')
}
Teste 'saude nao verificada, com erro ou vazia: segue com aviso' {
    foreach ($s in (New-Resultado -Id disco -Estado naoverificado -Texto x), { throw 'x' }, { }) {
        $r = Invoke-ReparoCompleto -Etapas (Etapas @{ saude = $s })
        Igual 5 $script:Ordem.Count
        Igual 'pulado' $r.Etapas[0].Estado
        Verdade ($r.Proximo -match 'saúde do disco')
    }
}
Teste 'chkdsk com erro nao impede o DISM' {
    $r = Invoke-ReparoCompleto -Etapas (Etapas @{ chkdsk = @{ Ok = $false; Mensagem = 'código 3' } })
    Igual 'saude,ponto,chkdsk,dism,sfc' ($script:Ordem -join ',')
    Igual 'naoconsertou' $r.Resultado
    Verdade ($r.Proximo -match 'chkdsk C: /f')
}
Teste 'DISM com falha nao impede o SFC, mas nunca e nada errado' {
    foreach ($sfc in 'intacto', 'consertou') {
        $r = Invoke-ReparoCompleto -Etapas (Etapas @{ dism = { throw 'sem internet' }; sfc = @{ Ok = $true; Situacao = $sfc } })
        Igual 'sfc' $script:Ordem[-1]
        Igual 'falhou' $r.Etapas[3].Estado
        Igual 'naoconsertou' $r.Resultado
    }
}
Teste 'ponto de restauracao que falha nao para o reparo' {
    $r = Invoke-ReparoCompleto -Etapas (Etapas @{ ponto = @{ Ok = $false; Mensagem = 'x' } })
    Igual 'falhou' $r.Etapas[1].Estado
    Igual 'nadaerrado' $r.Resultado
}
Teste 'SFC consertou = reiniciar; sem precisar reiniciar = consertado' {
    $r = Invoke-ReparoCompleto -Etapas (Etapas @{ sfc = @{ Ok = $true; Situacao = 'consertou' } })
    Igual 'consertou' $r.Etapas[4].Estado
    Igual 'reiniciar' $r.Resultado
    Igual 'consertado' (Invoke-ReparoCompleto -Etapas (Etapas @{ sfc = @{ Ok = $true; Situacao = 'consertou'; Reiniciar = $false } })).Resultado
}
Teste 'SFC sem confirmacao, sem situacao ou sem consertar nunca e nada errado' {
    foreach ($s in @{ Ok = $false; Situacao = 'semconfirmar' }, @{ Ok = $true; Situacao = 'semconfirmar' }, @{ Ok = $true }, @{ Ok = $false; Situacao = 'naoconsertou' }, { }) {
        $r = Invoke-ReparoCompleto -Etapas (Etapas @{ sfc = $s })
        Igual 'falhou' $r.Etapas[4].Estado
        Igual 'naoconsertou' $r.Resultado
    }
}
Teste 'parar so interrompe entre etapas' {
    $c = [hashtable]::Synchronized(@{ Parar = $false })
    $r = Invoke-ReparoCompleto -Controle $c -Etapas (Etapas @{ chkdsk = { $c.Parar = $true; @{ Ok = $true } } })
    Igual 'saude,ponto,chkdsk' ($script:Ordem -join ',')
    Igual 'feito,feito,feito,pulado,pulado' (Estados $r)
    Igual 'interrompido' $r.Resultado
}
Teste 'parar durante a ultima etapa nao vira interrompido' {
    $c = @{ Parar = $false }
    Igual 'nadaerrado' (Invoke-ReparoCompleto -Controle $c -Etapas (Etapas @{ sfc = { $c.Parar = $true; @{ Ok = $true; Situacao = 'intacto' } } })).Resultado
}
Teste 'AoMudar avisa inicio e fim de cada etapa, e o erro dele nao para o reparo' {
    $script:avisos = @()
    $r = Invoke-ReparoCompleto -Etapas (Etapas) -AoMudar { param($id, $fase, $etapa) $script:avisos += "$id-$fase"; 'lixo'; if ($id -eq 'ponto') { throw 'x' } } 3>$null
    Igual 'saude-inicio,saude-fim' ($script:avisos[0..1] -join ',')
    Igual 10 $script:avisos.Count
    Igual 'nadaerrado' $r.Resultado
}
Teste 'etapas incompletas sao recusadas, para nunca misturar simulacao com reparo real' {
    $erro = $false
    $e = Etapas; $e.Remove('sfc')
    try { Invoke-ReparoCompleto -Etapas $e } catch { $erro = $_.Exception.Message -match 'sfc' }
    Verdade $erro
    Igual 0 $script:Ordem.Count
}

# o DISM de ponta a ponta: o que Get-ResultadoDism decide é o que o reparo completo recebe
function Dism($Codigo, $Detectado, $Reparado) {
    $linhas = if ($null -ne $Detectado) { "Total Detected Corruption: $Detectado", "Total Repaired Corruption: $Reparado" }
    $d = Get-ResultadoDism $Codigo $linhas
    @{ Ok = $d.Ok; Situacao = $d.Situacao; Mensagem = $d.Mensagem }
}
Teste 'DISM consertou, ou 3010, com SFC intacto = reiniciar' {
    foreach ($d in (Dism 0 2 2), (Dism 3010 0 0), (Dism 3010 $null $null)) {
        $r = Invoke-ReparoCompleto -Etapas (Etapas @{ dism = $d })
        Igual 'consertou' $r.Etapas[3].Estado
        Igual 'reiniciar' $r.Resultado
    }
}
Teste 'DISM intacto com SFC intacto = nada errado' {
    Igual 'nadaerrado' (Invoke-ReparoCompleto -Etapas (Etapas @{ dism = (Dism 0 0 0) })).Resultado
}
Teste 'DISM sem confirmacao ou sem situacao nunca e nada errado nem consertado' {
    foreach ($d in (Dism 0 $null $null), @{ Ok = $true }) {
        foreach ($sfc in @{ Ok = $true; Situacao = 'intacto' }, @{ Ok = $true; Situacao = 'consertou'; Reiniciar = $false }) {
            $r = Invoke-ReparoCompleto -Etapas (Etapas @{ dism = $d; sfc = $sfc })
            Igual 'feito' $r.Etapas[3].Estado
            Igual 'naoconsertou' $r.Resultado
            Verdade ($r.Proximo -match 'confirmar')
        }
    }
    Igual 'reiniciar' (Invoke-ReparoCompleto -Etapas (Etapas @{ dism = (Dism 0 $null $null); sfc = @{ Ok = $true; Situacao = 'consertou' } })).Resultado
}
Teste 'DISM que nao consertou tudo = falhou e nao consertou' {
    foreach ($d in (Dism 0 2 1), (Dism 1 0 0)) {
        $r = Invoke-ReparoCompleto -Etapas (Etapas @{ dism = $d })
        Igual 'falhou' $r.Etapas[3].Estado
        Igual 'naoconsertou' $r.Resultado
    }
}
