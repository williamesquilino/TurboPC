# Regras de espaço, reinício, desligamentos e telas azuis, com dados simulados (nada é lido do PC)

function Avaliar([string]$Id, [hashtable]$Dados) {
    $v = $Global:Verificacoes | Where-Object { $_.Id -eq $Id }
    if (-not $v) { throw "verificação '$Id' não registrada" }
    & $v.Avaliar $Dados
}
function Disco([int]$Livre) { @{ Livre = [int64]($Livre * 1GB); Total = [int64]100GB } }
function Queda([long]$Codigo = 0, [bool]$Botao = $false) { @{ Data = [datetime]'2026-12-20 10:00'; Codigo = $Codigo; Botao = $Botao } }
function Tela($Codigo) { @{ Data = [datetime]'2026-12-20 10:00'; Codigo = $Codigo } }

Teste 'as quatro estao registradas e nenhuma e sob demanda' {
    foreach ($id in 'espaco', 'reinicio', 'desligamentos', 'telasazuis') {
        $v = $Global:Verificacoes | Where-Object { $_.Id -eq $id }
        Verdade ($v -and -not $v.SobDemanda -and $v.Nome -and $v.Icone -and $v.Limite -gt 0)
    }
}

Teste 'icones das verificacoes existem na interface' {
    $icones = [IO.File]::ReadAllText((Join-Path $raiz 'src\telas\icones.ps1'))
    $faltam = @($Global:Verificacoes | Where-Object { $_.Icone -ne 'x' -and $icones -notmatch "'$($_.Icone)'" } | ForEach-Object { "$($_.Id):$($_.Icone)" })
    Igual '' ($faltam -join ' ')
}
Teste 'icones das quatro primeiras' {
    $i = foreach ($id in 'espaco', 'reinicio', 'desligamentos', 'telasazuis') { ($Global:Verificacoes | Where-Object { $_.Id -eq $id }).Icone }
    Igual 'hard_drive_20_regular,arrow_sync_20_regular,power_20_regular,error_circle_20_filled' ($i -join ',')
}

Teste 'espaco: 8% e urgente' { $r = Avaliar espaco (Disco 8); Igual 'urgente,limpar' "$($r.Estado),$($r.Correcao)" }
Teste 'espaco: 15% e atencao' { $r = Avaliar espaco (Disco 15); Igual 'atencao,limpar' "$($r.Estado),$($r.Correcao)" }
Teste 'espaco: 40% e certo' { $r = Avaliar espaco (Disco 40); Igual 'certo,' "$($r.Estado),$($r.Correcao)" }
Teste 'espaco: sem tamanho do disco nao e certo' { Igual 'naoverificado' (Avaliar espaco @{ Livre = $null; Total = $null }).Estado }

Teste 'reinicio pendente' { $r = Avaliar reinicio @{ Pendente = $true }; Igual 'atencao,reiniciar' "$($r.Estado),$($r.Correcao)" }
Teste 'sem reinicio pendente' { $r = Avaliar reinicio @{ Pendente = $false }; Igual 'certo,' "$($r.Estado),$($r.Correcao)" }

Teste 'desligamentos: nenhum e certo' { Igual 'certo' (Avaliar desligamentos @{ Quedas = @() }).Estado }
Teste 'desligamentos: um e atencao' { Igual 'atencao' (Avaliar desligamentos @{ Quedas = @(Queda) }).Estado }
Teste 'desligamentos: dois com botao segurado' {
    $r = Avaliar desligamentos @{ Quedas = @((Queda -Botao $true), (Queda -Botao $true)) }
    Igual 'atencao' $r.Estado
    Verdade ($r.Texto -match '2 com o botão')
    Verdade ($r.Texto -notmatch 'tela azul|sem causa')
}
Teste 'desligamentos: tres e urgente e separa os tipos' {
    $r = Avaliar desligamentos @{ Quedas = @((Queda -Botao $true), (Queda -Codigo 0x101), (Queda)) }
    Igual 'urgente' $r.Estado
    Verdade ($r.Texto -match '1 com o botão')
    Verdade ($r.Texto -match '1 com tela azul')
    Verdade ($r.Texto -match '1 sem causa registrada')
}
Teste 'desligamentos: tela azul conta como tela azul mesmo com o botao' {
    $r = Avaliar desligamentos @{ Quedas = @(Queda -Codigo 0x50 -Botao $true) }
    Verdade ($r.Texto -match '1 com tela azul')
    Verdade ($r.Texto -notmatch 'botão')
}
Teste 'desligamentos nunca afirma a causa' {
    $r = Avaliar desligamentos @{ Quedas = @((Queda), (Queda), (Queda)) }
    Verdade ("$($r.Texto) $($r.Detalhe)" -notmatch '(?i)fonte|energia|superaquec|calor|defeito|porque|causad')
}

Teste 'telas azuis: nenhuma e certo' { Igual 'certo' (Avaliar telasazuis @{ Eventos = @() }).Estado }
Teste 'telas azuis: 0x101 e urgente e explicada' {
    $r = Avaliar telasazuis @{ Eventos = @(Tela 0x00000101) }
    Igual 'urgente' $r.Estado
    Verdade ($r.Detalhe -match '0x101\b')
    Verdade ($r.Detalhe -match 'um núcleo do processador parou de responder')
}
Teste 'telas azuis: codigo desconhecido nao inventa explicacao' {
    $r = Avaliar telasazuis @{ Eventos = @(Tela 0xABCD) }
    Verdade ($r.Detalhe -match '0xABCD')
    Verdade ($r.Detalhe -match 'sem explicação')
}
Teste 'telas azuis: registro sem codigo ainda conta' {
    $r = Avaliar telasazuis @{ Eventos = @(Tela $null) }
    Igual 'urgente' $r.Estado
    Verdade ($r.Detalhe -match 'código não registrado')
}
