# TurboPC 2.0, onda 3: lentidão, temperatura e reparo completo

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** explicar por que o PC está lento, relacionando sinais, e fazer o reparo completo do Windows em um botão.

**Architecture:** a coleta mede; uma função pura, `Get-CausasLentidao`, relaciona os sinais e devolve causas com provas. O reparo completo é uma sequência de etapas com execução injetável.

**Tech Stack:** Windows PowerShell 5.1, contadores WMI `Win32_PerfRawData_*`, `nvidia-smi` quando existir.

**Spec:** `docs/superpowers/specs/2026-12-27-turbopc-2-design.md`, seções "Por que o PC está lento", "Temperatura do processador" e "Reparo completo do Windows".

## Global Constraints

As da onda 1, inteiras. A medição nunca fecha programa nem muda prioridade. Sem driver de temperatura nesta onda.

## Review Focus

- PC saudável e parado, ou jogando com uso alto: não pode acusar causa. Uso alto por jogo aberto é uso, não defeito.
- Clock baixo com o PC parado: normal.
- Pico curto de disco: não conta; só o sustentado.
- Contador ausente ou zerado: "não medido", nunca zero.
- Coincidência de data sozinha: no máximo "possível".

---

### Task C: lentidão e temperatura sem driver

**Files:** Create `src/diagnostico/lentidao-coleta.ps1`, `src/diagnostico/lentidao-causas.ps1`, `testes/lentidao.teste.ps1`. Modify `src/diagnostico/verificacoes-sistema.ps1` (ícones), `verificacoes-rede-som.ps1` (proxy), `verificacoes-saude.ps1` (gravidade), testes ligados a eles, `src/TurboPC.main.ps1`, `TurboPC.ps1` (gerado).

**Interfaces:**
- `Add-Verificacao -Id lentidao -SobDemanda -Limite 90` e `Add-Verificacao -Id temperatura -Limite 15`.
- `Get-Medicao [-Segundos 60] [-Intervalo 2] [-Progresso <scriptblock>]` devolve:
  `@{Segundos;Cpu=@{Media;Pico;Dpc;Interrupcao};Velocidade=@{SobCarga;Limite;Motivo};Processos=@(@{Nome;Grupo;Cpu;MemoriaMB});Disco=@{LeituraMs;GravacaoMs;SustentadoMs;Fila;Uso};Memoria=@{TotalMB;LivreMB;Comprometido;PaginasSeg};Eventos=@{Disco;LimiteCpu};Mudancas=@(@{Data;Tipo;Nome});Antivirus=<int>;EmJogo=<bool>}`. Campo não medido é `$null`.
- `Get-CausasLentidao -Medicao <hashtable>` devolve lista ordenada de `@{Id;Confianca('provavel'|'possivel');Texto;Provas=@(<string>);Sugestoes=@(<string>);Correcao}`.
- Ids das causas: `disco, antivirus, update, limitecpu, memoria, driver, mudanca, conhecido`.

| Causa | Regra |
|---|---|
| `disco` | Latência sustentada: média móvel de 20 s ou mais. A partir de 50 ms, ou de 25 ms com evento de erro de disco: provavel. De 25 a 49 ms: possivel. A primeira sugestão é sempre backup |
| `antivirus` | Grupo antivírus com média de 15% ou mais, ou 2 antivírus ativos: provavel. Nunca sugerir desligar a proteção |
| `update` | Grupo Windows Update (`TiWorker, TrustedInstaller, MoUsoCoreWorker, wuauserv, UsoSvc, DoSvc, BITS`) com 10% ou mais: provavel se houve atualização em 3 dias; senão possivel |
| `limitecpu` | Só com uso de 50% ou mais: velocidade abaixo de 80% da base, ou limite ativo sustentado: provavel. Evento 37 sozinho: possivel |
| `memoria` | Livre abaixo de 10% e comprometido acima de 90%: provavel. Livre abaixo de 10% com troca sustentada: possivel. Cita os 3 maiores |
| `driver` | DPC mais interrupção com média de 10% ou mais: provavel |
| `mudanca` | Mudança nos últimos 3 dias e nenhuma causa provavel: possivel, texto "Começou perto de" |
| `conhecido` | Build 26100 ou mais, sem TPM, `svchost` com 15% ou mais e KB5132061 ou posterior: possivel, com a orientação da Microsoft de ativar o TPM 2.0 |

