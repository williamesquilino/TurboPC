# Base visual da 2.0: temas, ícones, controles e navegação. Não abre janela na tela e não altera o PC.
$raizTelas = Join-Path (Split-Path $PSScriptRoot) 'src\telas'
$partesTelas = @('tema', 'icones', 'controles', 'janela') + @(Get-ChildItem $raizTelas -Filter tela-*.ps1 | ForEach-Object BaseName) + 'previa'
foreach ($p in $partesTelas) { $f = Join-Path $raizTelas "$p.ps1"; if (Test-Path $f) { . $f } }
$arqEstilos = Join-Path $raizTelas 'estilos.xaml'
if (Test-Path $arqEstilos) { $EstilosXaml = [IO.File]::ReadAllText($arqEstilos) }

$chavesTema = 'Janela','Fundo','Cartao','Linha','Texto','Texto2','Azul','SobreAzul','Selecao','Borda','Erro','Alerta','Certo','Barra'
function Get-Contraste([string]$a, [string]$b) {
    $lum = foreach ($hex in $a, $b) {
        $c = foreach ($i in 1, 3, 5) {
            $v = [Convert]::ToInt32($hex.Substring($i, 2), 16) / 255
            if ($v -le 0.03928) { $v / 12.92 } else { [math]::Pow(($v + 0.055) / 1.055, 2.4) }
        }
        0.2126 * $c[0] + 0.7152 * $c[1] + 0.0722 * $c[2]
    }
    ([math]::Max($lum[0], $lum[1]) + 0.05) / ([math]::Min($lum[0], $lum[1]) + 0.05)
}

Teste 'temas tem as 14 chaves' {
    foreach ($n in 'claro', 'escuro') { Igual (($chavesTema | Sort-Object) -join ',') (((Get-Tema -Nome $n).Keys | Sort-Object) -join ',') }
}
Teste 'azul de cada tema' { Igual '#005FB8' (Get-Tema claro).Azul; Igual '#60CDFF' (Get-Tema escuro).Azul }
Teste 'contraste minimo de 4,5' {
    foreach ($n in 'claro', 'escuro') {
        $t = Get-Tema $n
        foreach ($k in 'Texto', 'Texto2', 'Erro', 'Certo') { $c = Get-Contraste $t[$k] $t.Cartao; if ($c -lt 4.5) { throw "$n $k = $c" } }
        Verdade ((Get-Contraste $t.SobreAzul $t.Azul) -ge 4.5)
    }
}
Teste 'tema do Windows e claro ou escuro' { Verdade ((Get-TemaDoWindows) -in 'claro', 'escuro') }
Teste 'modo leve sem aceleracao' { Verdade (Test-ModoLeve -Nivel 0 -Animacoes $true) }
Teste 'modo leve com animacoes desligadas' { Verdade (Test-ModoLeve -Nivel 2 -Animacoes $false) }
Teste 'com aceleracao e animacoes nao e leve' { Igual $false (Test-ModoLeve -Nivel 2 -Animacoes $true) }

Teste 'todo icone usado existe' {
    $usados = foreach ($f in Get-ChildItem $raizTelas -Filter *.ps1 | Where-Object Name -ne 'icones.ps1') {
        [regex]::Matches([IO.File]::ReadAllText($f.FullName), '\b[a-z][a-z0-9_]*_(12|20)_(regular|filled)\b') | ForEach-Object Value
    }
    Verdade (@($usados).Count -gt 20)
    $faltam = @($usados | Sort-Object -Unique | Where-Object { -not $Icones.ContainsKey($_) })
    Igual '' ($faltam -join ',')
}
Teste 'icones desenham dentro da caixa de 20' {
    foreach ($n in $Icones.Keys) {
        $b = [Windows.Media.Geometry]::Parse('F1 ' + $Icones[$n]).Bounds
        if ($b.IsEmpty -or $b.Left -lt -0.1 -or $b.Top -lt -0.1 -or $b.Right -gt 20.1 -or $b.Bottom -gt 20.1) { throw "$n fora da caixa: $b" }
    }
}
Teste 'icone desconhecido da erro' { $erro = $false; try { New-Icone 'nada_20_regular' } catch { $erro = $true }; Verdade $erro }

