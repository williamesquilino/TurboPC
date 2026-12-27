# [parte] O que ocupa espaço: aberta pela tela Limpar. A leitura roda em outra thread (dados\espaco.ps1).
# Sem a ligação (prévia), mostra dados inventados e não toca em nada.

$Espaco = @{}

function Show-Espaco {
    $Espaco.Aberta = $true
    $Espaco.Pasta = $null
    if (-not $Ligacao.Motor) {
        $Espaco.Analise = New-EspacoDeExemplo
        $Espaco.Unidade = 'C:\'
        $Espaco.Unidades = @(@{ Unidade = 'C:\'; Livre = 58GB; Total = 476GB }, @{ Unidade = 'D:\'; Livre = 610GB; Total = 931GB })
    } elseif (-not $Espaco.Analise -and -not $Espaco.Rodando) {
        $Espaco.Unidades = @(Get-UnidadesFixas)
        Start-AnaliseDeEspaco "$env:SystemDrive\"
    }
    Show-Tela 'limpar'
}

function Close-Espaco { $Espaco.Aberta = $false; Show-Tela 'limpar' }

function Update-TelaDoEspaco { if ($Espaco.Aberta -and $App.Janela -and $App.Tela -eq 'limpar') { Show-Tela 'limpar' } }

function Start-AnaliseDeEspaco([string]$Unidade) {
    if ($Espaco.Rodando) { $Espaco.Rodando.Controle.Cancelar = $true }
    $Espaco.Unidade = $Unidade
    $Espaco.Analise = $null; $Espaco.Erro = $null; $Espaco.Pasta = $null; $Espaco.Passo = 'Começando…'
    $corpo = {
        param($P, $Recados, $Controle)
        Get-AnaliseDeEspaco -Unidade $P.Unidade -Controle $Controle -LimiteSegundos 600 -Progresso { param($texto) $Recados.Enqueue(@{ Texto = $texto }) }
    }
    $Espaco.Rodando = Start-Trabalho -Tipo leitura -Solto -Limite 700 -Corpo $corpo -P @{ Unidade = $Unidade } -AoRecado {
        param($t, $m)
        if (-not [object]::ReferenceEquals($t, $Espaco.Rodando)) { return }
        $Espaco.Passo = $m.Texto
        if ($Espaco.Legenda) { $Espaco.Legenda.Text = $m.Texto }
    } -AoFim {
        param($t, $fim, $erro)
        # análise trocada por outra no meio do caminho: o resultado antigo não vale
        if (-not [object]::ReferenceEquals($t, $Espaco.Rodando)) { return }
        $Espaco.Rodando = $null
        $Espaco.Analise = $fim; $Espaco.Erro = $erro; $Espaco.Grandes = 10
        Update-TelaDoEspaco
    }
}

function Format-Idade($Data) {
    if (-not $Data) { return '' }
    $d = ((Get-Date) - $Data).TotalDays
    if ($d -lt 7) { 'esta semana' } elseif ($d -lt 31) { "há $([int][math]::Floor($d / 7)) semana(s)" }
    elseif ($d -lt 365) { "há $([int][math]::Floor($d / 30)) mês(es)" } else { "há $([int][math]::Floor($d / 365)) ano(s)" }
}

# ------------------------------------------------------------ ações

function Open-Local([string]$Caminho, [switch]$Arquivo) {
    if (-not $Ligacao.Motor) { return }
    $a = if ($Arquivo) { "/select,`"$Caminho`"" } else { "`"$($Caminho.TrimEnd('\'))\`"" }
    if ($Espaco.Explorar) { & $Espaco.Explorar $a } else { Start-Process explorer.exe $a }
}

function Confirm-ApagarEspaco($Alvo, $Origem) {
    if (-not $Ligacao.Motor) { Show-Aviso 'Prévia' 'Na prévia nada é apagado.'; return }
    if (-not (Test-PodeMudar)) { return }
    $texto = "$(Format-Espaco $Alvo.Tamanho)`n$($Alvo.Caminho)`n`nVai para a Lixeira: dá para recuperar. O espaço só é liberado quando a Lixeira for esvaziada."
    if ($Alvo.Caminho -match '\\OneDrive') { $texto += "`n`nEstá no OneDrive: apagar aqui apaga também na nuvem e nos outros aparelhos. Para só liberar espaço, use 'Deixar só na nuvem'." }
    Show-Confirmacao -Titulo "Apagar '$($Alvo.Nome)'?" -Texto $texto -Acao 'Mandar para a Lixeira' -Origem $Origem -Argumento $Alvo -AoConfirmar {
        param($alvo)
        $regra = @{ Perfis = @($Espaco.Analise.Perfis); Programas = @($Espaco.Analise.Protegidas); Permitidos = @($alvo.Permitidos) }
        Start-MudancaDeEspaco $alvo -P @{ Caminho = $alvo.Caminho; Tamanho = $alvo.Tamanho; Regra = $regra } -Corpo {
            param($P)
            Remove-ParaLixeira -Caminho $P.Caminho -Tamanho $P.Tamanho -Regra $P.Regra
        }
    }
}

function Confirm-SoNaNuvem($Alvo, $Origem) {
    if (-not $Ligacao.Motor) { Show-Aviso 'Prévia' 'Na prévia nada é mudado.'; return }
    if (-not (Test-PodeMudar)) { return }
    $texto = "Libera $(Format-Espaco $Alvo.Tamanho) no PC. O arquivo não é apagado: continua no OneDrive e baixa de novo quando você abrir (precisa de internet)."
    Show-Confirmacao -Titulo "Deixar '$($Alvo.Nome)' só na nuvem?" -Texto $texto -Acao 'Deixar na nuvem' -Origem $Origem -Argumento $Alvo -AoConfirmar {
        param($alvo)
        Start-MudancaDeEspaco $alvo -P @{ Caminho = $alvo.Caminho; Perfis = @($Espaco.Analise.Perfis) } -Corpo {
            param($P)
            Set-SoNaNuvem -Caminho $P.Caminho -Perfis $P.Perfis
        }
    }
}

# espera a vez como qualquer mudança; a linha só sai da tela se deu certo
function Start-MudancaDeEspaco($Alvo, [hashtable]$P, [scriptblock]$Corpo) {
    $P.Log = $Ligacao.Log
    $null = Start-Trabalho -Tipo espaco -Corpo $Corpo -P $P -Contexto $Alvo -AoFim {
        param($t, $fim, $erro)
        $alvo = $t.Contexto
        if ($erro -or -not $fim.Ok) { Show-Aviso "Nada mudou em '$($alvo.Nome)'" $(if ($erro) { $erro } else { $fim.Texto }); return }
        if ($t.P.Log) { try { Add-Content -LiteralPath $t.P.Log -Value "[$(Get-Date -Format 'HH:mm:ss')] Espaço: $($fim.Texto) $($alvo.Caminho)" -Encoding UTF8 } catch {} }
        $a = $Espaco.Analise
        if ($a) {
            $a.Grandes = @($a.Grandes | Where-Object { $_.Caminho -ne $alvo.Caminho })
            $a.Escondidos = @($a.Escondidos | Where-Object { $_.Caminho -ne $alvo.Caminho })
            $Espaco.Sairam[$alvo.Caminho] = $true
        }
        if ($alvo.Linha.Parent) { $alvo.Linha.Parent.Children.Remove($alvo.Linha) }
    }
}

# ------------------------------------------------------------ peças

function New-BarraDeEspaco([double]$Parte, [string]$Cor = 'Azul') {
    $Parte = [math]::Max(0.0, [math]::Min(1.0, $Parte))
    $g = New-Object Windows.Controls.Grid
    $g.Height = 4; $g.Margin = '0,6,0,2'
    foreach ($w in $Parte, (1 - $Parte)) {
        $c = New-Object Windows.Controls.ColumnDefinition
        $c.Width = New-Object Windows.GridLength $w, 'Star'
        [void]$g.ColumnDefinitions.Add($c)
    }
    foreach ($def in @(0, 2, 'Barra'), @(0, 1, $Cor)) {
        $b = New-Object Windows.Controls.Border
        $b.CornerRadius = 2
        $b.SetResourceReference([Windows.Controls.Border]::BackgroundProperty, $def[2])
        [Windows.Controls.Grid]::SetColumn($b, $def[0]); [Windows.Controls.Grid]::SetColumnSpan($b, $def[1])
        [void]$g.Children.Add($b)
    }
    $g
}

# linha com ícone, nome, explicação, barra (se $Parte >= 0), tamanho e botões
function New-LinhaDeEspaco([string]$Icone, [string]$Nome, [string]$Detalhe, [string]$Tamanho, [double]$Parte = -1, [object[]]$Botoes) {
    $direita = New-Object Windows.Controls.StackPanel
    $direita.Orientation = 'Horizontal'
    $t = New-Texto $Tamanho -Forte
    $t.Margin = '0,0,6,0'
    [void]$direita.Children.Add($t)
    foreach ($b in $Botoes) { if ($b) { $b.Margin = '6,0,0,0'; [void]$direita.Children.Add($b) } }
    $linha = New-Linha -Icone $Icone -Texto $Nome -Detalhe $(if ($Detalhe) { $Detalhe } else { ' ' }) -Direita $direita
    if ($Parte -ge 0) {
        $meio = $linha.Child.Children | Where-Object { [Windows.Controls.Grid]::GetColumn($_) -eq 1 }
        [void]$meio.Children.Add((New-BarraDeEspaco $Parte))
        if (-not $Detalhe) { $meio.Children[1].Visibility = 'Collapsed' }
    }
    $linha
}

function New-BotaoDeAcao([string]$Icone, [string]$Dica, $Alvo, [scriptblock]$AoClicar) {
    $b = New-Botao '' -Icone $Icone -Dica $Dica
    $b.Tag = $Alvo
    $b.add_Click($AoClicar)
    $b
}

# abrir local e, onde a regra deixa, apagar
function Get-BotoesDoItem([string]$Nome, [string]$Caminho, [long]$Tamanho, [bool]$Pasta, [string[]]$Permitidos) {
    $alvo = @{ Nome = $Nome; Caminho = $Caminho; Tamanho = $Tamanho; Pasta = $Pasta; Permitidos = $Permitidos }
    New-BotaoDeAcao 'folder_20_regular' "Abrir local de $Nome" $alvo { Open-Local $this.Tag.Caminho -Arquivo:(-not $this.Tag.Pasta) }
    $a = $Espaco.Analise
    if (Test-PodeApagar -Caminho $Caminho -Perfis @($a.Perfis) -Programas @($a.Protegidas) -Permitidos $Permitidos) {
        $b = New-BotaoDeAcao 'delete_20_regular' "Apagar $Nome" $alvo { $this.Tag.Linha = Get-LinhaDoBotao $this; Confirm-ApagarEspaco $this.Tag $this }
        $b
    }
}

function Get-LinhaDoBotao($Botao) {
    $e = $Botao
    while ($e -and -not ($e -is [Windows.Controls.Border] -and $e.MinHeight -eq 54)) { $e = $e.Parent }
    $e
}

# ------------------------------------------------------------ seções

function Update-Pastas {
    $a = $Espaco.Analise
    $onde = if ($Espaco.Pasta) { $Espaco.Pasta } else { $a.Raiz }
    $itens = @(Get-ItensDaPasta $a $onde 40 | Where-Object { ($_.Tamanho -ge 1MB -or $_.SemAcesso -or $_.Incompleta) -and -not $Espaco.Sairam[$_.Caminho] })
    $total = [double]($itens | ForEach-Object { $_.Tamanho } | Measure-Object -Sum).Sum
    $maior = [double]($itens | ForEach-Object { $_.Tamanho } | Measure-Object -Maximum).Maximum

    $linhas = @(
        $caminho = New-Texto "$($onde.TrimEnd('\'))\" -Tamanho 12 -Cor 'Texto2'
        $direita = $null
        if ($onde -ne $a.Raiz) {
            $direita = New-Botao 'Pasta de cima'
            $direita.add_Click({
                $cima = "$([IO.Path]::GetDirectoryName($Espaco.Pasta))".TrimEnd('\')
                $Espaco.Pasta = if ($cima -and $cima -ne $Espaco.Analise.Raiz) { $cima }
                Update-Pastas
            })
        }
        New-Linha -Icone 'hard_drive_20_regular' -Texto $caminho.Text -Direita $direita
        foreach ($i in $itens) {
            $parte = if ($maior) { $i.Tamanho / $maior } else { 0 }
            $detalhe = if ($i.SemAcesso) { 'O Windows não deixou abrir' } elseif ($total) { '{0:0}% desta pasta' -f (100 * $i.Tamanho / $total) }
            $botoes = @(
                if ($i.Pasta -and -not $i.SemAcesso) {
                    New-BotaoDeAcao 'chevron_right_20_regular' "Ver o que tem em $($i.Nome)" $i.Caminho { $Espaco.Pasta = $this.Tag; Update-Pastas }
                }
                Get-BotoesDoItem $i.Nome $i.Caminho $i.Tamanho $i.Pasta
            )
            New-LinhaDeEspaco $(if ($i.Pasta) { 'folder_20_regular' } else { 'document_20_regular' }) $i.Nome $detalhe (Format-TamanhoDoItem $i) $parte $botoes
        }
    )
    $Espaco.LugarDasPastas.Children.Clear()
    [void]$Espaco.LugarDasPastas.Children.Add((New-Lista $linhas))
}

function Update-Grandes {
    $todos = @($Espaco.Analise.Grandes)
    $linhas = @(foreach ($f in $todos | Select-Object -First $Espaco.Grandes) {
        $idade = Format-Idade $f.Data
        $icone = if ($f.Nome -match '\.(mp4|mkv|avi|mov|wmv|m4v)$') { 'video_20_regular' } elseif ($f.Nome -match '\.(jpe?g|png|heic|raw|psd)$') { 'image_20_regular' } else { 'document_20_regular' }
        $botoes = @(
            if ($f.Nuvem) {
                $alvo = @{ Nome = $f.Nome; Caminho = $f.Caminho; Tamanho = $f.Tamanho }
                New-BotaoDeAcao 'arrow_upload_20_regular' "Deixar só na nuvem $($f.Nome)" $alvo { $this.Tag.Linha = Get-LinhaDoBotao $this; Confirm-SoNaNuvem $this.Tag $this }
            }
            Get-BotoesDoItem $f.Nome $f.Caminho $f.Tamanho $false
        )
        New-LinhaDeEspaco $icone $f.Nome "$(if ($idade) { "Modificado $idade · " })$($f.Pasta)" (Format-Espaco $f.Tamanho) -1 $botoes
    })
    if (-not $linhas) { $linhas = @(New-Linha -Icone 'checkmark_circle_20_regular' -Texto 'Nenhum arquivo de 500 MB ou mais nas suas pastas') }
    $resto = $todos.Count - $Espaco.Grandes
    if ($resto -gt 0) {
        $mais = New-Botao "Mostrar mais $([math]::Min(10, $resto))"
        $mais.add_Click({ $Espaco.Grandes += 10; Update-Grandes })
        $linhas += New-Linha -Texto "$resto arquivo(s) a mais" -Direita $mais
    }
    $Espaco.LugarDosGrandes.Children.Clear()
    [void]$Espaco.LugarDosGrandes.Children.Add((New-Lista $linhas))
}

function New-LinhaEscondida($e) {
    $idade = Format-Idade $e.Data
    $detalhe = $e.Texto + $(if ($idade) { " Mexido pela última vez $idade." })
    $tamanho = "$(if ($e.Incompleta) { 'pelo menos ' })$(Format-Espaco $e.Tamanho)"
    $nome = $e.Titulo
    $botoes = @(
        switch ($e.Tipo) {
            'wsl' {
                New-BotaoDeAcao 'document_20_regular' 'Copiar o comando que remove este Linux' $e {
                    if (-not $Ligacao.Motor) { return }
                    $comando = "wsl --unregister $(if ($this.Tag.Extra) { $this.Tag.Extra } else { '<nome>' })"
                    Set-Clipboard -Value $comando
                    Show-Aviso 'Comando copiado' "$comando`n`nAbra o Terminal, cole e aperte Enter. Apaga tudo que está dentro desse Linux."
                }
            }
            'docker' { New-BotaoDeAcao 'apps_20_regular' 'Desinstalar Docker pela tela Programas' $null { Show-Tela 'programas' } }
            'restore' { New-BotaoDeAcao 'settings_20_regular' 'Abrir a Proteção do Sistema' $null { if ($Ligacao.Motor) { & $Ligacao.Abrir "$env:windir\System32\SystemPropertiesProtection.exe" } } }
        }
        if ($e.Caminho) {
            $arquivo = $e.Tipo -eq 'log'
            # cache e registro ficam no AppData: só estes, apontados pela análise, podem ir para a Lixeira
            $permitidos = if ($e.Tipo -in 'cache', 'log') { @($e.Caminho) }
            $curto = if ($arquivo) { [IO.Path]::GetFileName($e.Caminho) } else { $e.Titulo -replace '^[^:]+: ', '' }
            if ($e.Tipo -in 'cache', 'log', 'vm', 'isoext') { Get-BotoesDoItem $curto $e.Caminho $e.Tamanho (-not $arquivo) $permitidos }
            else { New-BotaoDeAcao 'folder_20_regular' "Abrir local de $curto" $e { Open-Local $this.Tag.Caminho } }
        }
    )
    New-LinhaDeEspaco $e.Icone $nome $detalhe $tamanho -1 $botoes
}

function New-LinhaDePrograma($p, [double]$Maior) {
    $jogo = $p.Tipo -in 'Steam', 'Epic', 'Jogo'
    $tipo = switch ($p.Tipo) { 'Steam' { 'Jogo da Steam' } 'Epic' { 'Jogo da Epic' } 'Jogo' { 'Jogo' } default { 'Programa' } }
    $b = New-BotaoDeAcao 'delete_20_regular' "Desinstalar $($p.Nome)" $p {
        $p = $this.Tag
        if ($p.Tipo -eq 'Epic') { Show-Aviso "Desinstalar $($p.Nome)" 'Abra a Epic Games, vá em Biblioteca, clique nos três pontinhos do jogo e em Desinstalar.'; return }
        if ($p.Tipo -eq 'Steam' -and "$($p.AppId)" -match '^\d+$') {
            if (-not $Ligacao.Motor) { return }
            # pelo Explorador, a Steam abre como o usuário comum, não como administrador
            $u = "steam://uninstall/$($p.AppId)"
            if ($Espaco.Explorar) { & $Espaco.Explorar $u } else { Start-Process explorer.exe $u }
            return
        }
        # os demais saem pela tela Programas, que já cuida da confirmação e da segurança
        Show-Tela 'programas'
    }
    New-LinhaDeEspaco $(if ($jogo) { 'games_20_regular' } else { 'apps_20_regular' }) $p.Nome $tipo (Format-Espaco $p.Tamanho) ($p.Tamanho / $Maior) @($b)
}

# ------------------------------------------------------------ a tela

function New-TelaEspaco {
    $voltar = New-Botao 'Voltar' -Icone 'arrow_undo_20_regular'
    Set-Nome $voltar 'Voltar para Limpar'
    $voltar.add_Click({ Close-Espaco })
    $direita = @($voltar)
    if (-not $Espaco.Rodando) {
        $de = New-Botao 'Analisar de novo' -Icone 'arrow_clockwise_20_regular'
        $de.add_Click({ if ($Ligacao.Motor) { $Espaco.Sairam = @{}; Start-AnaliseDeEspaco $Espaco.Unidade; Show-Tela 'limpar' } })
        $direita += $de
    }
    New-Cabecalho 'O que ocupa espaço' $direita
    if (-not $Espaco.Sairam) { $Espaco.Sairam = @{} }
    if (-not $Espaco.Grandes) { $Espaco.Grandes = 10 }

    if (@($Espaco.Unidades).Count -gt 1) {
        $unidades = New-Object Windows.Controls.WrapPanel
        $unidades.Margin = '0,0,0,12'
        foreach ($u in $Espaco.Unidades) {
            $b = New-Botao "$($u.Unidade.TrimEnd('\'))  ·  $(Format-Espaco $u.Livre) livres" -Principal:($u.Unidade -eq $Espaco.Unidade)
            $b.Margin = '0,0,8,0'; $b.Tag = $u.Unidade
            $b.add_Click({ if ($Ligacao.Motor) { $Espaco.Sairam = @{}; Start-AnaliseDeEspaco $this.Tag; Show-Tela 'limpar' } })
            [void]$unidades.Children.Add($b)
        }
        $unidades
    }

    if ($Espaco.Rodando) {
        $giro = New-Girador -Tamanho 92
        $giro.Margin = '0,70,0,0'; $giro.HorizontalAlignment = 'Center'
        $legenda = New-Texto $Espaco.Passo -Cor 'Texto2'
        $legenda.Margin = '0,20,0,20'; $legenda.HorizontalAlignment = 'Center'
        [Windows.Automation.AutomationProperties]::SetLiveSetting($legenda, 'Polite')
        $Espaco.Legenda = $legenda
        $cancelar = New-Botao 'Cancelar'
        $cancelar.HorizontalAlignment = 'Center'
        $cancelar.add_Click({ if ($Espaco.Rodando) { $Espaco.Rodando.Controle.Cancelar = $true }; $this.IsEnabled = $false })
        $giro; $legenda; $cancelar
        return
    }
    $a = $Espaco.Analise
    if (-not $a) {
        New-Lista @(New-Linha -Icone 'error_circle_20_filled' -CorIcone 'Erro' -Texto 'Não deu para analisar' -Detalhe "$($Espaco.Erro)")
        return
    }

    # resumo da unidade
    $cheio = $a.Usado / [math]::Max(1.0, $a.Total)
    $avisos = @(
        if ($a.Cancelado) { 'Análise cancelada: os números são parciais.' }
        if ($a.Estourou) { 'A análise passou de 10 minutos e parou: os números são parciais.' }
        if (@($a.SemAcesso).Count) { "Não deu para abrir $(@($a.SemAcesso).Count) pasta(s): o que está nelas aparece em 'Outros', não como zero." }
        if ($cheio -ge 0.9) { 'O disco está quase cheio: com menos de 10% livre o Windows fica lento e as atualizações falham.' }
    )
    $topo = New-Linha -Icone 'hard_drive_20_regular' -Texto "$(Format-Espaco $a.Usado) usados de $(Format-Espaco $a.Total)  ·  $(Format-Espaco $a.Livre) livres" -Detalhe $(if ($avisos) { $avisos -join ' ' } else { "Lido em $([int]$a.Segundos) s" })
    $meio = $topo.Child.Children | Where-Object { [Windows.Controls.Grid]::GetColumn($_) -eq 1 }
    [void]$meio.Children.Add((New-BarraDeEspaco $cheio $(if ($cheio -ge 0.9) { 'Erro' } else { 'Azul' })))
    if (@($a.SemAcesso).Count) { Set-Dica $topo ((@($a.SemAcesso) | Select-Object -First 15) -join "`n") }
    New-Lista @(
        $topo
        foreach ($k in $a.Resumo.Keys) {
            if ($a.Resumo[$k] -lt 100MB) { continue }
            $icone = switch ($k) { 'Windows' { 'window_20_regular' } 'Programas' { 'apps_20_regular' } 'Jogos' { 'games_20_regular' } 'Dados de programas' { 'settings_20_regular' }
                                   'Arquivos do sistema' { 'developer_board_20_regular' } 'Outros' { 'question_circle_20_regular' } default { 'document_20_regular' } }
            New-LinhaDeEspaco $icone $k '' (Format-Espaco $a.Resumo[$k]) ($a.Resumo[$k] / [math]::Max(1.0, $a.Usado))
        }
    )

    New-Secao 'Pastas que mais ocupam'
    $Espaco.LugarDasPastas = New-Object Windows.Controls.StackPanel
    Update-Pastas
    $Espaco.LugarDasPastas

    New-Secao 'Arquivos grandes'
    $Espaco.LugarDosGrandes = New-Object Windows.Controls.StackPanel
    Update-Grandes
    $Espaco.LugarDosGrandes

    if (@($a.Escondidos).Count) {
        New-Secao 'Escondidos que ocupam muito'
        New-Lista @(foreach ($e in $a.Escondidos) { New-LinhaEscondida $e })
    }
    if (@($a.Programas).Count) {
        New-Secao 'Programas e jogos que mais ocupam'
        $maior = [double]($a.Programas | ForEach-Object { $_.Tamanho } | Measure-Object -Maximum).Maximum
        New-Lista @(foreach ($p in $a.Programas) { New-LinhaDePrograma $p ([math]::Max(1.0, $maior)) })
    }
}

# ------------------------------------------------------------ prévia

function New-EspacoDeExemplo {
    $perfil = 'C:\Users\Exemplo'
    $item = { param($nome, $caminho, $pasta, [long]$tamanho, [switch]$SemAcesso)
        @{ Nome = $nome; Caminho = $caminho; Pasta = $pasta; Tamanho = $tamanho; SemAcesso = [bool]$SemAcesso; Incompleta = [bool]$SemAcesso } }
    $itens = @(
        & $item 'Jogos' 'C:\Jogos' $true 148GB
        & $item 'Users' 'C:\Users' $true 121GB
        & $item 'Program Files' 'C:\Program Files' $true 64GB
        & $item 'Windows' 'C:\Windows' $true 41GB
        & $item 'pagefile.sys' 'C:\pagefile.sys' $false 8GB
        & $item 'Arquivo do trabalho' 'C:\Arquivo do trabalho' $true 0 -SemAcesso
    )
    $arvore = @{ 'C:' = $itens }
    @{
        Raiz = 'C:'; Total = [long]476GB; Livre = [long]58GB; Usado = [long]418GB; Cancelado = $false; Estourou = $false; Segundos = 21
        Perfis = @($perfil); Protegidas = @(); SemAcesso = @('C:\Arquivo do trabalho')
        Resumo = [ordered]@{ Windows = [long]41GB; Programas = [long]52GB; Jogos = [long]180GB; 'Seus arquivos' = [long]86GB; 'Dados de programas' = [long]35GB; 'Arquivos do sistema' = [long]15GB; Outros = [long]9GB }
        Arvore = $arvore
        Grandes = @(
            [pscustomobject]@{ Nome = 'Férias na praia.mp4'; Caminho = "$perfil\Videos\Férias na praia.mp4"; Pasta = "$perfil\Videos"; Tamanho = [long]6.2GB; Data = (Get-Date).AddDays(-420); Nuvem = $false }
            [pscustomobject]@{ Nome = 'projeto-antigo.zip'; Caminho = "$perfil\OneDrive\projeto-antigo.zip"; Pasta = "$perfil\OneDrive"; Tamanho = [long]3.1GB; Data = (Get-Date).AddDays(-95); Nuvem = $true }
            [pscustomobject]@{ Nome = 'instalador.iso'; Caminho = "$perfil\Downloads\instalador.iso"; Pasta = "$perfil\Downloads"; Tamanho = [long]2.4GB; Data = (Get-Date).AddDays(-20); Nuvem = $false }
        )
        Escondidos = @(
            [pscustomobject]@{ Tipo = 'docker'; Icone = 'hard_drive_20_regular'; Titulo = 'Docker (disco virtual)'; Texto = 'Imagens e containers do Docker. O disco não diminui sozinho.'; Caminho = "$perfil\AppData\Local\Docker"; Tamanho = [long]22GB; Data = (Get-Date).AddDays(-60); Extra = $null; Incompleta = $false }
            [pscustomobject]@{ Tipo = 'cache'; Icone = 'apps_20_regular'; Titulo = 'Cache de programação: npm'; Texto = 'Pacotes baixados por ferramentas de programação. Elas baixam de novo quando precisar.'; Caminho = "$perfil\AppData\Local\npm-cache"; Tamanho = [long]4.3GB; Data = $null; Extra = $null; Incompleta = $false }
        )
        Programas = @(
            @{ Nome = 'Corrida Lunar'; Tipo = 'Steam'; AppId = '1'; Tamanho = [long]96GB; Caminho = 'C:\Jogos' }
            @{ Nome = 'Editor de Vídeo Exemplo'; Tipo = 'Programa'; Tamanho = [long]14GB; Caminho = '' }
        )
    }
}
