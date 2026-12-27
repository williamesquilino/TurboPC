# Dados das telas da 2.0: leitura injetada ou em pasta temporária; nenhuma escrita real no PC

$raizDados = Join-Path $env:TEMP "turbopc-dados-$([guid]::NewGuid().ToString('N'))"
[void][IO.Directory]::CreateDirectory($raizDados)
function Arq([string]$Rel, [int]$Bytes) {
    $p = Join-Path $raizDados $Rel
    [void][IO.Directory]::CreateDirectory((Split-Path $p -Parent))
    [IO.File]::WriteAllBytes($p, (New-Object byte[] $Bytes))
    $p
}
function TarefaDe([string]$Id) { $TTasks | Where-Object { $_.Id -eq $Id } }
function Falsa([string]$Id, [scriptblock]$Acao) { [pscustomobject]@{ Id = $Id; Cat = 'Limpeza'; Rec = $true; Warn = ''; Name = $Id; Desc = 'x'; Action = $Acao } }

# ---------------- limpar

Teste 'limpar: mede exatamente os lugares que a tarefa apaga' {
    $perfil = Join-Path $raizDados 'u1'
    [void](Arq 'u1\AppData\Local\Temp\a.bin' 1000)
    [void](Arq 'u1\AppData\Local\Temp\sub\b.bin' 500)
    $l = Get-LugaresDaTarefa -Tarefa (TarefaDe temp) -Perfis @($perfil)
    Verdade $l.Simulavel
    Igual 2 $l.Caminhos.Count
    Verdade ($l.Caminhos -contains "$perfil\AppData\Local\Temp")
    Verdade ($l.Caminhos -contains "$env:windir\Temp")
    $m = Measure-Lugares -Caminhos @("$perfil\AppData\Local\Temp")
    Igual 1500 $m.Bytes
    Verdade (-not $m.Negado)
}

Teste 'limpar: medir nao apaga nada e o que se mede e o que Clear-PathContents liberaria' {
    [void](Arq 'm\Cache\x.bin' 300); [void](Arq 'm\Cache\d\y.bin' 200); $solto = Arq 'm\solto.db' 50
    $lugares = @((Join-Path $raizDados 'm\*'))
    $antes = (Measure-Lugares -Caminhos $lugares).Bytes
    Igual 550 $antes
    Verdade (Test-Path $solto)
    $gravado = $Global:TotalFreed
    Igual $antes (Clear-PathContents $lugares)
    $Global:TotalFreed = $gravado
}

Teste 'limpar: toda tarefa de limpeza simulavel so usa gravacoes anotadas; as outras saem sem tamanho' {
    foreach ($t in $TTasks | Where-Object { $_.Cat -eq 'Limpeza' -and $_.Id -ne 'cleanmgr' }) { Verdade (Test-LimpezaSimulavel $t) }
    Verdade (-not (Test-LimpezaSimulavel (TarefaDe cleanmgr)))
    Verdade (-not (Test-LimpezaSimulavel (TarefaDe componentcleanup)))
    Verdade (-not (Test-LimpezaSimulavel (Falsa z { Remove-Item C:\x })))
    Verdade (-not (Test-LimpezaSimulavel (Falsa z { [IO.File]::Delete('x') })))
    Verdade (-not (Test-LimpezaSimulavel (Falsa z { $Global:TotalFreed = 1 })))
    Verdade (-not (Test-LimpezaSimulavel (Falsa z { 'a' > C:\x.txt })))
}

Teste 'limpar: nao medido nunca vira zero' {
    $tarefas = @((TarefaDe dns), (TarefaDe cleanmgr), (TarefaDe componentcleanup))
    $r = @(Get-ItensLimpeza -Tarefas $tarefas -Perfis @())
    Igual 3 $r.Count
    foreach ($i in $r) { Verdade (-not $i.Medido); Verdade ($null -eq $i.Tamanho); Verdade ($i.Motivo) }
}

Teste 'limpar: sem a lista de usuarios as tarefas por usuario saem nao medidas' {
    $r = Get-ItensLimpeza -Tarefas @(TarefaDe temp) -Perfis @()
    Verdade (-not $r.Medido); Verdade ($null -eq $r.Tamanho)
}