Teste 'as 9 telas existem' {
    Register-TelasExemplo
    Igual 'inicio,reparar,limpar,desempenho,jogos,windows,programas,historico,config' ($Telas.Keys -join ',')
    foreach ($t in $Telas.Values) { Verdade $Icones.ContainsKey("$($t.Icone)_20_regular"); Verdade $Icones.ContainsKey("$($t.Icone)_20_filled") }
}
Teste 'XAML carrega em thread STA e todas as telas montam nos dois temas' {
    $rs = [runspacefactory]::CreateRunspace(); $rs.ApartmentState = 'STA'; $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript({
        param($raiz, $partes, $estilos)
        $ErrorActionPreference = 'Stop'
        foreach ($p in $partes) { . (Join-Path $raiz "$p.ps1") }
        $EstilosXaml = $estilos
        Register-TelasExemplo
        $j = New-Janela
        foreach ($tema in 'claro', 'escuro') { Set-Tema $tema; foreach ($id in @($Telas.Keys)) { Show-Tela $id; $j.Content.UpdateLayout() } }
        $j.GetType().Name
    }).AddArgument($raizTelas).AddArgument($partesTelas).AddArgument($EstilosXaml)
    try { $r = $ps.Invoke(); if ($ps.HadErrors) { throw $ps.Streams.Error[0] }; Igual 'Window' $r[0] }
    finally { $ps.Dispose(); $rs.Dispose() }
}

function New-JanelaMontada {
    Register-TelasExemplo; $j = New-Janela -SemMovimento
    $j.Content.Measure((New-Object Windows.Size 960, 640)); $j.Content.Arrange((New-Object Windows.Rect 0, 0, 960, 640)); $j.Content.UpdateLayout()
    $j
}
function Get-Caixa($Elemento, $Base) { $Elemento.TransformToAncestor($Base).TransformBounds((New-Object Windows.Rect (New-Object Windows.Size $Elemento.ActualWidth, $Elemento.ActualHeight))) }

