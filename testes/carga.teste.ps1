# Carga da biblioteca com o WMI parado: consultas e fontes simuladas; nada é gravado no PC

$semCim = { param($consulta, $argumento) @{ Ok = $false } }
function Fontes([hashtable]$Troca = @{}) {
    $f = @{
        Bateria = { $false }; Video = { 'AMD Radeon RX 580' }; Dominio = { $false }
        Usuario = { @{ Name = 'PC\pessoa'; Sid = 'S-1-5-21-1-2-3-1001' } }
        Perfil  = { param($sid) 'C:\Users\pessoa' }
    }
    foreach ($k in $Troca.Keys) { $f[$k] = $Troca[$k] }
    $f
}

Teste 'consulta CIM presa na carga e largada no limite, e as seguintes nem tentam' {
    $Global:CimMudo = $false
    $t = [Diagnostics.Stopwatch]::StartNew()
    Verdade (-not (Invoke-CimComLimite { Start-Sleep -Seconds 30 } -Segundos 1).Ok)
    Verdade (-not (Invoke-CimComLimite { 1 } -Segundos 5).Ok)
    Verdade ($t.Elapsed.TotalSeconds -lt 8)
    $Global:CimMudo = $false
    $r = Invoke-CimComLimite { param($x) $x + 1 } 41 -Segundos 10
    Verdade $r.Ok; Igual 42 $r.Dados
    Verdade (-not (Invoke-CimComLimite { throw 'x' } -Segundos 10).Ok)
    Verdade (-not $Global:CimMudo)
}

Teste 'sem WMI, os dados saem das fontes sem CIM' {
    $d = Get-DadosDoPc -Cim $semCim -SemCim (Fontes) -RegistroCarregado { $true }
    Verdade (-not $d.IsLaptop); Verdade $d.HasAmd; Verdade (-not $d.HasNvidia); Verdade (-not $d.IsDomain)
    Igual 'PC\pessoa' $d.SessionUser.Name
    Verdade (-not $d.UsuarioDesconhecido)
}

Teste 'dominio que nao da para saber vale como dominio; bateria desconhecida vale como notebook' {
    $d = Get-DadosDoPc -Cim $semCim -SemCim (Fontes @{ Dominio = { throw 'x' }; Bateria = { throw 'x' }; Video = { throw 'x' } })
    Verdade $d.IsDomain; Verdade $d.IsLaptop; Verdade (-not $d.HasNvidia); Verdade (-not $d.HasAmd)
}

Teste 'usuario da tela que nao da para saber fica marcado como desconhecido' {
    $d = Get-DadosDoPc -Cim $semCim -SemCim (Fontes @{ Usuario = { throw 'x' } })
    Verdade $d.UsuarioDesconhecido; Igual $null $d.SessionUser; Igual $null $d.UserHive
}

Teste 'ninguem logado de verdade continua como antes' {
    $d = Get-DadosDoPc -Cim $semCim -SemCim (Fontes @{ Usuario = { $null } })
    Verdade (-not $d.UsuarioDesconhecido); Igual $null $d.SessionUser
}

Teste 'outro usuario sem o registro carregado nao pode cair na conta de quem executa' {
    $d = Get-DadosDoPc -Cim $semCim -SemCim (Fontes) -RegistroCarregado { $false }
    Verdade $d.UsuarioDesconhecido; Igual $null $d.UserHive
    $d = Get-DadosDoPc -Cim $semCim -SemCim (Fontes) -RegistroCarregado { $true }
    Igual 'S-1-5-21-1-2-3-1001' $d.UserHive; Igual 'C:\Users\pessoa' $d.TargetProfile
}

Teste 'com o WMI respondendo vale o WMI, e as fontes sem CIM nem sao chamadas' {
    $cim = {
        param($consulta, $argumento)
        $q = "$consulta"
        $dados = if ($q -match 'Win32_Battery') { $true } elseif ($q -match 'Win32_VideoController') { 'NVIDIA GeForce' }
                 elseif ($q -match 'explorer') { @{ Usuario = [pscustomobject]@{ Name = 'D\a'; Sid = 'S-1-5-21-9-9-9-1' }; HaAlguem = $true } }
                 else { $true }
        @{ Ok = $true; Dados = $dados }
    }
    $nao = { throw 'não era para chamar' }
    $d = Get-DadosDoPc -Cim $cim -SemCim @{ Bateria = $nao; Video = $nao; Dominio = $nao; Usuario = $nao; Perfil = $nao } -RegistroCarregado { $false }
    Verdade $d.IsLaptop; Verdade $d.HasNvidia; Verdade $d.IsDomain; Igual 'D\a' $d.SessionUser.Name
}