Teste 'limpar: progresso, cancelar e itens marcados' {
    [void](Arq 'p\f.bin' 10)
    $a = Join-Path $raizDados 'p'
    $t = @((Falsa um ([scriptblock]::Create("Clear-PathContents '$a'"))), (Falsa dois ([scriptblock]::Create("Clear-PathContents '$a'"))))
    $script:passos = @()
    $r = @(Get-ItensLimpeza -Tarefas $t -Perfis @() -Progresso { param($p, $n) $script:passos += "$p $n" })
    Igual 10 $r[0].Tamanho
    Verdade $r[0].Marcado
    Igual '0 um,50 dois,100 ' ($script:passos -join ',')
    $controle = @{}
    $r = @(Get-ItensLimpeza -Tarefas $t -Perfis @() -Controle $controle -Progresso { $controle.Cancelar = $true })
    Igual 2 $r.Count
    foreach ($i in $r) { Verdade ($null -eq $i.Tamanho); Igual 'cancelado' $i.Motivo }
}

Teste 'limpar: caminho que nao existe e zero medido' {
    $r = Get-ItensLimpeza -Tarefas @(Falsa nada ([scriptblock]::Create("Clear-PathContents '$raizDados\nao-existe'"))) -Perfis @()
    Verdade $r.Medido
    Igual 0 $r.Tamanho
}

# ---------------- jogos

Teste 'jogos: prefere a placa dedicada, link oficial e taxa maxima na resolucao em uso' {
    $placas = @(
        [pscustomobject]@{ Name = 'Intel(R) UHD Graphics'; DriverVersion = '1'; DriverDate = $null; CurrentRefreshRate = 60; CurrentHorizontalResolution = 1920; CurrentVerticalResolution = 1080 }
        [pscustomobject]@{ Name = 'NVIDIA GeForce RTX 3060'; DriverVersion = '2'; DriverDate = (Get-Date '2026-01-02'); CurrentRefreshRate = $null; CurrentHorizontalResolution = $null; CurrentVerticalResolution = $null }
        [pscustomobject]@{ Name = 'Parsec Virtual Display'; DriverVersion = '3'; DriverDate = $null; CurrentRefreshRate = 240; CurrentHorizontalResolution = 1920; CurrentVerticalResolution = 1080 })
    $modos = @(
        [pscustomobject]@{ HorizontalResolution = 1920; VerticalResolution = 1080; RefreshRate = 144 }
        [pscustomobject]@{ HorizontalResolution = 800; VerticalResolution = 600; RefreshRate = 165 })
    $j = Get-DadosDeJogos -Ler { @{ Placas = $placas; Modos = $modos } }.GetNewClosure()
    Igual 'NVIDIA GeForce RTX 3060' $j.Placa.Nome
    Igual 'https://www.nvidia.com/pt-br/drivers/' $j.Placa.Link
    Igual 60 $j.Monitor.Hz
    Igual 144 $j.Monitor.HzMax
    Igual 'driver,hz,fps' (($j.Equipamento | ForEach-Object { $_.Id }) -join ',')
    Igual 'Usar 144 Hz' $j.Equipamento[1].Botao
}

Teste 'jogos: link por fabricante, e sem resposta do WMI nada e inventado' {
    Verdade ((Get-LinkDoDriver 'AMD Radeon RX 580') -match '^https://www\.amd\.com/')
    Verdade ((Get-LinkDoDriver 'Intel(R) Iris Xe') -match '^https://www\.intel\.com')
    Igual $null (Get-LinkDoDriver 'Microsoft Basic Display Adapter')
    $j = Get-DadosDeJogos -Ler { $null }
    Igual $null $j.Placa; Igual $null $j.Monitor
    Verdade $j.Motivo
    Igual 'fps' (($j.Equipamento | ForEach-Object { $_.Id }) -join ',')
}

Teste 'jogos: consulta CIM presa volta no limite' {
    function Invoke-ComLimite { @{ Respondeu = $false } }
    $j = Get-DadosDeJogos
    Igual $null $j.Placa
    $Global:WmiMudo = $false
}

