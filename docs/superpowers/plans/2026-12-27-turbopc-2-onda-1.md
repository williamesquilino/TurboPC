# TurboPC 2.0, onda 1: motor de verificação e base visual

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** criar o motor que verifica o PC sem alterá-lo e a janela nova navegável, sem mexer no programa atual.

**Architecture:** o motor fica em um scriptblock `$DiagLibrary`, carregável em outra thread, como a `$TaskLibrary` atual. Cada verificação separa **coleta** (lê o Windows) de **avaliação** (função pura, testável com dados simulados). A janela nova nasce em `src/telas/` com entrada própria e só substitui a antiga na última onda.

**Tech Stack:** Windows PowerShell 5.1, WPF/XAML, .NET Framework. Sem Pester e sem dependências novas.

**Spec:** `docs/superpowers/specs/2026-12-27-turbopc-2-design.md` e o protótipo `2026-12-27-turbopc-2-prototipo.html`.

## Global Constraints

- Windows 10 e 11, Windows PowerShell 5.1. Arquivos `.ps1` e `.xaml` em UTF-8 com BOM.
- Nunca editar `TurboPC.ps1` à mão: é gerado por `build.ps1 -SoGerar`.
- A verificação não altera o PC. Testes nunca executam reparo real, serviço, rede, DISM, SFC ou CHKDSK.
- Texto em português do Brasil, simples. Sem dados pessoais em código, teste ou commit.
- Cores: azul `#005FB8` (claro) e `#60CDFF` (escuro); vermelho, amarelo e verde só para estado. Sem degradê e sem brilho.
- Fonte Segoe UI. Ícones Fluent System Icons, com aviso da licença MIT.
- "Não verificado" nunca conta como "certo".
- Usar códigos e nomes de provedor, nunca texto traduzido do Windows.
- Não usar `Test-NetConnection`. Não instalar nada. Não publicar nem fazer push.
- Não usar nome de função igual a alias do PowerShell (`Group`, `H`, `R`).

## Review Focus

- Consulta que trava além do limite: vira "não verificado" e a verificação termina mesmo assim.
- Registro sem nenhum evento (`Get-WinEvent` lança erro): vira "certo", não falha.
- PC sem impressora, sem bateria ou sem placa dedicada: "não se aplica" ou certo, nunca problema.
- Cancelar no meio: devolve o que já terminou e marca o resto como não verificado.
- Windows com animações desligadas ou sem aceleração: a janela abre em modo leve.

---

### Task 1: Executor de testes, base do motor e quatro primeiras verificações

**Files:**
- Create: `testes/rodar.ps1`, `testes/diagnostico-base.teste.ps1`, `testes/diagnostico-regras-1.teste.ps1`
- Create: `src/diagnostico/base.ps1`, `src/diagnostico/verificacoes-sistema.ps1`, `src/diagnostico/execucao.ps1`
- Modify: `src/TurboPC.main.ps1` (incluir as três partes depois de `biblioteca/execucao.ps1`), `.github/workflows/checagem.yml` (rodar `testes/rodar.ps1`), `TurboPC.ps1` (gerado)

**Interfaces:**
- Produces, dentro de `$DiagLibrary` (abre em `base.ps1`, fecha em `execucao.ps1`, que também faz `. $DiagLibrary`):
  - `New-Resultado -Id <string> -Estado <string> -Texto <string> [-Detalhe <string>] [-Dados <hashtable>] [-Correcao <string>] [-Motivo <string>]` devolve `[pscustomobject]` com essas sete propriedades. `Estado` aceita só `certo, atencao, urgente, naoverificado, naoaplica`.
  - `$Global:Verificacoes`: lista de `[pscustomobject]@{Id;Nome;Icone;Limite;SobDemanda;Coletar;Avaliar}`. `Coletar` é scriptblock que devolve hashtable. `Avaliar` é scriptblock `param($d)` que devolve um Resultado e não consulta o Windows.
  - `Add-Verificacao -Id -Nome -Icone -Limite <int> -Coletar <scriptblock> -Avaliar <scriptblock> [-SobDemanda]`
  - `Invoke-Verificacoes [-Ids <string[]>] [-LimiteGeral <int> = 60] [-Paralelo <int> = 4] [-Controle <hashtable sincronizada>] [-AoMudar <scriptblock>]` devolve a lista de Resultados. `Controle.Cancelar = $true` interrompe. `AoMudar` recebe `($id, $fase, $resultado)`, com fase `inicio` ou `fim`. Sem `-Ids`, pula as `SobDemanda`.
  - `Get-Resumo -Resultados <object[]>` devolve `@{Urgentes;Atencoes;NaoVerificados;Certos;TudoCerto;Ordenados}`.
  - `Get-Eventos -Filtro <hashtable> [-Max <int> = 50]` devolve lista vazia quando não há eventos.
