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
                $inicio = Get-Date
                $c = Invoke-Exe "$env:windir\System32\sfc.exe" '/scannow'
                Write-ResultadoReparo (Get-ResultadoSfc $c (Get-LinhasSr -Inicio $inicio))
            } }

        [pscustomobject]@{ Id='dism'; Cat='Reparo'; Rec=$false; Warn='Precisa de internet e pode levar de 15 a 40 minutos.'
            Name='Reparar imagem do Windows (DISM)'
            Desc='Conserta a base que o SFC usa. Rode antes do SFC quando o SFC não conseguir corrigir.'
            Action={
                $inicio = Get-Date
                $c = Invoke-Exe "$env:windir\System32\dism.exe" '/Online /Cleanup-Image /RestoreHealth'
                Write-ResultadoReparo (Get-ResultadoDism $c (Get-LinhasDism -Inicio $inicio))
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
    # Situacao detalha o que aconteceu, para a correção escolher o que dizer; Nivel é o do log
    function New-ResultadoReparo([bool]$Ok, [string]$Mensagem, [string]$Situacao, [string]$Nivel) {
        if (-not $Nivel) { $Nivel = if ($Ok) { 'OK' } else { 'ERRO' } }
        [pscustomobject]@{ Ok = $Ok; Mensagem = $Mensagem; Situacao = $Situacao; Nivel = $Nivel }
    }

    function Write-ResultadoReparo($Resultado) {
        $Global:TResultadoReparo = $Resultado
        Write-TLog "  $($Resultado.Mensagem)" $Resultado.Nivel
    }

    # Linhas do CBS.log que casam com $Padrao, escritas desde $Inicio; o log é em inglês em qualquer idioma do Windows.
    # Não devolve nada se não der para ler tudo. Durante o reparo o CBS.log pode virar CbsPersist_<data>.log.
    # -Continuacao aceita linhas sem data (blocos de várias linhas), que valem a hora da última linha datada.
    function Get-LinhasCbs {
        param([Parameter(Mandatory)][datetime]$Inicio, [Parameter(Mandatory)][string]$Padrao,
              [string]$Pasta = "$env:windir\Logs\CBS", [switch]$Continuacao)
        try {
            # o log marca a hora sem os milissegundos
            $desde = $Inicio.AddTicks(-($Inicio.Ticks % [TimeSpan]::TicksPerSecond))
            $trocados = @(Get-ChildItem -LiteralPath $Pasta -Filter 'CbsPersist_*' -ErrorAction Stop |
                Where-Object { $_.LastWriteTime -ge $desde } | Sort-Object Name)
            # parte que já foi compactada não dá para ler: melhor não afirmar nada
            foreach ($cab in $trocados | Where-Object Extension -eq '.cab') {
                if (@($trocados.Name) -notcontains "$($cab.BaseName).log") { return }
            }
            $arquivos = @($trocados | Where-Object Extension -eq '.log' | ForEach-Object FullName) + (Join-Path $Pasta 'CBS.log')
            $linhas = New-Object Collections.ArrayList
            $data = New-Object Text.RegularExpressions.Regex '^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d),', 'Compiled'
            $hora = $null
            foreach ($a in $arquivos) {
                $fluxo = New-Object IO.FileStream $a, 'Open', 'Read', 'ReadWrite, Delete'
                $leitor = New-Object IO.StreamReader $fluxo
                try {
                    while ($null -ne ($l = $leitor.ReadLine())) {
                        $m = $data.Match($l)
                        if ($m.Success) { $hora = $m.Groups[1].Value }
                        if ($l -notmatch $Padrao -or -not ($m.Success -or ($Continuacao -and $hora))) { continue }
                        $quando = [datetime]::ParseExact($hora, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)
                        if ($quando -ge $desde) { [void]$linhas.Add($l) }
                    }
                } finally { $leitor.Dispose() }
            }
            $linhas
        } catch { Write-TLog "  não deu para ler o CBS.log ($($_.Exception.Message))" 'WARN' }
    }

    function Get-LinhasSr {
        param([Parameter(Mandatory)][datetime]$Inicio, [string]$Pasta = "$env:windir\Logs\CBS")
        Get-LinhasCbs -Inicio $Inicio -Pasta $Pasta -Padrao '\[SR\]'
    }

    # totais do resumo que o RestoreHealth grava no CBS.log
    function Get-LinhasDism {
        param([Parameter(Mandatory)][datetime]$Inicio, [string]$Pasta = "$env:windir\Logs\CBS")
        Get-LinhasCbs -Inicio $Inicio -Pasta $Pasta -Padrao 'Total (Detected|Repaired) Corruption' -Continuacao
    }

    # 3010 = terminou e pede reinício. Com 0, o que ele achou e consertou está no resumo do CBS.log.
    function Get-ResultadoDism($Codigo, [string[]]$Linhas) {
        if ($null -eq $Codigo -or $Codigo -notin 0, 3010) { return New-ResultadoReparo $false "DISM terminou com código $Codigo" naoconsertou }
        # vale o último resumo, e só completo
        $achados = $null; $consertados = $null
        foreach ($l in $Linhas) {
            if ($l -match 'Total Detected Corruption:\s*(\d+)') { $achados = [int]$Matches[1]; $consertados = $null }
            elseif ($l -match 'Total Repaired Corruption:\s*(\d+)') { $consertados = [int]$Matches[1] }
        }
        $sabe = $null -ne $achados -and $null -ne $consertados
        $reinicie = if ($Codigo -eq 3010) { ' Reinicie o PC.' }
        if ($sabe -and $consertados -lt $achados) {
            New-ResultadoReparo $false "DISM não consertou tudo: $achados problema(s) achado(s), $consertados consertado(s).$reinicie" naoconsertou
        }
        elseif ($Codigo -eq 3010) { New-ResultadoReparo $true 'DISM terminou e pede para reiniciar o PC' consertou }
        elseif (-not $sabe) { New-ResultadoReparo $true 'DISM terminou sem erro, mas não deu para confirmar se havia algo danificado' semconfirmar WARN }
        elseif ($achados) { New-ResultadoReparo $true 'DISM consertou a imagem do Windows (reinicie o PC)' consertou }
        else { New-ResultadoReparo $true 'A imagem do Windows está íntegra' intacto }
    }

    # nome do arquivo citado numa linha [SR], sem o caminho
    function Get-ArquivoSr([string]$Trecho, [switch]$Ultimo) {
        $aspas = [regex]::Matches($Trecho, '"([^"]+)"|''([^'']+)''')
        if ($aspas.Count) {
            $m = $aspas[$(if ($Ultimo) { $aspas.Count - 1 } else { 0 })]
            $nome = $m.Groups[1].Value + $m.Groups[2].Value
        } elseif ($Trecho -match 'file\s+(.+?)(\s+(from|by|of)\s|$)') { $nome = $Matches[1] }
        else { return }
        ($nome -split '\\')[-1]
    }

    # O código de saída do sfc.exe não é documentado: quem diz o que aconteceu é o CBS.log
    function Get-ResultadoSfc($Codigo, [string[]]$Linhas) {
        $onde = 'Detalhes em C:\Windows\Logs\CBS\CBS.log'
        if ($null -eq $Codigo -or $Codigo -ne 0) { return New-ResultadoReparo $false "SFC não conseguiu concluir (código $Codigo). $onde" }
        $sr = @($Linhas | Where-Object { $_ -match '\[SR\]' })
        if (-not $sr.Count) { return New-ResultadoReparo $false "não deu para confirmar o resultado do SFC. $onde" semconfirmar }
        $pendentes = @{}
        $consertos = 0
        foreach ($l in $sr) {
            $texto = ($l -split '\[SR\]\s*', 2)[1]
            if ($texto -match '^(Cannot repair member file|Could not reproject corrupted file)') {
                $nome = Get-ArquivoSr $texto
                if (-not $nome) { $nome = $texto }
                $pendentes[$nome] = $true
            } elseif ($texto -match '^(Repairing|Repaired)\b' -and $texto -notmatch '^Repairing \d+ components') {
                $consertos++
                $nome = Get-ArquivoSr $texto -Ultimo
                if ($nome) { $pendentes.Remove($nome) }
            }
        }
        if ($pendentes.Count) { New-ResultadoReparo $false "SFC achou arquivos danificados e não conseguiu consertar. $onde" naoconsertou }
        elseif ($consertos) { New-ResultadoReparo $true 'SFC consertou arquivos do Windows (reinicie o PC)' consertou }
        else { New-ResultadoReparo $true 'Os arquivos do Windows estão íntegros' intacto }
    }

    # O "int ip reset" costuma devolver 1 por causa de uma chave protegida, mas aplica o resto
    function Reset-Rede {
        param([scriptblock]$Rodar = { param($a) Invoke-Exe "$env:windir\System32\netsh.exe" $a })
        $winsock = & $Rodar 'winsock reset'
        $ip = & $Rodar 'int ip reset'
        if ($winsock -ne 0) {
            $resto = if ($ip -eq 0) { '; o resto foi aplicado, é necessário reiniciar o PC' } else { " e o int ip também não (código $ip)" }
            New-ResultadoReparo $false "o winsock não foi resetado (código $winsock)$resto"
        }
        elseif ($ip -ne 0) { New-ResultadoReparo $true 'rede refeita em parte; reinicie e verifique de novo' parcial WARN }
        else { New-ResultadoReparo $true 'pilha de rede resetada (reinicie o PC)' }
    }

    # Renomeia cada pasta para ".old". A cópia antiga só é apagada depois que a nova existe.
    function Reset-WindowsUpdate {
        param(
            [string[]]$Pastas = @("$env:windir\SoftwareDistribution", "$env:windir\System32\catroot2"),
            [scriptblock]$Parar = { param($s) Stop-Service -Name $s -Force -ErrorAction SilentlyContinue },
            [scriptblock]$Iniciar = { param($s)
                Start-Service -Name $s -ErrorAction SilentlyContinue
                (Get-Service -Name $s -ErrorAction SilentlyContinue).Status -eq 'Running' },
            [scriptblock]$Estado = { param($s)
                $servico = Get-Service -Name $s -ErrorAction SilentlyContinue
                @{ Rodando = $servico.Status -eq 'Running'; Desativado = $servico.StartType -eq 'Disabled' } }
        )
        $svcs = 'wuauserv', 'bits', 'cryptsvc', 'msiserver'
        $antes = @{}
        foreach ($s in $svcs) {
            try { $antes[$s] = & $Estado $s }
            catch { return New-ResultadoReparo $false "não deu para ler o serviço $s; nada foi alterado" }
            if ($antes[$s].Desativado) { return New-ResultadoReparo $false "o Windows Update está desativado (serviço $s); nada foi alterado" }
        }
        $falhas = @()
        $trocadas = 0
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
                    $trocadas++
                    Write-TLog "  $d recriada"
                } catch { $falhas += "não foi possível renomear $d ($($_.Exception.Message))" }
            }
        } catch {
            $falhas += $_.Exception.Message
        } finally {
            foreach ($s in $svcs) {
                $voltou = try { [bool](& $Iniciar $s) } catch { $false }
                # o que já estava parado pode ficar assim: o Windows liga quando precisa
                if (-not $voltou -and $antes[$s].Rodando) { $falhas += "o serviço $s não voltou" }
            }
        }
        if ($falhas) {
            $resumo = if ($trocadas) { 'Windows Update foi refeito só em parte' } else { 'Windows Update não foi resetado' }
            New-ResultadoReparo $false "${resumo}: $($falhas -join '; ')"
        }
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
