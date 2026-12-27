# TurboPC 2.0, onda 2: verificações restantes e correções honestas

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** completar as verificações rápidas e só dizer "resolvido" quando um novo teste comprovar.

**Architecture:** as verificações entram no `$DiagLibrary` com `Add-Verificacao`. As correções ficam em um catálogo próprio, com a execução injetável, para os testes nunca tocarem no Windows.

**Tech Stack:** Windows PowerShell 5.1.

**Spec:** `docs/superpowers/specs/2026-12-27-turbopc-2-design.md`

## Global Constraints

As mesmas da onda 1 (`2026-12-27-turbopc-2-onda-1.md`), inteiras.

## Review Focus

- Notebook só com Wi-Fi ou VPN: adaptador virtual parado não é problema.
- Antivírus de terceiros com o Defender passivo: é proteção ativa.
- Relógio: serviço parado com início manual é normal; só a diferença de hora conta.
- PC de empresa: atualização e rede geridas pela TI não viram urgência.
- Correção que "roda sem erro", mas não resolve: resultado `naoresolveu`.

---

### Task A: dez verificações

**Files:** Create `src/diagnostico/verificacoes-rede-som.ps1`, `src/diagnostico/verificacoes-saude.ps1`, `testes/diagnostico-regras-2.teste.ps1`, `testes/diagnostico-regras-3.teste.ps1`. Modify `src/TurboPC.main.ps1`, `TurboPC.ps1` (gerado).

**Interfaces:** consome a onda 1. Produz as verificações abaixo e `Get-Sintomas`, que devolve a lista ordenada de `@{Id;Nome;Icone;Verificacoes}` com `seminternet: internet,relogio`; `semsom: som,aparelhos`; `naoimprime: impressora,internet`; `naoatualiza: atualizacoes,espaco,internet,reinicio`; `lento: lentidao,temperatura,disco,espaco,equipamento,reinicio,atualizacoes`; `esquentando: temperatura,lentidao`. Ids ainda não registrados são ignorados por `Invoke-Verificacoes`.

| Id | Dados do Coletar | Regras |
|---|---|---|
| `internet` | `@{Adaptador;Ip;Dns;Saida;Dominio}` (bool) | Aponta a primeira etapa que falhou: urgente. Tudo certo: certo. `Saida` testa com `TcpClient` de 3 s para `www.msftconnecttest.com:80`. Sem rede conectada: "Nenhuma rede conectada". Correção: DNS `limpardns`, demais `netreset`, adaptador sem correção |
| `som` | `@{Servicos=@(@{Nome;Rodando;Inicio});Saidas=<int>}` | Serviço parado: atencao, `iniciarsom`. Nenhuma saída: atencao sem correção. Início desativado diz que foi desligado |
| `impressora` | `@{Impressoras=@(@{Offline;Erro});SpoolerRodando;TrabalhosPresos}` | Sem impressora física: naoaplica (ignorar PDF, XPS, OneNote e Fax). Spooler parado ou trabalho há mais de 10 min: atencao, `printqueue`. Só offline: atencao sem correção |
| `atualizacoes` | `@{Falhas=@(@{Codigo;Pacote});Build;Dominio}` | Mesmo pacote falhando 3 vezes em 30 dias sem sucesso depois: atencao, `wureset`. Build abaixo de 22000: atencao "suporte gratuito do Windows 10 acabou", no Detalhe citar ESU. Domínio: Detalhe cita a TI |
| `disco` | `@{Discos=@(@{Tipo;Saude;Desgaste;ErrosLeitura;ErrosEscrita;Temperatura})}`, `Saude` numérico | Saúde diferente de 0 ou erro não corrigido: urgente "faça backup". Desgaste a partir de 80: atencao. Contador ausente é nulo e não vira problema |
| `aparelhos` | `@{Aparelhos=@(@{Classe;Codigo;Nome})}` | Código diferente de 0, 22 (desativado) e 45 (desconectado): atencao, com quantidade e classe |
| `protecao` | `@{Antivirus=@(@{Nome;Ativo;Atualizado});DefenderModo;TempoReal;IdadeAssinatura;Firewall=@(bool)}` | Nenhum antivírus ativo: urgente. Firewall todo desligado: urgente. Assinatura acima de 7 dias: atencao. Dois ativos de fabricantes diferentes: atencao. Correção `abrirseguranca` |
| `relogio` | `@{DiferencaSegundos;Dominio}` | Módulo de 300 s ou mais: urgente. De 60 a 299: atencao. Sem conseguir medir: naoverificado. Correção `timesync`. Medir pelo cabeçalho Date de `http://www.msftconnecttest.com/connecttest.txt`, descontando a resposta |
| `travando` | `@{Falhas=@(@{Programa;Data})}` | Mesmo programa 3 vezes em 7 dias: atencao, citando o arquivo e a contagem. Só o nome do arquivo, sem caminho |
| `equipamento` | `@{MemoriaGB;Pentes=@(@{GB;Velocidade;Configurada;Fabricante});DiscoSistema;BateriaPct;DriverVideoDias;VideoBasico;Hz;HzMax;Inicializacao}` | Regras e limites de `Update-Info` em `src/interface/painel.ps1`, juntando tudo num resultado com a lista em `Dados.Itens`. Pentes de velocidade ou fabricante diferentes: só informação, não problema, salvo Configurada abaixo de Velocidade |