Teste 'conteudo rola ate a borda da janela e o respiro fica no fim' {
    $j = New-JanelaMontada; Show-Tela 'reparar'; $j.Content.UpdateLayout()
    $rolagem = $UI.Conteudo
    Igual 640 (Get-Caixa $rolagem $j.Content).Bottom
    $areaVisivel = $rolagem.Template.FindName('PART_ScrollContentPresenter', $rolagem)
    Igual 640 (Get-Caixa $areaVisivel $j.Content).Bottom
    Igual 24 $rolagem.Content.Margin.Bottom
    $barra = $rolagem.Template.FindName('PART_VerticalScrollBar', $rolagem)
    Igual 45 (Get-Caixa $barra $j.Content).Top; Igual 640 (Get-Caixa $barra $j.Content).Bottom
}
Teste 'botoes da janela na mesma linha do titulo, ate a borda de cima e da direita' {
    $j = New-JanelaMontada
    $meio = { param($e) $c = Get-Caixa $e $j.Content; ($c.Top + $c.Bottom) / 2 }
    foreach ($n in 'BotaoMenu', 'BotaoTema', 'BotaoMinimizar', 'BotaoMaximizar', 'BotaoFechar') { Igual 22 (& $meio $UI[$n]) }
    foreach ($n in 'BotaoMinimizar', 'BotaoMaximizar', 'BotaoFechar') { Igual 0 (Get-Caixa $UI[$n] $j.Content).Top; Igual 44 (Get-Caixa $UI[$n] $j.Content).Height }
    Igual 960 (Get-Caixa $UI.BotaoFechar $j.Content).Right
}
Teste 'maximizada ocupa a area de trabalho, sem cobrir a barra de tarefas' {
    # pergunta à própria janela (sem mostrá-la) o tamanho máximo que ela informa ao Windows
    Register-TelasExemplo; $j = New-Janela -SemMovimento
    $j.WindowStartupLocation = 'Manual'; $j.Left = 0; $j.Top = 0
    $h = (New-Object Windows.Interop.WindowInteropHelper $j).EnsureHandle()
    if (-not ('TesteUser32' -as [type])) {
        $modulo = [AppDomain]::CurrentDomain.DefineDynamicAssembly((New-Object Reflection.AssemblyName 'TesteUser32'), 'Run').DefineDynamicModule('TesteUser32')
        $tipo = $modulo.DefineType('TesteUser32', 'Public')
        $m = $tipo.DefinePInvokeMethod('SendMessageW', 'user32.dll', 'Public,Static,PinvokeImpl', 'Standard', [IntPtr], [type[]]@([IntPtr], [int], [IntPtr], [IntPtr]), 'Winapi', 'Unicode')
        $m.SetImplementationFlags('PreserveSig')
        [void]$tipo.CreateType()
    }
    $info = [Runtime.InteropServices.Marshal]::AllocHGlobal(40)
    try {
        foreach ($i in 0..9) { [Runtime.InteropServices.Marshal]::WriteInt32($info, 4 * $i, 0) }
        [void]('TesteUser32' -as [type])::SendMessageW($h, 0x24, [IntPtr]::Zero, $info)
        $v = foreach ($p in 8, 12, 16, 20, 24, 28) { [Runtime.InteropServices.Marshal]::ReadInt32($info, $p) }
    } finally { [Runtime.InteropServices.Marshal]::FreeHGlobal($info); $j.Close() }
    $area = [Windows.SystemParameters]::WorkArea
    $escala = [Windows.Forms.Screen]::PrimaryScreen.Bounds.Width / [Windows.SystemParameters]::PrimaryScreenWidth
    $cheia = $area.Height -eq [Windows.SystemParameters]::PrimaryScreenHeight
    Igual ([math]::Round($area.Width * $escala)) $v[0]
    Igual ([math]::Round($area.Height * $escala) - [int]$cheia) $v[1]
    Igual ([math]::Round($area.X * $escala)) $v[2]
    Igual ([math]::Round($area.Y * $escala)) $v[3]
    Igual ([int](960 * $escala)) $v[4]; Igual ([int](640 * $escala)) $v[5]
}

Teste 'menu comeca fechado, abre com 204 e fecha com 56' {
    Register-TelasExemplo; $null = New-Janela -SemMovimento
    Igual 56 $UI.Menu.Width
    Set-Menu $true; Igual 204 $UI.Menu.Width
    Set-Menu $false; Igual 56 $UI.Menu.Width
}
Teste 'Esc fecha o menu aberto' {
    Register-TelasExemplo; $null = New-Janela -SemMovimento
    Set-Menu $true
    Verdade (Invoke-Tecla 'Escape'); Igual 56 $UI.Menu.Width
    Igual $false (Invoke-Tecla 'Escape')
}
Teste 'botoes so de icone tem dica e nome' {
    Register-TelasExemplo; $j = New-Janela -SemMovimento
    function Get-Botoes($e) {
        if ($e -is [Windows.Controls.Primitives.ButtonBase]) { $e }
        foreach ($f in [Windows.LogicalTreeHelper]::GetChildren($e)) { if ($f -is [Windows.DependencyObject]) { Get-Botoes $f } }
    }
    $todos = foreach ($id in @($Telas.Keys)) { Show-Tela $id; Get-Botoes $j.Content }
    foreach ($b in $todos) {
        $nome = [Windows.Automation.AutomationProperties]::GetName($b)
        if ($b.Content -is [string]) { continue }
        if (-not $nome) { throw "botao sem nome: $($b.Name)" }
    }
    foreach ($n in 'BotaoMenu', 'BotaoTema', 'BotaoMinimizar', 'BotaoMaximizar', 'BotaoFechar') { Verdade $UI[$n].ToolTip; Verdade ([Windows.Automation.AutomationProperties]::GetName($UI[$n])) }
    $b = New-Botao '' -Icone 'delete_20_regular' -Dica 'Desinstalar'
    Igual 'Desinstalar' $b.ToolTip; Igual 'Desinstalar' ([Windows.Automation.AutomationProperties]::GetName($b))
}
Teste 'botao gira, confirma e volta ao normal' {
    $b = New-Botao 'Corrigir'; $antes = $b.Content
    Set-BotaoEstado $b girando; Igual $false $b.IsEnabled
    Set-BotaoEstado $b feito; Set-BotaoEstado $b normal
    Verdade $b.IsEnabled; Verdade ([object]::ReferenceEquals($antes, $b.Content))
}
Teste 'ponto vermelho some quando nao ha problema' {
    Register-TelasExemplo; $null = New-Janela -SemMovimento
    Igual 'Visible' $UI.Ponto.Visibility
    Set-PontoReparar $false; Igual 'Collapsed' $UI.Ponto.Visibility
}

