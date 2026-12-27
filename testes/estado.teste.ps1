# Leitura do estado das chaves. O "Windows" daqui é uma tabela em memória: nada é gravado no PC.

# se a simulação deixar passar uma gravação, o teste quebra em vez de mexer no PC
function New-ItemProperty { throw 'gravação real' }
function New-Item { throw 'gravação real' }
function Set-Service { throw 'gravação real' }
function Stop-Service { throw 'gravação real' }
function Disable-ScheduledTask { throw 'gravação real' }
function Start-Process { throw 'gravação real' }
function powercfg { throw 'gravação real' }
function Invoke-TTasks { throw 'aplicação real' }
function Undo-TRun { throw 'desfazer real' }

$pasta = Join-Path $env:TEMP "turbopc-teste-estado-$PID"
$antes = @{ Undo = $Global:UndoDir; Dominio = $Global:IsDomain; Build = $Global:BuildWindows; Nvidia = $Global:HasNvidia; Amd = $Global:HasAmd }
$Global:UndoDir = $pasta; $Global:IsDomain = $false; $Global:BuildWindows = 19045

$Global:Mundo = @{}
$Global:Falha = @()
function Chave($a) { switch ($a.T) { 'reg' { "reg|$($a.P)|$($a.N)" } 'svc' { "svc|$($a.N)" } 'task' { "task|$($a.P)$($a.N)" } default { $a.T } } }
$ler = {
    param($a)
    $k = Chave $a
    if (@($Global:Falha | Where-Object { $k -like $_ }).Count) { throw 'acesso negado' }
    if ($Global:Mundo.ContainsKey($k)) { @{ Existe = $true; Valor = $Global:Mundo[$k]; Planos = @($Global:Mundo.planos) } } else { @{ Existe = $false } }
}
function Estado([string]$Id) { Get-EstadoTarefa -Ids $Id -Ler $ler }
function Limpo { $Global:Mundo = @{}; $Global:Falha = @(); if (Test-Path $pasta) { Remove-Item $pasta -Recurse -Force } }
# grava no mundo de mentira o que a tarefa escreveria
function Aplicar([string]$Id) {
    foreach ($e in Get-EscritasDaTarefa ($TTasks | Where-Object { $_.Id -eq $Id })) {
        $Global:Mundo[(Chave $e)] = switch ($e.T) { 'svc' { 4 } 'task' { $false } 'power' { $e.G } 'hib' { 0 } default { $e.S } }
    }
}

# grava um registro de desfazer na pasta temporária do teste
function New-Item_Teste($Itens, [string]$Nome = '2026-12-01_10-00-00') {
    $null = [IO.Directory]::CreateDirectory($pasta)
    [ordered]@{ Date = '2026-12-01T10:00:00'; Label = 'Teste'; Target = 'x'; Version = 1; Tasks = @('x'); Items = @($Itens); Notes = @(); Undone = $null } |
        ConvertTo-Json -Depth 6 | Set-Content (Join-Path $pasta "$Nome.json") -Encoding UTF8
}
$transparencia = 'reg|HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize|EnableTransparency'

Teste 'a definicao vem da propria tarefa' {
    $e = @(Get-EscritasDaTarefa ($TTasks | Where-Object { $_.Id -eq 'transparency' }))
    Igual 1 $e.Count
    Igual "$transparencia|0" "$(Chave $e[0])|$($e[0].S)"
}
Teste 'simular todas as chaves nao grava nada' {
    foreach ($t in $TTasks | Where-Object { $_.Cat -in 'Desempenho', 'Privacidade', 'Jogos', 'Ajustes' }) {
        if (Test-AcaoSimulavel $t) { $null = Get-EscritasDaTarefa $t }
    }
}
Teste 'so roda em simulacao a tarefa que usa apenas comandos conhecidos' {
    foreach ($acao in @({ Remove-Item x }, { [IO.File]::WriteAllText('a', 'b') }, { & $x }, { Get-Date > arquivo.txt }, { New-ItemProperty x })) {
        Verdade (-not (Test-AcaoSimulavel ([pscustomobject]@{ Action = $acao })))
    }
    $fora = @($TTasks | Where-Object { $_.Cat -in 'Desempenho', 'Privacidade', 'Jogos', 'Ajustes' } | Where-Object { -not (Test-AcaoSimulavel $_) } | ForEach-Object Id)
    Igual 'bloat,nvidiadrv' (($fora | Sort-Object) -join ',')
}

