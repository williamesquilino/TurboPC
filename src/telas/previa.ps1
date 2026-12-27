# [parte] Prévia: os únicos dados de exemplo e as ações de mentira. Nenhum botão lê ou muda o PC.
# Tudo aqui é inventado. O programa de verdade troca estes dados e ações e usa as mesmas telas.
# Descrição e aviso das tarefas são cópia dos textos de src\biblioteca (um teste confere).

$Previa = @{}

# Marcas dos programas de exemplo (o programa final usa o ícone do próprio executável)
$PreviaMarcas = @{
    Chrome  = 256, @(
        '#FFFFFF', 'M128 199.2c39.3 0 71.2-31.9 71.2-71.2S167.3 56.8 128 56.8S56.8 88.7 56.8 128s31.9 71.2 71.2 71.2'
        '#229342', 'M35.9 93Q27.9 79.2 17.2 64A128 128 0 0 0 128 256q17.7-24.8 24-35.7q12.1-21 31.4-60.3a64 64 0 0 1-110.9 0Q46.4 111.2 35.9 93'
        '#FBC116', 'M128 256A128 128 0 0 0 256 128A128 128 0 0 0 238.8 64q-36.4-3.6-53.7-3.6q-19.6 0-57.1 3.6a64 64 0 0 1 55.4 32a64 64 0 0 1 0 64z'
        '#1A73E8', 'M128 178.7c28 0 50.7-22.7 50.7-50.7s-22.7-50.7-50.7-50.7s-50.7 22.7-50.7 50.7s22.7 50.7 50.7 50.7'
        '#E33B2E', 'M128 64h110.8a128 128 0 0 0-221.7 0l55.4 96a64 64 0 0 1 55.5-96z')
    Steam   = 259, @(
        'Texto', 'M127.8 0C60.4 0 5.2 52.4 0 119l68.7 28.7a35.8 35.8 0 0 1 20.4-6.4q1 0 2 .1l30.6-44.7v-.6c0-26.9 21.7-48.8 48.4-48.8c26.7 0 48.4 21.9 48.4 48.8s-21.7 48.8-48.4 48.8c-.4 0-.7 0-1.1 0l-43.6 31.4c0 .6 0 1.2 0 1.7c0 20.2-16.3 36.6-36.3 36.6c-17.6 0-32.3-12.7-35.6-29.4L4.4 164.7c15.2 54.3 64.7 94.1 123.4 94.1c70.8 0 128.2-57.9 128.2-129.4C256 57.9 198.6 0 127.8 0M80.4 196.3l-15.7-6.6c2.8 5.9 7.6 10.8 14 13.5c13.9 5.8 29.8-.8 35.6-14.8a27.6 27.6 0 0 0 0-21c-2.8-6.8-8-12.1-14.7-14.9c-6.7-2.8-13.8-2.7-20.1-.3l16.3 6.8c10.2 4.3 15.1 16.1 10.8 26.5c-4.3 10.3-16 15.2-26.2 10.9m122-100.3c0-17.9-14.5-32.5-32.2-32.5c-17.8 0-32.2 14.6-32.2 32.5s14.5 32.5 32.2 32.5c17.8 0 32.2-14.6 32.2-32.5m-56.4-.1c0-13.5 10.8-24.4 24.2-24.4c13.4 0 24.2 10.9 24.2 24.4s-10.8 24.4-24.2 24.4c-13.4 0-24.2-10.9-24.2-24.4')
    Discord = 256, @(
        '#5865F2', 'M216.9 16.6A208.5 208.5 0 0 0 164 0c-2.3 4.1-4.9 9.6-6.8 14q-29.5-4.4-58.5 0c-1.8-4.4-4.6-9.9-6.8-14a207.8 207.8 0 0 0-52.9 16.6C5.6 67.1-3.4 116.4 1.1 165c22.2 16.6 43.7 26.6 64.8 33.2A161 161 0 0 0 79.7 175.3a136.4 136.4 0 0 1-21.8-10.6a109 109 0 0 0 5.4-4.2c42.1 19.7 87.9 19.7 129.5 0a132 132 0 0 0 5.4 4.2a136 136 0 0 1-21.9 10.7c4 8 8.6 15.7 13.9 22.8c21.1-6.6 42.6-16.6 64.8-33.2c5.3-56.3-9.1-105.1-38.1-148.4M85.5 135.1c-12.6 0-23-11.8-23-26.2s10.1-26.2 23-26.2s23.2 11.8 23 26.2c0 14.4-10.1 26.2-23 26.2m85.1 0c-12.6 0-23-11.8-23-26.2s10.1-26.2 23-26.2c12.9 0 23.2 11.8 23 26.2c0 14.4-10.1 26.2-23 26.2')
}

