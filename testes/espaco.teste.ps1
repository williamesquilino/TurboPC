# Análise de espaço: o motor de verdade lê uma árvore montada na pasta temporária. Apagar é sempre injetado.
$raiz = Join-Path ([IO.Path]::GetFullPath($env:TEMP)) "tpc-espaco-$PID"
if (Test-Path -LiteralPath $raiz) { Remove-Item -LiteralPath $raiz -Recurse -Force }

function New-Arquivo([string]$Caminho, [int]$Tamanho) {
    $f = Join-Path $raiz $Caminho
    [void][IO.Directory]::CreateDirectory((Split-Path $f))
    [IO.File]::WriteAllBytes($f, (New-Object byte[] $Tamanho))
    $f
}

$ana = Join-Path $raiz 'Users\Ana'
$null = New-Arquivo 'Windows\sistema.bin' 3000
$null = New-Arquivo 'Program Files\Editor\editor.dll' 2000
$video = New-Arquivo 'Users\Ana\Videos\ferias.mp4' 60000
$null = New-Arquivo 'Users\Ana\Documents\a.txt' 1000
$null = New-Arquivo 'Users\Ana\Documents\fotos\b.jpg' 4000
$nuvem = New-Arquivo 'Users\Ana\OneDrive\so-online.iso' 90000
[IO.File]::SetAttributes($nuvem, [IO.FileAttributes]::Offline)
$null = New-Arquivo 'Users\Ana\OneDrive\no-pc.zip' 20000
$log = New-Arquivo 'Users\Ana\AppData\Local\Editor\erros.log' 30000
$null = New-Arquivo 'Users\Ana\AppData\Local\npm-cache\pacote.bin' 15000
$null = New-Arquivo 'Users\Ana\VMs\Teste\disco.vdi' 25000
$null = New-Arquivo 'Fora\grande.bin' 70000
# atalho de pasta apontando para fora do que se mede: não pode ser seguido nem contado
$null = New-Item -ItemType Junction -Path (Join-Path $raiz 'Users\Ana\Videos\atalho') -Target (Join-Path $raiz 'Fora')
# pasta sem acesso: nega listar para o próprio usuário
$fechada = Split-Path (New-Arquivo 'Fechada\segredo.bin' 5000)
$quem = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$null = & "$env:windir\System32\icacls.exe" $fechada /deny "${quem}:(RD)"

function Get-Analise([hashtable]$Mais = @{}) {
    $p = @{ Unidade = $raiz; Sistema = $true; Perfis = @($ana); Jogos = @(); Programas = @(); Distros = @(); Restauracao = $null
            Grande = 10000; Log = 10000; Oculto = 10000 }
    foreach ($k in $Mais.Keys) { $p[$k] = $Mais[$k] }
    Get-AnaliseDeEspaco @p
}

