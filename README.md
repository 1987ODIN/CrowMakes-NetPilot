# CrowMakes NetPilot

**Beta 0.3.2 · Windows 10/11 · Windows PowerShell 5.1 · Interface em português**

O NetPilot mede a ligação local, escolhe um servidor próximo e compara perfis de rede com o mesmo servidor. Mostra o débito e a ocupação do CPU em ponteiros ou gráficos, o jitter do último teste e uma classificação calculada no computador. Não exige conta de IA.

A versão 0.3.2 dá prioridade a uma placa com IPv4 utilizável e mostra o tempo e a etapa em curso. Se o motor falhar, abre Resultados locais e consulta diagnostico.txt.

A versão 0.3.1 substitui o desenho de arcos por segmentos pré-calculados. O teste Windows cobre 4 277 desenhos, incluindo tráfego quase nulo e mudanças de escala.

## Abrir

1. [Descarrega o NetPilot](https://github.com/1987ODIN/CrowMakes-NetPilot/archive/refs/heads/main.zip), extrai e abre **Iniciar.cmd**. Revê o código antes de aceitar a elevação. Requer Windows x64.
2. No assistente inicial escolhe a placa e o plano e clica em **Continuar e procurar servidor**. Após confirmação, o NetPilot reutiliza uma cópia verificada do Speedtest CLI 1.3.0 ou descarrega o ZIP diretamente da Ookla. Verifica os hashes SHA-256 do ZIP descarregado e do executável. Guarda o CLI em `%LOCALAPPDATA%\CrowMakes\NetPilot\Ookla-1.3.0`. O CLI corre como administrador.
3. Se a janela da Ookla apresentar termos, lê e decide se aceitas. O CLI é um produto separado para uso pessoal não comercial. Se a transferência falhar, [obtém o CLI oficial](https://www.speedtest.net/apps/cli) e coloca o speedtest.exe da versão 1.3.0 x64 ao lado de NetPilot.ps1 na versão extraída. O ficheiro também será verificado. **Preparar Ookla** permite fazer esta etapa separadamente.
4. **Iniciar testes** procura automaticamente um servidor quando falta a seleção e pede confirmação antes de consumir tráfego. Se houver uma reposição pendente, a aplicação oferece recuperação. **Usar ID** permite indicar um servidor conhecido sem sondagens. Para a DIGI em Lisboa, por exemplo, usa 60452. O primeiro teste confirma o ID recebido.
5. Começa pelo modo 1. O modo 3 permite comparar o custo da moderação de interrupções no CPU com o Auto-Tuning atual.

Em alternativa, depois de rever [start.ps1](start.ps1), executa no Windows PowerShell. Este comando executa código remoto da versão atual do repositório. O iniciador verifica os hashes dos dois scripts descarregados. Os hashes estão no próprio iniciador e não substituem uma assinatura independente.

```powershell
irm https://raw.githubusercontent.com/1987ODIN/CrowMakes-NetPilot/main/start.ps1 | iex
```

A política de execução é alterada apenas nos processos lançados. Não há instalação de serviços, tarefas de arranque ou alterações permanentes à política.

## Comparar

| Modo | Configurações | Medições | Tráfego indicativo |
|---|---|---:|---:|
| Apenas TCP | Cinco níveis Windows sem mudar a placa | 5 | 11 GB |
| TCP × placa | Todos os cruzamentos | 35* | 77 GB* |
| TCP × placa, três rondas | Repete todos os cruzamentos | 105* | 231 GB* |
| Só placa | Mantém TCP e varia a moderação | 21* | 46 GB* |

\* Exemplo com seis taxas e o interruptor geral desligado. O plano cruza disabled, highlyrestricted, restricted, normal e experimental com cada taxa ligada e com a moderação desligada. Se só existir um interruptor reconhecido, há dez combinações por ronda. Sem a propriedade padrão de moderação, só aparece o plano TCP. A taxa Desligado com o interruptor ativo pode equivaler a desligar o interruptor.

Estimativas a 2,2 GB por medição. O tráfego real varia. A aplicação usa IPv4 e precisa de uma placa física ativa com um único endereço IPv4 válido. Os testes reiniciam a placa quando necessário. Evita sessões remotas e transmissões em direto.

A pesquisa consulta a lista da Ookla e mede ligações TCP a até seis destinos. Descarta a primeira amostra, exige seis de oito respostas e ordena pelo menor custo. O custo soma a mediana, quatro vezes o desvio absoluto mediano (MAD), 40% da distância ao máximo e 100 ms por falha. É uma estimativa de estabilidade inicial. Se não houver endereços utilizáveis ou respostas suficientes, apresenta os IDs da lista Ookla, assinala que a estabilidade não foi medida e propõe o primeiro. Se o JSON falhar, tenta a lista de texto. Podes escolher outro candidato ou usar um ID manual. O ID e o IPv4 local são verificados nos testes. Um mesmo ID não garante uma rota idêntica. Volta a pesquisar se mudares de rede.

## Interpretar os dados

Jitter mede a variação do atraso. Uma resposta regular pode ainda ser lenta. A coluna +ms indica o maior aumento da latência entre download e upload face ao repouso, com mínimo zero. Jit. ms mostra o maior jitter das três fases. A tabela usa medianas entre rondas para a rede e médias para o CPU. Perdas conta testes com perda detetada. Os resultados de uma ronda são exploratórios.

A classificação privilegia séries completas, menos medições com perdas e menos dados em falta. A velocidade vale até 30 pontos ao atingir 85% do melhor débito observado no sentido mais lento da mesma série. O atraso adicional vale 45, o jitter 15 e a latência em repouso 10. Cada parcela temporal é dividida por 1 + medição/referência, com referências de 3, 0,5 e 2 ms. A pontuação só compara perfis da mesma série. O CPU aparece à parte. Se dois perfis forem próximos, compara a carga de CPU a velocidades semelhantes.

Os ponteiros e gráficos usam os contadores locais da placa e do processador, incluindo outras aplicações. A interface lê os contadores acumulados do Windows através de GetSystemTimes e NetworkInterface.GetIPv4Statistics. O seletor oferece 125 ms, 250 ms (predefinido), 1 s e pausa visual. Os medidores param ao minimizar a janela ou ampliar a tabela. O gráfico mostra as últimas 120 amostras. Podes alternar entre Mbps e KB/s ou MB/s decimais. A tabela mantém Mbps. O Windows pode atualizar os contadores a outro ritmo. A tabela acompanha a altura da janela e agrupa repetições na coluna N. Usa **Ampliar tabela** para ocultar os medidores. A tabela usa os resultados da Ookla. CPU.csv inclui CPU total, OBS e tráfego por intervalo. A opção DPC e IRQ acrescenta interrupções, DPC e pico por processador lógico. Fica desligada por defeito para evitar consultas CIM repetidas. O motor continua a medir durante a pausa visual. A linha de custo calcula a utilização média dos processos da interface e do motor do NetPilot e mostra separadamente o Speedtest em janelas de cerca de dois segundos. Os valores não incluem trabalho feito noutros processos do Windows e podem omitir processos breves. DL/UL exigem mais de 50 Mbps e o dobro do sentido oposto. Campos vazios indicam falta de amostras. O CPU é medido em utilização percentual, não em watts. Para comparar OBS, repete com a mesma gravação local e verifica também os fotogramas perdidos.

## Ajustes manuais

**Disabled** e **Normal** definem o Auto-Tuning TCP global. **Aplicar à placa** configura exclusivamente a moderação de interrupções e a respetiva taxa, se disponível. **Repor placa** restaura o estado guardado antes do primeiro ajuste manual da placa. As alterações manuais mantêm-se ao fechar a janela e pedem confirmação. A placa reinicia quando se alteram os parâmetros.

A primeira ronda cruzada começa com a moderação desativada e o Auto-Tuning desativado. **Ativa - Desligado** significa que o interruptor está ligado e a taxa selecionada é Desligado. O efeito prático depende do controlador.

**Parar e repor** ou fechar a janela solicita a reposição da configuração original. Aguarda a confirmação. Após falha ou corte de energia, abre novamente com a mesma placa e usa **Recuperar após interrupção**. Conserva Pendente.json até à reposição. Se a placa estiver inativa, volta a ativá-la no Windows primeiro.

## Privacidade e análise

Resultados locais em `%LOCALAPPDATA%\CrowMakes\NetPilot`. Os testes comunicam com a Ookla e os servidores selecionados. JSON e alguns CSV podem conter IPs e links de resultados. Evita publicá-los. **Copiar + ChatGPT** coloca na área de transferência uma pergunta e apenas os campos de resumo, com ID público e método de seleção do servidor, sem IPs ou links individuais. Abre o ChatGPT para colares, reveres e enviares manualmente. Os resultados ficam disponíveis em Resumo.csv, Testes.csv e CPU.csv.

Estado de validação inicial: lógica testada com dados simulados e servidor TCP local. Arranque, desenho dos controlos e transferência verificados no Windows. Falta a validação no controlador físico e nos testes externos com o CLI.

O teste Windows em Actions abre e desenha a janela, verifica os controlos e valida o descarregamento da Ookla sem aceitar licenças nem executar medições externas.
