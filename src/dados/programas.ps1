# [parte] Programas: instalados, catálogo, em uso e ao iniciar
    function Get-EntradasDesinstalacao {
        $u = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
        Get-ItemProperty "HKLM:\$u", "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*", (Resolve-UserPath "HKCU:\$u") -ErrorAction SilentlyContinue |
            Where-Object DisplayName
    }

    # Só diz como desinstalar; quem executa é a tela, depois de confirmar.
    function Get-ProgramasInstalados {
        param([object[]]$Entradas = @(Get-EntradasDesinstalacao))
        $vistos = @{}
        @(foreach ($e in $Entradas) {
            if (-not $e.DisplayName -or $e.SystemComponent -or $e.ParentKeyName -or $e.DisplayName -match 'Update for|Hotfix|Security Update|Steam App \d') { continue }
            if (-not ($e.UninstallString -or $e.QuietUninstallString) -or $vistos.ContainsKey($e.DisplayName)) { continue }
            $vistos[$e.DisplayName] = 1
            $bytes = if ($e.EstimatedSize) { [long]$e.EstimatedSize * 1KB } else { $null }
            @{
                Nome = $e.DisplayName; Marca = $null; Bytes = $bytes
                Tamanho = $(if ($bytes) { Format-TamanhoDados $bytes } else { $null })
                Icone = "$($e.DisplayIcon)"
                Desinstalar = @{
                    Comando = "$($e.UninstallString)"; Silencioso = "$($e.QuietUninstallString)"; Chave = "$($e.PSChildName)"
                    Msi = [bool]($e.WindowsInstaller -eq 1); DoUsuario = "$($e.PSPath)" -match 'HKEY_USERS|HKEY_CURRENT_USER'
                }
            }
        }) | Sort-Object { $_.Nome }
    }

    function Get-CatalogoDeProgramas {
        param([string[]]$Instalados)
        if (-not $PSBoundParameters.ContainsKey('Instalados')) { $Instalados = @(Get-EntradasDesinstalacao | ForEach-Object DisplayName) }
        foreach ($a in $AppCatalog) {
            @{ Id = $a.Id; Nome = $a.Name; Dica = $a.Desc; Categoria = $a.Cat; Winget = $a.Winget; Choco = $a.Choco; Source = $a.Source; Marca = $null; Marcado = $false
               Instalado = [bool]($a.Match -and @($Instalados -match $a.Match).Count) }
        }
    }

    # memória somada por programa; nada do Windows, de serviço ou sem caminho legível é oferecido para encerrar
    function Get-ProgramasEmUso {
        param([object[]]$Processos = @(Get-Process -ErrorAction SilentlyContinue), [int]$Maximo = 15)
        $sessao = (Get-Process -Id $PID).SessionId
        $windows = "$env:windir\*"
        $soma = @{}
        foreach ($p in $Processos) {
            if ($p.Id -eq 0 -or $p.Id -eq $PID) { continue }
            $nome = $p.ProcessName
            if (-not $soma[$nome]) { $soma[$nome] = @{ Processo = $nome; Bytes = [long]0; Caminho = $null; Descricao = $null; Encerravel = $true } }
            $s = $soma[$nome]
            $s.Bytes += [long]$p.WorkingSet64
            $caminho = $p.Path
            if (-not $caminho -or $caminho -like $windows -or $p.SessionId -ne $sessao -or $p.SessionId -eq 0 -or
                $ProtectedProcs -contains $nome.ToLower() -or (Get-GrupoProcesso $nome @()) -eq 'antivirus') { $s.Encerravel = $false }
            if (-not $s.Caminho -and $caminho) { $s.Caminho = $caminho; $s.Amostra = $p }
        }
        foreach ($s in $soma.Values | Sort-Object { $_.Bytes } -Descending | Select-Object -First $Maximo) {
            # a descrição do arquivo custa caro: só para os que vão para a tela
            $descricao = "$($s.Amostra.Description)".Trim()
            @{ Nome = $(if ($descricao) { $descricao } else { $s.Processo }); Processo = $s.Processo; Marca = $null; Caminho = $s.Caminho
               Bytes = $s.Bytes; Memoria = Format-TamanhoDados $s.Bytes; Encerravel = $s.Encerravel }
        }
    }

    function Get-ProgramasDeInicializacao {
        param([scriptblock]$Ler = { Get-StartupEntries })
        @(& $Ler | Where-Object { $_ } | ForEach-Object {
            @{ Nome = $_.Name -replace '\.(lnk|url|bat|cmd|exe)$'; Marca = $null; Ligado = [bool]$_.Enabled; Escopo = $_.Scope; Comando = $_.Command; Entrada = $_ }
        }) | Sort-Object { $_.Nome }
    }

    # só diz que mudou se a releitura mostrar
    function Set-Inicializacao {
        param([Parameter(Mandatory)]$Item, [Parameter(Mandatory)][bool]$Ligar,
              [scriptblock]$Gravar = { param($entrada, $ligar) Set-StartupEntry $entrada $ligar }, [scriptblock]$Ler = { Get-StartupEntries })
        $falha = $null
        try { $ErrorActionPreference = 'Stop'; $null = & $Gravar $Item.Entrada $Ligar } catch { $falha = $_.Exception.Message }
        $ErrorActionPreference = 'Continue'
        $agora = try { & $Ler | Where-Object { $_.Name -eq $Item.Entrada.Name -and $_.Approved -eq $Item.Entrada.Approved } | Select-Object -First 1 } catch { $null }
        if (-not $agora) { return @{ Resultado = 'naocomprovado'; Ligado = [bool]$Item.Ligado; Texto = 'Não deu para conferir se mudou' } }
        $ligado = [bool]$agora.Enabled
        if ($ligado -eq $Ligar) { return @{ Resultado = 'mudou'; Ligado = $ligado; Texto = $(if ($ligado) { 'Vai abrir com o Windows' } else { 'Não abre mais com o Windows' }) } }
        @{ Resultado = 'naomudou'; Ligado = $ligado; Texto = "Não mudou$(if ($falha) { ": $falha" } else { ' (pode precisar de administrador)' })" }
    }