Teste 'desligado, ligado e parcial' {
    Limpo
    Igual 'desligado' (Estado gamedvr).Estado
    Aplicar gamedvr
    Igual 'ligado' (Estado gamedvr).Estado
    $Global:Mundo.Remove('reg|HKCU:\System\GameConfigStore|GameDVR_Enabled')
    Igual 'parcial' (Estado gamedvr).Estado
}
Teste 'valor diferente e desligado' { Limpo; $Global:Mundo[$transparencia] = 1; Igual 'desligado' (Estado transparency).Estado }
Teste 'valor binario e texto sao comparados por inteiro' {
    Limpo; Aplicar visualfx
    Igual 'ligado' (Estado visualfx).Estado
    $Global:Mundo['reg|HKCU:\Control Panel\Desktop|UserPreferencesMask'] = [byte[]](0x9E, 0x3E, 0x07, 0x80, 0x12, 0, 0, 0)
    Igual 'parcial' (Estado visualfx).Estado
}
Teste 'leitura que falha e desconhecido, nunca desligado' {
    Limpo; $Global:Falha = @('reg|*Personalize*')
    Igual 'desconhecido' (Estado transparency).Estado
    Limpo; Aplicar telemetry; $Global:Falha = @('task|*')
    Igual 'desconhecido' (Estado telemetry).Estado
}
Teste 'servico e tarefa agendada que nao existem nao contam' {
    Limpo
    Igual 'naoaplica' (Estado indexing).Estado
    $Global:Mundo['svc|WSearch'] = 2
    Igual 'desligado' (Estado indexing).Estado
    $Global:Mundo['svc|WSearch'] = 4
    Igual 'ligado' (Estado indexing).Estado
}
Teste 'plano de energia' {
    Limpo
    $alto = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'; $equilibrado = '381b4222-f694-41f0-9685-ff5bb260df2e'
    $Global:Mundo.planos = @($alto, $equilibrado); $Global:Mundo.power = $alto
    Igual 'ligado' (Estado powerplan).Estado
    $Global:Mundo.power = $equilibrado
    Igual 'desligado' (Estado powerplan).Estado
    # cópia do plano (Modern Standby): não dá para saber de qual veio
    $Global:Mundo.planos = @($equilibrado); $Global:Mundo.power = '11111111-2222-3333-4444-555555555555'
    Igual 'desconhecido' (Estado powerplan).Estado
}
Teste 'hibernacao: desligada no Windows = tarefa ligada' {
    Limpo; $Global:Mundo.hib = 1; Igual 'desligado' (Estado hibernate).Estado
    $Global:Mundo.hib = 0; Igual 'ligado' (Estado hibernate).Estado
    $Global:Mundo.Remove('hib'); Igual 'desconhecido' (Estado hibernate).Estado
}
Teste 'modo de jogo sem valor gravado: o padrao do Windows ja e ligado, entao e desconhecido' { Limpo; Igual 'desconhecido' (Estado gamemode).Estado }
Teste 'placa de video: sem a placa nao se aplica; NVIDIA nao tem como ler' {
    $Global:HasNvidia = $false; $Global:HasAmd = $false
    Igual 'naoaplica,naoaplica' ((Get-EstadoTarefa -Ids nvidiadrv, amddrv -Ler $ler).Estado -join ',')
    $Global:HasNvidia = $true
    Igual 'desconhecido' (Estado nvidiadrv).Estado
    $Global:HasNvidia = $antes.Nvidia; $Global:HasAmd = $antes.Amd
}
Teste 'so Windows 11 nao se aplica no 10' {
    Limpo
    foreach ($id in 'classicmenu', 'taskbarleft', 'endtask') { Igual 'naoaplica' (Estado $id).Estado }
    $Global:BuildWindows = 26100
    Igual 'desligado' (Estado taskbarleft).Estado
    $Global:BuildWindows = 19045
}
Teste 'limpeza, reparo e remocao de apps sao acoes, nao chaves' {
    foreach ($id in 'temp', 'dns', 'sfc', 'netreset', 'bloat') { Igual 'naoaplica' (Estado $id).Estado }
}
Teste 'resultado tem os quatro campos, na ordem pedida' {
    $r = @(Get-EstadoTarefa -Ids transparency, adsid -Ler $ler)
    Igual 'transparency,adsid' ($r.Id -join ',')
    Igual 'Bloqueado,Estado,Id,Motivo' (($r[0].Keys | Sort-Object) -join ',')
}
Teste 'politica da empresa em PC de dominio bloqueia; a que o TurboPC gravou nao' {
    Limpo; $p = 'reg|HKLM:\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo|DisabledByGroupPolicy'
    $Global:Mundo[$p] = 1
    Igual $false (Estado adsid).Bloqueado
    $Global:IsDomain = $true
    Verdade (Estado adsid).Bloqueado
    Verdade ((Estado adsid).Motivo -match 'empresa')
    New-Item_Teste @(@{ T = 'reg'; P = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo'; N = 'DisabledByGroupPolicy'; E = $false; S = 1 })
    Igual $false (Estado adsid).Bloqueado
    $Global:IsDomain = $false
}

$Global:Chamadas = New-Object Collections.ArrayList
$aplicar = { param($id, $ligar, $itens) [void]$Global:Chamadas.Add("$id $ligar"); Aplicar $id; @{ Id = $id; Ok = $true } }
$voltar = {
    param($id, $ligar, $itens)
    [void]$Global:Chamadas.Add("$id $ligar $(@($itens).Count)")
    foreach ($i in $itens) { $k = Chave $i; if ($i.T -eq 'reg') { if ($i.E) { $Global:Mundo[$k] = $i.V } else { $Global:Mundo.Remove($k) } } elseif ($i.T -eq 'svc') { $Global:Mundo[$k] = 2 } }
}
function Chavear([string]$Id, [bool]$Ligar, $Como) { $Global:Chamadas.Clear(); Set-Chave -Id $Id -Ligar $Ligar -Executar $Como -Ler $ler }

Teste 'ligar aplica e so diz que mudou depois de reler' {
    Limpo
    $r = Chavear transparency $true $aplicar
    Igual 'mudou,ligado' "$($r.Resultado),$($r.Estado)"
    Igual 'transparency True' ($Global:Chamadas -join ';')
    $r = Chavear transparency $true $aplicar
    Igual 'jaestava' $r.Resultado
    Igual '' ($Global:Chamadas -join ';')
}
Teste 'ligar que nao grava nada nao diz que mudou' {
    Limpo
    $r = Chavear transparency $true { param($id) @{ Id = $id; Ok = $true } }
    Igual 'naomudou,desligado' "$($r.Resultado),$($r.Estado)"
    $r = Chavear transparency $true { param($id) @{ Id = $id; Ok = $false; Mensagem = 'negado' } }
    Verdade ($r.Resultado -eq 'naomudou' -and $r.Texto -match 'negado')
}
Teste 'ligar sem como conferir nao diz que mudou' {
    Limpo; $Global:Falha = @('reg|*')
    Igual 'naocomprovado' (Chavear transparency $true $aplicar).Resultado
}
Teste 'desligar sem registro e honesto e nao mexe' {
    Limpo; Aplicar transparency
    $r = Chavear transparency $false $voltar
    Igual 'semvolta,ligado' "$($r.Resultado),$($r.Estado)"
    Igual '' ($Global:Chamadas -join ';')
    Verdade ($r.Texto -match 'não dá para voltar por aqui')
}
Teste 'desligar volta so o que e desta tarefa, ao valor guardado, uma vez' {
    Limpo; Aplicar transparency; Aplicar adsid
    New-Item_Teste @(
        @{ T = 'reg'; P = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'; N = 'EnableTransparency'; E = $true; K = 'DWord'; V = 1; S = 0 }
        @{ T = 'reg'; P = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo'; N = 'Enabled'; E = $true; K = 'DWord'; V = 1; S = 0 })
    $r = Chavear transparency $false $voltar
    Igual 'mudou,desligado' "$($r.Resultado),$($r.Estado)"
    Igual 'transparency False 1' ($Global:Chamadas -join ';')
    Igual 1 $Global:Mundo[$transparencia]
    Igual 0 $Global:Mundo['reg|HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo|Enabled']
    # o mesmo registro não vale duas vezes: se a pessoa ligar por fora, o TurboPC não inventa a volta
    $Global:Mundo[$transparencia] = 0
    Igual 'semvolta' (Chavear transparency $false $voltar).Resultado
}
Teste 'desligar ignora registro em que ja estava assim antes' {
    Limpo; Aplicar transparency
    New-Item_Teste @(@{ T = 'reg'; P = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'; N = 'EnableTransparency'; E = $true; K = 'DWord'; V = 0; S = 0 })
    Igual 'semvolta' (Chavear transparency $false $voltar).Resultado
}
Teste 'desligar com registro de so uma parte diz parcial' {
    Limpo; Aplicar gamedvr
    New-Item_Teste @(@{ T = 'reg'; P = 'HKCU:\System\GameConfigStore'; N = 'GameDVR_Enabled'; E = $true; K = 'DWord'; V = 1; S = 0 })
    $r = Chavear gamedvr $false $voltar
    Igual 'parcial,parcial' "$($r.Resultado),$($r.Estado)"
}
Teste 'chave bloqueada ou que nao se aplica nao executa' {
    Limpo; $Global:IsDomain = $true
    $Global:Mundo['reg|HKLM:\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo|DisabledByGroupPolicy'] = 0
    Igual 'bloqueado' (Chavear adsid $true $aplicar).Resultado
    Igual 'naoaplica' (Chavear temp $true $aplicar).Resultado
    Igual '' ($Global:Chamadas -join ';')
    $Global:IsDomain = $false
}

Limpo
$Global:UndoDir = $antes.Undo; $Global:IsDomain = $antes.Dominio; $Global:BuildWindows = $antes.Build
$Global:Mundo = $null; $Global:Falha = $null; $Global:Chamadas = $null
