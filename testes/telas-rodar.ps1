# Carregador mínimo só para os testes das telas. O executor geral (testes/rodar.ps1) usa os mesmos comandos.
$ErrorActionPreference = 'Stop'
$script:Passou = 0; $script:Falhou = 0
function Teste([string]$Nome, [scriptblock]$Corpo) {
    try { & $Corpo; $script:Passou++ }
    catch { $script:Falhou++; "FALHOU: $Nome -> $($_.Exception.Message)" }
}
function Igual($Esperado, $Obtido) { if ("$Esperado" -cne "$Obtido") { throw "esperado '$Esperado', obtido '$Obtido'" } }
function Verdade($Condicao) { if (-not $Condicao) { throw 'esperado verdadeiro' } }

. (Join-Path $PSScriptRoot 'telas-base.teste.ps1')
"$script:Passou passaram, $script:Falhou falharam"
exit [int]($script:Falhou -gt 0)