- [ ] **Step 1:** testes de cada linha da tabela e do Review Focus, com `(($Global:Verificacoes | ? Id -eq internet).Avaliar)` e dados simulados. Rodar e ver falhar.
- [ ] **Step 2:** implementar. Limite de 15 s por verificação. Rodar e ver passar.
- [ ] **Step 3:** `build.ps1 -SoGerar`; rodar todas neste PC, só leitura, com e sem rede simulada. Meta: 20 s no total. Informar tempo por verificação.
- [ ] **Step 4:** commit `"Motor: dez verificações e atalhos por sintoma"`

### Task B: correções com novo teste

**Files:** Create `src/diagnostico/correcoes.ps1` (incluir depois de `diagnostico/execucao.ps1`, em um `$CorrecaoLibrary` próprio, carregável em outra thread), `testes/correcoes.teste.ps1`. Modify `src/biblioteca/tarefas-reparo.ps1`, `src/biblioteca/execucao.ps1`, `testes/rodar.ps1` (carregar o que faltar), `src/TurboPC.main.ps1`, `TurboPC.ps1` (gerado).

**Interfaces:**
- `$Global:Correcoes`: `@{Id;Nome;Confirmar;Aviso;Demora;Tipo;Tarefa;Verificacao}`, com `Tipo` `tarefa` ou `abrir`.
- `Invoke-Correcao -Id <string> [-Executar <scriptblock>] [-Verificar <scriptblock>]` devolve `@{Id;Resultado;Texto;Proximo}`, com `Resultado` em `resolvido, naoresolveu, reiniciar, faltatestar, aberto`. `Executar` por padrão chama `Invoke-TTasks`, para ficar no Histórico; `Verificar` por padrão chama `Invoke-Verificacoes -Ids`. Os testes sempre injetam os dois.
- `Invoke-TTasks` passa a devolver, por tarefa, `@{Id;Ok;Mensagem}`. Quem hoje ignora a saída deve continuar funcionando: conferir `-Auto` e a thread em `src/interface/execucao.ps1`.
- Tarefa que falha lança erro ou usa `Write-TLog ... 'ERRO'` e devolve `Ok = $false`.

| Correção | Tarefa | Confirma | Depois |
|---|---|---|---|
| `limpardns` | `dns` | não | testa `internet` |
| `netreset` | `netreset` | sim | `reiniciar` |
| `iniciarsom` | nova tarefa `audiostart`, Cat Reparo | não | testa `som` |
| `printqueue` | `printqueue` | sim, cancela as impressões | testa `impressora` |
| `wureset` | `wureset` | sim | `faltatestar`, próximo "Procurar atualizações" |
| `timesync` | `timesync` | só em domínio | testa `relogio` |
| `sfc` | `sfc` | sim, 10 a 30 minutos | conforme o código de saída |
| `limpar`, `reiniciar`, `abrirseguranca` | nenhuma (`abrir`) | `reiniciar` sim | `aberto`; não executa nada nesta onda |

- [ ] **Step 1:** testes: novo teste ainda ruim dá `naoresolveu`; novo teste `naoverificado` dá `faltatestar`, nunca `resolvido`; execução com `Ok=$false` dá `naoresolveu` sem testar; `wureset` com uma pasta que não renomeia não registra sucesso; `sfc` com código diferente de 0 não registra sucesso; toda `Correcao` citada pelas verificações existe no catálogo. Rodar e ver falhar.
- [ ] **Step 2:** consertar `wureset`, `sfc`, `printqueue` e `netreset`: só registram `OK` depois de conferir (pastas renomeadas e serviços de volta; código de saída; serviço rodando e fila vazia; códigos do `netsh`). No `wureset`, se renomear falhar, religar os serviços e não apagar a cópia `.old` antiga antes de garantir a nova. Separar a decisão em função testável, sem executar o reparo nos testes.
- [ ] **Step 3:** implementar `correcoes.ps1`, rodar testes e `build.ps1 -SoGerar`; conferir que `-List` mostra as 59 tarefas mais `audiostart` e que os modos não mudaram.
- [ ] **Step 4:** commit `"Correções só dizem resolvido depois de testar de novo"`
