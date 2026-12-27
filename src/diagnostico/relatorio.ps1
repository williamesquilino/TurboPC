# [parte] Relatório HTML do diagnóstico e código de saída do -Verificar
# ---------------------------------------------------------------- relatório do diagnóstico
$RelatorioLibrary = {
    # 1 (há problema) vence 2 (algo não verificado); sem nenhum resultado também é 2
    function Get-CodigoSaida([object[]]$Resultados) {
        $estados = @($Resultados | ForEach-Object { $_.Estado })
        if ($estados -contains 'urgente' -or $estados -contains 'atencao') { 1 }
        elseif (-not $estados.Count -or $estados -contains 'naoverificado') { 2 }
        else { 0 }
    }

    # O relatório é entregue a outras pessoas: sai sem pasta de usuário, caminho de rede, conta e nome do PC
    function Remove-DadoPessoal([string]$Texto) {
        $t = $Texto -replace '(?i)[A-Z]:\\(Users|Usuários|Documents and Settings)\\[^\\\r\n"'']+', '%USERPROFILE%'
        $t = $t -replace '\\\\[^\\\s"'']+(\\[^\\\s"'']+)+', '\\(rede)'
        foreach ($conta in "$env:USERDOMAIN\$env:USERNAME", "$env:COMPUTERNAME\$env:USERNAME") { $t = $t -replace [regex]::Escape($conta), '(conta)' }
        if ($env:COMPUTERNAME) { $t = $t -replace "(?i)\b$([regex]::Escape($env:COMPUTERNAME))\b", '(este PC)' }
        $t
    }

    function ConvertTo-TextoHtml($Valor) { [Net.WebUtility]::HtmlEncode((Remove-DadoPessoal "$Valor")) }

    # causas com o que fazer, e os números medidos: servem ao técnico mesmo quando nenhuma causa aparece
    function Get-HtmlLentidao([Collections.IDictionary]$Dados) {
        $m = $Dados.Medicao
        $h = New-Object Text.StringBuilder
        foreach ($c in $Dados.Causas) {
            $certeza = if ($c.Confianca -eq 'provavel') { 'provável' } else { 'possível' }
            $passos = ($c.Sugestoes | ForEach-Object { "<div>$(ConvertTo-TextoHtml $_)</div>" }) -join ''
            [void]$h.Append("<h2>O que fazer: $(ConvertTo-TextoHtml $c.Texto) ($certeza)</h2>$passos")
        }
        $n = { param($v, $u) if ($null -eq $v) { 'não medido' } else { "$v$u" } }
        $linhas = [ordered]@{
            'Processador'            = "média $(& $n $m.Cpu.Media '%'), pico $(& $n $m.Cpu.Pico '%')"
            'Velocidade sob carga'   = if ($null -eq $m.Velocidade.SobCarga) { 'não medida (só com o processador acima de 50%)' } else { "$($m.Velocidade.SobCarga)% da base" }
            'Drivers e interrupções' = "$(& $n $m.Cpu.Dpc '%') e $(& $n $m.Cpu.Interrupcao '%')"
            'Resposta do disco'      = "leitura $(& $n $m.Disco.LeituraMs ' ms'), gravação $(& $n $m.Disco.GravacaoMs ' ms'), sustentada $(& $n $m.Disco.SustentadoMs ' ms')"
            'Disco ocupado'          = & $n $m.Disco.Uso '%'
            'Memória livre'          = "$(& $n $m.Memoria.LivreMB ' MB') de $(& $n $m.Memoria.TotalMB ' MB')"
            'Erros de disco (7 dias)' = & $n $m.Eventos.Disco ''
            'Avisos de processador limitado (7 dias)' = & $n $m.Eventos.LimiteCpu ''
            'Antivírus ativos'       = & $n $m.Antivirus ''
        }
        [void]$h.Append("<h2>Medição de $($m.Segundos) segundos</h2><table>")
        foreach ($k in $linhas.Keys) { [void]$h.Append("<tr><th>$(ConvertTo-TextoHtml $k)</th><td>$(ConvertTo-TextoHtml $linhas[$k])</td></tr>") }
        [void]$h.Append('</table>')
        if ($m.Processos) {
            [void]$h.Append('<h2>Programas que mais pesaram</h2><table><tr><th>Programa</th><th>Processador</th><th>Memória</th></tr>')
            $porCpu = @($m.Processos | Sort-Object { $_.Cpu } -Descending | Select-Object -First 10)
            $porMemoria = @($m.Processos | Sort-Object { $_.MemoriaMB } -Descending | Select-Object -First 5 | Where-Object { $porCpu -notcontains $_ })
            foreach ($p in $porCpu + $porMemoria) {
                $extra = @(@($p.Servicos | Where-Object { $_ }) + @($p.Grupo | Where-Object { $_ })) -join ', '
                $nomeP = if ($extra) { "$($p.Nome) ($extra)" } else { $p.Nome }
                [void]$h.Append("<tr><td>$(ConvertTo-TextoHtml $nomeP)</td><td>$($p.Cpu)%</td><td>$($p.MemoriaMB) MB</td></tr>")
            }
            [void]$h.Append('</table>')
        }
        $mudancas = @($m.Mudancas | Where-Object { $_ } | Select-Object -First 15)
        if ($mudancas.Count) {
            [void]$h.Append('<h2>O que mudou nos últimos 7 dias</h2><table>')
            foreach ($x in $mudancas) { [void]$h.Append("<tr><td>$($x.Data.ToString('dd/MM', [Globalization.CultureInfo]::InvariantCulture))</td><td>$(ConvertTo-TextoHtml $x.Tipo)</td><td>$(ConvertTo-TextoHtml $x.Nome)</td></tr>") }
            [void]$h.Append('</table>')
        }
        $h.ToString()
    }

    function New-RelatorioHtml {
        param([object[]]$Resultados, [object[]]$Antes, [object[]]$Correcoes,
              [Collections.IDictionary]$Reparo, [Collections.IDictionary]$Pc)

        $estados = @{ urgente = 'Urgente'; atencao = 'Atenção'; naoverificado = 'Não verificado'; certo = 'Certo'; naoaplica = 'Não se aplica' }
        $motivos = @{ tempo = 'demorou demais para responder'; permissao = 'sem permissão (rode como administrador)'; cancelado = 'verificação cancelada'; erro = 'erro na leitura' }
        $nome = {
            param($id)
            $v = $Global:Verificacoes | Where-Object { $_.Id -eq $id } | Select-Object -First 1
            if ($v) { $v.Nome } elseif ($id -eq 'wmi') { 'Windows (WMI)' } else { $id }
        }
        $item = {
            param($r)
            $extra = ''
            if ($r.Estado -eq 'naoverificado') {
                $porque = $motivos["$($r.Motivo)"]
                if (-not $porque) { $porque = 'erro na leitura' }
                $extra += "<div class='d'>Motivo: $(ConvertTo-TextoHtml $porque)</div>"
            }
            if ($r.Detalhe) { $extra += "<div class='d'>$((ConvertTo-TextoHtml $r.Detalhe) -replace '(&#13;)?(&#10;|\r?\n)', '<br>')</div>" }
            # não achar a causa não é o mesmo que estar tudo certo
            $rotulo = if ($r.Dados.SemCausa) { 'Sem resposta' } else { $estados[$r.Estado] }
            $classe = if ($r.Dados.SemCausa) { 'naoverificado' } else { $r.Estado }
            "<li class='$classe'><span class='e'>$rotulo</span><div><b>$(ConvertTo-TextoHtml (& $nome $r.Id))</b><div>$(ConvertTo-TextoHtml $r.Texto)</div>$extra</div></li>"
        }

        $Resultados = @(Add-AchadoWmi -Resultados $Resultados)
        $corpo = New-Object Text.StringBuilder
        $resumo = Get-Resumo $Resultados
        $frase = if ($resumo.TudoCerto) { 'Tudo certo' } else {
            @(
                if ($resumo.Urgentes.Count) { "Urgente: $($resumo.Urgentes.Count)" }
                if ($resumo.Atencoes.Count) { "Atenção: $($resumo.Atencoes.Count)" }
                if ($resumo.NaoVerificados.Count) { "Não verificado: $($resumo.NaoVerificados.Count)" }
                "Certo: $($resumo.Certos.Count)"
            ) -join ' · '
        }
        [void]$corpo.Append("<p class='resumo'>$(ConvertTo-TextoHtml $frase)</p>")

        # quem pediu a medição quer ver a resposta primeiro
        $lentidao = $Resultados | Where-Object { $_.Id -eq 'lentidao' -and $_.Dados.Medicao } | Select-Object -First 1
        if ($lentidao) { [void]$corpo.Append("<h2>Por que está lento</h2><ul>$(& $item $lentidao)</ul>$(Get-HtmlLentidao $lentidao.Dados)") }

        if ($Pc.Count) {
            [void]$corpo.Append('<h2>Este computador</h2><table>')
            foreach ($k in $Pc.Keys) { [void]$corpo.Append("<tr><th>$(ConvertTo-TextoHtml $k)</th><td>$(ConvertTo-TextoHtml $Pc[$k])</td></tr>") }
            [void]$corpo.Append('</table>')
        }

        foreach ($grupo in @(
            @('Problemas encontrados', @('urgente', 'atencao')), @('Não verificado', @('naoverificado')),
            @('Sem problema', @('certo')), @('Não se aplica', @('naoaplica')))) {
            $lista = @($resumo.Ordenados | Where-Object { $grupo[1] -contains $_.Estado -and -not ($lentidao -and $_.Id -eq 'lentidao') })
            if ($lista.Count) { [void]$corpo.Append("<h2>$($grupo[0])</h2><ul>$(($lista | ForEach-Object { & $item $_ }) -join '')</ul>") }
        }

        if ($Antes) {
            [void]$corpo.Append('<h2>Antes e depois</h2><table><tr><th>Verificação</th><th>Antes</th><th>Depois</th></tr>')
            foreach ($a in $Antes) {
                $d = $Resultados | Where-Object { $_.Id -eq $a.Id } | Select-Object -First 1
                $depois = if ($d) { "$($estados[$d.Estado]): $($d.Texto)" } else { 'não verificado de novo' }
                [void]$corpo.Append("<tr><td>$(ConvertTo-TextoHtml (& $nome $a.Id))</td><td>$(ConvertTo-TextoHtml "$($estados[$a.Estado]): $($a.Texto)")</td><td>$(ConvertTo-TextoHtml $depois)</td></tr>")
            }
            [void]$corpo.Append('</table>')
        }

        if ($Correcoes) {
            $saiu = @{ resolvido = 'Resolvido'; naoresolveu = 'Não resolveu'; reiniciar = 'Falta reiniciar'; faltatestar = 'Aplicado, falta testar'; aberto = 'Aberto' }
            [void]$corpo.Append('<h2>Correções aplicadas</h2><table><tr><th>Correção</th><th>Resultado</th><th>O que aconteceu</th><th>Próximo passo</th></tr>')
            foreach ($c in $Correcoes) {
                $cat = $Global:Correcoes | Where-Object { $_.Id -eq $c.Id } | Select-Object -First 1
                $titulo = if ($cat) { $cat.Nome } else { $c.Id }
                [void]$corpo.Append("<tr><td>$(ConvertTo-TextoHtml $titulo)</td><td>$(ConvertTo-TextoHtml $saiu["$($c.Resultado)"])</td><td>$(ConvertTo-TextoHtml $c.Texto)</td><td>$(ConvertTo-TextoHtml $c.Proximo)</td></tr>")
            }
            [void]$corpo.Append('</table>')
        }

        if ($Reparo) {
            $fim = @{ nadaerrado = 'Nada errado'; consertado = 'Consertado'; naoconsertou = 'Não consertou'; reiniciar = 'Falta reiniciar'; interrompido = 'Interrompido'; discoruim = 'Disco com problema' }
            $passo = @{ feito = 'Feito'; consertou = 'Consertou'; falhou = 'Falhou'; pulado = 'Pulado' }
            [void]$corpo.Append("<h2>Reparo completo</h2><p class='resumo'>$(ConvertTo-TextoHtml $fim["$($Reparo.Resultado)"])</p><p>$(ConvertTo-TextoHtml $Reparo.Proximo)</p>")
            [void]$corpo.Append('<table><tr><th>Etapa</th><th>Situação</th><th>Detalhe</th><th>Minutos</th></tr>')
            foreach ($e in $Reparo.Etapas) {
                $titulo = if ($Global:EtapasReparo -and $Global:EtapasReparo.Contains("$($e.Id)")) { $Global:EtapasReparo["$($e.Id)"] } else { $e.Id }
                [void]$corpo.Append("<tr><td>$(ConvertTo-TextoHtml $titulo)</td><td>$(ConvertTo-TextoHtml $passo["$($e.Estado)"])</td><td>$(ConvertTo-TextoHtml $e.Texto)</td><td>$(ConvertTo-TextoHtml $e.Minutos)</td></tr>")
            }
            [void]$corpo.Append('</table>')
        }

        @"
<!doctype html>
<html lang="pt-br"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Relatório TurboPC</title>
<style>
body{font-family:'Segoe UI',Arial,sans-serif;background:#FAFAFA;color:#1B1B1B;margin:0;padding:32px;font-size:14px}
main{max-width:860px;margin:auto} h1{margin:0;font-size:26px} h2{font-size:16px;margin:28px 0 10px}
.sub,.d{color:#5D5D5D} .d{font-size:12px;margin-top:4px;overflow-wrap:anywhere} .resumo{font-size:18px;font-weight:600;color:#005FB8}
ul{list-style:none;padding:0;margin:0} li{display:flex;gap:14px;background:#FFFFFF;border:1px solid #E8E8E8;border-radius:12px;padding:12px 16px;margin-bottom:8px;break-inside:avoid}
.e{flex:0 0 110px;font-weight:600} .urgente .e{color:#C42B1C} .atencao .e{color:#9D5D00} .certo .e{color:#0F7B0F} .naoverificado .e,.naoaplica .e{color:#5D5D5D}
table{width:100%;border-collapse:collapse;background:#FFFFFF} th,td{border:1px solid #E8E8E8;padding:8px 12px;text-align:left;vertical-align:top} tr{break-inside:avoid}
@media print{body{background:#FFFFFF;padding:0}}
</style></head><body><main>
<h1>Relatório TurboPC</h1>
<div class="sub">Gerado em $(Get-Date -Format 'dd/MM/yyyy HH:mm') pelo TurboPC $(ConvertTo-TextoHtml $AppVersion)</div>
$($corpo.ToString())
</main></body></html>
"@
    }

    # só leitura; o que não der para ler fica de fora. Com WMI preso o relatório sai assim mesmo, sem esta tabela.
    function Get-PcRelatorio {
        $pc = [ordered]@{}
        $Global:WmiMudo = $false
        $so = Get-Wmi -Consulta { Get-CimInstance Win32_OperatingSystem -ErrorAction Stop }
        if ($so) { $pc['Windows'] = "$($so.Caption) (build $($so.BuildNumber))" }
        $cpu = Get-Wmi -Consulta { Get-CimInstance Win32_Processor -ErrorAction Stop } | Select-Object -First 1
        if ($cpu) { $pc['Processador'] = "$($cpu.Name)".Trim() }
        if ($so) { $pc['Memória'] = "$([math]::Round($so.TotalVisibleMemorySize * 1KB / 1GB)) GB" }
        $video = @(Get-Wmi -Consulta { Get-CimInstance Win32_VideoController -ErrorAction Stop } | ForEach-Object { $_.Name }) -join ', '
        if ($video) { $pc['Vídeo'] = $video }
        Close-SessaoWmi
        $pc
    }

    # -Verificar: só lê o PC, grava o relatório e devolve o código de saída
    function Invoke-ModoVerificar([string]$Saida) {
        Write-Host 'Verificando o computador (nada é alterado)...'
        $resultados = @(Add-AchadoWmi -Resultados @(Invoke-Verificacoes))
        foreach ($r in (Get-Resumo $resultados).Ordenados) { Write-Host ('  {0,-14} {1}' -f $r.Estado, $r.Texto) }
        $codigo = Get-CodigoSaida $resultados
        $html = New-RelatorioHtml -Resultados $resultados -Pc (Get-PcRelatorio)

        $nomeArquivo = 'Relatorio_TurboPC_{0}.html' -f (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss')
        $destinos = if ($Saida) { @($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Saida)) }
                    else { (Join-Path $env:ProgramData "TurboPC\relatorios\$nomeArquivo"), (Join-Path $env:TEMP $nomeArquivo) }
        $salvo = $false
        foreach ($d in $destinos) {
            try {
                [void][IO.Directory]::CreateDirectory((Split-Path $d -Parent))
                [IO.File]::WriteAllText($d, $html, (New-Object Text.UTF8Encoding $true))
                Write-Host "Relatório salvo em $d"
                $salvo = $true
                break
            } catch { Write-Host "Não deu para salvar em $d ($($_.Exception.Message))" -ForegroundColor Yellow }
        }
        # sem relatório não dá para dizer que está tudo certo
        if (-not $salvo -and $codigo -eq 0) { $codigo = 2 }
        $codigo
    }
}

. $RelatorioLibrary
