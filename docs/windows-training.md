# Lumière: treino isolado e resumo local

A opção de treino está **desativada por defeito**. Não inicia o motor normal, não mexe no rato ou teclado, não abre aplicações/URLs, não acede ao ecrã, microfone, preferências, chaves nem fornecedores. Não cria confirmações nem grava ficheiros. Não confunde o fim de uma lista com a conclusão de uma tarefa.

Quando existir uma compilação validada, a linha de comando poderá ser usada assim:

- `versailles-win train`: usa apenas um exercício fictício incluído no código; é a opção inteiramente sem leitura de ficheiros.
- `versailles-win train --scenario text`, `--scenario navigation` ou `--scenario sensitive`: pré-visualização de três cenários fixos, passo a passo, sem quaisquer ficheiros. Não combina com `--actions-file`.
- `versailles-win train --actions-file "C:\\QA\\acoes.txt"`: lê o ficheiro UTF-8 indicado expressamente pelo operador, nunca uma resposta de um modelo em direto.
- `versailles-win run "ensaio" --dry-run`: compatibilidade com o nome antigo. O texto da tarefa é ignorado, porque este modo nunca chama um LLM. Aceita opcionalmente `--scenario` **ou** `--actions-file`, mas recusa outros parâmetros, incluindo configuração de fornecedores, credenciais, captura, `--overlay` ou o motor real.

O ficheiro pode conter até 128 linhas não vazias e 128 KiB. As linhas de comandos canónicos são analisadas, não executadas. O marcador literal `done` termina a lista; texto posterior é inválido. O resultado distingue propostas reconhecidas, inválidas e categorias; demonstra o resultado da taxonomia de segurança num **contexto fictício**, nunca a autorização de uma operação sobre uma máquina real. Uma ação concreta continua a precisar do mecanismo normal de observação, âmbito, confirmação e verificação. A simulação não aceita nem recorda confirmações.

A leitura opcional exige caminho absoluto em volume fixo, recusando caminhos UNC, dispositivos, volumes remotos identificados, diretórios, ligações/junções identificadas e fluxos alternativos. Confere o tamanho antes de ler e mantém o limite durante a leitura. Essas verificações são uma pré-validação, não uma garantia contra alguém substituir concorrentemente o sistema de ficheiros. Para treino sem ficheiros, usa a primeira opção. Não se repete o nome, caminho, conteúdo ou erro detalhado do ficheiro no resumo.

## Demonstração na interface gráfica

No ícone de Lumière da área de notificações, abre o submenu **Treino** e escolhe **Texto**, **Navegação explícita** ou **Ações sensíveis recusadas**. São os mesmos três cenários fixos do CLI (não confundir com a inspeção opcional de um ficheiro), apresentados numa janela própria de leitura. Não recebe texto do utilizador, ficheiros, imagens nem conteúdo de outro pedido. Não existem botões de autorização, execução ou confirmação real. Não é uma cápsula de «Concluído».

Em cada passo, mostra-se a intenção fictícia e a taxonomia calculada pelo Core: o veredicto hipotético, nível de risco e, nas três recusas de segurança, as regras de campo protegido, autoaprovação e permissões do sistema. O cenário de escrita usa um editor inventado; a navegação usa uma aplicação inventada e um endereço reservado de exemplo, sem os consultar ou abrir; as recusas são três avaliações independentes (um bloqueio numa tarefa real não permite executar passos seguintes).

Esta é uma **pré-visualização sintética**, não a revisão de um plano de um LLM ou de uma tarefa real. Não há transição de treino para execução. Mesmo um «permitiria» hipotético não autoriza nada no Windows.

A criação dos recursos da sessão real é agora preguiçosa: abrir o treino numa instalação nova não constrói o motor real, o catálogo, drivers, gestor de credenciais, observador nem microfone. A configuração inicial continua disponível explicitamente no menu da área de notificações; não se abre automaticamente só para preparar a demonstração.

Antes de admitir uma operação real, o callback reserva-a; o treino fica indisponível durante pedidos, configuração em curso, confirmações ou preparação de voz, mesmo que a cápsula ainda não apresente atividade. Uma abertura de voz mantém a reserva até o operador escolher **Parar agente**, e o motor deve ainda reportar um estado compatível com treino. Não se interrompe um pedido real para abrir o treino: quando ocupado, só se apresenta um aviso de bandeja, nunca uma nova janela que roube o foco. Se entrar um novo pedido durante uma verificação de inatividade, o resultado atrasado do treino é descartado; o identificador decimal do pedido nativo também impede a reutilização de uma resposta entre dois pedidos de demonstração. O pedido contém apenas esse identificador e um dos três identificadores de cenário permitidos; não aceita texto, caminhos ou instruções arbitrárias. A janela separada é fechada pela interface quando inicia um pedido real.

O teste de inatividade lê apenas estado em memória de um coordenador já existente; não o cria nem lê o histórico. É uma decisão conservadora de admissão, não prova de que uma chamada ao SO já iniciada por uma sessão anterior terminou.

## Resumo após um pedido real

`versailles-win run "<pedido>" [opções reais] --action-summary` apresenta um rodapé de contagens locais; funciona também com `--runtime`. Esta opção não torna o pedido num ensaio nem modifica confirmações. Não é uma certificação de conclusão. Não grava histórico adicional em disco.

A contagem não contém nomes de aplicações/ficheiros/pessoas, texto digitado, nomes de controlos, coordenadas, endereços, dados de ecrã ou mensagens do fornecedor. O diário mantém separadamente as contagens fixas desde o último `clear`; estas não são enviadas ao modelo nem lidas do texto do diário. O resultado pode ter efeitos parciais ou desconhecidos. No motor completo o número de efeitos é o indicado pelo executor; no CLI clássico, uma chamada que regressou sem erro não prova que o efeito externo ocorreu. O rodapé não sanitiza a restante saída normal do CLI nem os ficheiros que o operador escolha guardar numa execução real.

## Validação pendente

Foram escritos testes para argumentos recusados, limites, conteúdo minimizado, distinção de contexto fictício, perda de entradas detalhadas do diário e ausência de inferência de efeito. A confirmar, numa VM Windows isolada: executar treino sem configuração/modelo e com rede bloqueada, verificar que não cria drivers/utilizadores/observação nem toca no ecrã, validar rejeição de volume remoto e reparse point, e confirmar que os modos mistos terminam antes de qualquer efeito real. Validar também a contagem com um pedido sintético de aplicação local. A GUI tem regressões escritas para primeira abertura, admissão de pedidos reais, estado de escuta, resposta atrasada, seleção por identificador fechado e fecho sem criar recursos. Os cenários acrescentam regressões para a lista de passos, recusa de opções misturadas e os três bloqueios absolutos do Core. A confirmar na VM: abrir o treino antes da configuração inicial e com rede bloqueada; pedir treino durante a execução e durante a abertura do microfone; verificar que não se desloca o foco, abre microfone ou surge uma confirmação/estado de êxito reais. A garantia contra alterações concorrentes ao sistema de ficheiros continua fora do âmbito.