try {
    $passos = New-Object Collections.ArrayList
    $r = Get-Analise @{ Progresso = { param($texto) [void]$passos.Add($texto) } }

    Teste 'espaco: pastas somam o que tem dentro, maiores primeiro' {
        $itens = @(Get-ItensDaPasta $r $raiz)
        Igual 'Users' $itens[0].Nome
        $videos = @(Get-ItensDaPasta $r "$ana\Videos")
        Igual 'ferias.mp4' $videos[0].Nome; Igual 60000 $videos[0].Tamanho
        Igual 5000 (@(Get-ItensDaPasta $r $ana | Where-Object Nome -eq 'Documents')[0].Tamanho)
    }
    Teste 'espaco: atalho de pasta nao e seguido nem aparece' {
        Igual 0 @(Get-ItensDaPasta $r "$ana\Videos" | Where-Object Nome -eq 'atalho').Count
        Igual 60000 (@(Get-ItensDaPasta $r $ana | Where-Object Nome -eq 'Videos')[0].Tamanho)
    }
    Teste 'espaco: pasta sem acesso e dita, nunca vira zero' {
        $f = @(Get-ItensDaPasta $r $raiz | Where-Object Nome -eq 'Fechada')[0]
        Verdade $f.SemAcesso
        Igual 'Sem acesso' (Format-TamanhoDoItem $f)
        Verdade (@($r.SemAcesso) -contains $fechada)
        Verdade $r.Parcial
    }
    Teste 'espaco: so na nuvem nao ocupa o disco' {
        $od = @(Get-ItensDaPasta $r "$ana\OneDrive")
        Igual 'no-pc.zip' (($od | ForEach-Object Nome) -join ',')
        Verdade (@($r.Grandes | Where-Object Nome -eq 'so-online.iso').Count -eq 0)
    }
    Teste 'espaco: arquivos grandes so das pastas da pessoa, sem AppData, com data e marca da nuvem' {
        Igual 'ferias.mp4,disco.vdi,no-pc.zip' (($r.Grandes | ForEach-Object Nome) -join ',')
        Verdade $r.Grandes[0].Data
        Verdade (-not $r.Grandes[0].Nuvem); Verdade $r.Grandes[2].Nuvem
    }
    Teste 'espaco: acha maquina virtual, cache de programacao e log gigante' {
        $tipos = @{}; foreach ($e in $r.Escondidos) { $tipos[$e.Tipo] = $e }
        Igual 25000 $tipos.vm.Tamanho
        Igual 15000 $tipos.cache.Tamanho
        Igual $log $tipos.log.Caminho
    }
    Teste 'espaco: resumo por tipo, e o que sobra vira Outros sem ficar negativo' {
        Igual 3000 $r.Resumo['Windows']
        Igual 2000 $r.Resumo['Programas']
        Verdade ($r.Resumo['Seus arquivos'] -ge 90000)
        Verdade ($r.Resumo['Outros'] -ge 0)
        Verdade ($r.Total -gt 0); Verdade ($r.Livre -ge 0)
    }
    Teste 'espaco: informa o progresso' { Verdade ($passos.Count -ge 1) }
    Teste 'espaco: cancelar para e diz que ficou incompleto' {
        $c = Get-Analise @{ Controle = @{ Cancelar = $true } }
        Verdade $c.Cancelado; Verdade $c.Parcial
        foreach ($i in @(Get-ItensDaPasta $c $raiz | Where-Object Pasta)) { Verdade ((Format-TamanhoDoItem $i) -ne '0 MB') }
    }
    Teste 'espaco: limite de tempo estourado diz que ficou incompleto' {
        $c = Get-Analise @{ LimiteSegundos = 0 }
        Verdade $c.Estourou; Verdade $c.Parcial
    }
    Teste 'espaco: programas e jogos da unidade, maiores primeiro' {
        $c = Get-Analise @{ Jogos = @(@{ Nome = 'Jogo X'; Tamanho = 900; Tipo = 'Steam'; AppId = '10'; Caminho = "$raiz\steamapps\common\x" })
                            Programas = @(@{ Nome = 'Editor'; Tamanho = 2000; Tipo = 'Programa'; Caminho = "$raiz\Program Files\Editor" }) }
        Igual 'Editor,Jogo X' (($c.Programas | ForEach-Object { $_.Nome }) -join ',')
    }

    # ---------------------------------------------------------------- o que pode ser apagado
    $regra = @{ Perfis = @($ana); Sistema = $raiz; Programas = @("$raiz\Jogos\Outro") }
    Teste 'espaco: apagar so nas pastas da pessoa' {
        Verdade (Test-PodeApagar $video @regra)
        Verdade (Test-PodeApagar "$ana\Documents\fotos" @regra)
        foreach ($nao in "$raiz\Windows\sistema.bin", "$raiz\Windows", "$raiz\Program Files\Editor", "$ana\AppData\Local\Editor", "$ana\Documents",
                         $ana, $raiz, "$raiz\Fora\grande.bin", "$ana\.ssh\id", "$ana\NTUSER.DAT") {
            if (Test-PodeApagar $nao @regra) { throw "deixou apagar $nao" }
        }
    }
    Teste 'espaco: nao apaga atraves de atalho de pasta nem com .. no caminho' {
        Verdade (-not (Test-PodeApagar "$ana\Videos\atalho\grande.bin" @regra))
        Verdade (-not (Test-PodeApagar "$ana\Videos\..\..\..\Windows\sistema.bin" @regra))
    }
    Teste 'espaco: em outra unidade nao apaga Windows, programa nem biblioteca de jogos' {
        $outra = @{ Perfis = @(); Sistema = 'Q:\'; Raiz = $raiz; Programas = @("$raiz\Jogos\Outro") }
        Verdade (Test-PodeApagar "$raiz\Fora\grande.bin" @outra)
        foreach ($nao in "$raiz\Jogos\Outro\x.bin", "$raiz\Jogos", "$raiz\steamapps\common\x", "$raiz\Program Files\Editor", "$raiz\Windows") {
            if (Test-PodeApagar $nao @outra) { throw "deixou apagar $nao" }
        }
    }
    Teste 'espaco: programa registrado com o nome curto da pasta continua protegido' {
        $longo = "$raiz\Outros Jogos Instalados\Corrida"
        $null = New-Item -ItemType Directory -Path $longo -Force
        [IO.File]::WriteAllText("$longo\dados.bin", 'x')
        $curto = (New-Object -ComObject Scripting.FileSystemObject).GetFolder($longo).ShortPath
        $r2 = @{ Perfis = @(); Sistema = 'Q:\'; Raiz = $raiz; Programas = @($curto) }
        Verdade (-not (Test-PodeApagar "$longo\dados.bin" @r2))
        Verdade (-not (Test-PodeApagar "$raiz\Outros Jogos Instalados" @r2))
    }
    Teste 'espaco: apagar manda para a Lixeira e confere a regra de novo' {
        $feito = New-Object Collections.ArrayList
        $lixeira = { param($c) [void]$feito.Add($c) }
        $x = Remove-ParaLixeira -Caminho $video -Tamanho 60000 -Regra $regra -Capacidade { 1GB } -Apagar $lixeira
        Verdade $x.Ok; Igual $video ($feito -join ',')
        $x = Remove-ParaLixeira -Caminho "$raiz\Windows\sistema.bin" -Tamanho 1 -Regra $regra -Capacidade { 1GB } -Apagar $lixeira
        Verdade (-not $x.Ok); Igual 1 $feito.Count
    }
    Teste 'espaco: grande demais para a Lixeira nao e apagado' {
        $feito = New-Object Collections.ArrayList
        $x = Remove-ParaLixeira -Caminho $video -Tamanho 60000 -Regra $regra -Capacidade { 100 } -Apagar { param($c) [void]$feito.Add($c) }
        Verdade (-not $x.Ok); Igual 0 $feito.Count; Verdade ($x.Texto -match 'Lixeira')
    }
    Teste 'espaco: deixar so na nuvem usa o attrib, sem apagar' {
        $args_ = New-Object Collections.ArrayList
        $x = Set-SoNaNuvem -Caminho "$ana\OneDrive\no-pc.zip" -Perfis @($ana) -Rodar { param($a) [void]$args_.Add($a); 0 }
        Verdade $x.Ok; Verdade ($args_[0] -match '^-P \+U "')
        Verdade (-not (Set-SoNaNuvem -Caminho $video -Perfis @($ana) -Rodar { param($a) 0 }).Ok)
    }
}
finally {
    $null = & "$env:windir\System32\icacls.exe" $fechada /remove:d $quem
    # o atalho sai primeiro, para a limpeza não atravessar
    $atalho = Join-Path $raiz 'Users\Ana\Videos\atalho'
    if (Test-Path -LiteralPath $atalho) { [IO.Directory]::Delete($atalho) }
    Remove-Item -LiteralPath $raiz -Recurse -Force -ErrorAction SilentlyContinue
}
