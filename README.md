# CrowMakes NetPilot

**Beta 0.1.0 · Windows 10/11 · Windows PowerShell 5.1 · Interface em português**

O NetPilot mede a ligação local, escolhe um servidor próximo e compara perfis de rede com o mesmo servidor. Mostra o débito e a ocupação do CPU em ponteiros, o jitter do último teste e uma classificação calculada no computador. Não exige conta de IA.

## Abrir

1. Obtém o [Speedtest CLI oficial da Ookla](https://www.speedtest.net/apps/cli) para Windows. Extrai o ZIP e executa o CLI uma vez para rever os termos e concluir a configuração. O executável é um produto separado e tem termos de utilização próprios.
2. [Descarrega o NetPilot](https://github.com/1987ODIN/CrowMakes-NetPilot/archive/refs/heads/main.zip), extrai e abre **Iniciar.cmd**. Revê os scripts antes de aceitar a elevação. O executável Ookla selecionado também será executado como administrador.
3. Escolhe a placa, carrega em **Procurar servidor** e indica o speedtest.exe da Ookla se for pedido. Se já o tens na pasta padrão da versão 1.3.0 no Ambiente de Trabalho, confirma o caminho.
4. Começa pelo modo 1. O modo 3 permite comparar o custo da moderação de interrupções no CPU com o Auto-Tuning atual.

Em alternativa, depois de rever [start.ps1](start.ps1), executa no Windows PowerShell. Este comando executa código remoto da versão atual do repositório. O iniciador verifica os hashes dos dois scripts descarregados. Os hashes estão no próprio iniciador e não substituem uma assinatura independente.

```powershell
irm https://raw.githubusercontent.com/1987ODIN/CrowMakes-NetPilot/main/start.ps1 | iex
```

A política de execução é alterada apenas nos processos lançados. Não há instalação de serviços, tarefas de arranque ou alterações permanentes à política. O modo automático exige que deixes a janela aberta.

## Comparar

| Modo | Configurações | Medições | Tráfego indicativo |
|---|---|---:|---:|
| 1 | Cinco níveis TCP com a placa atual | 5 | 11 GB |
| 2 | Cinco níveis TCP × três modos Intel × três rondas | 45 | 99 GB |
| 3 | Baixo, mínimo e moderação desativada × três rondas | 9 | 20 GB |
| 4 | Todas as taxas disponíveis e moderação desativada × três rondas | 21 com seis taxas | 46 GB |

Estimativas a 2,2 GB por medição. O tráfego real varia. A aplicação usa IPv4 e precisa de uma placa física ativa com um único endereço IPv4 válido. Os modos 2 a 4 exigem a Intel I225-V e propriedades reconhecidas. A quantidade de testes depende do controlador. A taxa Desligado com o interruptor ativo pode equivaler a desligar o interruptor. Os testes reiniciam a placa quando necessário. Evita sessões remotas e transmissões em direto.

A pesquisa consulta a lista da Ookla e mede ligações TCP a até seis destinos. Descarta a primeira amostra, exige seis de oito respostas e ordena pelo menor custo. O custo soma a mediana, quatro vezes o desvio absoluto mediano (MAD), 40% da distância ao máximo e 100 ms por falha. É uma estimativa de estabilidade inicial. Podes escolher outro candidato. O ID e o IPv4 local são verificados nos testes. Um mesmo ID não garante uma rota idêntica. Volta a pesquisar se mudares de rede.

## Interpretar os dados

Jitter mede a variação do atraso. Uma resposta regular pode ainda ser lenta. A coluna +ms indica o maior aumento da latência entre download e upload face ao repouso, com mínimo zero. Jit. ms mostra o maior jitter das três fases. A tabela usa medianas entre rondas para a rede e médias para o CPU. Perdas conta testes com perda detetada. Os resultados de uma ronda são exploratórios.

A classificação privilegia séries completas, menos medições com perdas e menos dados em falta. A velocidade vale até 30 pontos ao atingir 85% do melhor débito observado no sentido mais lento da mesma série. O atraso adicional vale 45, o jitter 15 e a latência em repouso 10. Cada parcela temporal é dividida por 1 + medição/referência, com referências de 3, 0,5 e 2 ms. A pontuação só compara perfis da mesma série. O CPU aparece à parte. Se dois perfis forem próximos, compara a carga de CPU a velocidades semelhantes. O teste não mede o desempenho do jogo.

Os ponteiros mostram amostras locais durante cada Speedtest, incluindo tráfego de outras aplicações. A tabela usa os resultados da Ookla. CPU.csv inclui CPU total, pico por processador lógico, interrupções, DPC, OBS e tráfego por intervalo. DL/UL exigem mais de 50 Mbps e o dobro do sentido oposto. Campos vazios indicam falta de amostras. O CPU é medido em utilização percentual, não em watts. Para comparar OBS, repete com a mesma gravação local e verifica também os fotogramas perdidos.

## Jogar e voltar aos downloads

Os perfis afetam todo o Windows. Jogo usa disabled e Downloads usa normal. Automático observa o nome do processo indicado, por exemplo cs2.exe, a cada dois segundos. Enquanto o jogo estiver aberto usa disabled. Ao sair volta a normal. Não muda a placa durante o jogo. O efeito de limitar a janela TCP pode reduzir a velocidade de transferências concorrentes e não garante melhorias no tráfego UDP do jogo.

**Parar e repor** ou fechar a janela solicita a reposição da configuração original. Aguarda a confirmação. Após falha ou corte de energia, abre novamente com a mesma placa e usa **Recuperar após interrupção**. Conserva Pendente.json até à reposição. Se a placa estiver inativa, volta a ativá-la no Windows primeiro.

## Privacidade e análise

Resultados locais em `%LOCALAPPDATA%\CrowMakes\NetPilot`. Os testes comunicam com a Ookla e os servidores selecionados. JSON e alguns CSV podem conter IPs e links de resultados. Evita publicá-los. **Copiar + ChatGPT** coloca na área de transferência uma pergunta e apenas os campos de resumo, sem IPs, identificadores de servidor ou links individuais. Abre o ChatGPT para colares, reveres e enviares manualmente. Os resultados ficam disponíveis em Resumo.csv, Testes.csv e CPU.csv.

Estado de validação inicial: lógica testada com dados simulados e servidor TCP local. Validação da interface gráfica, do controlador e do CLI em Windows real pendente.