# ---------------- programas

Teste 'instalados: filtra pecas do Windows, tamanho ausente fica vazio e diz como desinstalar' {
    $e = @(
        [pscustomobject]@{ DisplayName = 'Bom'; EstimatedSize = 2048; UninstallString = 'MsiExec.exe /X{ABC}'; PSChildName = '{ABC}'; WindowsInstaller = 1; PSPath = 'x::HKEY_LOCAL_MACHINE\a' }
        [pscustomobject]@{ DisplayName = 'Sem tamanho'; UninstallString = 'c:\u.exe'; QuietUninstallString = 'c:\u.exe /S'; PSChildName = 'st'; PSPath = 'x::HKEY_USERS\S-1\a' }
        [pscustomobject]@{ DisplayName = 'Peca'; SystemComponent = 1; UninstallString = 'x' }
        [pscustomobject]@{ DisplayName = 'Filho'; ParentKeyName = 'y'; UninstallString = 'x' }
        [pscustomobject]@{ DisplayName = 'Security Update for X'; UninstallString = 'x' }
        [pscustomobject]@{ DisplayName = 'Sem desinstalador' }
        [pscustomobject]@{ DisplayName = 'Bom'; UninstallString = 'x' })
    $r = @(Get-ProgramasInstalados -Entradas $e)
    Igual 'Bom,Sem tamanho' (($r | ForEach-Object { $_.Nome }) -join ',')
    Igual '2 MB' $r[0].Tamanho
    Igual 2097152 $r[0].Bytes
    Igual $null $r[1].Tamanho
    Igual $null $r[1].Bytes
    Verdade $r[0].Desinstalar.Msi
    Igual 'c:\u.exe /S' $r[1].Desinstalar.Silencioso
    Verdade $r[1].Desinstalar.DoUsuario
}

Teste 'catalogo: o mesmo da interface antiga, marcando o que ja esta instalado' {
    Igual 52 $AppCatalog.Count
    Igual 'Google.Chrome' $AppCatalog[0].Winget
    $c = @(Get-CatalogoDeProgramas -Instalados @('Google Chrome', 'Steam'))
    Igual 52 $c.Count
    Igual 'Google Chrome,Steam' ((@($c | Where-Object { $_.Instalado }) | ForEach-Object { $_.Nome }) -join ',')
    Verdade ($c[0].Dica)
    Verdade (-not $c[0].Marcado)
}

Teste 'em uso: soma por nome e protegido do Windows nunca e encerravel' {
    $w = $env:windir
    function P($id, $n, $mb, $caminho, $sessao) { [pscustomobject]@{ Id = $id; ProcessName = $n; WorkingSet64 = $mb * 1MB; Path = $caminho; SessionId = $sessao; Description = $null } }
    $minha = (Get-Process -Id $PID).SessionId
    $l = @(
        (P 10 app 1000 'C:\Apps\app.exe' $minha), (P 11 app 800 'C:\Apps\app.exe' $minha)
        (P 12 explorer 500 "$w\explorer.exe" $minha), (P 13 svchost 400 $null 0), (P 14 MsMpEng 300 $null 0)
        (P 15 lsass 200 "$w\System32\lsass.exe" 0), (P 16 servico 100 'C:\Apps\s.exe' 0), (P 17 doWindows 90 "$w\System32\x.exe" $minha)
        (P 18 semcaminho 80 $null $minha), (P $PID eu 70 'C:\eu.exe' $minha), (P 4 System 60 $null 0))
    $r = @(Get-ProgramasEmUso -Processos $l -Maximo 50)
    Igual 'app' $r[0].Nome
    Igual '1,8 GB' $r[0].Memoria
    Igual 'app' ((@($r | Where-Object { $_.Encerravel }) | ForEach-Object { $_.Processo }) -join ',')
    Verdade (-not (@($r | Where-Object { $_.Processo -eq 'eu' }).Count))
}

