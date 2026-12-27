# TurboPC 2.0: visual novo e reparo completo

Data: 27/12/2026. Visual aprovado pelo William. Este documento aguarda aprovação.
Referência de aparência e movimento: `2026-12-27-turbopc-2-prototipo.html` (dados de exemplo).

## Por que

O TurboPC otimiza bem, mas não descobre o que está errado no PC. A 2.0 passa a **verificar, corrigir e testar de novo**, com um visual limpo, leve e com mais ícones do que texto.

## Objetivos

- Trocar toda a interface pela do protótipo, sem perder nenhuma das 59 tarefas nem as funções atuais.
- Fazer 16 verificações sem mudar nada no PC e oferecer correção quando houver.
- Dizer a verdade: "não verificado" nunca aparece como "tudo certo".
- Continuar gratuito, em um arquivo `.exe`, no Windows 10 e 11.

## Fora do escopo

- Atualizar drivers automaticamente. O botão continua abrindo o site do fabricante.
- Antivírus próprio, limpador de registro, assistente de IA e nota de saúde.
- Apagar políticas da empresa (GPO) para "consertar" o Windows Update.

## O que faria dar errado

- Alarmar por coisa pequena ou prometer ganho sem medir.
- Pesar em PC fraco.
- Dizer "corrigido" sem testar.

## Caminhos considerados

| Caminho | Vantagem | Desvantagem |
|---|---|---|
| **1. Manter o motor em PowerShell e refazer a interface em WPF (recomendado)** | Aproveita tarefas, desfazer e modos já testados. O visual foi comprovado nessa tecnologia. | Os movimentos precisam ser feitos com cuidado para não pesar. |
| 2. Reescrever em C# | Mais rápido e fácil de manter no longo prazo | Refaz tudo o que já funciona e atrasa os reparos |
| 3. Interface em página web | Animação fácil | Programa maior, mais memória e dependência do WebView2 |

Entrega: tudo em uma versão 2.0, construída em etapas testáveis. Lançar metade das telas novas misturada com as antigas ficaria feio.

## Visual

- **Cores:** cinzas neutros e um azul (`#005FB8` no claro, `#60CDFF` no escuro). Vermelho, amarelo e verde só para estado. Sem degradê e sem brilho.
- **Tema:** igual ao Windows por padrão, com escolha manual de claro ou escuro.
- **Fonte:** Segoe UI.
- **Ícones:** Fluent System Icons, da Microsoft (licença MIT, com o aviso incluído no projeto). Programas usam o ícone real do próprio executável.
- **Cantos:** 12 px em cartões, 9 a 10 px em botões e menu. No Windows 11 a janela também é arredondada pelo sistema. No Windows 10 a borda externa fica reta, porque arredondar exige transparência e pesa.
- **Ícone do programa:** o atual é um degradê roxo. Passa a ser o mesmo raio branco em azul liso.
- **Texto:** um nome curto por linha. A explicação completa e os avisos aparecem ao passar o mouse, ao focar pelo teclado e na confirmação. Ação que muda o PC tem palavra no botão, exceto desinstalar e desfazer, que usam ícone, dica e pedem confirmação.

### Menu

- Abre fechado, só com ícones. Os três risquinhos abrem e fecham.
- O nome aparece em uma dica quando o menu está fechado.
- A escolha não é guardada: o programa sempre começa fechado.
- Um ponto vermelho em Reparar indica problema em aberto.

### Movimento

- Troca de tela: 320 ms, surgindo de leve. Menu: 340 ms.
- Verificação: um círculo fino girando, com o ícone do que está sendo checado no centro. Mostra o progresso real, sem espera artificial.
- Correção: o botão gira, vira ✓ e a linha se recolhe, **só depois que o novo teste passar**.
- **Modo leve:** sem animações, exceto o círculo. Liga sozinho quando a placa não acelera o desenho ou quando as animações do Windows estão desligadas.

## Telas e onde fica cada função

| Tela | Conteúdo |
|---|---|
| Início | Processador, vídeo, memória e disco ao vivo; problemas; programas que abrem com o Windows; feito recentemente |
| Reparar | Sintomas, problemas, itens sem problema e, no fim, Ferramentas: `optimizedisk`, `sfc`, `dism`, `chkdsk`, `netreset`, `wureset`, `printqueue`, `timesync`, `iconcache` |
| Limpar | As 11 tarefas de limpeza, `componentcleanup` e a análise de espaço atual |
| Desempenho | Os modos Recomendado, Escritório, Jogos e Máximo e as 12 tarefas de desempenho |
| Jogos | Placa de vídeo, monitor, teste de FPS e as 11 tarefas de jogos |
| Windows | As 9 tarefas de privacidade e as 6 de ajustes |
| Programas | Instalados, instalar novos, abrem com o Windows, em uso agora |
| Histórico | O que foi feito, desfazer, relatório |
| Configurações | Tema, modo leve, ponto de restauração, Chocolatey, atualização, registros, sobre |

