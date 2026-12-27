# [parte] Início do motor de verificação: resultado, resumo, registro das verificações e leitura de eventos
# ---------------------------------------------------------------- motor de verificação
# Como a biblioteca de tarefas, fica num scriptblock para carregar também nas threads das verificações.
# Nada aqui altera o PC.
$DiagLibrary = {
    # texto deste scriptblock: cada thread de verificação carrega o motor a partir dele
    $Global:DiagTexto = $MyInvocation.MyCommand.ScriptBlock.ToString()
    $Global:Verificacoes = New-Object Collections.ArrayList

    function New-Resultado {
        param(
            [Parameter(Mandatory)][string]$Id,
            [Parameter(Mandatory)][ValidateSet('certo', 'atencao', 'urgente', 'naoverificado', 'naoaplica')][string]$Estado,
            [Parameter(Mandatory)][string]$Texto,
            [string]$Detalhe, [hashtable]$Dados, [string]$Correcao, [string]$Motivo
        )
        [pscustomobject]@{ Id = $Id; Estado = $Estado; Texto = $Texto; Detalhe = $Detalhe; Dados = $Dados; Correcao = $Correcao; Motivo = $Motivo }
    }

    # Coletar lê o Windows e devolve uma hashtable; Avaliar só faz conta com ela e devolve um resultado.
    # Coletar roda em outra thread: não enxerga variáveis de quem registrou.
    function Add-Verificacao {
        param(
            [Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][string]$Nome, [Parameter(Mandatory)][string]$Icone,
            [Parameter(Mandatory)][int]$Limite, [Parameter(Mandatory)][scriptblock]$Coletar, [Parameter(Mandatory)][scriptblock]$Avaliar,
            [switch]$SobDemanda
        )
        foreach ($v in @($Global:Verificacoes | Where-Object { $_.Id -eq $Id })) { $Global:Verificacoes.Remove($v) }
        [void]$Global:Verificacoes.Add([pscustomobject]@{
            Id = $Id; Nome = $Nome; Icone = $Icone; Limite = $Limite; SobDemanda = [bool]$SobDemanda; Coletar = $Coletar; Avaliar = $Avaliar
        })
    }

    # "Não verificado" nunca conta como certo; "não se aplica" não atrapalha
    function Get-Resumo {
        param([object[]]$Resultados)
        $por = @{}
        foreach ($e in 'urgente', 'atencao', 'naoverificado', 'certo', 'naoaplica') { $por[$e] = @($Resultados | Where-Object { $_.Estado -eq $e }) }
        @{
            Urgentes       = $por.urgente
            Atencoes       = $por.atencao
            NaoVerificados = $por.naoverificado
            Certos         = $por.certo
            TudoCerto      = $por.certo.Count -gt 0 -and -not ($por.urgente.Count + $por.atencao.Count + $por.naoverificado.Count)
            Ordenados      = @($por.urgente) + @($por.atencao) + @($por.naoverificado) + @($por.certo) + @($por.naoaplica)
        }
    }

    # Registro sem nenhum evento é resultado normal; o Get-WinEvent trata como erro
    function Get-Eventos {
        param([Parameter(Mandatory)][hashtable]$Filtro, [int]$Max = 50)
        try { Get-WinEvent -FilterHashtable $Filtro -MaxEvents $Max -ErrorAction Stop }
        catch { if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*') { throw } }
    }

    # pelo tipo e código do erro, nunca pelo texto traduzido do Windows
    function Get-MotivoErro($Erro) {
        if ($Erro.CategoryInfo.Category -eq 'PermissionDenied') { return 'permissao' }
        $e = $Erro.Exception
        while ($e) {
            if ($e -is [UnauthorizedAccessException] -or $e -is [Security.SecurityException] -or
                (0x80070005, 0x80041003) -contains $e.HResult -or "$($e.NativeErrorCode)" -match '^(AccessDenied|5)$') { return 'permissao' }
            $e = $e.InnerException
        }
        'erro'
    }