function New-ItemExemplo {
    param([string]$Id, [string]$Nome, [string]$Icone, [string]$Descricao, [string]$Aviso, [string]$Botao, [switch]$Ligado, [switch]$Marcado, [long]$Tamanho)
    @{ Id = $Id; Nome = $Nome; Icone = $Icone; Descricao = $Descricao; Aviso = $Aviso; Botao = $Botao; Ligado = [bool]$Ligado; Marcado = [bool]$Marcado; Tamanho = $Tamanho }
}

# ------------------------------------------------------------ simulações

function Start-VerificacaoDeExemplo([object[]]$Passos) {
    $espera = Show-Espera
    Step-VerificacaoDeExemplo @{ Passos = $Passos; N = 0; Espera = $espera }
}
function Step-VerificacaoDeExemplo($d) {
    if ($d.Espera.Visita -ne $App.Visita) { return }
    if ($d.N -ge $d.Passos.Count) { Show-Tela 'reparar'; return }
    Set-EsperaPasso $d.Espera $d.Passos[$d.N][0] $d.Passos[$d.N][1]
    $d.N++
    Start-Depois 750 { param($d) Step-VerificacaoDeExemplo $d } $d
}

# Gira, mostra o certo e volta: nada é feito de verdade
function Start-BotaoDeExemplo($Botao) {
    if ($Botao -isnot [Windows.Controls.Button]) { return }
    Set-BotaoEstado $Botao girando
    Start-Depois 1100 { param($b) Set-BotaoEstado $b feito; Start-Depois 600 { param($b) Set-BotaoEstado $b normal } $b } $Botao
}

function Start-LimpezaDeExemplo([object[]]$Itens) {
    $total = [double]($Itens | ForEach-Object { $_.Tamanho } | Measure-Object -Sum).Sum
    $espera = Show-Espera
    Set-EsperaPasso $espera 'broom_20_regular' 'Limpando'
    Start-Depois 1500 { param($d) if ($d.Visita -eq $App.Visita) { Complete-Limpeza $d.Total } } @{ Total = $total; Visita = $espera.Visita }
}

function Set-TemaDeExemplo([string]$Escolha) {
    $App.TemaEscolhido = $Escolha
    Set-Tema $(if ($Escolha -eq 'windows') { Get-TemaDoWindows } else { $Escolha })
}

# ------------------------------------------------------------ dados

function Get-ResultadosDeExemplo {
    @{ Id = 'desligamentos'; Nome = 'Desligamentos'; Icone = 'energia'; Estado = 'urgente'; Texto = 'Desligou sozinho 7 vezes'
       Dicas = @(@{ Icone = 'flash_20_regular'; Texto = 'Confira cabo, tomada e filtro de linha' }
                 @{ Icone = 'broom_20_regular'; Texto = 'Limpe a poeira das ventoinhas' }
                 @{ Icone = 'wrench_20_regular'; Texto = 'Se continuar, teste a fonte com um técnico' }) }
    @{ Id = 'som'; Nome = 'Som'; Icone = 'som'; Estado = 'atencao'; Texto = 'Som parado'; Correcao = 'iniciarsom' }
    @{ Id = 'relogio'; Nome = 'Relógio'; Icone = 'relogio'; Estado = 'atencao'; Texto = 'Relógio atrasado'; Correcao = 'timesync' }
    foreach ($o in @('internet', 'Internet'), @('disco', 'Disco'), @('impressora', 'Impressora'), @('protecao', 'Proteção')) {
        @{ Id = $o[0]; Nome = $o[1]; Icone = $o[0]; Estado = 'certo'; Texto = "$($o[1]): sem problema" }
    }
}

