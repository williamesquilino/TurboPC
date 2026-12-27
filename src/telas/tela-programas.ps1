# [parte] Programas. Dados = @{ Atualizacoes; Instalados; Catalogo; Inicializacao; EmUso;
#   Acoes = @{AtualizarTodos;Desinstalar;Instalar;AlternarInicializacao} }
# Programa = @{Nome;Marca;Tamanho;Marcado;Ligado;Memoria;Dica}

function Get-IconeDoPrograma($Programa) {
    if ($Programa.Marca) { New-Marca $Programa.Marca } else { New-Icone 'apps_20_regular' }
}

# Também usada no Início
function New-LinhaInicializacao($Programa, $Dados) {
    $chave = New-Chave $Programa.Nome -Ligada:([bool]$Programa.Ligado)
    $chave.Tag = @{ Item = $Programa; Dados = $Dados }
    # a ação recebe a chave: a de verdade a devolve ao lugar até o Windows confirmar
    $chave.add_Click({ $t = $this.Tag; $t.Item.Ligado = [bool]$this.IsChecked; Invoke-Acao $t.Dados 'AlternarInicializacao' $t.Item $t.Item.Ligado $this })
    New-Linha -Icone (Get-IconeDoPrograma $Programa) -Texto $Programa.Nome -Direita $chave
}

function Update-BotaoInstalar($Botao) {
    $n = @($Botao.Tag.Catalogo | Where-Object Marcado).Count
    $texto = if ($n) { "Instalar ($n)" } else { 'Instalar' }
    $Botao.Content.Children[0].Text = $texto
    Set-Nome $Botao $texto
    $Botao.IsEnabled = $n -gt 0
    $Botao.Opacity = if ($n) { 1 } else { 0.4 }
}

function New-AbaInstalar([hashtable]$Dados) {
    $instalar = New-Botao 'Instalar' -Principal
    $instalar.Tag = $Dados
    $instalar.HorizontalAlignment = 'Right'; $instalar.Margin = '0,10,0,0'
    Update-BotaoInstalar $instalar
    $instalar.add_Click({ Invoke-Acao $this.Tag 'Instalar' @($this.Tag.Catalogo | Where-Object Marcado) })

    $busca = New-Busca 'Pesquisar programa'
    $lista = New-ListaAosPoucos $Dados.Catalogo -Contexto @{ Botao = $instalar; Busca = $busca.Texto } -Linha {
        param($p, $c)
        $caixa = New-Caixa $p.Nome -Marcada:([bool]$p.Marcado)
        $caixa.Tag = @{ Item = $p; Botao = $c.Botao }
        $caixa.add_Click({ $t = $this.Tag; $t.Item.Marcado = [bool]$this.IsChecked; Update-BotaoInstalar $t.Botao })
        $direita = $caixa
        if ($p.Instalado) {
            $direita = New-Object Windows.Controls.StackPanel
            $direita.Orientation = 'Horizontal'
            $ja = New-Texto 'Instalado' -Tamanho 12 -Cor 'Texto2'
            $ja.Margin = '0,0,14,0'
            [void]$direita.Children.Add($ja); [void]$direita.Children.Add($caixa)
        }
        $linha = New-Linha -Icone (Get-IconeDoPrograma $p) -Texto $p.Nome -Dica $p.Dica -Direita $direita
        Set-Dica $caixa $p.Dica
        $linha.Uid = $p.Nome
        # quem chega depois de a pessoa ter digitado já entra filtrado
        if ($p.Nome.IndexOf($c.Busca.Text, [StringComparison]::CurrentCultureIgnoreCase) -lt 0) { $linha.Visibility = 'Collapsed' }
        $linha
    }
    $busca.Texto.Tag = $busca.Texto.Tag   # o texto de exemplo continua em Tag
    $busca.Texto.Resources['lista'] = $lista.Child
    $busca.Texto.add_TextChanged({
        foreach ($l in $this.Resources['lista'].Children) {
            $l.Visibility = if ($l.Uid.IndexOf($this.Text, [StringComparison]::CurrentCultureIgnoreCase) -ge 0) { 'Visible' } else { 'Collapsed' }
        }
    })
    $busca.Quadro
    $lista
    $instalar
}

