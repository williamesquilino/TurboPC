# Relatório em HTML e código de saída do -Verificar. Só dados simulados.

function Res([string]$Id, [string]$Estado, [string]$Texto = 'x', [string]$Detalhe, [string]$Motivo) {
    New-Resultado -Id $Id -Estado $Estado -Texto $Texto -Detalhe $Detalhe -Motivo $Motivo
}
function Ler([string]$Html) { [Net.WebUtility]::HtmlDecode($Html) }

Teste 'codigo de saida: 0 certo, 1 problema, 2 nao verificado, problema vence' {
    Igual 0 (Get-CodigoSaida @((Res a certo), (Res b naoaplica)))
    Igual 1 (Get-CodigoSaida @((Res a certo), (Res b atencao)))
    Igual 1 (Get-CodigoSaida @((Res a urgente)))
    Igual 2 (Get-CodigoSaida @((Res a certo), (Res b naoverificado)))
    Igual 1 (Get-CodigoSaida @((Res a naoverificado), (Res b atencao)))
    Igual 2 (Get-CodigoSaida @())
}
Teste 'tudo que vem de fora e codificado' {
    $mau = '<script>alert(1)</script>'
    $h = New-RelatorioHtml -Resultados @((Res a atencao $mau $mau), (Res $mau certo)) -Pc @{ $mau = $mau } `
        -Correcoes @(@{ Id = $mau; Resultado = 'naoresolveu'; Texto = $mau; Proximo = $mau }) `
        -Reparo @{ Resultado = 'naoconsertou'; Proximo = $mau; Etapas = @(@{ Id = 'sfc'; Estado = 'falhou'; Texto = $mau; Minutos = 1 }) }
    Verdade ($h -notmatch '<script')
    Verdade ($h -match '&lt;script&gt;')
}
Teste 'acentos: declara utf-8 e o texto volta igual' {
    $h = New-RelatorioHtml -Resultados @((Res a atencao 'Atualização não concluída — reinício'))
    Verdade ($h -match '<meta charset="utf-8">')
    Verdade ((Ler $h) -match 'Atualização não concluída — reinício')
    Verdade ((Ler $h) -match 'Relatório')
}
Teste 'nao verificado aparece com o motivo e impede o tudo certo' {
    $h = Ler (New-RelatorioHtml -Resultados @((Res a certo), (Res b naoverificado 'Sem permissão para verificar' '' permissao)))
    Verdade ($h -match 'Não verificado')
    Verdade ($h -match 'sem permissão')
    Verdade ($h -notmatch 'Tudo certo')
    Verdade ((Ler (New-RelatorioHtml -Resultados @((Res a certo)))) -match 'Tudo certo')
}
Teste 'sem recurso externo' {
    $h = New-RelatorioHtml -Resultados @((Res a certo))
    Verdade ($h -notmatch '(?i)(src|href)\s*=|@import|url\(|<link|https?:')
}
Teste 'caminhos pessoais, conta e nome do PC saem do texto' {
    $caminho = 'falha em C:\Users\Maria da Silva\Documents\segredo.txt e \\servidor\pasta\x'
    $conta = "$env:USERDOMAIN\$env:USERNAME no $env:COMPUTERNAME"
    $h = Ler (New-RelatorioHtml -Resultados @((Res a naoverificado 'x' "$caminho`n$conta" erro)))
    Verdade ($h -notmatch 'Maria|servidor')
    Verdade ($h -notmatch [regex]::Escape($env:COMPUTERNAME))
    Verdade ($h -notmatch [regex]::Escape("$env:USERDOMAIN\$env:USERNAME"))
    Verdade ($h -match 'segredo.txt')
}
Teste 'antes e depois, correcoes e reparo completo aparecem' {
    $h = Ler (New-RelatorioHtml -Resultados @((Res espaco certo 'agora')) -Antes @((Res espaco urgente 'antes estava cheio')) `
        -Correcoes @(@{ Id = 'limpardns'; Resultado = 'naoresolveu'; Texto = 'Não resolveu: DNS'; Proximo = 'Reinicie o roteador' }) `
        -Reparo @{ Resultado = 'reiniciar'; Proximo = 'Reinicie'; Etapas = @(@{ Id = 'sfc'; Estado = 'consertou'; Texto = 'consertou arquivos'; Minutos = 12.5 }) })
    foreach ($t in 'Antes e depois', 'antes estava cheio', 'limpardns', 'Reinicie o roteador', 'Reparo completo', 'Falta reiniciar', 'consertou arquivos') {
        if ($h -notmatch $t) { throw "faltou '$t'" }
    }
}
Teste 'usa o nome da verificacao' {
    Verdade ((Ler (New-RelatorioHtml -Resultados @((Res espaco certo)))) -match 'Espaço em disco')
}
Teste 'lentidao: causa, o que fazer e numeros no topo, codificados' {
    $m = @{ Segundos = 60; Cpu = @{ Media = 45; Pico = 80; Dpc = 1; Interrupcao = 1 }; Velocidade = @{}; Disco = @{ LeituraMs = 70; GravacaoMs = 50; SustentadoMs = 60; Uso = 5 }
        Memoria = @{ TotalMB = 8000; LivreMB = 3000 }; Eventos = @{ Disco = 0 }; Processos = @(@{ Nome = '<b>x'; Cpu = 5; MemoriaMB = 10 }); Mudancas = @() }
    $r = ($Global:Verificacoes | Where-Object { $_.Id -eq 'lentidao' }).Avaliar.Invoke($m)[-1]
    $bruto = New-RelatorioHtml -Resultados @($r, (Res espaco certo))
    Verdade ($bruto.Contains('&lt;b&gt;x') -and -not $bruto.Contains('<b>x'))
    $h = Ler $bruto
    foreach ($t in 'O disco está demorando a responder', 'O que fazer', 'sustentada 60 ms', 'não medida') { if ($h -notmatch [regex]::Escape($t)) { throw "faltou '$t'" } }
    Verdade ($h.IndexOf('O que fazer') -lt $h.IndexOf('Espaço em disco'))
}