- Produces: `testes/rodar.ps1` carrega `src/diagnostico/*` na ordem do `main`, executa todo `testes/*.teste.ps1`, oferece `Teste '<nome>' { }`, `Igual $esperado $obtido` e `Verdade $condicao`, e sai com código 1 se algo falhar.

- [ ] **Step 1: escrever `testes/rodar.ps1` e os testes da base**

```powershell
Teste 'todas certas = tudo certo' { Verdade (Get-Resumo @((New-Resultado -Id a -Estado certo -Texto x))).TudoCerto }
Teste 'nao verificado impede tudo certo' { Igual $false (Get-Resumo @((New-Resultado -Id a -Estado certo -Texto x),(New-Resultado -Id b -Estado naoverificado -Texto x))).TudoCerto }
Teste 'nao se aplica nao impede' { Verdade (Get-Resumo @((New-Resultado -Id a -Estado certo -Texto x),(New-Resultado -Id b -Estado naoaplica -Texto x))).TudoCerto }
Teste 'lista vazia nao e tudo certo' { Igual $false (Get-Resumo @()).TudoCerto }
Teste 'ordem' { Igual 'u,t,n,c' ((Get-Resumo @((New-Resultado -Id c -Estado certo -Texto x),(New-Resultado -Id n -Estado naoverificado -Texto x),(New-Resultado -Id t -Estado atencao -Texto x),(New-Resultado -Id u -Estado urgente -Texto x))).Ordenados.Id -join ',') }
```
Com verificações falsas registradas no teste: coleta que dorme 30 s com `Limite 1` termina em menos de 5 s como `naoverificado` com `Motivo 'tempo'`; coleta que lança erro vira `naoverificado` com `Motivo 'erro'`; acesso negado vira `Motivo 'permissao'`; `Cancelar` depois da primeira mantém o resultado dela e marca as demais com `Motivo 'cancelado'`; quatro coletas de 1 s em paralelo terminam em menos de 3 s.

- [ ] **Step 2: rodar** `powershell -NoProfile -ExecutionPolicy Bypass -File testes/rodar.ps1`. Esperado: falha porque `New-Resultado` não existe.
- [ ] **Step 3: implementar `base.ps1` e `execucao.ps1`** com as assinaturas acima. Usar `RunspacePool`; ao estourar o tempo, chamar `BeginStop` e não esperar a consulta presa.
- [ ] **Step 4: escrever os testes de regra**

| Verificação | Dados simulados | Esperado |
|---|---|---|
| `espaco` | 8% / 15% / 40% livre | urgente / atencao / certo; `Correcao 'limpar'` nos dois primeiros |
| `reinicio` | pendente `$true` / `$false` | atencao com `Correcao 'reiniciar'` / certo |
| `desligamentos` | 0 / 1 / 3 quedas; 2 com botão segurado | certo / atencao / urgente; o texto separa botão segurado, tela azul e sem causa; nunca afirma a causa |
| `telasazuis` | nenhuma / uma com código `0x00000101` | certo / urgente; `Detalhe` contém `0x101` e "um núcleo do processador parou de responder" |

`espaco` recebe `@{Livre=<bytes>;Total=<bytes>}`. `reinicio` recebe `@{Pendente=<bool>}`. `desligamentos` recebe `@{Quedas=@(@{Data;Codigo;Botao})}`. `telasazuis` recebe `@{Eventos=@(@{Data;Codigo})}`.

- [ ] **Step 5: implementar as quatro em `verificacoes-sistema.ps1`.** Quedas: provedor `Microsoft-Windows-Kernel-Power`, evento 41, 30 dias, lendo `BugcheckCode` e `PowerButtonTimestamp` do XML. Tela azul: provedor `Microsoft-Windows-WER-SystemErrorReporting`. Reinício: as duas chaves já usadas em `Get-PcData`.
- [ ] **Step 6: rodar testes e `build.ps1 -SoGerar`.** Esperado: todos passam e o build termina sem erro.
- [ ] **Step 7: conferência real, só leitura:** rodar `Invoke-Verificacoes` neste PC e informar tempo total e estados, sem dados pessoais.
- [ ] **Step 8: commit** `git commit -m "Motor de verificação: base, testes e quatro verificações"`