A pergunta sobre o uso do PC continua, agora só para indicar um modo na tela Desempenho. A nota de saúde sai: um número esconde o problema e não explica nada.

## Chaves de liga e desliga

Hoje o programa aplica ajustes, mas não lê o estado deles. As chaves exigem isso:

- Cada ajuste ganha uma leitura do estado atual: **ligado**, **desligado** ou **desconhecido**.
- Ligar aplica na hora e grava no Histórico.
- Desligar volta ao valor guardado. Se o ajuste já estava ligado antes do TurboPC, usa o padrão do Windows documentado naquele ajuste.
- Ajuste que não pode ser lido ou desfeito com segurança (como `bloat`) não vira chave: aparece com um botão.
- Item controlado pela empresa aparece bloqueado, com o motivo na dica.
- Os modos continuam passando pela revisão antes de aplicar.

## Verificações

Uma lista única alimenta Início, Reparar e relatório. A verificação não altera o PC.

| # | Verificação | O que olha | Correção |
|---|---|---|---|
| 1 | Internet | Adaptador, endereço, DNS e conexão, nessa ordem | Limpar DNS; `netreset` com confirmação |
| 2 | Som | Serviços e saída de áudio | Iniciar o serviço |
| 3 | Impressora | Serviço, fila e estado | `printqueue` com confirmação |
| 4 | Atualizações | Falhas repetidas e fim do suporte do Windows | `wureset` com confirmação |
| 5 | Disco | Saúde, erros e desgaste | Só orienta: fazer backup |
| 6 | Espaço | Espaço livre no disco do sistema | Leva para Limpar |
| 7 | Desligamentos | Quedas inesperadas, separando botão segurado e tela azul, e avisos de hardware em 30 dias | Só orienta |
| 8 | Telas azuis | Registros em 30 dias, com data, código e explicação dos códigos comuns | Só orienta; oferece `sfc` |
| 9 | Aparelhos | Dispositivos com código de erro | Só orienta |
| 10 | Proteção | Antivírus e firewall, inclusive de terceiros | Abre a Segurança do Windows |
| 11 | Relógio | Diferença de hora real, não só o serviço parado | `timesync` |
| 12 | Programas travando | O mesmo programa caindo 3 vezes ou mais em 7 dias | Só orienta |
| 13 | Reinício pendente | Atualização esperando reiniciar | Reiniciar agora ou depois |
| 14 | Equipamento | Memória (quantidade, velocidade e pentes diferentes), HD mecânico, bateria, driver de vídeo, Hz e programas ao iniciar | Leva para a tela certa |
| 15 | Lentidão | Medição de 60 segundos, descrita abaixo | Depende da causa |
| 16 | Temperatura e velocidade | Velocidade real do processador, limite por calor ou energia, temperatura da placa de vídeo e do disco | Plano de energia; orienta limpeza e pasta térmica |

**Sintomas**
- Sem internet: 1 e 11.
- Sem som: 2 e 9.
- Não imprime: 3 e 1.
- Não atualiza: 4, 6, 1 e 13.
- PC lento: 15, 16, 5, 6, 14, 13 e 4.
- Esquentando: 16 e 15.

Se nada aparecer, o texto diz "Não achamos a causa" e mostra o próximo passo. Não diz "tudo certo".

### Resultado de cada verificação

- **Certo**, **Atenção**, **Urgente**, **Não verificado** (com motivo) ou **Não se aplica** (por exemplo, PC sem impressora).
- Ordem na tela: urgente, atenção, não verificado, certo.
- "Tudo certo" só aparece quando todas as verificações aplicáveis terminaram.
- Cada resultado guarda o texto simples e o detalhe técnico, usado no relatório.

### Resultado de cada correção

- **Resolvido**, **Não resolveu** (com o próximo passo), **Falta reiniciar** ou **Aplicado, falta testar**.
- Windows Update usa sempre "Aplicado, falta testar", com botão para procurar atualizações.
- Correção que cancela algo, exige reinício ou não pode ser desfeita pede confirmação.
- Em PC de empresa, rede, relógio e atualização mostram que a configuração pode ser da TI.

### Regras técnicas

- Até 4 verificações por vez, em segundo plano, cada uma com tempo limite. Limite geral de 60 segundos; meta de 20. A medição de lentidão (15) só roda quando pedida, porque leva 1 minuto.
- Cancelar mantém o que já foi achado, marcado como incompleto.
- Usar códigos e nomes de provedor, nunca texto traduzido do Windows.
- Conexão testada com tempo limite curto. `Test-NetConnection` fica de fora por ser lento.
- Falta de eventos no registro é resultado normal, não erro.
- `sfc`, `dism` e `chkdsk` nunca rodam sozinhos na verificação.