- Os serviços do `svchost` são identificados por PID em `Win32_Service` e somados por grupo.
- Usar `Win32_PerfRawData_*` com diferença entre amostras para a latência: o contador formatado arredonda para zero.
- `temperatura`: placa NVIDIA por `nvidia-smi` (tempo limite de 3 s), disco pelo contador de confiabilidade, limite do processador por `PerformanceLimitFlags` e evento 37. Nunca usar `ThermalZoneInformation` como temperatura. Placa a partir de 85 °C: atencao; a partir de 92: urgente. Disco SSD a partir de 70: atencao. `Dados.Processador` fica `$null` com `Dados.PrecisaDriver = $true`, e o texto não afirma nada sobre o processador. Sem nada lido: naoverificado.
- Resultado de `lentidao`: causa provavel = urgente se for `disco`, senão atencao; só possivel = atencao; nenhuma = certo com o texto "Não achamos a causa" e `Dados.SemCausa = $true`.

- [ ] **Step 1:** acertos da onda 2, com teste: ícones `hard_drive_20_regular` (espaco), `arrow_sync_20_regular` (reinicio), `power_20_regular` (desligamentos), `error_circle_20_filled` (telasazuis); HD mecânico e memória abaixo de 4 GB viram atencao; em `internet`, se DNS ou porta falhar, tentar `http://www.msftconnecttest.com/connecttest.txt` pelo proxy do sistema antes de acusar.
- [ ] **Step 2:** testes de `Get-CausasLentidao` para cada linha da tabela, cada item do Review Focus e o **caso de referência**: CPU média 45% espalhada em vários serviços, velocidade normal, uso de disco 5% com latência sustentada de 60 ms, sem eventos: a primeira causa é `disco`, provavel. O mesmo caso com latência de 3 ms e atualização ontem: nenhuma causa provavel, e `update` ou `mudanca` possivel.
- [ ] **Step 3:** implementar causas e coleta. A própria medição deve usar menos de 3% de processador em média.
- [ ] **Step 4:** medir neste PC uma vez com 60 s e uma com 20 s, só leitura. Informar números e causas, sem nome de janela nem caminho.
- [ ] **Step 5:** commit `"Análise de lentidão e temperatura sem driver"`

### Task D: reparo completo, verificação por comando e relatório

**Files:** Create `src/diagnostico/reparo-completo.ps1`, `src/diagnostico/relatorio.ps1`, `testes/reparo-completo.teste.ps1`, `testes/relatorio.teste.ps1`. Modify `src/core/cabecalho.ps1` e `src/core/elevacao.ps1` (`-Verificar`, `-Saida`), `src/core/linha-de-comando.ps1`, `src/TurboPC.main.ps1`, `README.md` (só a linha do comando), `TurboPC.ps1` (gerado).

**Interfaces:**
- `Invoke-ReparoCompleto [-Etapas <hashtable de scriptblocks>] [-Controle <hashtable>] [-AoMudar <scriptblock>]` devolve `@{Resultado;Etapas=@(@{Id;Estado;Texto;Minutos});Proximo}`. Etapas, em ordem: `saude, ponto, chkdsk, dism, sfc`. `Estado` em `feito, consertou, falhou, pulado`. `Resultado` em `nadaerrado, consertado, naoconsertou, reiniciar, interrompido, discoruim`.
- `saude` usa a verificação `disco`: urgente para tudo com `discoruim` e nenhuma outra etapa roda; naoverificado segue, com aviso.
- `chkdsk` com erro não impede `dism`. `dism` com falha não impede `sfc`, mas o resultado nunca é `nadaerrado`. `Controle.Parar` interrompe só entre etapas.
- `New-RelatorioHtml -Resultados <object[]> [-Antes <object[]>] [-Correcoes <object[]>] [-Reparo <hashtable>] [-Pc <hashtable>]` devolve texto HTML, no visual claro da 2.0, imprimível, sem recurso externo, com todo valor codificado contra HTML. Mostra os não verificados com o motivo.
- `TurboPC.ps1 -Verificar [-Saida <arquivo.html>]` roda as verificações, salva o relatório em `%ProgramData%\TurboPC\relatorios` por padrão, não corrige nada, não abre janela e sai com 0 (tudo certo), 1 (há problema) ou 2 (algo não verificado). Funciona sem administrador, com o que der para ler.

- [ ] **Step 1:** testes de ordem, parada por disco ruim, interrupção entre etapas, cada `Resultado`, codificação de `<script>` no relatório e código de saída. Tudo injetado.
- [ ] **Step 2:** implementar e rodar os testes.
- [ ] **Step 3:** rodar `-Verificar -Saida` para um arquivo temporário neste PC e conferir o HTML. Não executar o reparo.
- [ ] **Step 4:** commit `"Reparo completo, -Verificar e relatório"`
