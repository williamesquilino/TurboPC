# [parte] Cores, tema do Windows e modo leve
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

# Estado da janela. Hashtable para valer em qualquer escopo (o executor de testes carrega as partes dentro de um bloco).
$App = @{ Janela = $null; Leve = $false; Tela = 'inicio'; Tema = 'claro'; MenuAberto = $false; Visita = 0; Confirmacao = $null; TemaEscolhido = 'windows' }

$TemaNomes = 'Janela', 'Fundo', 'Cartao', 'Linha', 'Texto', 'Texto2', 'Azul', 'SobreAzul', 'Selecao', 'Borda', 'Erro', 'Alerta', 'Certo', 'Barra'
$TemaCores = @{
    claro  = '#F3F3F3', '#FAFAFA', '#FFFFFF', '#E8E8E8', '#1B1B1B', '#5D5D5D', '#005FB8', '#FFFFFF', '#E6E6E6', '#D4D4D4', '#C42B1C', '#9D5D00', '#0F7B0F', '#E4E4E4'
    escuro = '#202020', '#282828', '#323232', '#3C3C3C', '#FFFFFF', '#C8C8C8', '#60CDFF', '#00131C', '#343434', '#4E4E4E', '#FF99A4', '#FCE100', '#6CCB5F', '#4A4A4A'
}

function Get-Tema([Parameter(Mandatory)][ValidateSet('claro', 'escuro')][string]$Nome) {
    $t = @{}
    for ($i = 0; $i -lt $TemaNomes.Count; $i++) { $t[$TemaNomes[$i]] = $TemaCores[$Nome][$i] }
    $t
}

function Get-TemaDoWindows {
    $v = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction SilentlyContinue
    if ($v -and $v.AppsUseLightTheme -eq 0) { 'escuro' } else { 'claro' }
}

# Modo leve: placa sem aceleração ou animações do Windows desligadas. Só o círculo de espera continua girando.
function Test-ModoLeve {
    param(
        [int]$Nivel = ([Windows.Media.RenderCapability]::Tier -shr 16),
        [bool]$Animacoes = [Windows.SystemParameters]::ClientAreaAnimation
    )
    $Nivel -eq 0 -or -not $Animacoes
}

# Troca os pincéis da janela; quem usa DynamicResource muda sozinho, sem recriar nada.
function Set-Tema([Parameter(Mandatory)][ValidateSet('claro', 'escuro')][string]$Nome) {
    $cores = Get-Tema $Nome
    $App.Tema = $Nome
    foreach ($k in $TemaNomes) {
        $cor = [Windows.Media.ColorConverter]::ConvertFromString($cores[$k])
        $antigo = $App.Janela.Resources[$k]
        $pincel = [Windows.Media.SolidColorBrush]::new($cor)   # New-Object embrulharia o pincel e o recurso não valeria
        if ($antigo -and -not $App.Leve) {
            $anim = New-Object Windows.Media.Animation.ColorAnimation $antigo.Color, $cor, ([Windows.Duration][TimeSpan]::FromMilliseconds(250))
            $anim.FillBehavior = 'Stop'
            $pincel.BeginAnimation([Windows.Media.SolidColorBrush]::ColorProperty, $anim)
        }
        $App.Janela.Resources[$k] = $pincel   # depois de animar: pincel já guardado na janela pode ser congelado
    }
    if ($UI.BotaoTema) {
        $UI.BotaoTema.Content = New-Icone $(if ($Nome -eq 'escuro') { 'weather_sunny_20_regular' } else { 'weather_moon_20_regular' }) -Tamanho 18
    }
}
