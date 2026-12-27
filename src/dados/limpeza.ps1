# [parte] Limpar: quanto cada tarefa apagaria, medido sem apagar nada
    # Os lugares saem da própria Action: ela roda com a remoção trocada por um anotador, então não há segunda lista.
    # Só roda Action que passa no filtro abaixo; o resto sai como "não medido".
    $Global:ComandosDeLimpeza = 'Clear-PathContents', 'Get-ProfilePaths', 'Write-TLog', 'Format-Size', 'Stop-Service', 'Start-Service',
        'Delete-DeliveryOptimizationCache', 'Clear-DnsClientCache', 'ipconfig', 'Clear-RecycleBin', 'Out-Null'

    function Test-LimpezaSimulavel($Tarefa) {
        $proibido = $Tarefa.Action.Ast.Find({
            param($n)
            ($n -is [Management.Automation.Language.CommandAst] -and $Global:ComandosDeLimpeza -notcontains $n.GetCommandName()) -or
            $n -is [Management.Automation.Language.InvokeMemberExpressionAst] -or
            $n -is [Management.Automation.Language.FileRedirectionAst] -or
            ($n -is [Management.Automation.Language.AssignmentStatementAst] -and -not (
                $n.Left -is [Management.Automation.Language.VariableExpressionAst] -and $n.Left.VariablePath.IsUnqualified))
        }, $true)
        -not $proibido
    }

    function Get-LugaresDaTarefa {
        param($Tarefa, [string[]]$Perfis)
        $r = @{ Simulavel = (Test-LimpezaSimulavel $Tarefa); Caminhos = @(); PediuPerfis = $false; Ressalvas = @() }
        if (-not $r.Simulavel) { return $r }
        $anotado = @{ Caminhos = (New-Object Collections.ArrayList); Ressalvas = (New-Object Collections.ArrayList); Perfis = $false }
        function Clear-PathContents([string[]]$Paths) { foreach ($p in $Paths) { if ($p -and -not $anotado.Caminhos.Contains($p)) { [void]$anotado.Caminhos.Add($p) } }; [long]0 }
        function Get-ProfilePaths { $anotado.Perfis = $true; $Perfis }
        function Delete-DeliveryOptimizationCache { [void]$anotado.Ressalvas.Add('o cache de Otimização de Entrega, que também é apagado, não entra na conta') }
        function Clear-RecycleBin { [void]$anotado.Ressalvas.Add('as lixeiras dos outros discos também são esvaziadas e não entram na conta') }
        function Write-TLog { }
        function Format-Size { }
        function Stop-Service { }
        function Start-Service { }
        function Clear-DnsClientCache { }
        function ipconfig { }
        $null = & $Tarefa.Action
        $r.Caminhos = @($anotado.Caminhos); $r.Ressalvas = @($anotado.Ressalvas); $r.PediuPerfis = $anotado.Perfis
        $r
    }

    # Mesma regra do Clear-PathContents (curingas, atalhos de pasta de fora), só somando. Atalhos nunca são seguidos.
    function Measure-Lugares {
        param([string[]]$Caminhos, [hashtable]$Controle)
        $bytes = [long]0; $negado = $false
        $atalho = [IO.FileAttributes]::ReparsePoint
        $pilha = New-Object Collections.Stack
        foreach ($c in $Caminhos) {
            $erros = $null
            $itens = @(Get-Item -Path $c -Force -ErrorAction SilentlyContinue -ErrorVariable erros)
            if (@($erros | Where-Object { $_.CategoryInfo.Category -eq 'PermissionDenied' -or $_.Exception -is [UnauthorizedAccessException] }).Count) { $negado = $true }
            foreach ($i in $itens) {
                if ($i.Attributes -band $atalho) { continue }
                if ($i.PSIsContainer) { $pilha.Push([IO.DirectoryInfo]$i.FullName) } else { $bytes += $i.Length }
            }
        }
        while ($pilha.Count) {
            if ($Controle.Cancelar) { break }
            $pasta = $pilha.Pop()
            try {
                foreach ($f in $pasta.EnumerateFileSystemInfos()) {
                    if ($f.Attributes -band $atalho) { continue }
                    if ($f -is [IO.DirectoryInfo]) { $pilha.Push($f) } else { $bytes += $f.Length }
                }
            } catch [IO.DirectoryNotFoundException] {
            } catch { $negado = $true }
        }
        @{ Bytes = $bytes; Negado = $negado }
    }

    # nome curto e ícone da tela
    function Get-ApresentacaoLimpeza([string]$Id) {
        $t = @{
            temp = 'Temporários', 'document_20_regular'; wucache = 'Atualizações antigas', 'arrow_sync_20_regular'
            browsercache = 'Navegadores', 'globe_20_regular'; appcache = 'Cache dos apps', 'apps_20_regular'
            thumbcache = 'Miniaturas', 'image_20_regular'; dumps = 'Relatórios de erro', 'document_error_20_regular'
            dns = 'Cache de DNS', 'plug_connected_20_regular'; recycle = 'Lixeira', 'bin_recycle_20_regular'
            shadercache = 'Shaders dos jogos', 'games_20_regular'; driverinstallers = 'Instaladores de driver', 'developer_board_20_regular'
            cleanmgr = 'Limpeza do Windows', 'broom_20_regular'; componentcleanup = 'Componentes antigos', 'window_20_regular'
        }
        $t[$Id]
    }

    # Um item por tarefa de limpeza. Tamanho $null é "não medido" (com Motivo); Parcial é "pelo menos isto".
    # $Progresso recebe (percentual, nome); $Controle.Cancelar = $true deixa o resto como não medido.
    function Get-ItensLimpeza {
        param([object[]]$Tarefas, [string[]]$Perfis, [scriptblock]$Progresso, [hashtable]$Controle)
        if (-not $Tarefas) { $Tarefas = @($TTasks | Where-Object { $_.Cat -eq 'Limpeza' -or $_.Id -eq 'componentcleanup' }) }
        if (-not $PSBoundParameters.ContainsKey('Perfis')) {
            $Global:WmiMudo = $false
            $Perfis = @(Get-Wmi -Consulta ${function:Get-ProfilePaths} -Demorada)
            Close-SessaoWmi
        }
        $Perfis = @($Perfis | Where-Object { $_ })
        # sem administrador, a pasta de outro usuário fica fechada e o curinga nem reclama
        $perfilFechado = $false
        foreach ($p in $Perfis) {
            try { [void][IO.Directory]::GetDirectories("$p\AppData") }
            catch [UnauthorizedAccessException] { $perfilFechado = $true }
            catch {}
        }

        $n = 0
        foreach ($t in $Tarefas) {
            $tela = Get-ApresentacaoLimpeza $t.Id
            $item = @{
                Id = $t.Id; Nome = $(if ($tela) { $tela[0] } else { $t.Name }); Icone = $(if ($tela) { $tela[1] } else { 'broom_20_regular' })
                Descricao = $t.Desc; Aviso = $t.Warn; Marcado = [bool]$t.Rec
                Tamanho = $null; Medido = $false; Parcial = $false; Motivo = $null
            }
            if ($Progresso -and -not $Controle.Cancelar) { $null = & $Progresso ([int](100 * $n / $Tarefas.Count)) $item.Nome }
            $n++
            if ($Controle.Cancelar) { $item.Motivo = 'cancelado'; $item; continue }
            try {
                $l = Get-LugaresDaTarefa -Tarefa $t -Perfis $Perfis
                if (-not $l.Simulavel) { $item.Motivo = 'o Windows decide o que apagar: não dá para medir antes' }
                elseif ($l.PediuPerfis -and -not $Perfis.Count) { $item.Motivo = 'não deu para saber quais usuários existem neste PC' }
                elseif (-not $l.Caminhos.Count) { $item.Motivo = 'não libera espaço em disco' }
                else {
                    $m = Measure-Lugares -Caminhos $l.Caminhos -Controle $Controle
                    $fechado = $m.Negado -or ($l.PediuPerfis -and $perfilFechado)
                    if ($Controle.Cancelar) { $item.Motivo = 'cancelado' }
                    elseif ($fechado -and -not $m.Bytes) { $item.Motivo = 'precisa de administrador para medir' }
                    else {
                        $item.Tamanho = [long]$m.Bytes; $item.Medido = $true
                        $ressalvas = @($l.Ressalvas) + @(if ($fechado) { 'há pastas que só dá para medir como administrador' })
                        if ($ressalvas.Count) { $item.Parcial = $true; $item.Motivo = $ressalvas -join '; ' }
                    }
                }
            } catch { $item.Motivo = 'não deu para medir' }
            $item
        }
        if ($Progresso -and -not $Controle.Cancelar) { $null = & $Progresso 100 '' }
    }
