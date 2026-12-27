# [parte] Tarefas da categoria Reparo (e o fim da lista de tarefas)
        # ======================= REPARO =======================
        [pscustomobject]@{ Id='optimizedisk'; Cat='Reparo'; Rec=$false
            Warn='Em HD antigo a desfragmentação pode levar mais de uma hora.'
            Name='Otimizar disco (TRIM / desfragmentar)'
            Desc='Detecta sozinho: faz TRIM se for SSD e desfragmenta se for HD mecânico.'
            Action={
                $letter = $env:SystemDrive.TrimEnd(':')
                Optimize-Volume -DriveLetter $letter -ErrorAction Stop
                Write-TLog "  unidade $letter`: otimizada" 'OK'
            } }

        [pscustomobject]@{ Id='sfc'; Cat='Reparo'; Rec=$false; Warn='Leva de 10 a 30 minutos.'
            Name='Verificar arquivos do sistema (SFC)'
            Desc='Procura e corrige arquivos do Windows corrompidos. Bom para PC com erros estranhos ou tela azul.'
            Action={
                $c = Invoke-Exe "$env:windir\System32\sfc.exe" '/scannow'
                Write-ResultadoReparo (Get-ResultadoSfc $c)
            } }

        [pscustomobject]@{ Id='dism'; Cat='Reparo'; Rec=$false; Warn='Precisa de internet e pode levar de 15 a 40 minutos.'
            Name='Reparar imagem do Windows (DISM)'
            Desc='Conserta a base que o SFC usa. Rode antes do SFC quando o SFC não conseguir corrigir.'
            Action={
                $c = Invoke-Exe "$env:windir\System32\dism.exe" '/Online /Cleanup-Image /RestoreHealth'
                if ($c -in 0, 3010) { Write-TLog '  DISM concluído sem erros' 'OK' } else { Write-TLog "  DISM terminou com código $c" 'ERRO' }
            } }

        [pscustomobject]@{ Id='componentcleanup'; Cat='Reparo'; Rec=$false; Warn='Pode levar de 5 a 20 minutos.'
            Name='Limpar componentes antigos do Windows (WinSxS)'
            Desc='Remove versões antigas de atualizações já instaladas. Costuma liberar alguns GB.'
            Action={
                $c = Invoke-Exe "$env:windir\System32\dism.exe" '/Online /Cleanup-Image /StartComponentCleanup'
                if ($c -in 0, 3010) { Write-TLog '  limpeza de componentes concluída' 'OK' } else { Write-TLog "  DISM terminou com código $c" 'ERRO' }
            } }

        [pscustomobject]@{ Id='chkdsk'; Cat='Reparo'; Rec=$false; Warn=''
            Name='Verificar erros no disco'
            Desc='Analisa o sistema de arquivos do C: sem precisar reiniciar (chkdsk /scan).'
            Action={
                $c = Invoke-Exe "$env:windir\System32\chkdsk.exe" "$env:SystemDrive /scan"
                if ($c -eq 0) { Write-TLog '  nenhum erro encontrado no disco' 'OK' } else { Write-TLog "  chkdsk encontrou problemas (código $c). Rode 'chkdsk C: /f' e reinicie." 'ERRO' }
            } }

        [pscustomobject]@{ Id='netreset'; Cat='Reparo'; Rec=$false
            Warn='Precisa reiniciar. Configurações de IP fixo e VPN podem precisar ser refeitas.'
            Name='Resetar rede (Winsock / TCP-IP)'
            Desc='Para quando a internet "está conectada" mas nada abre.'
            Action={
                Add-UndoNote 'Reset de rede não tem como desfazer (IP fixo e VPN podem precisar ser configurados de novo).'
                $r = Reset-Rede
                ipconfig /flushdns | Out-Null
                Write-ResultadoReparo $r
            } }

        [pscustomobject]@{ Id='wureset'; Cat='Reparo'; Rec=$false; Warn='O próximo Windows Update demora mais, porque ele reconstrói o histórico.'
            Name='Consertar o Windows Update'
            Desc='Para quando as atualizações ficam travadas em 0% ou falham sempre. Recria as pastas SoftwareDistribution e catroot2 (as antigas ficam com ".old").'
            Action={
                Write-ResultadoReparo (Reset-WindowsUpdate)
            } }

        [pscustomobject]@{ Id='printqueue'; Cat='Reparo'; Rec=$false; Warn='Cancela todas as impressões que estão na fila.'
            Name='Destravar fila de impressão'
            Desc='Para quando um documento trava a fila e nada mais imprime. Reinicia o Spooler e limpa os trabalhos presos.'
            Action={
                Write-ResultadoReparo (Clear-FilaImpressao)
            } }

        [pscustomobject]@{ Id='timesync'; Cat='Reparo'; Rec=$false; Warn=''
            Name='Acertar o relógio'
            Desc='Sincroniza a hora com a internet ou com o servidor da empresa. Hora errada causa erro de certificado em sites e sistemas.'
            Action={
                if ((Get-Service w32time -ErrorAction SilentlyContinue).StartType -eq 'Disabled') { Set-Svc 'w32time' 'Manual' }
                Start-Service -Name w32time -ErrorAction SilentlyContinue
                $c = Invoke-Exe "$env:windir\System32\w32tm.exe" '/resync /force'
                if ($c -eq 0) { Write-TLog '  relógio sincronizado' 'OK' } else { Write-TLog "  w32tm terminou com código $c" 'ERRO' }
            } }

        [pscustomobject]@{ Id='audiostart'; Cat='Reparo'; Rec=$false; Warn=''
            Name='Iniciar o serviço de som'
            Desc='Para quando o PC fica sem som porque o serviço de áudio do Windows parou ou foi desligado.'
            Action={
                Write-ResultadoReparo (Start-ServicosAudio)
            } }

        [pscustomobject]@{ Id='iconcache'; Cat='Reparo'; Rec=$false; Warn='Vale depois de reiniciar.'
            Name='Reconstruir cache de ícones'
            Desc='Corrige ícones em branco, trocados ou que não atualizam na área de trabalho e no Explorador.'
            Action={
                $paths = @()
                foreach ($p in Get-ProfilePaths) { $paths += "$p\AppData\Local\IconCache.db", "$p\AppData\Local\Microsoft\Windows\Explorer\iconcache_*.db" }
                [void](Clear-PathContents $paths)
                [void](Invoke-Exe "$env:windir\System32\ie4uinit.exe" '-show')
                Write-TLog '  cache de ícones marcado para reconstrução' 'OK'
            } }
    )

    # ---- reparos que só dizem OK depois de conferir
    # A decisão fica nestas funções, com os comandos injetáveis, para os testes não tocarem no Windows.
    function New-ResultadoReparo([bool]$Ok, [string]$Mensagem) { [pscustomobject]@{ Ok = $Ok; Mensagem = $Mensagem } }

    function Write-ResultadoReparo($Resultado) {
        Write-TLog "  $($Resultado.Mensagem)" $(if ($Resultado.Ok) { 'OK' } else { 'ERRO' })
    }

    function Get-ResultadoSfc($Codigo) {
        $onde = 'Detalhes em C:\Windows\Logs\CBS\CBS.log'
        if ($null -ne $Codigo -and $Codigo -eq 0) { New-ResultadoReparo $true "SFC terminou sem pendências. $onde" }
        else { New-ResultadoReparo $false "SFC não conseguiu concluir (código $Codigo). $onde" }
    }

    function Reset-Rede {
        param([scriptblock]$Rodar = { param($a) Invoke-Exe "$env:windir\System32\netsh.exe" $a })
        $falhas = @(foreach ($a in 'winsock reset', 'int ip reset') {
            $c = & $Rodar $a
            if ($c -ne 0) { "netsh $a (código $c)" }
        })
        if ($falhas) { New-ResultadoReparo $false "a rede não foi resetada por completo: $($falhas -join ', ')" }
        else { New-ResultadoReparo $true 'pilha de rede resetada (reinicie o PC)' }
    }

    # Renomeia cada pasta para ".old". A cópia antiga só é apagada depois que a nova existe.
    function Reset-WindowsUpdate {
        param(
            [string[]]$Pastas = @("$env:windir\SoftwareDistribution", "$env:windir\System32\catroot2"),
            [scriptblock]$Parar = { param($s) Stop-Service -Name $s -Force -ErrorAction SilentlyContinue },
            [scriptblock]$Iniciar = { param($s)
                Start-Service -Name $s -ErrorAction SilentlyContinue
                (Get-Service -Name $s -ErrorAction SilentlyContinue).Status -eq 'Running' }
        )
        $svcs = 'wuauserv', 'bits', 'cryptsvc', 'msiserver'
        $falhas = @()
        try {
            foreach ($s in $svcs) { $null = & $Parar $s }
            foreach ($d in $Pastas) {
                try {
                    if (-not (Test-Path -LiteralPath $d)) { continue }
                    $leaf = Split-Path $d -Leaf
                    $aparte = $null
                    if (Test-Path -LiteralPath "$d.old") {
                        $aparte = "$d.old-" + [guid]::NewGuid().ToString('N').Substring(0, 8)
                        Rename-Item -LiteralPath "$d.old" -NewName (Split-Path $aparte -Leaf) -ErrorAction Stop
                    }
                    try { Rename-Item -LiteralPath $d -NewName "$leaf.old" -ErrorAction Stop }
                    catch {
                        if ($aparte) { Rename-Item -LiteralPath $aparte -NewName "$leaf.old" -ErrorAction SilentlyContinue }
                        throw
                    }
                    if ($aparte) { Remove-Item -LiteralPath $aparte -Recurse -Force -ErrorAction SilentlyContinue }
                    Write-TLog "  $d recriada"
                } catch { $falhas += "não foi possível renomear $d ($($_.Exception.Message))" }
            }
        } catch {
            $falhas += $_.Exception.Message
        } finally {
            foreach ($s in $svcs) {
                $voltou = try { [bool](& $Iniciar $s) } catch { $false }
                if (-not $voltou) { $falhas += "o serviço $s não voltou" }
            }
        }
        if ($falhas) { New-ResultadoReparo $false "Windows Update não foi resetado: $($falhas -join '; ')" }
        else { New-ResultadoReparo $true 'Windows Update resetado' }
    }

    function Clear-FilaImpressao {
        param(
            [string]$Pasta = "$env:windir\System32\spool\PRINTERS",
            [scriptblock]$Parar = { param($s) Stop-Service -Name $s -Force -ErrorAction SilentlyContinue },
            [scriptblock]$Iniciar = { param($s)
                Start-Service -Name $s -ErrorAction SilentlyContinue
                (Get-Service -Name $s -ErrorAction SilentlyContinue).Status -eq 'Running' }
        )
        $falhas = @()
        try {
            $null = & $Parar 'Spooler'
            [void](Clear-PathContents @($Pasta))
            # conferido com o serviço parado: depois de religado podem chegar impressões novas
            $presos = @(Get-ChildItem -LiteralPath $Pasta -Force -ErrorAction Stop).Count
            if ($presos) { $falhas += "$presos arquivo(s) continuam na fila" }
        } catch {
            $falhas += "não deu para limpar a fila ($($_.Exception.Message))"
        } finally {
            $voltou = try { [bool](& $Iniciar 'Spooler') } catch { $false }
            if (-not $voltou) { $falhas += 'o serviço de impressão não voltou' }
        }
        if ($falhas) { New-ResultadoReparo $false ($falhas -join '; ') }
        else { New-ResultadoReparo $true 'fila de impressão limpa' }
    }

    function Start-ServicosAudio {
        param([scriptblock]$Iniciar = { param($s)
            if ((Get-Service -Name $s -ErrorAction SilentlyContinue).StartType -eq 'Disabled') { Set-Svc $s 'Automatic' }
            Start-Service -Name $s -ErrorAction SilentlyContinue
            (Get-Service -Name $s -ErrorAction SilentlyContinue).Status -eq 'Running' })
        $parados = @(foreach ($s in 'AudioEndpointBuilder', 'Audiosrv') {
            $rodando = try { [bool](& $Iniciar $s) } catch { $false }
            if (-not $rodando) { $s }
        })
        if ($parados) { New-ResultadoReparo $false "serviço de som não iniciou: $($parados -join ', ')" }
        else { New-ResultadoReparo $true 'serviço de som rodando' }
    }