Teste 'ao iniciar: ligar e desligar comprovado pela releitura' {
    $estado = @{ ligado = $true }
    $ler = { [pscustomobject]@{ Name = 'Coisa.lnk'; Command = 'c:\c'; Approved = 'HKX:\a'; Scope = 'Todos os usuários'; Enabled = $estado.ligado } }.GetNewClosure()
    $item = @(Get-ProgramasDeInicializacao -Ler $ler)[0]
    Igual 'Coisa' $item.Nome
    Verdade $item.Ligado
    $r = Set-Inicializacao -Item $item -Ligar $false -Ler $ler -Gravar { param($e, $l) $estado.ligado = $l }.GetNewClosure()
    Igual 'mudou' $r.Resultado; Verdade (-not $r.Ligado)
    $r = Set-Inicializacao -Item $item -Ligar $true -Ler $ler -Gravar { throw 'negado' }
    Igual 'naomudou' $r.Resultado; Verdade (-not $r.Ligado)
    $r = Set-Inicializacao -Item $item -Ligar $true -Ler { } -Gravar { }
    Igual 'naocomprovado' $r.Resultado
}

# ---------------- historico

function Exec($data, $rotulo, $tarefas, $itens, $notas, $desfeito) {
    [pscustomobject]@{ Date = $data; Label = $rotulo; Tasks = @($tarefas); Items = @($itens); Notes = @($notas); Undone = $desfeito; File = "c:\h\$data.json" }
}

Teste 'historico: por dia, com desfazer e o motivo quando nao da' {
    $item = [pscustomobject]@{ T = 'svc'; N = 's' }
    $alheio = [pscustomobject]@{ T = 'reg'; P = 'Registry::HKEY_USERS\S-1-5-21-9\Software'; N = 'v' }
    $runs = @(
        (Exec '2026-12-27T13:25:00' 'Otimização' 'Modo de Jogo' $item @() $null)
        (Exec '2026-12-27T09:00:00' 'Correção: Acertar o relógio' 'Relógio' @() 'Este reparo não tem o que desfazer.' $null)
        (Exec '2026-12-26T19:04:00' 'Liberar espaço' 'Arquivos temporários' @() 'Arquivos apagados na limpeza não voltam.' $null)
        (Exec '2026-12-20T08:00:00' 'Modo Jogos' ('a', 'b') $item @() '2026-12-21T10:00:00')
        (Exec '2025-03-01T08:00:00' 'Modo Jogos' ('a', 'b') $alheio @() $null))
    $h = Get-DiasDoHistorico -Execucoes $runs -Agora (Get-Date '2026-12-27T20:00:00') -CarregadoNoRegistro { $false }
    Igual 'Hoje,Ontem,20 dez.,1 mar. 2025' (($h.Dias | ForEach-Object { $_.Nome }) -join ',')
    $hoje = $h.Dias[0].Itens
    Igual 'Modo de Jogo' $hoje[0].Texto; Igual '13:25' $hoje[0].Hora; Verdade $hoje[0].Desfaz; Igual 'c:\h\2026-12-27T13:25:00.json' $hoje[0].Arquivo
    Igual 'Acertar o relógio' $hoje[1].Texto; Verdade $hoje[1].Correcao; Verdade (-not $hoje[1].Desfaz)
    Igual 'Este reparo não tem o que desfazer.' $hoje[1].Motivo
    Verdade ($h.Dias[1].Itens[0].Motivo -match 'não voltam')
    Verdade ($h.Dias[2].Itens[0].Motivo -match 'Já desfeito em 21/12')
    Verdade (-not $h.Dias[3].Itens[0].Desfaz)
    Verdade ($h.Dias[3].Itens[0].Motivo -match 'não está logad')
}

Teste 'historico: o que ja voltou pela chave nao oferece desfazer; vazio e lista vazia' {
    $voltou = [pscustomobject]@{ T = 'svc'; N = 's'; Voltou = '2026-12-27T10:00:00' }
    $h = Get-DiasDoHistorico -Execucoes @(Exec '2026-12-27T09:00:00' 'x' 'y' $voltou @() $null) -Agora (Get-Date '2026-12-27T20:00:00')
    Verdade (-not $h.Dias[0].Itens[0].Desfaz)
    Verdade ($h.Dias[0].Itens[0].Motivo -match 'chave')
    Igual 0 @((Get-DiasDoHistorico -Execucoes @()).Dias).Count
}

