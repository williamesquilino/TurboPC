# [parte] Correções do diagnóstico: catálogo e execução com novo teste
# ---------------------------------------------------------------- correções
# Precisa da biblioteca de tarefas e do motor já carregados. Fica num scriptblock para carregar também em outra thread.
# "Resolvido" só sai quando um novo teste comprova. O SFC não tem novo teste: nunca diz "resolvido".
$CorrecaoLibrary = {
    function New-Correcao {
        param([string]$Id, [string]$Nome, [string]$Demora, [string]$Depois, [string]$Tarefa, [string]$Verificacao,
              [switch]$Confirmar, [string]$Aviso, [string]$Proximo, [switch]$DaEmpresa)
        if ($DaEmpresa -and $Global:IsDomain) { $Aviso = "$Aviso Em PC de empresa, essa configuração pode ser controlada pela TI.".Trim() }
        [pscustomobject]@{
            Id = $Id; Nome = $Nome; Confirmar = [bool]$Confirmar; Aviso = $Aviso; Demora = $Demora
            Tipo = $(if ($Tarefa) { 'tarefa' } else { 'abrir' }); Tarefa = $Tarefa; Verificacao = $Verificacao
            Depois = $Depois; Proximo = $Proximo
        }
    }

    $Global:Correcoes = @(
        New-Correcao -Id limpardns -Nome 'Limpar o cache de DNS' -Demora 'poucos segundos' -Tarefa dns -Verificacao internet -Depois testar `
            -DaEmpresa -Proximo 'Reinicie o roteador e o computador e verifique de novo'
        New-Correcao -Id netreset -Nome 'Resetar a rede' -Demora 'menos de 1 minuto, mais o reinício' -Tarefa netreset -Verificacao internet -Depois reiniciar `
            -Confirmar -DaEmpresa -Aviso 'Precisa reiniciar. IP fixo e VPN podem precisar ser configurados de novo.' `
            -Proximo 'Reinicie o computador e verifique de novo'
        New-Correcao -Id iniciarsom -Nome 'Iniciar o serviço de som' -Demora 'poucos segundos' -Tarefa audiostart -Verificacao som -Depois testar `
            -Proximo 'Reinicie o computador e confira a saída de som escolhida'
        New-Correcao -Id printqueue -Nome 'Destravar a fila de impressão' -Demora 'menos de 1 minuto' -Tarefa printqueue -Verificacao impressora -Depois testar `
            -Confirmar -Aviso 'Cancela todas as impressões que estão na fila.' `
            -Proximo 'Confira se a impressora está ligada e conectada'
        New-Correcao -Id wureset -Nome 'Consertar o Windows Update' -Demora 'alguns minutos' -Tarefa wureset -Verificacao atualizacoes -Depois faltatestar `
            -Confirmar -DaEmpresa -Aviso 'O próximo Windows Update demora mais, porque ele reconstrói o histórico.' `
            -Proximo 'Reinicie o computador e tente de novo'
        New-Correcao -Id timesync -Nome 'Acertar o relógio' -Demora 'poucos segundos' -Tarefa timesync -Verificacao relogio -Depois testar `
            -Confirmar:([bool]$Global:IsDomain) -DaEmpresa -Proximo 'Confira a data, a hora e o fuso nas Configurações do Windows'
        New-Correcao -Id sfc -Nome 'Verificar arquivos do Windows' -Demora '10 a 30 minutos' -Tarefa sfc -Depois sfc `
            -Confirmar -Aviso 'Leva de 10 a 30 minutos. Não desligue o computador.' `
            -Proximo 'Rode o reparo da imagem do Windows (DISM) e depois o SFC de novo'
        New-Correcao -Id limpar -Nome 'Liberar espaço' -Demora 'você escolhe o que limpar' -Depois aberto
        New-Correcao -Id reiniciar -Nome 'Reiniciar o computador' -Demora 'alguns minutos' -Depois aberto `
            -Confirmar -Aviso 'Salve o que estiver aberto antes de reiniciar.'
        New-Correcao -Id abrirseguranca -Nome 'Abrir a Segurança do Windows' -Demora 'poucos segundos' -Depois aberto
    )

    # Quem chama é que pede a confirmação (Confirmar e Aviso). As correções de abrir não executam nada aqui.
    # $Executar recebe ($tarefa, $nome) e devolve @{Id;Ok;Mensagem;Situacao}; $Verificar recebe o id da verificação.
    function Invoke-Correcao {
        param(
            [Parameter(Mandatory)][string]$Id,
            [scriptblock]$Executar = { param($tarefa, $nome) Invoke-TTasks -Ids $tarefa -Label "Correção: $nome" -PassThru -Historico },
            [scriptblock]$Verificar = { param($verificacao) Invoke-Verificacoes -Ids $verificacao }
        )
        $c = $Global:Correcoes | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
        if (-not $c) { throw "Correção desconhecida: $Id" }
        $fim = { param($resultado, $texto, $proximo) [pscustomobject]@{ Id = $c.Id; Resultado = $resultado; Texto = $texto; Proximo = $proximo } }

        if ($c.Tipo -eq 'abrir') { return & $fim aberto $c.Nome $null }

        # sem a confirmação de que a tarefa deu certo, não é sucesso nem vale testar
        try { $feito = @(& $Executar $c.Tarefa $c.Nome) | Where-Object { $_.Id -eq $c.Tarefa } | Select-Object -Last 1 }
        catch { $feito = @{ Ok = $false; Mensagem = $_.Exception.Message } }
        if (-not $feito -or -not $feito.Ok) {
            $porque = if ($feito.Mensagem) { $feito.Mensagem } else { 'o reparo não terminou' }
            return & $fim naoresolveu "Não resolveu: $porque" $c.Proximo
        }

        switch ($c.Depois) {
            'reiniciar'   {
                $texto = if ($feito.Situacao -eq 'parcial') { $feito.Mensagem } else { 'Aplicado. Falta reiniciar o computador' }
                return & $fim reiniciar $texto $c.Proximo
            }
            'faltatestar' { return & $fim faltatestar 'Aplicado, falta testar' 'Procurar atualizações' }
            'sfc'         {
                switch ($feito.Situacao) {
                    'consertou' { return & $fim reiniciar 'Arquivos do Windows consertados. Falta reiniciar o computador' 'Reinicie o computador' }
                    'intacto'   { return & $fim faltatestar 'Os arquivos do Windows estão íntegros' 'Se a tela azul voltar, a causa é outra: veja memória, temperatura e drivers' }
                    default     { return & $fim faltatestar 'Aplicado, falta testar' 'Verifique de novo' }
                }
            }
        }

        try { $teste = @(& $Verificar $c.Verificacao) | Where-Object { $_.Id -eq $c.Verificacao } | Select-Object -Last 1 }
        catch { $teste = $null }
        switch ($teste.Estado) {
            'certo' { & $fim resolvido "Resolvido: $($teste.Texto)" $null }
            { $_ -in 'atencao', 'urgente' } { & $fim naoresolveu "Não resolveu: $($teste.Texto)" $c.Proximo }
            default { & $fim faltatestar 'Aplicado, falta testar' 'Verifique de novo' }
        }
    }
}

. $CorrecaoLibrary