function New-TelaProgramas([hashtable]$Dados) {
    $direita = @()
    if ($Dados.Atualizacoes) {
        # quando não se sabe quantos têm versão nova, o botão não inventa um número
        $b = New-Botao "Atualizar $(if ($Dados.Atualizacoes -is [bool]) { 'todos' } else { $Dados.Atualizacoes })" -Principal
        $b.Tag = $Dados
        $b.add_Click({ Invoke-Acao $this.Tag 'AtualizarTodos' })
        $direita = @($b)
    }
    New-Cabecalho 'Programas' $direita

    $instalados = New-ListaAosPoucos $Dados.Instalados -Contexto $Dados -Linha {
        param($p, $Dados)
        $d = New-Object Windows.Controls.StackPanel
        $d.Orientation = 'Horizontal'
        $tam = New-Texto $p.Tamanho -Tamanho 12 -Cor 'Texto2'
        $tam.Margin = '0,0,14,0'
        $x = New-Botao '' -Icone 'delete_20_regular' -Dica 'Desinstalar'
        Set-Nome $x "Desinstalar $($p.Nome)"
        $x.Tag = @{ Item = $p; Dados = $Dados }
        $x.add_Click({
            Show-Confirmacao -Titulo "Desinstalar $($this.Tag.Item.Nome)?" -Texto 'Não dá para desfazer por aqui.' -Acao 'Desinstalar' -Origem $this -Argumento $this.Tag -AoConfirmar {
                param($c) Invoke-Acao $c.Dados 'Desinstalar' $c.Item
            }
        })
        [void]$d.Children.Add($tam); [void]$d.Children.Add($x)
        New-Linha -Icone (Get-IconeDoPrograma $p) -Texto $p.Nome -Direita $d
    }
    $inicializacao = New-ListaAosPoucos $Dados.Inicializacao -Contexto $Dados -Linha { param($p, $Dados) New-LinhaInicializacao $p $Dados }
    $emUso = New-ListaAosPoucos $Dados.EmUso -Contexto $Dados -Linha {
        param($p, $Dados)
        $d = New-Object Windows.Controls.StackPanel
        $d.Orientation = 'Horizontal'
        [void]$d.Children.Add((New-Texto $p.Memoria -Tamanho 12 -Cor 'Texto2'))
        # do Windows, antivírus e serviço não se encerram: nem botão têm
        if ($p.Encerravel -and $Dados.Acoes.Encerrar) {
            $x = New-Botao '' -Icone 'dismiss_circle_20_regular' -Dica 'Encerrar'
            Set-Nome $x "Encerrar $($p.Nome)"
            $x.Margin = '14,0,0,0'
            $x.Tag = @{ Item = $p; Dados = $Dados }
            $x.add_Click({
                Show-Confirmacao -Titulo "Encerrar $($this.Tag.Item.Nome)?" -Texto 'O que não foi salvo nele se perde.' -Acao 'Encerrar' -Origem $this -Argumento $this.Tag -AoConfirmar {
                    param($c) Invoke-Acao $c.Dados 'Encerrar' $c.Item
                }
            })
            [void]$d.Children.Add($x)
        }
        New-Linha -Icone (Get-IconeDoPrograma $p) -Texto $p.Nome -Direita $d
    }

    New-Abas -Nome 'Programas' -Abas @(
        @{ Nome = 'Instalados'; Itens = @($instalados) }
        @{ Nome = 'Instalar'; Itens = @(New-AbaInstalar $Dados) }
        @{ Nome = 'Ao iniciar'; Itens = @($inicializacao) }
        @{ Nome = 'Em uso'; Itens = @($emUso) })
}
