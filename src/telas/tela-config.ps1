# [parte] Configurações. Dados = @{ Tema; ModoLeve; PontoRestauracao; Chocolatey; Versao;
#   Leitor; Acoes = @{Tema;ModoLeve;PontoRestauracao;Chocolatey;ProcurarAtualizacao;AbrirRegistros;CriarPonto;RemoverLeitor} }
# A ação de uma chave recebe também o controle, para voltar atrás se não der para gravar

function New-LinhaOpcao([string]$Icone, [string]$Nome, [string]$Dica, [bool]$Ligada, [string]$Acao, $Dados) {
    $c = New-Chave $Nome -Ligada:$Ligada
    Set-Dica $c $Dica
    $c.Tag = @{ Acao = $Acao; Dados = $Dados }
    $c.add_Click({ $t = $this.Tag; $t.Dados[$t.Acao] = [bool]$this.IsChecked; Invoke-Acao $t.Dados $t.Acao ([bool]$this.IsChecked) $this })
    New-Linha -Icone $Icone -Texto $Nome -Dica $Dica -Direita $c
}

function New-LinhaBotao([string]$Icone, [string]$Nome, [string]$Rotulo, [string]$Acao, $Dados) {
    $b = New-Botao $Rotulo
    Set-Nome $b "${Rotulo}: $Nome"
    $b.Tag = @{ Acao = $Acao; Dados = $Dados }
    $b.add_Click({ Invoke-Acao $this.Tag.Dados $this.Tag.Acao })
    New-Linha -Icone $Icone -Texto $Nome -Direita $b
}

function New-TelaConfig([hashtable]$Dados) {
    New-Cabecalho 'Configurações'
    $tema = New-Escolha 'Tema' -Atual $Dados.Tema -Opcoes @(
        @{ Id = 'windows'; Nome = 'Igual ao Windows' }, @{ Id = 'claro'; Nome = 'Claro' }, @{ Id = 'escuro'; Nome = 'Escuro' })
    $tema.Tag = $Dados
    $tema.add_SelectionChanged({ $d = $this.Tag; $d.Tema = $this.SelectedItem.Uid; Invoke-Acao $d 'Tema' $d.Tema })
    New-Lista @(
        (New-Linha -Icone 'weather_sunny_20_regular' -Texto 'Tema' -Direita $tema)
        (New-LinhaOpcao 'flash_20_regular' 'Modo leve' 'Menos movimento, para PC fraco.' $Dados.ModoLeve 'ModoLeve' $Dados)
        (New-LinhaOpcao 'arrow_undo_20_regular' 'Ponto de restauração antes de mudar' 'Cria um ponto de restauração do Windows antes de aplicar mudanças.' $Dados.PontoRestauracao 'PontoRestauracao' $Dados)
        (New-LinhaOpcao 'arrow_download_20_regular' 'Usar o Chocolatey se o winget falhar' 'O Chocolatey é outro instalador de programas, usado só quando o winget não consegue.' $Dados.Chocolatey 'Chocolatey' $Dados))
    $mais = New-Lista @(
        (New-LinhaBotao 'history_20_regular' 'Ponto de restauração' 'Criar' 'CriarPonto' $Dados)
        (New-LinhaBotao 'arrow_sync_20_regular' "Versão $($Dados.Versao)" 'Procurar atualização' 'ProcurarAtualizacao' $Dados)
        (New-LinhaBotao 'folder_20_regular' 'Registros' 'Abrir' 'AbrirRegistros' $Dados)
        if ($Dados.Leitor) { New-LinhaBotao 'temperature_20_regular' 'Leitor de temperatura' 'Remover leitor' 'RemoverLeitor' $Dados }
        (New-Linha -Icone 'info_20_regular' -Texto 'Sobre' -Direita (New-Texto 'Gratuito e de código aberto' -Tamanho 12 -Cor 'Texto2')))
    $mais.Margin = '0,10,0,0'
    $mais
}
