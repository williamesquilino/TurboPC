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

# Os .exe desta pasta que a release também publica
function Get-AlvosDaAtualizacao($Info, [string]$Pasta) {
    @(Get-ChildItem -LiteralPath $Pasta -Filter 'TurboPC*.exe' -ErrorAction SilentlyContinue | Where-Object { @($Info.Assets.Name) -contains $_.Name })
}

# Baixa, confere o SHA-256 e troca os arquivos, sem tocar em tela nenhuma. Falhou: os atuais continuam.
function Update-Executaveis {
    param($Info, [object[]]$Alvos,
          [scriptblock]$Baixar = { param($url, $destino) Invoke-WebRequest -Uri $url -OutFile $destino -UseBasicParsing -TimeoutSec 120 -Headers @{ 'User-Agent' = 'TurboPC' } })
    $done = @()
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        foreach ($t in $Alvos) {
            $a = $Info.Assets | Where-Object Name -eq $t.Name | Select-Object -First 1
            $new = "$($t.FullName).new"
            $null = & $Baixar $a.Url $new
            if ($a.Digest -match '^sha256:([0-9a-fA-F]{64})$' -and (Get-FileHash -LiteralPath $new -Algorithm SHA256).Hash -ne $Matches[1].ToUpper()) {
                throw "o arquivo $($t.Name) chegou diferente do publicado (SHA-256 não confere)"
            }
            $done += $t
        }
        foreach ($t in $done) {
            Remove-Item -LiteralPath "$($t.FullName).old" -Force -ErrorAction SilentlyContinue
            Rename-Item -LiteralPath $t.FullName -NewName "$($t.Name).old" -ErrorAction Stop
            Rename-Item -LiteralPath "$($t.FullName).new" -NewName $t.Name -ErrorAction Stop
        }
        @{ Ok = $true; Trocados = $done.Count }
    } catch {
        $motivo = $_.Exception.Message
        # parou no meio da troca: o antigo volta para o lugar
        foreach ($t in $done) {
            if (-not (Test-Path -LiteralPath $t.FullName) -and (Test-Path -LiteralPath "$($t.FullName).old")) { Rename-Item -LiteralPath "$($t.FullName).old" -NewName $t.Name -ErrorAction SilentlyContinue }
        }
        foreach ($t in $Alvos) { Remove-Item -LiteralPath "$($t.FullName).new" -Force -ErrorAction SilentlyContinue }
        @{ Ok = $false; Texto = $motivo }
    }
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
    $alvos = @(Get-AlvosDaAtualizacao $info $Pasta)
    if (-not $alvos) { Write-Host 'Nenhum .exe do TurboPC desta versão está na pasta.'; return 1 }
    $mais = @{}
    if ($Baixar) { $mais.Baixar = $Baixar }
    $r = Update-Executaveis $info $alvos @mais
    if (-not $r.Ok) { Write-Host "A atualização não foi feita: $($r.Texto)"; return 1 }
    Write-Host "Atualizado para a versão $($info.Version)."
    0
}
