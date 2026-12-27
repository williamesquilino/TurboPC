# [parte] Chaves da 2.0: ler o estado de cada ajuste, ligar e desligar
    # A definição do que cada tarefa grava é a própria Action: para ler, ela roda com as funções de gravação
    # trocadas por anotadores. Nenhuma lista à parte, e aplicar continua exatamente como antes.

    $Global:BuildWindows = [Environment]::OSVersion.Version.Build
    $Global:ChaveCategorias = 'Desempenho', 'Privacidade', 'Jogos', 'Ajustes'
    # sem o valor gravado, o Windows já se comporta como o ajuste: ausência não prova "desligado"
    $Global:PadraoJaLigado = @('gamemode')

    # Só roda simulada a Action que usa apenas estes comandos (leituras, ou gravações que a simulação troca).
    # Qualquer outra coisa (apagar, .NET, programa externo, arquivo) deixa a tarefa sem leitura: nunca se executa no escuro.
    function Test-AcaoSimulavel($Tarefa) {
        $comandos = 'Set-Reg', 'Set-Svc', 'Disable-TTask', 'Save-PowerPlan', 'Add-UndoItem', 'Add-UndoNote', 'Write-TLog', 'powercfg', 'Invoke-Exe', 'New-Item',
                    'Get-GameExes', 'Resolve-UserPath', 'Get-Item', 'Get-ItemProperty', 'Get-ChildItem', 'Test-Path', 'Join-Path', 'Get-Date', 'Where-Object', 'ForEach-Object', 'Out-Null'
        $ast = $Tarefa.Action.Ast
        foreach ($c in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true)) {
            $nome = $c.GetCommandName()
            if (-not $nome -or $comandos -notcontains $nome) { return $false }
        }
        foreach ($m in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.InvokeMemberExpressionAst] }, $true)) {
            if ('GetValueNames', 'GetSubKeyNames', 'ContainsKey' -notcontains "$($m.Member)") { return $false }
        }
        foreach ($r in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FileRedirectionAst] }, $true)) {
            if ($r.Location.Extent.Text -ne '$null') { return $false }
        }
        $true
    }

    # O que a tarefa gravaria: @{T='reg';P;N;S} | @{T='svc';N;S} | @{T='task';P;N} | @{T='power';G} | @{T='hib'}
    function Get-EscritasDaTarefa($Tarefa) {
        if (-not (Test-AcaoSimulavel $Tarefa)) { throw "A tarefa $($Tarefa.Id) não pode ser simulada" }
        $escritas = New-Object Collections.ArrayList
        # estas funções valem só daqui para dentro (a Action as enxerga no lugar das de verdade)
        function Set-Reg { param([string]$Path, [string]$Name, $Value, [string]$Type = 'DWord') [void]$escritas.Add(@{ T = 'reg'; P = (Resolve-UserPath $Path); N = $Name; S = $Value }) }
        function Set-Svc { param([string]$Name, [string]$Startup) [void]$escritas.Add(@{ T = 'svc'; N = $Name; S = $Startup }) }
        function Disable-TTask([string]$TaskPath, [string]$TaskName) { [void]$escritas.Add(@{ T = 'task'; P = $TaskPath; N = $TaskName }) }
        function Save-PowerPlan {}
        function Add-UndoItem {}
        function Add-UndoNote {}
        function Write-TLog {}
        function New-Item {}
        function Invoke-Exe { 0 }
        function Get-GameExes {}
        function powercfg {
            switch ("$($args[0])") {
                '/setactive'       { [void]$escritas.Add(@{ T = 'power'; G = "$($args[1])".ToLower() }) }
                '/hibernate'       { [void]$escritas.Add(@{ T = 'hib' }) }
                '/list'            { & "$env:windir\System32\powercfg.exe" /list }
                # só leitura: finge que o plano criado é o próprio modelo
                '/duplicatescheme' { "$($args[1])" }
            }
        }
        $LASTEXITCODE = 0
        $null = & $Tarefa.Action
        $escritas.ToArray()
    }

    # ---------------- leitura do Windows
    # $a: um item de escrita. Devolve @{Existe;Valor} (energia: também Planos e Politica). Falha de leitura lança erro.
    function Read-Ajuste($a) {
        function Abrir([string]$Caminho) {
            $c = $Caminho -replace '^.*Registry::', '' -replace '^HKCU:', 'HKEY_CURRENT_USER' -replace '^HKLM:', 'HKEY_LOCAL_MACHINE'
            $raiz, $resto = $c -split '\\', 2
            $base = switch ($raiz) {
                'HKEY_CURRENT_USER'  { [Microsoft.Win32.Registry]::CurrentUser }
                'HKEY_LOCAL_MACHINE' { [Microsoft.Win32.Registry]::LocalMachine }
                'HKEY_USERS'         { [Microsoft.Win32.Registry]::Users }
                default              { throw "Raiz de registro desconhecida: $raiz" }
            }
            $base.OpenSubKey($resto)
        }
        function Valor([string]$Caminho, [string]$Nome) {
            $k = Abrir $Caminho
            if (-not $k) { return @{ Existe = $false } }
            try {
                if ($k.GetValueNames() -notcontains $Nome) { return @{ Existe = $false } }
                @{ Existe = $true; Valor = $k.GetValue($Nome, $null, 'DoNotExpandEnvironmentNames') }
            } finally { $k.Close() }
        }
        $energia = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power'
        switch ($a.T) {
            'reg'  { Valor $a.P $(if ($a.N -eq '(default)') { '' } else { $a.N }) }
            'svc'  { Valor "HKLM:\SYSTEM\CurrentControlSet\Services\$($a.N)" 'Start' }
            'hib'  { Valor $energia 'HibernateEnabled' }
            'power' {
                $r = Valor "$energia\User\PowerSchemes" 'ActivePowerScheme'
                $k = Abrir "$energia\User\PowerSchemes"
                if ($k) { $r.Planos = @($k.GetSubKeyNames()); $k.Close() }
                $r.Politica = (Valor 'HKLM:\SOFTWARE\Policies\Microsoft\Power\PowerSettings' 'ActivePowerScheme').Existe
                $r
            }
            'task' {
                # o Get-ScheduledTask leva mais de 1 s só para carregar
                if (-not $Global:Agendador) { $Global:Agendador = New-Object -ComObject Schedule.Service; $Global:Agendador.Connect() }
                try { @{ Existe = $true; Valor = [bool]$Global:Agendador.GetFolder($a.P.TrimEnd('\')).GetTask($a.N).Enabled } }
                catch {
                    $e = $_.Exception
                    while ($e) { if ((0x80070002, 0x80070003) -contains $e.HResult) { return @{ Existe = $false } }; $e = $e.InnerException }
                    throw
                }
            }
        }
    }

    function Get-ChaveEscrita($e) {
        switch ($e.T) { 'reg' { "reg|$($e.P)|$($e.N)" } 'svc' { "svc|$($e.N)" } 'task' { "task|$($e.P)$($e.N)" } default { $e.T } }
    }

    # o que o TurboPC já gravou no registro, para não confundir com política da empresa
    function Get-GravadosPeloTurbo {
        $meus = @{}
        foreach ($r in Get-UndoRuns) { foreach ($i in @($r.Items)) { if ($i.T -eq 'reg') { $meus["$($i.P)|$($i.N)"] = $true } } }
        $meus
    }

    # Estado completo de uma tarefa; Atuais são as escritas que hoje estão no Windows
    function Get-EstadoDetalhado([string]$Id, [scriptblock]$Ler, [hashtable]$Meus) {
        $r = @{ Id = $Id; Estado = 'desconhecido'; Bloqueado = $false; Motivo = $null; Atuais = @() }
        function Dizer($estado, $motivo) { $r.Estado = $estado; $r.Motivo = $motivo; $r }

        $t = $TTasks | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
        if (-not $t) { return Dizer desconhecido 'Tarefa desconhecida' }
        if ($Global:ChaveCategorias -notcontains $t.Cat) { return Dizer naoaplica 'É uma ação, não uma chave' }
        if ($t.Warn -match '^Só Windows 11' -and $Global:BuildWindows -lt 22000) { return Dizer naoaplica 'Só existe no Windows 11' }
        if ($Id -eq 'nvidiadrv' -and -not $Global:HasNvidia) { return Dizer naoaplica 'Nenhuma placa NVIDIA neste PC' }
        if ($Id -eq 'amddrv' -and -not $Global:HasAmd) { return Dizer naoaplica 'Nenhuma placa AMD neste PC' }
        if ($Global:UsuarioDesconhecido -and (Test-TarefaDeUsuario $t)) { return Dizer desconhecido 'Não deu para saber quem está usando o PC' }
        if (-not (Test-AcaoSimulavel $t)) {
            if ($t.Action.Ast.Find({ param($n) $n -is [Management.Automation.Language.CommandAst] -and "$($n.GetCommandName())" -like 'Remove-*' }, $true)) {
                return Dizer naoaplica 'Remove programas: é uma ação, não uma chave'
            }
            return Dizer desconhecido 'O ajuste é gravado por outro programa e não dá para ler de volta'
        }

        $certas = 0; $erradas = 0; $atuais = @(); $duvida = $null; $ausentes = 0
        try {
            $escritas = Get-EscritasDaTarefa $t
            foreach ($e in $escritas) {
                $v = & $Ler $e
                $aplicada = $false
                # serviço ou tarefa que este Windows não tem não conta
                if (-not $v.Existe -and ($e.T -eq 'svc' -or $e.T -eq 'task')) { continue }
                switch ($e.T) {
                    'reg' {
                        $aplicada = $v.Existe -and (@($v.Valor) -join ',') -ceq (@($e.S) -join ',')
                        if (-not $v.Existe) { $ausentes++ }
                        if ($e.P -match '\\Policies\\' -and $v.Existe -and $Global:IsDomain -and -not $Meus["$($e.P)|$($e.N)"]) {
                            $r.Bloqueado = $true; $r.Motivo = 'Controlado pela política da empresa'
                        }
                    }
                    'svc'  { $aplicada = $v.Valor -eq 4 }
                    'task' { $aplicada = -not $v.Valor }
                    'hib'  { if (-not $v.Existe) { $duvida = 'O Windows não informa se a hibernação está ligada' }; $aplicada = $v.Existe -and $v.Valor -eq 0 }
                    'power' {
                        if (-not $v.Existe) { $duvida = 'Não deu para ler o plano de energia' }
                        $ativo = "$($v.Valor)".ToLower()
                        $aplicada = $ativo -eq $e.G
                        # equilibrado e economia com certeza não são o plano; uma cópia de plano não dá para reconhecer
                        if (-not $aplicada -and @($v.Planos) -notcontains $e.G -and '381b4222-f694-41f0-9685-ff5bb260df2e', 'a1841308-3541-4fab-bc81-f71556f20b4a' -notcontains $ativo) {
                            $duvida = 'O plano em uso é uma cópia: não dá para saber de qual'
                        }
                        if ($v.Politica) { $r.Bloqueado = $true; $r.Motivo = 'Plano de energia definido pela empresa' }
                    }
                }
                if ($aplicada) { $certas++; $atuais += $e } else { $erradas++ }
            }
        } catch {
            return Dizer desconhecido 'Não deu para ler este ajuste'
        }
        $r.Atuais = $atuais

        # a lista de jogos é varredura de disco: não entra na leitura rápida
        if ($Id -eq 'gpupref' -and -not $erradas) { return Dizer desconhecido 'Não dá para conferir todos os jogos sem varrer o disco' }
        if (-not ($certas + $erradas)) {
            if ($Id -eq 'browserbg') { $r.Bloqueado = $true; return Dizer naoaplica 'Os navegadores têm políticas próprias: o TurboPC não mexe' }
            if ($Id -eq 'amddrv') { return Dizer desconhecido 'Não achei as configurações do driver AMD' }
            return Dizer naoaplica 'Este Windows não tem o que o ajuste muda'
        }
        if ($duvida) { return Dizer desconhecido $duvida }
        if ($Global:PadraoJaLigado -contains $Id -and $ausentes -eq $erradas -and -not $certas) { return Dizer desconhecido 'Sem valor gravado, vale o padrão do Windows' }
        $r.Estado = if (-not $erradas) { 'ligado' } elseif (-not $certas) { 'desligado' } else { 'parcial' }
        $r
    }

    # Devolve, na ordem pedida, @{Id;Estado;Bloqueado;Motivo}. Estado: ligado, desligado, parcial, desconhecido ou naoaplica.
    function Get-EstadoTarefa {
        param([Parameter(Mandatory)][string[]]$Ids, [scriptblock]$Ler = { param($a) Read-Ajuste $a })
        $meus = if ($Global:IsDomain) { Get-GravadosPeloTurbo } else { @{} }
        foreach ($id in $Ids) {
            $r = Get-EstadoDetalhado $id $Ler $meus
            @{ Id = $r.Id; Estado = $r.Estado; Bloqueado = $r.Bloqueado; Motivo = $r.Motivo }
        }
    }

    # ---------------- ligar e desligar
    function Get-ItemRegistrado($i) { switch ($i.T) { 'reg' { "reg|$($i.P)|$($i.N)" } 'svc' { "svc|$($i.N)" } 'task' { "task|$($i.P)$($i.N)" } default { $i.T } } }

    # Do registro de desfazer, um item por coisa que a tarefa gravou e que continua como ele deixou.
    # Vale a mudança de verdade mais recente: registro em que já estava assim antes não tem para onde voltar.
    function Get-ItensParaVoltar([object[]]$Atuais, [scriptblock]$Ler, [string]$Id) {
        $alvos = @{}
        foreach ($e in $Atuais) { $alvos[(Get-ChaveEscrita $e)] = $e }
        $vistos = @{}
        foreach ($rec in Get-UndoRuns) {
            if ($rec.Undone) { continue }
            foreach ($i in @($rec.Items)) {
                $k = Get-ItemRegistrado $i
                if ($i.Voltou -or $vistos[$k]) { continue }
                $e = $alvos[$k]
                # os jogos marcados não estão na leitura rápida: valem se ainda têm o valor gravado
                if (-not $e -and $Id -eq 'gpupref' -and $i.T -eq 'reg' -and $i.P -like '*\UserGpuPreferences' -and $i.S -eq 'GpuPreference=2;') {
                    if ((& $Ler $i).Valor -eq $i.S) { $e = $i }
                }
                if (-not $e) { continue }
                $mudou = switch ($i.T) {
                    'reg'   { -not ($i.E -and (@($i.V) -join ',') -ceq (@($i.S) -join ',')) }
                    'svc'   { $i.S -ne 'Disabled' }
                    'power' { "$($i.G)" -ne $e.G }
                    default { $true }
                }
                if (-not $mudou) { continue }
                $vistos[$k] = $true
                [pscustomobject]@{ Item = $i; Arquivo = $rec.File }
            }
        }
    }

    # reaproveita o desfazer do Histórico, só com os itens desta chave
    function Undo-Itens([object[]]$Itens, [string]$Rotulo) {
        $arquivo = Join-Path $env:TEMP "turbopc-chave-$PID.json"
        try {
            [ordered]@{ Date = (Get-Date).ToString('s'); Label = $Rotulo; User = $Global:RunAs; Target = $Global:TargetUser; Version = 1; Tasks = @($Rotulo); Items = @($Itens); Notes = @(); Undone = $null } |
                ConvertTo-Json -Depth 6 | Set-Content -Path $arquivo -Encoding UTF8
            Undo-TRun -File $arquivo
        } finally { Remove-Item -LiteralPath $arquivo -Force -ErrorAction SilentlyContinue }
    }

    # marca no histórico o que já voltou, para não usar o mesmo valor de novo
    function Set-ItensVoltados([object[]]$Voltados) {
        foreach ($grupo in $Voltados | Group-Object Arquivo) {
            $rec = Get-Content -LiteralPath $grupo.Name -Raw -Encoding UTF8 | ConvertFrom-Json
            $chaves = @($grupo.Group | ForEach-Object { Get-ItemRegistrado $_.Item })
            foreach ($i in @($rec.Items)) {
                if ($chaves -contains (Get-ItemRegistrado $i)) { $i | Add-Member -NotePropertyName Voltou -NotePropertyValue (Get-Date).ToString('s') -Force }
            }
            $rec | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $grupo.Name -Encoding UTF8
        }
    }

    # Liga ou desliga uma chave e relê. Resultado: mudou, jaestava, parcial, naomudou, naocomprovado, semvolta, bloqueado ou naoaplica.
    # Só diz "mudou" quando a leitura comprova. $Executar recebe ($id, $ligar, $itens).
    function Set-Chave {
        param([Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][bool]$Ligar, [scriptblock]$Executar,
              [scriptblock]$Ler = { param($a) Read-Ajuste $a })
        $nome = ($TTasks | Where-Object { $_.Id -eq $Id } | Select-Object -First 1).Name
        if (-not $Executar) {
            $Executar = { param($id, $ligar, $itens)
                if ($ligar) { Invoke-TTasks -Ids $id -Label "Chave: $nome" -PassThru -Historico } else { Undo-Itens $itens "Chave desligada: $nome" } }
        }
        function Fim($resultado, $estado, $texto) { @{ Id = $Id; Resultado = $resultado; Estado = $estado; Texto = $texto } }

        $meus = if ($Global:IsDomain) { Get-GravadosPeloTurbo } else { @{} }
        $antes = Get-EstadoDetalhado $Id $Ler $meus
        if ($antes.Bloqueado) { return Fim bloqueado $antes.Estado $antes.Motivo }
        if ($antes.Estado -eq 'naoaplica') { return Fim naoaplica naoaplica $antes.Motivo }
        $querido = if ($Ligar) { 'ligado' } else { 'desligado' }
        if ($antes.Estado -eq $querido) { return Fim jaestava $querido "Já estava $querido" }

        $voltar = @()
        if (-not $Ligar) {
            $voltar = @(Get-ItensParaVoltar $antes.Atuais $Ler $Id)
            if (-not $voltar.Count) { return Fim semvolta $antes.Estado 'O TurboPC não tem registro de ter mudado isto neste PC: não dá para voltar por aqui' }
        }
        $falha = $null
        try {
            $saida = @(& $Executar $Id $Ligar @($voltar | ForEach-Object { $_.Item }))
            $feito = $saida | Where-Object { $_.Id -eq $Id } | Select-Object -Last 1
            if ($Ligar -and (-not $feito -or -not $feito.Ok)) { $falha = if ($feito.Mensagem) { $feito.Mensagem } else { 'o ajuste não terminou' } }
        } catch { $falha = $_.Exception.Message }

        $depois = Get-EstadoDetalhado $Id $Ler $meus
        if ($falha) { return Fim naomudou $depois.Estado "Não deu certo: $falha" }
        if (-not $Ligar -and @('desligado', 'parcial') -contains $depois.Estado) { Set-ItensVoltados $voltar }
        switch ($depois.Estado) {
            $querido       { Fim mudou $querido "Agora está $querido" }
            'parcial'      { Fim parcial parcial $(if ($Ligar) { 'Só uma parte do ajuste foi aplicada' } else { 'Só uma parte pôde voltar: o resto não tem registro' }) }
            'desconhecido' { Fim naocomprovado desconhecido "Foi aplicado, mas não dá para conferir: $($depois.Motivo)" }
            default        { Fim naomudou $depois.Estado 'O Windows continua como antes' }
        }
    }