# Para as fotos e os testes: os quatro estados da lista e os quatro resultados de uma correção
function Get-ResultadosDeEstado {
    @{ Id = 'disco'; Nome = 'Disco'; Icone = 'disco'; Estado = 'urgente'; Texto = 'Disco com erros: faça uma cópia dos seus arquivos'; Detalhe = 'Faça backup antes de qualquer reparo' }
    @{ Id = 'reinicio'; Nome = 'Reinício'; Icone = 'reiniciar'; Estado = 'atencao'; Texto = 'O Windows está esperando reiniciar'; Correcao = 'reiniciar' }
    @{ Id = 'telasazuis'; Nome = 'Telas azuis'; Icone = 'telaazul'; Estado = 'naoverificado'; Texto = 'x'; Motivo = 'tempo' }
    @{ Id = 'protecao'; Nome = 'Proteção'; Icone = 'protecao'; Estado = 'naoverificado'; Texto = 'x'; Motivo = 'permissao' }
    @{ Id = 'internet'; Nome = 'Internet'; Icone = 'internet'; Estado = 'certo'; Texto = 'Internet funcionando' }
}
function Get-ResultadosDeCorrecao {
    @{ Id = 'som'; Nome = 'Som'; Icone = 'som'; Estado = 'atencao'; Texto = 'Som'; Feito = @{ Resultado = 'resolvido' } }
    @{ Id = 'internet'; Nome = 'Internet'; Icone = 'internet'; Estado = 'urgente'; Texto = 'Internet'; Correcao = 'limpardns'; Feito = @{ Resultado = 'naoresolveu'; Proximo = 'Confira o cabo de rede' } }
    @{ Id = 'rede'; Nome = 'Rede'; Icone = 'internet'; Estado = 'atencao'; Texto = 'Rede'; Correcao = 'netreset'; Feito = @{ Resultado = 'reiniciar' } }
    @{ Id = 'atualizacoes'; Nome = 'Atualizações'; Icone = 'atualizacoes'; Estado = 'atencao'; Texto = 'Atualizações'; Correcao = 'wureset'; Feito = @{ Resultado = 'faltatestar'; Proximo = 'Procurar atualizações' } }
}

