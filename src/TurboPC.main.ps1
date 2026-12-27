# [parte] Entrada do TurboPC: o build.ps1 junta tudo e gera o TurboPC.ps1 da raiz (que vira o TurboPC.exe).
# A lista das partes da janela, do motor e da biblioteca existe só no TurboPC2.main.ps1:
#   #partes <arquivo> <pasta>   inclui as partes dessa pasta que o arquivo lista
#   #janela <arquivo>           inclui o arquivo inteiro (sem a versão própria dele: vale a do cabeçalho)
#include core/cabecalho.ps1
#include interface/atualizacao.ps1
# a atualização deixa o .exe antigo como .old, que some na abertura seguinte
if ($IsCompiled) { Remove-SobraDeAtualizacao (Split-Path $ExePath) }
if ($Atualizar) { exit (Invoke-ModoAtualizar -Atual $AppVersion -Pasta (Split-Path $ExePath) -Compilado $IsCompiled) }

# ---------------------------------------------------------------- sem janela
if ($List -or $Verificar -or $Auto) {
#include core/elevacao.ps1
#partes TurboPC2.main.ps1 biblioteca
#partes TurboPC2.main.ps1 diagnostico
#include core/linha-de-comando.ps1
}

# ---------------------------------------------------------------- janela
# nada acima consulta o PC neste caminho: a janela aparece antes de qualquer leitura
. {
#janela TurboPC2.main.ps1
}