### Task 2: Base visual e janela navegável

**Files:**
- Create: `src/TurboPC2.main.ps1`, `src/telas/tema.ps1`, `src/telas/icones.ps1`, `src/telas/estilos.xaml`, `src/telas/controles.ps1`, `src/telas/janela.ps1`, `src/telas/previa.ps1`
- Create: `licencas/fluent-system-icons.txt`, `testes/telas-base.teste.ps1`
- Modify: `build.ps1` (parâmetro `-Novo`, que gera `TurboPC2.ps1` a partir de `src/TurboPC2.main.ps1`), `.gitignore` (`TurboPC2.ps1`)

**Interfaces:**
- Produces:
  - `Get-Tema -Nome <claro|escuro>` devolve hashtable com `Janela, Fundo, Cartao, Linha, Texto, Texto2, Azul, SobreAzul, Selecao, Borda, Erro, Alerta, Certo, Barra`, com os valores do protótipo.
  - `Get-TemaDoWindows` devolve `claro` ou `escuro`. `Set-Tema <nome>` troca os recursos `DynamicResource` sem recriar a janela.
  - `Test-ModoLeve` devolve `$true` se `RenderCapability.Tier -shr 16` for 0 ou se as animações do Windows estiverem desligadas.
  - `New-Icone <nome> [-Tamanho 20] [-Cor <recurso>]`, `New-Botao <texto> [-Principal] [-Icone <nome>] [-Dica <texto>]`, `New-Chave <nome> [-Ligada]`, `New-Cartao`, `New-Linha -Icone -Texto [-Dica] [-Direita <UIElement>]`, `New-Girador [-Tamanho 92] [-Icone <nome>]`, `Set-BotaoEstado <botao> <normal|girando|feito>`.
  - `Register-Tela -Id -Nome -Icone -Construir <scriptblock>` e `Show-Tela <id>`. Ids: `inicio, reparar, limpar, desempenho, jogos, windows, programas, historico, config`.
- [ ] **Step 1: testes:** `Get-Tema` tem as 14 chaves nos dois temas; contraste mínimo de 4,5:1 para `Texto`, `Texto2`, `Erro` e `Certo` sobre `Cartao`, e `SobreAzul` sobre `Azul`; os 9 ids existem; todo ícone usado existe em `icones.ps1`; o XAML carrega em thread STA.
- [ ] **Step 2: rodar** e ver falhar por função inexistente.
- [ ] **Step 3: implementar.** Copiar do protótipo medidas, cantos, cores e tempos: menu de 56 para 204 px em 340 ms, tela em 320 ms, curva `0.32,0.72,0,1`. Menu começa fechado. `ToolTip` e `AutomationProperties.Name` em todo botão só de ícone. Foco visível, setas no menu, Esc fecha o menu aberto. Janela mínima de 960 x 640, com `WindowChrome`, sem `AllowsTransparency`; maximizar não cobre a barra de tarefas. Canto externo arredondado via DWM no Windows 11 e reto no 10.
- [ ] **Step 4: telas de exemplo** em `previa.ps1`: Início e Reparar iguais ao protótipo, com dados de exemplo e giradores funcionando; as outras 7 só com título. A prévia não executa nenhuma ação no PC e não pede administrador.
- [ ] **Step 5: `TurboPC2.ps1 -Foto <pasta>`** salva PNG de Início e Reparar nos dois temas, com menu aberto e fechado, e do girador, e fecha.
- [ ] **Step 6: rodar testes, `build.ps1 -Novo` e `-Foto`.** Olhar cada imagem ao lado do protótipo e corrigir diferenças. Medir o tempo até a janela aparecer; meta de 2 segundos.
- [ ] **Step 7: commit** `git commit -m "Base visual da 2.0: temas, ícones, controles e menu"`

## Próximas ondas

Cada uma ganha seu próprio plano depois que a anterior for avaliada, porque usa as interfaces confirmadas nela.

2. As outras 11 verificações do catálogo (a temperatura entra na onda 3), correções com novo teste e conserto dos registros falsos de sucesso.
3. Análise de lentidão, temperatura, reparo completo, `-Verificar` e relatório.
4. Início e Reparar ligados ao motor.
5. Limpar, Desempenho, Jogos e Windows, com leitura do estado das chaves.
6. Programas, Histórico e Configurações; troca da janela antiga; revisão final e `.exe`.