# ---------------- usuário desconhecido: nada de usuário é gravado

function ComUsuarioDesconhecido([scriptblock]$Corpo) {
    $antes = $Global:UsuarioDesconhecido, $Global:UserHive
    $Global:UsuarioDesconhecido = $true; $Global:UserHive = $null
    try { & $Corpo } finally { $Global:UsuarioDesconhecido, $Global:UserHive = $antes }
}

Teste 'usuario desconhecido: HKCU nunca vira o registro de quem executa' {
    ComUsuarioDesconhecido {
        $p = Resolve-UserPath 'HKCU:\Software\x'
        Verdade ($p -notmatch '^HKCU:')
        Verdade (-not (Test-Path $p))
        Igual 'HKLM:\x' (Resolve-UserPath 'HKLM:\x')
        function New-ItemProperty { throw 'gravou' }
        function New-Item { throw 'gravou' }
        $erro = $null; try { Set-Reg 'HKCU:\Software\x' 'n' 1 } catch { $erro = $_.Exception.Message }
        Verdade ($erro -match 'quem está usando o PC')
    }
}

Teste 'usuario desconhecido: a tarefa de usuario se recusa inteira e a de maquina roda' {
    ComUsuarioDesconhecido {
        $script:rodou = @()
        $TTasks = @(
            [pscustomobject]@{ Id = 'u'; Cat = 'Ajustes'; Name = 'De usuário'; Action = { $script:rodou += 'u'; Set-Reg 'HKLM:\a' 'b' 1; Set-Reg 'HKCU:\a' 'b' 1 } }
            [pscustomobject]@{ Id = 'm'; Cat = 'Ajustes'; Name = 'Da máquina'; Action = { $script:rodou += 'm' } })
        function Write-Host { }
        function Set-Content { }
        function New-Item { }
        $r = @(Invoke-TTasks -Ids u, m -PassThru)
        Igual 'm' ($script:rodou -join ',')
        Verdade (-not $r[0].Ok)
        Verdade ($r[0].Mensagem -match 'quem está usando o PC')
        Verdade $r[1].Ok
    }
}

Teste 'usuario desconhecido: a chave sai como desconhecido, nunca desligado' {
    ComUsuarioDesconhecido {
        $r = Get-EstadoTarefa -Ids mouseaccel -Ler { @{ Existe = $false; Valor = $null } }
        Igual 'desconhecido' $r.Estado
        Verdade ($r.Motivo -match 'quem está usando o PC')
    }
}

Teste 'usuario desconhecido: inicializacao do usuario nao e listada nem gravada' {
    ComUsuarioDesconhecido {
        function New-ItemProperty { throw 'gravou' }
        function New-Item { throw 'gravou' }
        $e = [pscustomobject]@{ Name = 'x'; Approved = (Resolve-UserPath 'HKCU:\a') }
        $erro = $null; try { Set-StartupEntry $e $false } catch { $erro = $_.Exception.Message }
        Verdade ($erro -match 'quem está usando o PC')
        Verdade (-not @(Get-StartupEntries | Where-Object { $_.Scope -like 'Usuário*' }).Count)
    }
}

Teste 'usuario desconhecido: desfazer com itens de HKCU nao mexe e o registro continua valendo' {
    ComUsuarioDesconhecido {
        $f = Join-Path $env:TEMP "turbopc-carga-$([guid]::NewGuid().ToString('N')).json"
        [IO.File]::WriteAllText($f, '{"Date":"2026-01-01T10:00:00","Label":"x","Items":[{"T":"reg","P":"HKCU:\\a","N":"b","E":false}],"Notes":[],"Undone":null}')
        function New-ItemProperty { throw 'gravou' }
        function Remove-Item { throw 'apagou' }
        function Write-Host { }
        try {
            Undo-TRun -File $f
            Verdade (-not (Get-Content $f -Raw | ConvertFrom-Json).Undone)
        } finally { Microsoft.PowerShell.Management\Remove-Item -LiteralPath $f -Force }
    }
}
