# TurboPC

Criado por **William Silva Esquilino**.

Otimizador gratuito e de código aberto para Windows 10/11, pensado para PCs antigos.

## Como usar

1. Baixe o **TurboPC.exe** na página de [Releases](https://github.com/williamesquilino/TurboPC/releases/latest).
2. Dê dois cliques e aceite o pedido de administrador.
3. Na tela **Início**, clique em **Verificar**.

Se o Windows bloquear o arquivo ("Este arquivo veio de outro computador"), clique com o botão direito > Propriedades > marque **Desbloquear**.

Rodando pelo `TurboPC.ps1` sem aceitar o administrador, a janela abre só para leitura: nada é mudado no PC.

## As telas

| Tela | O que tem |
|---|---|
| **Início** | Uso de processador, vídeo, memória e disco; o que precisa de atenção; programas que abrem com o Windows; o que foi feito há pouco |
| **Reparar** | Verificação do PC, "Por que está lento", reparo completo (saúde do disco, ponto de restauração, chkdsk, DISM e SFC), ferramentas e relatório |
| **Limpar** | Quanto cada limpeza apagaria, medido antes; a Lixeira pergunta à parte. O que não dá para medir aparece como "Não medido" |
| **Desempenho** | Os modos, com uma revisão antes de aplicar, e os ajustes um a um |
| **Jogos** | Modo Jogos, ajustes para jogos e teste de FPS |
| **Windows** | Chaves de privacidade e de uso no dia a dia |
| **Programas** | Instalados (desinstalar), instalar (winget, com Chocolatey opcional), o que abre ao iniciar e o que está em uso (encerrar) |
| **Histórico** | O que o TurboPC fez, com **Desfazer** quando dá, Restauração do Sistema e relatório |
| **Configurações** | Tema, modo leve, ponto de restauração antes de mudar, atualização e registros |

## Modos

| Modo | Para quem | O que faz |
|---|---|---|
| **Recomendado** | Qualquer PC | Limpeza, menos coisa rodando escondida, inicialização mais rápida e menos telemetria |
| **Escritório** | PC de trabalho | Recomendado mais Windows mais leve e serviços do Xbox desligados |
| **Jogos** | PC de jogos | Limpeza, Modo de Jogo, mouse sem aceleração e ajustes da placa de vídeo. Não mexe no Xbox |
| **Máximo** | PC fraco | Jogos mais visual simplificado e apps da Loja sem segundo plano |

Em notebook, os modos não mexem no plano de energia.

## Desfazer

Antes de mudar uma configuração, o TurboPC guarda o valor antigo. Em **Histórico**, **Desfazer** volta registro, serviços, tarefas agendadas, plano de energia e hibernação. Arquivos apagados na limpeza, programas removidos, reset de rede e ajustes do driver de vídeo não voltam. Os registros do desfazer ficam em `C:\ProgramData\TurboPC\desfazer`.

## O que ocupa espaço

Na tela **Limpar**, a linha **O que ocupa espaço** lê a unidade (sem mudar nada) e mostra:

- quanto vai para Windows, programas, jogos, seus arquivos e dados de programas;
- as pastas maiores, para entrar nelas uma a uma;
- arquivos de 500 MB ou mais, com **Deixar só na nuvem** para os do OneDrive;
- o que costuma passar despercebido: Docker, WSL, máquinas virtuais, Minecraft, caches de programação, registros gigantes, pontos de restauração;
- os programas e jogos que mais pesam.

A leitura leva de alguns segundos a cerca de um minuto, pode ser cancelada e para aos 10 minutos. Pasta que o Windows não deixa abrir aparece como "Sem acesso"; como administrador abrem mais. Apagar só existe nas pastas da pessoa e em outras unidades (e nos caches e registros que a análise apontou), nunca em pasta do Windows, de programa ou de jogo.

## Avisos que vale ler

- **BitLocker ligado:** guarde a chave de recuperação antes de mexer na BIOS, no Modo de Segurança ou em reparo fora do Windows. O TurboPC avisa, mas nunca lê a chave.
- **Temperatura do processador:** precisa de um leitor opcional (PawnIO e LibreHardwareMonitor), instalado só se você aceitar e removível em Configurações. Alguns anticheats de jogos podem bloquear o leitor ou o jogo.
- **Programa suspeito:** quando um programa sem assinatura pesa a partir de uma pasta temporária, o TurboPC sugere a verificação completa do antivírus. Ele não é antivírus e não apaga nada.

## O que ele não faz

- Não desliga o Windows Update, o Defender nem o Firewall.
- Não mexe em arquivos pessoais, senhas ou favoritos.
- Não apaga de vez o que você manda apagar na análise de espaço: vai para a Lixeira, e se não couber, nada é apagado.

## Sem janela (vários PCs)

```
powershell -ExecutionPolicy Bypass -File TurboPC.ps1 -Auto
powershell -ExecutionPolicy Bypass -File TurboPC.ps1 -Auto -Perfil Jogos
powershell -ExecutionPolicy Bypass -File TurboPC.ps1 -Auto -Tasks temp,wucache,dns,visualfx
powershell -ExecutionPolicy Bypass -File TurboPC.ps1 -List
powershell -ExecutionPolicy Bypass -File TurboPC.ps1 -Verificar -Saida relatorio.html   # sai com 0 (certo), 1 (problema) ou 2 (não verificado)
powershell -ExecutionPolicy Bypass -File TurboPC.ps1 -Atualizar
```

`-Perfil` aceita `Recomendado` (padrão), `Escritorio`, `Jogos`, `Maximo` e `Gpu`. `-NoRestorePoint` pula o ponto de restauração.

Os `.exe` **TurboPC-Auto-Recomendado**, **TurboPC-Auto-Escritorio** e **TurboPC-Auto-Jogos** aplicam o modo do nome, sem janela. `-NoPause` não espera o Enter no final.

## Atualização

Ao abrir, o TurboPC confere se há versão nova no GitHub. Se houver, pergunta antes; ao aceitar, baixa o `.exe`, confere o SHA-256 publicado, troca o arquivo e abre de novo. `-Atualizar` faz o mesmo sem janela.

## Para quem mexe no código

O `TurboPC.ps1` é **gerado** a partir de `src/`: não edite ele direto.

| Pasta | O que tem |
|---|---|
| `src/core/` | Parâmetros, versão, pedido de administrador e modos sem janela |
| `src/biblioteca/` | As tarefas, os modos e o desfazer |
| `src/diagnostico/` | Verificações, lentidão, correções e reparo |
| `src/telas/` e `src/dados/` | A janela e o que cada tela lê |
| `src/interface/` | Teste de FPS, instalação de programas e atualização |
| `src/TurboPC2.main.ps1` | A janela; é onde fica a lista das partes |
| `src/TurboPC.main.ps1` | A entrada final: linha de comando mais a janela |

- Gerar: `powershell -ExecutionPolicy Bypass -File build.ps1 -SoGerar`
- Testar: `powershell -NoProfile -ExecutionPolicy Bypass -File testes\rodar.ps1`
- Compilar os `.exe` (módulo `ps2exe`): `powershell -ExecutionPolicy Bypass -File build.ps1`
- Teste que muda o Windows de verdade: só no GitHub Actions (**Teste real**), por push na branch `teste-real` ou à mão.
- Publicar: troque o `$AppVersion` em `src/core/cabecalho.ps1`, escreva `docs/notas-<versão>.md`, gere, faça o commit e envie a tag `v<versão>`.

## Créditos e licenças

| O quê | De quem | Licença |
|---|---|---|
| Ícones Fluent System Icons | Microsoft | MIT ([texto](licencas/fluent-system-icons.txt)) |
| PresentMon (teste de FPS, baixado pelo winget) | Intel | MIT |
| NVIDIA Profile Inspector (ajustes do driver, baixado pelo winget) | Orbmu2k | MIT |
| LibreHardwareMonitor (leitor de temperatura, opcional) | LibreHardwareMonitor | MPL 2.0 ([texto](licencas/LibreHardwareMonitor-MPL-2.0.txt)) |
| PawnIO (driver do leitor, opcional) | namazso | GPL 2.0 com exceção ([texto](licencas/PawnIO-GPL-2.0.txt), [exceção](licencas/PawnIO-excecao.txt)) |
| Módulos do PawnIO | namazso | LGPL ([texto](licencas/PawnIO.Modules-LGPL.txt)) |
