# [parte] Windows. Dados = @{ Privacidade = @{Principais;Extras}; DiaADia = @{Principais;Extras}; Acoes = @{Alternar;Executar} }

function New-TelaWindows([hashtable]$Dados) {
    New-Cabecalho 'Windows'
    $primeiro = $true
    foreach ($s in @('Privacidade', $Dados.Privacidade), @('Dia a dia', $Dados.DiaADia)) {
        $titulo = New-Secao $s[0]
        if ($primeiro) { $titulo.Margin = '0,0,0,8'; $primeiro = $false }
        $titulo
        New-Grupo -Principais @(foreach ($t in $s[1].Principais) { New-LinhaTarefa $t $Dados }) -Extras @(foreach ($t in $s[1].Extras) { New-LinhaTarefa $t $Dados })
    }
}