# ------------------------------------------------------------ as outras telas

function Get-Arvore($Elemento) {
    $Elemento
    foreach ($f in [Windows.LogicalTreeHelper]::GetChildren($Elemento)) { if ($f -is [Windows.DependencyObject]) { Get-Arvore $f } }
}
function Get-Textos { @(Get-Arvore $UI.Conteudo.Content | Where-Object { $_ -is [Windows.Controls.TextBlock] } | ForEach-Object Text) }
function Get-PorNome([string]$Nome, $Onde = $UI.Conteudo.Content) {
    Get-Arvore $Onde | Where-Object { $_ -is [Windows.Controls.Primitives.ButtonBase] -and [Windows.Automation.AutomationProperties]::GetName($_) -eq $Nome } | Select-Object -First 1
}
function Push-Botao($b) { $b.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }

# Id, descrição e aviso de cada tarefa, lidos do código da biblioteca sem executá-lo
function Get-TarefasDaBiblioteca {
    foreach ($f in Get-ChildItem (Join-Path (Split-Path $raizTelas) 'biblioteca') -Filter tarefas-*.ps1) {
        $ast = [Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null)
        foreach ($h in $ast.FindAll({ param($a) $a -is [Management.Automation.Language.HashtableAst] }, $true)) {
            $par = @{}
            foreach ($kv in $h.KeyValuePairs) {
                $v = $kv.Item2.Find({ param($a) $a -is [Management.Automation.Language.StringConstantExpressionAst] }, $true)
                # valor que depende do PC (ex.: aviso só em notebook) não é texto fixo para conferir
                $par[$kv.Item1.Value] = if ($v -and "$($kv.Item2.Extent.Text)" -notlike '$(*') { $v.Value }
            }
            if ($par.Id -and $par.Cat) { [pscustomobject]@{ Id = $par.Id; Desc = $par.Desc; Aviso = $par.Warn } }
        }
    }
}