# ---------------- configuracoes

Teste 'config: padrao sem arquivo, grava e le de volta' {
    $a = Join-Path $raizDados 'cfg\config.json'
    $p = Get-Preferencias -Caminho $a
    Igual 'windows' $p.Tema; Verdade (-not $p.ModoLeve); Verdade $p.PontoRestauracao; Verdade (-not $p.Chocolatey)
    Verdade (-not (Test-Path $a))
    Verdade (Set-Preferencia -Nome Tema -Valor escuro -Caminho $a)
    Verdade (Set-Preferencia -Nome PontoRestauracao -Valor $false -Caminho $a)
    $p = Get-Preferencias -Caminho $a
    Igual 'escuro' $p.Tema; Verdade (-not $p.PontoRestauracao)
    Verdade (-not (Set-Preferencia -Nome Tema -Valor roxo -Caminho $a))
    Verdade (-not (Set-Preferencia -Nome Outra -Valor 1 -Caminho $a))
}

Teste 'config: arquivo corrompido ou com tipo errado volta ao padrao sem erro' {
    $a = Join-Path $raizDados 'ruim.json'
    foreach ($conteudo in '{ "Tema": ', '', 'null', '[1,2]', '{"Tema":"roxo","ModoLeve":"sim","PontoRestauracao":0}') {
        [IO.File]::WriteAllText($a, $conteudo)
        $p = Get-Preferencias -Caminho $a
        Igual 'windows' $p.Tema; Verdade (-not $p.ModoLeve); Verdade $p.PontoRestauracao
    }
    Verdade (Set-Preferencia -Nome Chocolatey -Valor $true -Caminho $a)
    Verdade (Get-Preferencias -Caminho $a).Chocolatey
}

Teste 'config: nao conseguir gravar devolve falso' {
    Verdade (-not (Set-Preferencia -Nome Tema -Valor claro -Caminho "$raizDados\ruim.json\dentro\config.json"))
}

# ---------------- formato e carga em outra thread

Teste 'formato: cada item traz as chaves que a tela de exemplo consome' {
    . (Join-Path $PSScriptRoot '..\src\telas\tela-reparar.ps1')
    . (Join-Path $PSScriptRoot '..\src\telas\previa.ps1')
    $App = @{}
    $ex = New-DadosDeExemplo
    $limpar = @(Get-ItensLimpeza -Tarefas @($TTasks | Where-Object { $_.Id -in 'dns', 'cleanmgr' }) -Perfis @())
    foreach ($k in 'Id', 'Nome', 'Icone', 'Descricao', 'Aviso', 'Marcado', 'Tamanho') { Verdade $limpar[0].ContainsKey($k) }
    foreach ($i in $ex.limpar.Itens) {
        $meu = Get-ApresentacaoLimpeza $i.Id
        Igual $i.Nome $meu[0]; Igual $i.Icone $meu[1]
    }
    $ids = @($TTasks | Where-Object { $_.Cat -eq 'Limpeza' -or $_.Id -eq 'componentcleanup' } | ForEach-Object { $_.Id } | Sort-Object)
    Igual (($ex.limpar.Itens | ForEach-Object { $_.Id } | Sort-Object) -join ',') ($ids -join ',')
}

Teste 'os dados carregam em outra thread' {
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    try {
        [void]$ps.AddScript({
            param($t, $d, $m, $pasta)
            . ([scriptblock]::Create($t)); . ([scriptblock]::Create($d)); . ([scriptblock]::Create($m))
            (Get-Preferencias -Caminho "$pasta\nada.json").Tema
            @(Get-CatalogoDeProgramas -Instalados @()).Count
        }).AddArgument($TaskLibrary.ToString()).AddArgument($Global:DiagTexto).AddArgument($Global:DadosTexto).AddArgument($raizDados)
        Igual 'windows,52' (@($ps.Invoke()) -join ',')
    } finally { $ps.Dispose(); $rs.Dispose() }
}

Remove-Item -LiteralPath $raizDados -Recurse -Force -ErrorAction SilentlyContinue