function New-DadosDeExemplo {
    $resultados = @(Get-ResultadosDeExemplo)
    $inicializacao = @(
        @{ Nome = 'Chrome'; Marca = $PreviaMarcas.Chrome; Ligado = $true }
        @{ Nome = 'Steam'; Marca = $PreviaMarcas.Steam; Ligado = $true }
        @{ Nome = 'Discord'; Marca = $PreviaMarcas.Discord; Ligado = $true }
        @{ Nome = 'VS Code'; Ligado = $false }
        @{ Nome = 'Edge'; Ligado = $true })
    $corrigir = { param($resultado, $contexto) Start-Depois 1100 { param($c) Complete-Correcao $c @{ Resultado = 'resolvido' } } $contexto }
    $verificar = { Start-VerificacaoDeExemplo @(@('globe_20_regular', 'Internet'), @('speaker_2_20_regular', 'Som'), @('hard_drive_20_regular', 'Disco'), @('print_20_regular', 'Impressora'), @('shield_20_regular', 'Proteção')) }
    $executar = { param($item, $botao) Start-BotaoDeExemplo $botao }
    $nada = { }
    $problemas = @{ Verificar = $verificar; Corrigir = $corrigir; TentarDeNovo = $verificar; Proximo = $nada; AlternarInicializacao = $nada }

    @{
        inicio = @{
            Resultados = $resultados; Inicializacao = $inicializacao; Acoes = $problemas
            Medidores = @(
                @{ Nome = 'Processador'; Icone = 'developer_board_20_regular'; Valor = 12; Legenda = 'Ryzen 5 3600' }
                @{ Nome = 'Vídeo'; Icone = 'desktop_20_regular'; Valor = 22; Legenda = 'GTX 1660 SUPER' }
                @{ Nome = 'Memória'; Icone = 'ram_20_regular'; Valor = 49; Legenda = '7,8 de 16 GB' }
                @{ Nome = 'Disco'; Icone = 'hard_drive_20_regular'; Valor = 84; Legenda = '74 GB livres' })
            Recentes = @(
                @{ Icone = 'broom_20_regular'; Texto = '4,2 GB liberados'; Quando = 'Hoje' }
                @{ Icone = 'globe_20_regular'; Texto = 'Internet reparada'; Quando = 'Ontem' }
                @{ Icone = 'top_speed_20_regular'; Texto = 'Modo Recomendado'; Quando = '20 dez.' })
        }
        reparar = @{
            Resultados = $resultados; SemCausa = $false
            Sintomas = @(
                @{ Id = 'seminternet'; Nome = 'Sem internet'; Icone = 'globe_20_regular' }
                @{ Id = 'semsom'; Nome = 'Sem som'; Icone = 'speaker_2_20_regular' }
                @{ Id = 'naoimprime'; Nome = 'Não imprime'; Icone = 'print_20_regular' }
                @{ Id = 'naoatualiza'; Nome = 'Não atualiza'; Icone = 'arrow_sync_20_regular' }
                @{ Id = 'lento'; Nome = 'PC lento'; Icone = 'top_speed_20_regular' })
            Ferramentas = @(
            (New-ItemExemplo optimizedisk 'Otimizar disco' hard_drive_20_regular 'Detecta sozinho: faz TRIM se for SSD e desfragmenta se for HD mecânico.' 'Em HD antigo a desfragmentação pode levar mais de uma hora.' -Botao Executar)
            (New-ItemExemplo sfc 'Arquivos do sistema' shield_20_regular 'Procura e corrige arquivos do Windows corrompidos. Bom para PC com erros estranhos ou tela azul.' 'Leva de 10 a 30 minutos.' -Botao Executar)
            (New-ItemExemplo dism 'Imagem do Windows' wrench_20_regular 'Conserta a base que o SFC usa. Rode antes do SFC quando o SFC não conseguir corrigir.' 'Precisa de internet e pode levar de 15 a 40 minutos.' -Botao Executar)
            (New-ItemExemplo chkdsk 'Erros no disco' document_search_20_regular 'Analisa o sistema de arquivos do C: sem precisar reiniciar (chkdsk /scan).' -Botao Executar)
            (New-ItemExemplo netreset 'Resetar a rede' globe_20_regular 'Para quando a internet "está conectada" mas nada abre.' 'Precisa reiniciar. Configurações de IP fixo e VPN podem precisar ser refeitas.' -Botao Executar)
            (New-ItemExemplo wureset 'Windows Update' arrow_sync_20_regular 'Para quando as atualizações ficam travadas em 0% ou falham sempre. Recria as pastas SoftwareDistribution e catroot2 (as antigas ficam com ".old").' 'O próximo Windows Update demora mais, porque ele reconstrói o histórico.' -Botao Executar)
            (New-ItemExemplo printqueue 'Fila de impressão' print_20_regular 'Para quando um documento trava a fila e nada mais imprime. Reinicia o Spooler e limpa os trabalhos presos.' 'Cancela todas as impressões que estão na fila.' -Botao Executar)
            (New-ItemExemplo timesync 'Relógio' clock_20_regular 'Sincroniza a hora com a internet ou com o servidor da empresa. Hora errada causa erro de certificado em sites e sistemas.' -Botao Executar)
            (New-ItemExemplo iconcache 'Ícones' image_20_regular 'Corrige ícones em branco, trocados ou que não atualizam na área de trabalho e no Explorador.' 'Vale depois de reiniciar.' -Botao Executar))
            Acoes = @{ Verificar = $verificar; Corrigir = $corrigir; TentarDeNovo = $verificar; Proximo = $nada; ReparoCompleto = $nada; Executar = $executar
                       Sintoma = { param($s) Start-VerificacaoDeExemplo @(@($s.Icone, $s.Nome), @('wrench_20_regular', 'Verificando a causa')) } }
        }
        limpar = @{
            Acoes = @{ Limpar = { param($itens) Start-LimpezaDeExemplo $itens }; Analisar = $nada }
            Itens = @(
            (New-ItemExemplo temp 'Temporários' document_20_regular 'Limpa a pasta Temp do Windows e de todos os usuários do PC. Arquivos em uso são ignorados.' -Marcado -Tamanho 1.3GB)
            (New-ItemExemplo wucache 'Atualizações antigas' arrow_sync_20_regular 'Apaga instaladores de atualizações já baixados e o cache de Otimização de Entrega. O Windows baixa de novo se precisar.' -Marcado -Tamanho 1.1GB)
            (New-ItemExemplo browsercache 'Navegadores' globe_20_regular 'Chrome, Edge, Brave e Firefox (todos os usuários). Apaga só o cache: senhas, favoritos, histórico e logins continuam.' -Marcado -Tamanho 1GB)
            (New-ItemExemplo appcache 'Cache dos apps' apps_20_regular 'Esses apps guardam GBs de cache que só crescem. Conversas, contas e configurações não são apagadas. Feche os apps antes.' -Marcado -Tamanho 600MB)
            (New-ItemExemplo thumbcache 'Miniaturas' image_20_regular 'Apaga as miniaturas de fotos e vídeos guardadas pelo Explorador. Ele recria só as que forem abertas de novo.' -Marcado -Tamanho 100MB)
            (New-ItemExemplo dumps 'Relatórios de erro' document_error_20_regular 'Remove relatórios do Windows Error Reporting, minidumps e MEMORY.DMP de travamentos antigos.' -Marcado -Tamanho 90MB)
            (New-ItemExemplo dns 'Cache de DNS' plug_connected_20_regular 'Resolve sites que não abrem ou abrem o endereço antigo depois de mudanças na rede.' -Marcado)
            (New-ItemExemplo recycle 'Lixeira' bin_recycle_20_regular 'Esvazia a Lixeira da unidade do sistema.' 'Apaga de vez o que está na Lixeira de TODOS os usuários.' -Tamanho 1.6GB)
            (New-ItemExemplo shadercache 'Shaders dos jogos' games_20_regular 'Resolve travadinhas e gráficos bugados que aparecem depois de trocar ou atualizar o driver de vídeo.' 'Os jogos ficam com travadinhas nos primeiros minutos enquanto recriam o cache. Use depois de atualizar o driver de vídeo.' -Tamanho 320MB)
            (New-ItemExemplo driverinstallers 'Instaladores de driver' developer_board_20_regular 'Esvazia as pastas C:\NVIDIA e C:\AMD, onde ficam os arquivos extraídos na instalação do driver de vídeo. O driver instalado não é afetado.' -Tamanho 780MB)
            (New-ItemExemplo cleanmgr 'Limpeza do Windows' broom_20_regular 'Roda a Limpeza de Disco do próprio Windows com todas as opções de sistema: instalações antigas do Windows, atualizações substituídas, logs de instalação e mais.' 'Pode levar de 5 a 30 minutos. Apaga o Windows.old: depois não dá para voltar para a versão anterior do Windows.')
            (New-ItemExemplo componentcleanup 'Componentes antigos' window_20_regular 'Remove versões antigas de atualizações já instaladas. Costuma liberar alguns GB.' 'Pode levar de 5 a 20 minutos.'))
        }
        desempenho = @{
            Acoes = @{ AplicarModo = $nada; Alternar = $nada; Executar = $executar }
            Modos = @(
                @{ Id = 'Recomendado'; Nome = 'Recomendado'; Icone = 'checkmark_circle'; Marcado = $true; Resumo = 'Só o que melhora sem tirar nada que você use ou veja. Dá para desfazer no Histórico.' }
                @{ Id = 'Escritorio'; Nome = 'Escritório'; Icone = 'desktop'; Resumo = 'Para PC de trabalho: limpa e ajusta o que pesa no dia a dia. Dá para desfazer no Histórico.' }
                @{ Id = 'Jogos'; Nome = 'Jogos'; Icone = 'games'; Resumo = 'Prioriza o jogo e não mexe no que é do Xbox. Dá para desfazer no Histórico.' }
                @{ Id = 'Maximo'; Nome = 'Máximo'; Icone = 'flash'; Resumo = 'Tudo do modo Jogos, sem efeitos visuais e com energia no máximo. Gasta mais energia.' })
            Principais = @(
            (New-ItemExemplo powerplan 'Energia no máximo' flash_20_regular 'Impede que o processador fique "economizando" e travando o sistema. Faz bastante diferença em PCs fracos.' -Ligado)
            (New-ItemExemplo startupdelay 'Iniciar mais rápido' power_20_regular 'Tira o atraso artificial que o Windows coloca nos programas de inicialização e deixa os menus abrirem mais rápido.' -Ligado)
            (New-ItemExemplo browserbg 'Fechar navegadores de verdade' globe_20_regular 'Impede o Edge e o Chrome de continuarem rodando depois de fechados e de abrirem junto com o Windows (Inicialização Turbo). Economiza bastante RAM.' 'O Edge e o Chrome vão mostrar "Gerenciado pela sua organização". É normal, é assim que a configuração é aplicada.')
            (New-ItemExemplo visualfx 'Menos animações' window_20_regular 'Desliga animações, sombras e transições, mas mantém as fontes suaves para não ficar feio. Vale após sair e entrar de novo.')
            (New-ItemExemplo transparency 'Sem transparência' eye_off_20_regular 'Remove o efeito de vidro da barra de tarefas e do menu Iniciar, que pesa em placas de vídeo integradas antigas.'))
            Extras = @(
            (New-ItemExemplo gamedvr 'Sem gravação de jogos' video_20_regular 'Desliga a gravação em segundo plano do Game DVR, que consome CPU e disco à toa em PC de escritório.')
            (New-ItemExemplo services 'Sem serviços de escritório inúteis' settings_20_regular 'Serviços do Xbox, modo demonstração de loja, mapas offline e compartilhamento do Windows Media Player.' 'Não use em PC de jogos: quebra o Game Pass, o app Xbox e o login Xbox de vários jogos.')
            (New-ItemExemplo suggestions 'Sem dicas e propaganda' lightbulb_20_regular 'Impede o Windows de instalar Candy Crush & cia., mostrar propaganda no menu Iniciar e ficar dando "dicas".')
            (New-ItemExemplo bloat 'Apps pré-instalados' delete_20_regular 'Xbox, Solitaire, Clipchamp, Notícias, Dicas, Hub de Comentários, Mixed Reality, Spotify, Disney+, jogos da King etc.' 'Remove de todos os usuários. Não mexe em Calculadora, Fotos, Loja, Office, Teams nem Outlook. Não use em PC de jogos (remove o app Xbox).' -Botao Remover)
            (New-ItemExemplo backgroundapps 'Apps da Loja parados ao fechar' apps_20_regular 'Impede que apps da Microsoft Store fiquem rodando escondidos depois de fechados.' 'Pode atrasar notificações de apps da Loja (inclusive o novo Teams).')
            (New-ItemExemplo indexing 'Sem indexação da pesquisa' search_20_regular 'Desliga o serviço Windows Search, que fica lendo o disco o tempo todo.' 'A pesquisa do Outlook e do Explorador fica bem mais lenta. Use só em PC com HDD que vive com disco a 100%.')
            (New-ItemExemplo hibernate 'Sem hibernação' weather_moon_20_regular 'Apaga o hiberfil.sys e libera alguns GB no C: (o tamanho depende da RAM).' 'Desliga a hibernação e a Inicialização Rápida. Em notebook, perde a opção Hibernar.'))
        }
        jogos = @{
            Acoes = @{ Otimizar = $nada; Alternar = $nada; Executar = $executar; Equipamento = $nada }
            Equipamento = @(
                @{ Id = 'driver'; Icone = 'developer_board_20_regular'; Texto = 'GTX 1660 SUPER'; Botao = 'Baixar driver' }
                @{ Id = 'hz'; Icone = 'desktop_20_regular'; Texto = 'Monitor em 60 Hz'; Botao = 'Usar 144 Hz' }
                @{ Id = 'fps'; Icone = 'top_speed_20_regular'; Texto = 'Teste de FPS'; Botao = 'Medir' })
            Principais = @(
            (New-ItemExemplo gamemode 'Modo de Jogo' games_20_regular 'O Windows prioriza o jogo aberto e segura atualizações e notificações enquanto você joga. Reduz travadinhas.' -Ligado)
            (New-ItemExemplo gpupref 'Placa de vídeo dedicada' developer_board_20_regular 'Marca os jogos da Steam e da Epic como "Alto desempenho" nas configurações de gráficos do Windows (em notebook, impede o jogo de rodar no vídeo integrado) e liga as otimizações para jogos em janela do Windows 11.' -Ligado)
            (New-ItemExemplo mouseaccel 'Mouse sem aceleração' cursor_20_regular 'Desliga a "precisão aprimorada do ponteiro": o mesmo movimento da mão sempre gira a mesma distância. Melhora a mira em jogos de tiro.' 'O mouse vai parecer diferente no Windows nos primeiros minutos.' -Ligado)
            (New-ItemExemplo stickykeys 'Sem Teclas de Aderência' keyboard_20_regular 'Apertar Shift 5 vezes (comum em jogos) não abre mais o aviso de Teclas de Aderência e minimiza o jogo. A acessibilidade continua disponível nas Configurações.' -Ligado))
            Extras = @(
            (New-ItemExemplo hags 'GPU acelerada por hardware' desktop_20_regular 'A própria placa de vídeo gerencia sua memória. Menos latência e às vezes alguns FPS a mais; necessário para o DLSS Frame Generation.' 'Em alguns jogos competitivos (como o Valorant) pode baixar o FPS. Ligue só se for usar o DLSS Frame Generation (RTX 4000 ou mais nova). Vale após reiniciar.')
            (New-ItemExemplo gamepriority 'Prioridade para jogos' top_speed_20_regular 'Ajusta o agendador multimídia do Windows para dar mais prioridade a jogos do que a tarefas de fundo.')
            (New-ItemExemplo deliveryp2p 'Não enviar atualizações' arrow_upload_20_regular 'Impede que o Windows use sua internet para enviar atualizações para outros computadores. Evita picos de ping no meio do jogo.' 'Em empresas que usam compartilhamento de atualizações na rede local, deixe desligado.')
            (New-ItemExemplo ultimate 'Desempenho Máximo' flash_20_regular 'Plano escondido do Windows que tira até as micro-economias de energia do processador. Um passo além do Alto Desempenho.' 'Só para PC de mesa. Consome mais energia mesmo parado; em notebook acaba com a bateria.')
            (New-ItemExemplo powerthrottle 'Sem freio em segundo plano' power_20_regular 'O Windows 10/11 "freia" programas que ele acha que estão em segundo plano. Às vezes freia o jogo, o Discord ou o OBS junto.' 'Em notebook, gasta mais bateria.')
            (New-ItemExemplo nvidiadrv 'Driver NVIDIA' developer_board_20_regular 'Muda as configurações globais do Painel de Controle NVIDIA só no que não tem efeito colateral: placa sempre em velocidade máxima durante o jogo, filtragem de textura em desempenho e o monitor na taxa mais alta. Não mexe em baixa latência nem no cache (use o NVIDIA Reflex dentro do jogo).' -Botao Aplicar)
            (New-ItemExemplo amddrv 'Driver AMD' developer_board_20_regular 'Deixa o cache de shaders do driver sempre ligado, o que reduz as travadinhas quando o jogo carrega efeitos novos. Depois, aperte Alt+R e ligue o HYPR-RX (Anti-Lag + Radeon Boost), o modo de desempenho oficial da AMD.' -Botao Aplicar))
        }
        windows = @{
            Acoes = @{ Alternar = $nada; Executar = $executar }
            Privacidade = @{ Principais = @(
            (New-ItemExemplo telemetry 'Menos coleta de dados' shield_20_regular 'Desliga o serviço de coleta de dados (DiagTrack) e tarefas agendadas que pesam no PC, como o Compatibility Appraiser.' -Ligado)
            (New-ItemExemplo adsid 'Sem anúncios personalizados' megaphone_20_regular 'Impede que apps usem um identificador para mostrar propaganda personalizada.' -Ligado)
            (New-ItemExemplo websearch 'Pesquisar só no PC' search_20_regular 'A pesquisa do Iniciar passa a procurar só no PC. Fica mais rápida e não manda o que é digitado para a internet.' -Ligado)
            (New-ItemExemplo widgets 'Sem notícias na barra' news_20_regular 'Remove o painel de notícias e clima da barra de tarefas, que fica carregando conteúdo da internet.'))
                Extras = @(
            (New-ItemExemplo activity 'Sem histórico de atividades' history_20_regular 'Para de registrar e enviar tudo o que é aberto no PC (linha do tempo).')
            (New-ItemExemplo copilot 'Sem Copilot' chat_20_regular 'Esconde o Copilot da barra de tarefas via política.')
            (New-ItemExemplo recall 'Sem Recall' image_20_regular 'Impede o Windows 11 de tirar "fotos" da tela o tempo todo para a busca com IA. Só existe em PCs Copilot+, nos outros não muda nada.')
            (New-ItemExemplo cortana 'Sem Cortana' mic_20_regular 'Desliga a assistente no Windows 10, que fica carregada na memória sem ninguém usar.')
            (New-ItemExemplo feedback 'Sem pedidos de opinião' comment_20_regular 'Para os pop-ups pedindo avaliação do Windows e o uso dos dados de diagnóstico para mostrar dicas e propaganda.')) }
            DiaADia = @{ Principais = @(
            (New-ItemExemplo fileext 'Mostrar o tipo dos arquivos' document_20_regular 'Mostra o ".pdf", ".exe" no nome. Ajuda a não cair em vírus do tipo "nota_fiscal.pdf.exe" que chega por e-mail.' -Ligado)
            (New-ItemExemplo numlock 'Num Lock ao iniciar' keyboard_20_regular 'O teclado numérico já vem ligado na tela de senha e depois do login. Acaba com o "minha senha não entra".' -Ligado)
            (New-ItemExemplo thispc 'Abrir em Este Computador' folder_20_regular 'Abre mostrando os discos e pastas em vez de "Acesso rápido" / "Início".'))
                Extras = @(
            (New-ItemExemplo classicmenu 'Menu de clique direito completo' cursor_20_regular 'Volta o menu do botão direito do Windows 10, sem precisar clicar em "Mostrar mais opções".' 'Só Windows 11. Vale depois de reiniciar ou sair e entrar.')
            (New-ItemExemplo taskbarleft 'Iniciar à esquerda' window_20_regular 'Alinha a barra de tarefas à esquerda, como no Windows 10. Usuários acostumados agradecem.' 'Só Windows 11.')
            (New-ItemExemplo endtask 'Finalizar tarefa na barra' dismiss_circle_20_regular 'Clique direito num programa travado na barra de tarefas > Finalizar tarefa, sem abrir o Gerenciador de Tarefas.' 'Só Windows 11 (23H2 ou mais novo).')) }
        }
        programas = @{
            Atualizacoes = 3; Inicializacao = $inicializacao
            Acoes = @{ AtualizarTodos = $nada; Desinstalar = $nada; Instalar = $nada; AlternarInicializacao = $nada }
            Instalados = @(
                @{ Nome = 'Chrome'; Marca = $PreviaMarcas.Chrome; Tamanho = '742 MB' }
                @{ Nome = 'Steam'; Marca = $PreviaMarcas.Steam; Tamanho = '1,2 GB' }
                @{ Nome = 'Discord'; Marca = $PreviaMarcas.Discord; Tamanho = '418 MB' }
                @{ Nome = 'VS Code'; Tamanho = '386 MB' }
                @{ Nome = 'Edge'; Tamanho = '690 MB' })
            Catalogo = @(
                @{ Nome = 'Google Chrome'; Marca = $PreviaMarcas.Chrome; Dica = 'O navegador mais usado.' }
                @{ Nome = 'Mozilla Firefox'; Dica = 'Leve e focado em privacidade.' }
                @{ Nome = 'LibreOffice'; Dica = 'Pacote Office gratuito: Writer, Calc e Impress.' }
                @{ Nome = '7-Zip'; Dica = 'Abre .zip, .rar e .7z. Gratuito.' }
                @{ Nome = 'VLC'; Dica = 'Toca qualquer vídeo ou música.' }
                @{ Nome = 'AnyDesk'; Dica = 'Suporte remoto rápido.' })
            EmUso = @(
                @{ Nome = 'Chrome'; Marca = $PreviaMarcas.Chrome; Memoria = '1,8 GB' }
                @{ Nome = 'Discord'; Marca = $PreviaMarcas.Discord; Memoria = '412 MB' }
                @{ Nome = 'Steam'; Marca = $PreviaMarcas.Steam; Memoria = '268 MB' })
        }
        historico = @{
            Acoes = @{ Desfazer = $nada; Relatorio = $nada; Restauracao = $nada }
            Dias = @(
                @{ Nome = 'Hoje'; Itens = @(
                    @{ Icone = 'broom_20_regular'; Texto = '4,2 GB liberados'; Hora = '13:32' }
                    @{ Icone = 'cursor_20_regular'; Texto = 'Mouse sem aceleração'; Hora = '13:25'; Desfaz = $true }
                    @{ Icone = 'games_20_regular'; Texto = 'Modo de Jogo'; Hora = '13:25'; Desfaz = $true }) }
                @{ Nome = 'Ontem'; Itens = @(
                    @{ Icone = 'globe_20_regular'; Texto = 'Internet reparada'; Hora = '19:04' }
                    @{ Icone = 'print_20_regular'; Texto = 'Impressora destravada'; Hora = '18:47' }) })
        }
        config = @{
            Tema = $App.TemaEscolhido; ModoLeve = $false; PontoRestauracao = $true; Chocolatey = $false; Versao = '2.0 (prévia)'
            Acoes = @{
                Tema = { param($t) Set-TemaDeExemplo $t }; ModoLeve = { param($l) $App.Leve = $l -or (Test-ModoLeve) }
                PontoRestauracao = $nada; Chocolatey = $nada; ProcurarAtualizacao = $nada; AbrirRegistros = $nada; CriarPonto = $nada
            }
        }
    }
}