Teste 'as 60 tarefas aparecem, cada uma em uma tela so, com descricao e aviso na dica' {
    $biblioteca = @(Get-TarefasDaBiblioteca)
    Igual 60 $biblioteca.Count
    Register-TelasExemplo; $null = New-Janela -SemMovimento
    $vistas = @(foreach ($id in @($Telas.Keys)) {
        Show-Tela $id
        foreach ($e in Get-Arvore $UI.Conteudo.Content) {
            $marca = [Windows.Automation.AutomationProperties]::GetAutomationId($e)
            if ($marca -like 'tarefa:*') { [pscustomobject]@{ Id = $marca.Substring(7); Tela = $id; Dica = [Windows.Automation.AutomationProperties]::GetHelpText($e) } }
        }
    })
    Igual '' (@($vistas | Group-Object Id | Where-Object Count -gt 1 | ForEach-Object Name) -join ',')
    Igual (($biblioteca.Id | Sort-Object) -join ',') (($vistas.Id | Sort-Object) -join ',')
    foreach ($t in $biblioteca) {
        $dica = ($vistas | Where-Object Id -eq $t.Id).Dica
        if (-not $dica.Contains($t.Desc)) { throw "$($t.Id): dica sem a descrição" }
        if ($t.Aviso -and -not $dica.Contains($t.Aviso)) { throw "$($t.Id): dica sem o aviso" }
    }
}
Teste 'as ferramentas de reparo ficam em Reparar, recolhidas' {
    Register-TelasExemplo; $null = New-Janela -SemMovimento; Show-Tela 'reparar'
    $linha = Get-Arvore $UI.Conteudo.Content | Where-Object { [Windows.Automation.AutomationProperties]::GetAutomationId($_) -eq 'tarefa:sfc' }
    $p = $linha; while ($p -and $p.Visibility -eq 'Visible') { $p = $p.Parent }
    Verdade $p
    Push-Botao (Get-PorNome 'Ferramentas'); Igual 'Visible' $p.Visibility
}
Teste 'cada tela recebe os dados de fora' {
    foreach ($n in 'Inicio', 'Reparar', 'Limpar', 'Desempenho', 'Jogos', 'Windows', 'Programas', 'Historico', 'Config') {
        Verdade (Get-Command "New-Tela$n").Parameters.ContainsKey('Dados')
    }
    foreach ($f in Get-ChildItem $raizTelas -Filter tela-*.ps1) {
        Igual '' (@([regex]::Matches([IO.File]::ReadAllText($f.FullName), '\$Previa\w*') | ForEach-Object Value) -join ',')
    }
}
Teste 'mapa de icones das verificacoes' {
    foreach ($n in 'disco', 'reiniciar', 'energia', 'telaazul') {
        $i = Get-IconeDaVerificacao $n
        Verdade $Icones.ContainsKey($i); Verdade ($i -ne 'info_20_regular')
    }
    Igual 'info_20_regular' (Get-IconeDaVerificacao 'nome que nao existe')
    Igual 'info_20_regular' (Get-IconeDaVerificacao '')
}
Teste 'confirmacao prende o teclado, Esc cancela e a acao so roda ao confirmar' {
    Register-TelasExemplo; $null = New-Janela -SemMovimento
    $feito = @{ Vezes = 0 }
    $origem = $UI.BotaoMenu
    Show-Confirmacao -Titulo 'Apagar?' -Texto 'Não dá para desfazer.' -Acao 'Apagar' -Origem $origem -Argumento $feito -AoConfirmar { param($f) $f.Vezes++ }
    Igual 'Visible' $UI.Camada.Visibility
    Igual $false $UI.Conteudo.IsEnabled; Igual $false $UI.Menu.IsEnabled
    $caixa = $App.Confirmacao.Caixa
    Igual 'Cycle' ([Windows.Input.KeyboardNavigation]::GetTabNavigation($caixa))
    Verdade ([object]::ReferenceEquals($origem, $App.Confirmacao.Origem))
    Verdade (Invoke-Tecla 'Escape')
    Igual 'Collapsed' $UI.Camada.Visibility; Verdade $UI.Conteudo.IsEnabled; Igual 0 $feito.Vezes
    Show-Confirmacao -Titulo 'Apagar?' -Texto 'x' -Acao 'Apagar' -Origem $origem -Argumento $feito -AoConfirmar { param($f) $f.Vezes++ }
    Push-Botao (Get-PorNome 'Cancelar' $UI.Camada); Igual 0 $feito.Vezes
    Show-Confirmacao -Titulo 'Apagar?' -Texto 'x' -Acao 'Apagar' -Origem $origem -Argumento $feito -AoConfirmar { param($f) $f.Vezes++ }
    Push-Botao (Get-PorNome 'Apagar' $UI.Camada); Igual 1 $feito.Vezes; Igual 'Collapsed' $UI.Camada.Visibility
}
Teste 'chave com aviso pede confirmacao antes de ligar' {
    Register-TelasExemplo; $null = New-Janela -SemMovimento; Show-Tela 'desempenho'
    $c = Get-PorNome 'Fechar navegadores de verdade'
    $c.IsChecked = $true; Push-Botao $c
    Igual $false $c.IsChecked; Igual 'Visible' $UI.Camada.Visibility
    Push-Botao (Get-PorNome 'Ligar' $UI.Camada); Verdade $c.IsChecked
}
Teste 'reparar mostra nao verificado com o motivo e tentar de novo' {
    Register-TelasExemplo; $null = New-Janela -SemMovimento
    $Previa.reparar.Resultados = @(@{ Id = 'disco'; Nome = 'Disco'; Icone = 'disco'; Estado = 'naoverificado'; Texto = 'x'; Motivo = 'tempo' }
                                   @{ Id = 'internet'; Nome = 'Internet'; Icone = 'internet'; Estado = 'certo'; Texto = 'x' })
    Show-Tela 'reparar'; $t = Get-Textos
    Verdade ($t -contains 'Não verificado'); Verdade ($t -contains 'Demorou demais'); Verdade (Get-PorNome 'Tentar de novo: Disco')
    Verdade (-not ($t -contains 'Tudo certo'))
    Show-Tela 'inicio'; Verdade (-not ((Get-Textos) -contains 'Tudo certo'))
}
Teste 'tudo certo so quando tudo foi verificado, e sem causa nunca diz tudo certo' {
    Register-TelasExemplo; $null = New-Janela -SemMovimento
    $Previa.reparar.Resultados = @(@{ Id = 'internet'; Nome = 'Internet'; Icone = 'internet'; Estado = 'certo'; Texto = 'x' })
    Show-Tela 'reparar'; Verdade ((Get-Textos) -contains 'Tudo certo')
    Igual 'Collapsed' $UI.Ponto.Visibility
    $Previa.reparar.SemCausa = $true
    Show-Tela 'reparar'; $t = Get-Textos
    Verdade ($t -contains 'Não achamos a causa'); Verdade (-not ($t -contains 'Tudo certo'))
    $Previa.reparar.SemCausa = $false; $Previa.reparar.Resultados = @()
    Show-Tela 'reparar'; Verdade (-not ((Get-Textos) -contains 'Tudo certo'))
}
Teste 'cada resultado de correcao tem o seu texto e proximo passo' {
    Register-TelasExemplo; $null = New-Janela -SemMovimento
    $Previa.reparar.Resultados = @(Get-ResultadosDeCorrecao)
    Show-Tela 'reparar'; $t = Get-Textos
    foreach ($esperado in 'Resolvido', 'Não resolveu. Confira o cabo de rede', 'Falta reiniciar', 'Aplicado, falta testar') { if ($t -notcontains $esperado) { throw "faltou '$esperado'" } }
    foreach ($b in 'Tentar de novo: Internet', 'Reiniciar: Rede', 'Procurar atualizações: Atualizações') { if (-not (Get-PorNome $b)) { throw "faltou o botão $b" } }
}
Teste 'controles com nome para leitor de tela' {
    Register-TelasExemplo; $null = New-Janela -SemMovimento
    foreach ($id in @($Telas.Keys)) {
        Show-Tela $id
        foreach ($e in Get-Arvore $UI.Conteudo.Content) {
            if ($e -isnot [Windows.Controls.Primitives.ButtonBase] -and $e -isnot [Windows.Controls.TextBox] -and $e -isnot [Windows.Controls.ComboBox]) { continue }
            if (-not [Windows.Automation.AutomationProperties]::GetName($e)) { throw "${id}: $($e.GetType().Name) sem nome" }
        }
    }
}

# lista grande (programas instalados) não pode parar a janela enquanto é montada
Teste 'lista grande entra aos poucos e acaba inteira, na ordem' {
    $lista = New-ListaAosPoucos @(1..40) { param($n, $sufixo) New-Linha -Texto "$n$sufixo" } '!'
    Igual 14 $lista.Child.Children.Count
    Igual '0' $lista.Child.Children[0].BorderThickness.Top
    $fim = (Get-Date).AddSeconds(5)
    while ($lista.Child.Children.Count -lt 40 -and (Get-Date) -lt $fim) {
        $quadro = New-Object Windows.Threading.DispatcherFrame
        Start-Depois 30 { param($q) $q.Continue = $false } $quadro
        [Windows.Threading.Dispatcher]::PushFrame($quadro)
    }
    Igual ((1..40 | ForEach-Object { "$_!" }) -join ',') (@($lista.Child.Children | ForEach-Object { $_.Child.Children[0].Text }) -join ',')
}
