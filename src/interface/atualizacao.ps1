# [parte] Atualização pelas releases do GitHub, sem janela
# ---------------------------------------------------------------- atualização (releases do GitHub)
# O GitHub Actions publica os .exe a cada tag de versão.
$UpdateRepo = 'williamesquilino/TurboPC'

$updateWorker = {
    param($sync, $Repo)
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $rel = Invoke-RestMethod "https://api.github.com/repos/$Repo/releases/latest" -UseBasicParsing -TimeoutSec 20 -Headers @{ 'User-Agent' = 'TurboPC' }
        $sync.UpdateInfo = [pscustomobject]@{
            Version = ($rel.tag_name -replace '^v', ''); Notes = "$($rel.body)"; Url = $rel.html_url
            Assets = @($rel.assets | ForEach-Object { [pscustomobject]@{ Name = $_.name; Url = $_.browser_download_url; Size = [int64]$_.size; Digest = "$($_.digest)" } })
        }
    } catch {
        $sync.UpdateError = $_.Exception.Message
    } finally {
        $sync.UpdateDone = $true
    }
}

function Test-VersaoNova($Info, [string]$Atual) {
    try { [version]$Info.Version -gt [version]$Atual } catch { $false }
}

# Baixa os .exe novos (conferindo o SHA-256 publicado pelo GitHub) e troca os que estão na pasta.
# O Windows deixa renomear um .exe em uso: o atual vira .old e é apagado na próxima abertura.
function Install-Atualizacao {
    param([Parameter(Mandatory)]$Info, [Parameter(Mandatory)][string]$Pasta,
          [scriptblock]$Baixar = { param($url, $destino) Invoke-WebRequest -Uri $url -OutFile $destino -UseBasicParsing -TimeoutSec 120 -Headers @{ 'User-Agent' = 'TurboPC' } })
    $alvos = @(Get-ChildItem -LiteralPath $Pasta -Filter 'TurboPC*.exe' -ErrorAction SilentlyContinue | Where-Object { @($Info.Assets.Name) -contains $_.Name })
    if (-not $alvos) { return @{ Trocados = @(); Erro = 'nenhum .exe do TurboPC desta versão está na pasta' } }
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        foreach ($t in $alvos) {
            $a = $Info.Assets | Where-Object Name -eq $t.Name | Select-Object -First 1
            $novo = "$($t.FullName).new"
            & $Baixar $a.Url $novo
            if ($a.Digest -match '^sha256:([0-9a-fA-F]{64})$' -and (Get-FileHash -LiteralPath $novo -Algorithm SHA256).Hash -ne $Matches[1].ToUpper()) {
                throw "o arquivo $($t.Name) chegou diferente do publicado (SHA-256 não confere)"
            }
        }
        # só troca depois de todos terem chegado
        foreach ($t in $alvos) {
            Remove-Item -LiteralPath "$($t.FullName).old" -Force -ErrorAction SilentlyContinue
            Rename-Item -LiteralPath $t.FullName -NewName "$($t.Name).old" -ErrorAction Stop
            Rename-Item -LiteralPath "$($t.FullName).new" -NewName $t.Name -ErrorAction Stop
        }
    } catch {
        foreach ($t in $alvos) { Remove-Item -LiteralPath "$($t.FullName).new" -Force -ErrorAction SilentlyContinue }
        return @{ Trocados = @(); Erro = $_.Exception.Message }
    }
    @{ Trocados = @($alvos | ForEach-Object Name); Erro = $null }
}

function Remove-SobraDeAtualizacao([string]$Pasta) {
    Remove-Item -Path (Join-Path $Pasta 'TurboPC*.exe.old') -Force -ErrorAction SilentlyContinue
}

function Find-VersaoPublicada {
    $resposta = @{}
    $null = & $updateWorker $resposta $UpdateRepo
    $resposta.UpdateInfo
}

# -Atualizar: devolve o código de saída
function Invoke-ModoAtualizar {
    param([string]$Atual, [string]$Pasta, [bool]$Compilado, [scriptblock]$Procurar = { Find-VersaoPublicada }, [scriptblock]$Baixar)
    $info = & $Procurar
    if (-not $info) { Write-Host 'Não deu para procurar atualização. Confira a internet.'; return 1 }
    if (-not (Test-VersaoNova $info $Atual)) { Write-Host "Você já está na versão mais nova ($Atual)."; return 0 }
    if (-not $Compilado) { Write-Host "Tem a versão $($info.Version): baixe em $($info.Url)"; return 0 }
    $p = @{ Info = $info; Pasta = $Pasta }
    if ($Baixar) { $p.Baixar = $Baixar }
    $r = Install-Atualizacao @p
    if ($r.Erro) { Write-Host "A atualização não foi feita: $($r.Erro)"; return 1 }
    Write-Host "Atualizado para a versão $($info.Version)."
    0
}
