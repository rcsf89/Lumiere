# Lumière: treino isolado e resumo local

A opção de treino está **desativada por defeito**. Não inicia o motor normal, não mexe no rato ou teclado, não abre aplicações/URLs, não acede ao ecrã, microfone, preferências, chaves nem fornecedores. Não cria confirmações nem grava ficheiros. Não confunde o fim de uma lista com a conclusão de uma tarefa.

Quando existir uma compilação validada, a linha de comando poderá ser usada assim:

- `versailles-win train`: usa apenas um exercício fictício incluído no código; é a opção inteiramente sem leitura de ficheiros.
- `versailles-win train --actions-file "C:\\QA\\acoes.txt"`: lê o ficheiro UTF-8 indicado expressamente pelo operador, nunca uma resposta de um modelo em direto.
- `versailles-win run "ensaio" --dry-run`: compatibilidade com o nome antigo. O texto da tarefa é ignorado, porque este modo nunca chama um LLM. Aceita opcionalmente `--actions-file`, mas recusa outros parâmetros, incluindo configuração de fornecedores, credenciais, captura, `--overlay` ou o motor real.

O ficheiro pode conter até 128 linhas não vazias e 128 KiB. As linhas de comandos canónicos são analisadas, não executadas. O marcador literal `done` termina a lista; texto posterior é inválido. O resultado distingue propostas reconhecidas, inválidas e categorias; demonstra o resultado da taxonomia de segurança num **contexto fictício**, nunca a autorização de uma operação sobre uma máquina real. Uma ação concreta continua a precisar do mecanismo normal de observação, âmbito, confirmação e verificação. A simulação não aceita nem recorda confirmações.

A leitura opcional exige caminho absoluto em volume fixo, recusando caminhos UNC, dispositivos, volumes remotos identificados, diretórios, ligações/junções identificadas e fluxos alternativos. Confere o tamanho antes de ler e mantém o limite durante a leitura. Essas verificações são uma pré-validação, não uma garantia contra alguém substituir concorrentemente o sistema de ficheiros. Para treino sem ficheiros, usa a primeira opção. Não se repete o nome, caminho, conteúdo ou erro detalhado do ficheiro no resumo.

## Resumo após um pedido real

`versailles-win run "<pedido>" [opções reais] --action-summary` apresenta um rodapé de contagens locais; funciona também com `--runtime`. Esta opção não torna o pedido num ensaio nem modifica confirmações. Não é uma certificação de conclusão. Não grava histórico adicional em disco.

A contagem não contém nomes de aplicações/ficheiros/pessoas, texto digitado, nomes de controlos, coordenadas, endereços, dados de ecrã ou mensagens do fornecedor. O diário mantém separadamente as contagens fixas desde o último `clear`; estas não são enviadas ao modelo nem lidas do texto do diário. O resultado pode ter efeitos parciais ou desconhecidos. No motor completo o número de efeitos é o indicado pelo executor; no CLI clássico, uma chamada que regressou sem erro não prova que o efeito externo ocorreu. O rodapé não sanitiza a restante saída normal do CLI nem os ficheiros que o operador escolha guardar numa execução real.

## Validação pendente

Foram escritos testes para argumentos recusados, limites, conteúdo minimizado, distinção de contexto fictício, perda de entradas detalhadas do diário e ausência de inferência de efeito. A confirmar, numa VM Windows isolada: executar treino sem configuração/modelo e com rede bloqueada, verificar que não cria drivers/utilizadores/observação nem toca no ecrã, validar rejeição de volume remoto e reparse point, e confirmar que os modos mistos terminam antes de qualquer efeito real. Validar também a contagem com um pedido sintético de aplicação local. Interface gráfica de treino e garantia de confinamento contra alterações concorrentes ao sistema de ficheiros não fazem parte deste patch.