function Register-TelasExemplo {
    $Telas.Clear()
    $Previa.Clear()
    $dados = New-DadosDeExemplo
    foreach ($k in $dados.Keys) { $Previa[$k] = $dados[$k] }
    Register-Tela -Id inicio -Nome 'Início' -Icone home -Construir { New-TelaInicio -Dados $Previa.inicio }
    Register-Tela -Id reparar -Nome 'Reparar' -Icone wrench -Construir { New-TelaReparar -Dados $Previa.reparar }
    Register-Tela -Id limpar -Nome 'Limpar' -Icone broom -Construir { New-TelaLimpar -Dados $Previa.limpar }
    Register-Tela -Id desempenho -Nome 'Desempenho' -Icone top_speed -Construir { New-TelaDesempenho -Dados $Previa.desempenho }
    Register-Tela -Id jogos -Nome 'Jogos' -Icone games -Construir { New-TelaJogos -Dados $Previa.jogos }
    Register-Tela -Id windows -Nome 'Windows' -Icone window -Construir { New-TelaWindows -Dados $Previa.windows }
    Register-Tela -Id programas -Nome 'Programas' -Icone apps -Construir { New-TelaProgramas -Dados $Previa.programas }
    Register-Tela -Id historico -Nome 'Histórico' -Icone history -Construir { New-TelaHistorico -Dados $Previa.historico }
    Register-Tela -Id config -Nome 'Configurações' -Icone settings -Construir { New-TelaConfig -Dados $Previa.config }
}