### Erros de hoje que serão corrigidos

- `wureset` registra sucesso mesmo quando não consegue renomear as pastas.
- `sfc` registra sucesso com qualquer código de saída.
- `printqueue` e `netreset` registram sucesso sem conferir.

## Por que o PC está lento

Caso de referência: PC que ficou lento de um dia para o outro, com temperatura e velocidade normais, vários serviços usando um pouco de processador cada e uso de disco baixo. Olhar cada número sozinho não explica; o programa precisa **relacionar**.

### O que medir, por 60 segundos

- **Processador:** uso total e por programa, com os serviços dentro do `svchost` identificados pelo nome e somados por grupo (antivírus, Windows Update, pesquisa, telemetria). Tempo gasto por drivers (DPC e interrupções).
- **Velocidade:** desempenho real em relação à base e se há limite. Clock baixo com o PC parado é normal; só conta sob carga.
- **Disco:** tempo de resposta por leitura e gravação e fila, não só a porcentagem. Um disco pode mostrar uso baixo e demorar a responder.
- **Memória:** livre, total comprometido e troca com o disco.
- **Registro do Windows:** erros e reinícios de disco, limite de velocidade do processador, inicialização lenta.
- **O que mudou:** atualizações, programas, drivers e serviços instalados nos últimos 7 dias, em ordem de data.

### Como relacionar

| Sinais juntos | O que dizer | O que oferecer |
|---|---|---|
| Resposta do disco alta por tempo contínuo ou erros de disco | O disco está demorando a responder | Fazer backup primeiro; ver saúde; `chkdsk /scan` |
| Antivírus no topo, ou dois antivírus ativos | O antivírus está ocupando o PC | Esperar a verificação acabar ou remover um deles. Nunca desligar a proteção |
| Windows Update no topo e atualização recente | O Windows ainda está terminando uma atualização | Esperar, reiniciar; depois `wureset` |
| Velocidade baixa sob carga, com limite ativo | O processador está sendo segurado por calor ou energia | Limpeza, carregador, plano de energia |
| Memória comprometida perto do limite e troca alta | Falta memória | Mostrar quem usa mais |
| Muito tempo em drivers | Um driver está travando o PC | Ver drivers recentes |
| Lentidão começou junto com uma mudança | Começou depois de X | Orientar como voltar X |
| Combina com um problema conhecido | Problema conhecido desta versão | Orientação do fabricante |
| Quente com pouco esforço | O resfriamento não está dando conta | Limpeza, encaixe do cooler, pasta térmica |
| Quedas ou tela azul junto com calor ou memória misturada | Possível instabilidade do equipamento | Teste de memória, temperatura sob carga, BIOS |
| Nada se destaca | Não achamos a causa | Reparo completo e relatório |

- Cada conclusão mostra os números que a sustentam e a confiança: **provável** ou **possível**. Coincidência de data nunca é "provável" sozinha.
- Referência para disco: atenção a partir de 25 ms e grave a partir de 50 ms, sustentados. A Microsoft usa essas faixas e aceita picos curtos. As demais faixas serão calibradas em PCs reais.
- Depois de corrigir, a medição pode ser repetida para comparar antes e depois.

### Temperatura do processador

Pedido do William: o programa **precisa** medir a temperatura do processador, como o HWMonitor faz.

O Windows não informa esse valor de forma confiável: no teste, o sensor genérico devolveu 17 °C fixos. É preciso um driver de baixo nível.

- **Leitura:** biblioteca LibreHardwareMonitor (licença MPL-2.0, compatível com .NET Framework 4.7.2), configurada para usar o driver PawnIO. O WinRing0, bloqueado pelo Microsoft Defender, não será usado.
- **Instalação:** na primeira vez, um botão "Ativar temperatura" explica o que será instalado e pede confirmação. O instalador oficial é baixado na hora e só roda se a assinatura digital for válida. Em Configurações dá para remover.
- **Sem o driver:** o resto do programa funciona normalmente. No lugar dos graus aparece "Ativar", nunca um número duvidoso.
- **O que mostra:** temperatura agora e máxima, potência, velocidade e uso do processador; temperatura da placa de vídeo e do disco. Fica no Início e, com histórico da sessão, em Reparar.
- **Como avalia:** compara com o limite do modelo, quando conhecido, e com o esforço. Quente com o processador quase parado é sinal de resfriamento ruim, mesmo abaixo do limite.
- **Teste sob carga:** opcional, com confirmação, até 2 minutos. Para sozinho perto do limite.
- **Modo automático (`-Auto`):** nunca instala o driver.

