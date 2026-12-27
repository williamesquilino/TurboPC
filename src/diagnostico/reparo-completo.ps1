# [parte] Reparo completo do Windows: saúde do disco, ponto de restauração, chkdsk, DISM e SFC
# ---------------------------------------------------------------- reparo completo
# Precisa da biblioteca de tarefas e do motor já carregados. As etapas são injetáveis para os testes.
$ReparoLibrary = {
    $Global:EtapasReparo = [ordered]@{
        saude  = 'Saúde do disco'
        ponto  = 'Ponto de restauração'
        chkdsk = 'Verificação do disco (chkdsk)'
        dism   = 'Imagem do Windows (DISM)'
        sfc    = 'Arquivos do sistema (SFC)'
    }

    # saude devolve o resultado da verificação "disco"; as demais devolvem @{Ok;Mensagem;Situacao;Reiniciar}
    function Get-EtapasPadrao {
        @{
            saude  = { Invoke-Verificacoes -Ids disco }
            ponto  = {
                New-TRestorePoint
                # a função só registra no log: confere se existe um ponto das últimas 24 h
                $ultimo = Get-ComputerRestorePoint -ErrorAction SilentlyContinue |
                    ForEach-Object { $_.ConvertToDateTime($_.CreationTime) } | Sort-Object -Descending | Select-Object -First 1
                @{ Ok = [bool]($ultimo -and ((Get-Date) - $ultimo).TotalHours -lt 24); Mensagem = 'não foi possível criar o ponto de restauração' }
            }
            chkdsk = { Invoke-TTasks -Ids chkdsk -PassThru -Label 'Reparo completo: chkdsk' }
            dism   = { Invoke-TTasks -Ids dism -PassThru -Label 'Reparo completo: DISM' }
            sfc    = { Invoke-TTasks -Ids sfc -PassThru -Label 'Reparo completo: SFC' }
            # não é etapa: só decide se o aviso da chave de recuperação entra no fim
            bitlocker = { Get-EstadoBitLocker; Close-SessaoWmi }
        }
    }

    # $Controle.Parar = $true interrompe entre etapas, nunca no meio de uma.
    # $AoMudar recebe ($id, $fase, $etapa), com fase 'inicio' ou 'fim'.
    function Invoke-ReparoCompleto {
        param([hashtable]$Etapas, [hashtable]$Controle, [scriptblock]$AoMudar)
        if (-not $Etapas) { $Etapas = Get-EtapasPadrao }
        # ou todas simuladas, ou todas de verdade: nunca completa um conjunto parcial com o reparo real
        $faltam = @($Global:EtapasReparo.Keys | Where-Object { -not $Etapas[$_] })
        if ($faltam) { throw "Etapas sem ação: $($faltam -join ', ')" }

        $feitas = New-Object Collections.ArrayList
        $avisar = {
            param($id, $fase, $etapa)
            if ($AoMudar) { try { $null = & $AoMudar $id $fase $etapa } catch { Write-Warning "AoMudar: $($_.Exception.Message)" } }
        }
        $discoRuim = $false; $parado = $false; $reiniciar = $false; $avisoSaude = $false; $dismSemConfirmar = $false

        foreach ($id in $Global:EtapasReparo.Keys) {
            if (-not $discoRuim -and $Controle -and $Controle.Parar) { $parado = $true }
            $etapa = @{ Id = $id; Estado = 'pulado'; Texto = 'Não foi feito'; Minutos = 0 }
            if (-not $discoRuim -and -not $parado) {
                & $avisar $id 'inicio' $null
                $relogio = [Diagnostics.Stopwatch]::StartNew()
                try { $r = @(& $Etapas[$id]) | Where-Object { $_.Estado -or $null -ne $_.Ok } | Select-Object -Last 1 }
                catch { $r = @{ Ok = $false; Mensagem = $_.Exception.Message } }
                $etapa.Minutos = [math]::Round($relogio.Elapsed.TotalMinutes, 1)

                if ($id -eq 'saude') {
                    if ($r.Estado -eq 'urgente') { $discoRuim = $true; $etapa.Estado = 'falhou'; $etapa.Texto = $r.Texto }
                    elseif ($r.Estado -in 'certo', 'atencao') { $etapa.Estado = 'feito'; $etapa.Texto = $r.Texto }
                    else { $avisoSaude = $true; $etapa.Texto = 'Não deu para conferir a saúde do disco' }
                }
                elseif ($id -eq 'sfc') {
                    # sem a confirmação do CBS.log não é sucesso
                    if ($r.Ok -and $r.Situacao -eq 'consertou') {
                        $etapa.Estado = 'consertou'
                        if ($false -ne $r.Reiniciar) { $reiniciar = $true }
                    }
                    elseif ($r.Ok -and $r.Situacao -eq 'intacto') { $etapa.Estado = 'feito' }
                    else { $etapa.Estado = 'falhou' }
                    $etapa.Texto = if ($r.Mensagem) { $r.Mensagem } else { 'não deu para confirmar o resultado do SFC' }
                }
                elseif ($id -eq 'dism' -and $r.Ok) {
                    $etapa.Texto = if ($r.Mensagem) { $r.Mensagem } else { 'Concluído' }
                    if ($r.Situacao -eq 'consertou') { $etapa.Estado = 'consertou'; $reiniciar = $true }
                    else {
                        $etapa.Estado = 'feito'
                        if ($r.Situacao -ne 'intacto') { $dismSemConfirmar = $true }
                    }
                }
                elseif ($r.Ok) { $etapa.Estado = 'feito'; $etapa.Texto = 'Concluído' }
                else { $etapa.Estado = 'falhou'; $etapa.Texto = if ($r.Mensagem) { $r.Mensagem } else { 'não terminou' } }
            }
            [void]$feitas.Add($etapa)
            & $avisar $id 'fim' $etapa
        }

        $estado = @{}
        foreach ($e in $feitas) { $estado[$e.Id] = $e.Estado }
        $consertou = $estado.sfc -eq 'consertou'
        $proximo = @()
        $resultado =
            if ($discoRuim) {
                $proximo += 'Faça backup dos arquivos agora e leve o PC a um técnico. Nenhum reparo foi feito.'
                'discoruim'
            } elseif ($parado) {
                $proximo += 'Rode o reparo de novo para fazer as etapas que faltaram.'
                'interrompido'
            } elseif ('falhou' -in $estado.chkdsk, $estado.dism, $estado.sfc) {
                if ($estado.chkdsk -eq 'falhou') { $proximo += "Abra o Prompt como administrador, rode 'chkdsk C: /f' e reinicie o PC." }
                if ($estado.dism -eq 'falhou') { $proximo += 'Confira a internet e rode o reparo de novo.' }
                elseif ($estado.sfc -eq 'falhou') { $proximo += 'Reinicie o PC e rode o reparo de novo.' }
                if ($consertou) { $proximo += 'Reinicie o PC: o SFC consertou parte dos arquivos.' }
                'naoconsertou'
            } elseif ($reiniciar) {
                $proximo += 'Reinicie o PC para terminar o conserto.'
                'reiniciar'
            } elseif ($dismSemConfirmar) {
                # sem saber o que o DISM fez não dá para dizer "nada errado"
                $proximo += 'Não deu para confirmar o resultado do DISM: veja o CBS.log ou rode o reparo de novo.'
                'naoconsertou'
            } elseif ($consertou) { 'consertado' }
            else {
                $proximo += 'Se o problema continuar, a causa é outra: veja memória, temperatura e drivers.'
                'nadaerrado'
            }
        if ($avisoSaude) { $proximo += 'Não deu para conferir a saúde do disco: faça backup por garantia.' }
        if ($Etapas.bitlocker) {
            $bl = try { @(& $Etapas.bitlocker) | Select-Object -Last 1 } catch {}
            if ($bl.Estado -eq 'ligado') { $proximo += $Global:AvisoBitLocker }
        }
        @{ Resultado = $resultado; Etapas = @($feitas); Proximo = ($proximo -join ' ') }
    }
}

. $ReparoLibrary
