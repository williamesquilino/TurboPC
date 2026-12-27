# [parte] Mudanças que só a 2.0 faz (desinstalar e encerrar). Rodam na thread de trabalho, depois da confirmação.
$AcoesLibrary = {

    # Como rodar o desinstalador; $null quando a tela deve mandar a pessoa para o Windows.
    # Programa "só deste usuário" nunca roda daqui: o comando dele pode ser trocado sem administrador, e aqui há um.
    function Get-ComandoDeDesinstalacao($Como) {
        if (-not $Como -or $Como.DoUsuario) { return }
        if ($Como.Msi -and $Como.Chave -match '^\{[0-9A-Fa-f-]{36}\}$') {
            return @{ Arquivo = "$env:windir\System32\msiexec.exe"; Argumentos = "/x $($Como.Chave) /norestart" }
        }
        $linha = if ($Como.Silencioso) { $Como.Silencioso } else { $Como.Comando }
        if ($linha -match '^\s*"([^"]+)"\s*(.*)$' -or $linha -match '^\s*(.+?\.exe)(?:\s+(.*))?$') {
            return @{ Arquivo = $Matches[1]; Argumentos = "$($Matches[2])" }
        }
    }

    function Invoke-Desinstalacao($Comando) {
        $p = @{ FilePath = $Comando.Arquivo; Wait = $true }
        if ($Comando.Argumentos) { $p.ArgumentList = $Comando.Argumentos }
        Start-Process @p -ErrorAction Stop
    }

    # Só os processos desta sessão e de fora da pasta do Windows; devolve quantos continuam abertos
    function Invoke-Encerramento {
        param([Parameter(Mandatory)][string]$Processo,
              [scriptblock]$Ler = { param($n) Get-Process -Name $n -ErrorAction SilentlyContinue },
              [scriptblock]$Parar = { param($p) Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue })
        $sessao = (Get-Process -Id $PID).SessionId
        $meus = { @(& $Ler $Processo | Where-Object { $_.Id -ne $PID -and $_.SessionId -eq $sessao -and $_.Path -and $_.Path -notlike "$env:windir\*" }) }
        foreach ($p in & $meus) { & $Parar $p }
        Start-Sleep -Milliseconds 600
        @(& $meus).Count
    }
}
. $AcoesLibrary