A confirmar em um teste antes de construir as telas: leitura correta comparada ao HWMonitor, instalação silenciosa, funcionamento com a Integridade da Memória ligada, reação do Defender e de jogos com anti-cheat, e a permissão de distribuição. Se algum item falhar, o William decide antes de seguir.

## Reparo completo do Windows

Um botão faz a sequência que técnicos usam, na ordem certa e com andamento real:

1. Confere a saúde do disco. Se houver sinal de falha, **para e pede backup**.
2. Ponto de restauração.
3. `chkdsk /scan`, que não exige reiniciar.
4. `DISM /RestoreHealth`.
5. `SFC /scannow`, depois do DISM, como a Microsoft orienta.
6. Lê os resultados e diz: nada errado, consertado, não consertou ou falta reiniciar.

Avisa que pode levar mais de 1 hora, permite parar entre etapas e guarda tudo no relatório. Não promete deixar o PC mais rápido: isso corrige arquivos danificados.

## Consertos conhecidos

Lista dentro do programa, cada item com sintoma, versões afetadas, fonte, risco e teste depois. Só entra conserto com fonte confiável ou testado por nós. Primeira leva, além das tarefas atuais:

- Reiniciar o serviço de som, o Explorador e o serviço de impressão.
- Refazer o índice da pesquisa.
- Reparar a Microsoft Store e a sua memória temporária.
- Renovar o endereço de rede e limpar proxy esquecido, com confirmação.
- Diagnóstico de memória do Windows, ao reiniciar.
- Inicialização limpa guiada, para achar programa em conflito, com volta garantida.
- Problemas conhecidos de atualizações. Exemplo: no Windows 11 com atualizações a partir de novembro de 2026, o Gerenciador de Tarefas pode mostrar velocidade errada. O programa mede por outro caminho.

Essa lista é atualizada junto com cada versão do programa.

## Modo técnico

Uma chave em Configurações. Mostra os números, códigos e eventos de cada verificação, o botão de copiar, todas as Ferramentas e um relatório completo com antes e depois. Para a pessoa comum, a tela continua simples.

## Organização do código

- `src/diagnostico/`: verificações, execução e correções. Não conhece a tela.
- `src/interface/`: base visual (cores, ícones, controles, movimento) e um arquivo por tela.
- `src/biblioteca/`: tarefas atuais, com leitura de estado e resultado real.
- `testes/`: testes automáticos.
- O `build.ps1` continua juntando tudo no `TurboPC.ps1`.
- Os comandos `-Auto` e `-List` e os três executáveis automáticos continuam iguais. Entra `-Verificar`, que faz só a verificação e salva o relatório.
- O Histórico antigo continua podendo ser desfeito.

## Privacidade

A verificação roda no PC. O relatório é salvo localmente e nada é enviado. O teste de internet acessa só o endereço de teste da própria Microsoft.

## Testes e aceitação

- A análise de lentidão é testada com casos simulados, incluindo o caso de referência, e não pode acusar causa em um PC saudável.
- Regras das verificações testadas com dados simulados: certo, problema, sem permissão, tempo esgotado e não se aplica.
- Correções testadas com simulação. As que mexem em rede, atualização ou fila só rodam de verdade em máquina de teste, nunca no PC do William sem ele autorizar.
- Conferir que as 59 tarefas continuam acessíveis e que os modos aplicam os mesmos itens de hoje.
- Todas as telas em claro e escuro, menu aberto e fechado, 100% e 150% de escala, janela mínima de 960 x 640.
- Uso completo pelo teclado, foco visível, nomes para leitor de tela e contraste mínimo de 4,5:1.
- Janela usável em até 2 segundos no PC de desenvolvimento e sem travar durante a verificação.
- A checagem do GitHub passa a rodar os testes.

## Etapas

0. **Prova da temperatura:** testar a leitura do processador antes do resto.
1. **Base:** cores, ícones, controles, menu e navegação.
2. **Verificação:** as 16 verificações, a análise de lentidão, o reparo completo, correções honestas e testes.
3. **Início e Reparar.**
4. **Limpar, Desempenho, Jogos e Windows,** com a leitura de estado das chaves.
5. **Programas, Histórico e Configurações.**
6. **Revisão:** avaliador separado, desempenho, acessibilidade e teste do `.exe`.

Agentes constroem em cópias separadas e quem constrói não avalia. O resultado só entra na versão principal depois de testado. Publicar depende de um ok do William.

## Decisões tomadas por mim, para conferir

- Tirar a nota de saúde.
- Trocar o ícone roxo por azul liso.
- Borda externa reta no Windows 10.
- Lançar como 2.0, de uma vez.
- Driver de temperatura instalado só com confirmação, uma vez, e removível.
- As chaves aplicam na hora; os modos passam pela revisão.
