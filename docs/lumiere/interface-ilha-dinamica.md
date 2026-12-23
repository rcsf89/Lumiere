# Lumière para Windows: cápsula e definições

A decisão do Rui é manter o vidro e os reflexos da interface original do Versailles para Mac. A identidade nova é a **estrela 07**: quatro pontas cruzadas sobre quatro elementos em degraus, em dourado. Não aplicar dourado à moldura, às ondas nem aos controlos. A cor que se vê através do vidro depende do que está atrás da janela, não de uma tonalidade azul imposta.

## Estados e movimento

| Estado | A quem utiliza a aplicação é mostrado… | Regra |
| --- | --- | --- |
| A ouvir | Estrela fixa, sete barras claras de áudio, texto e botão de paragem. | **Só as barras variam**, a partir do nível do microfone; silêncio dá a linha de base. Não animar o contorno, a estrela ou o vidro. |
| A pensar | Dois arcos finos, com diferentes intensidades e aberturas, junto da estrela. | O movimento não indica percentagem de progresso. |
| A trabalhar | Uma banda de luz breve e suave na base da cápsula. | Mantém o texto visível sem alterar a opacidade da janela. |
| Concluído | Um visto, texto e um único pulso discreto no contorno interior, durante cerca de 1,25 s. | Só após indicação explícita do motor. Repouso, expiração, recusa e interrupção **não** são êxito. Não ocultar uma resposta completa nem uma decisão pendente. |
| Confirmação, interrupção ou erro | O cartão mantém o pedido e os controlos de segurança; os símbolos não substituem texto. | Fechar pelo identificador do pedido; um temporizador atrasado não dispensa o cartão seguinte. |

O conceito compacto ocupa cerca de **230–302 × 56 píxeis lógicos** e fica centrado no topo da área útil do monitor da aplicação. O texto secundário e uma decisão detalhada podem precisar de mais espaço. O posicionamento tem em conta a escala DPI; o botão de paragem mantém uma área clicável maior que o símbolo visível. O menu nativo continua a oferecer «Parar o assistente» e a recusa da decisão pendente.

## Vidro, definições e acessibilidade

- A cápsula usa composição alfa **por píxel**, uma base fumada neutra e um reflexo discreto. É transparência, não uma captura do ambiente de trabalho, um fundo falso ou uma promessa de desfoque acrílico.
- As definições mantêm controlos legíveis e uma translucidez mais discreta aplicada à janela (alfa 222/255). O cabeçalho repete o símbolo 07. Os campos não capturam o ecrã nem iniciam o microfone.
- Sem compositor compatível, com transparência desativada ou alto contraste, o fundo é opaco. Em alto contraste, o conteúdo normal da cápsula usa as cores do sistema (incluindo a estrela por razões de legibilidade); não se garante ainda cobertura do Narrador em todos os controlos personalizados das definições.
- Com animações desativadas, cada estado mantém nome e forma estáticos; o prazo das confirmações continua ativo. As mudanças de estado atualizam o nome acessível da janela sem lhe juntar o texto privado do pedido.

## Estado de validação

Implementação revista apenas no código. Numa sessão Windows que o Rui autorize mais tarde: verificar transparência perante fundos claros, escuros e com texto; deslocação entre dois monitores a 100/150/200%; preferências de alto contraste/redução de movimento; leitura do estado com o Narrador; permuta entre conclusão, erro e confirmação; inexistência de animação da estrela ou do contorno enquanto o microfone está ativo.

## Aprovação pelo cartão (defesa em profundidade)

O botão «Aprovar» só aceita uma mensagem de ponteiro que o Windows classifique como `IMO_HARDWARE`, com um dispositivo de apontar identificado e sem a marca de entrada do próprio Lumière. Se a origem não for identificável, a aprovação não ocorre e o cartão permanece disponível até ao prazo. «Recusar», «Parar» e a opção de recusa do menu nativo continuam disponíveis. O cartão oferece também a abertura de uma vista nativa e opcional para leitura e decisão pelo teclado (descrita abaixo). A sua interação com tecnologia assistiva ainda não foi ensaiada no Windows.

Esta verificação é deliberadamente limitada: aplicações autorizadas com UIAccess podem também ser classificadas como `IMO_HARDWARE`; não constitui uma garantia universal de origem humana. Mantém-se a validação do identificador e do prazo no motor. O suporte de dispositivos assistivos, toque, caneta, touchpad e acesso remoto deve ser verificado num Windows isolado autorizado; quando a origem for ambígua, é preferível recusar a decisão ou deixar o prazo expirar a contornar a verificação. Não se anuncia compatibilidade integral com o Narrador.

Referência oficial: [GetCurrentInputMessageSource](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getcurrentinputmessagesource) e [INPUT_MESSAGE_ORIGIN_ID](https://learn.microsoft.com/en-us/windows/win32/api/winuser/ne-winuser-input_message_origin_id). Validação exclusivamente estática até autorização para executar a aplicação em ambiente de teste: clique real, clique via SendInput com e sem marca, mensagem direta sem origem de dispositivo, expiração e recusa após tentativa injetada. Nenhum destes ensaios foi executado.

## Vista nativa acessível (opcional)

Durante uma confirmação pendente, o atalho global já configurado (predefinido: **Ctrl+Alt+Espaço**) e a opção «Ler e decidir com o teclado» da bandeja abrem uma segunda apresentação do **mesmo** pedido, sem mudar o identificador, iniciar uma sessão ou prolongar o prazo. O cartão original continua translúcido e com a estrela 07; a vista opcional usa controlos normais do Windows e as cores do sistema, por legibilidade. Se não se conseguir excluir essa janela da captura, ela não é aberta.

- O foco inicial fica no texto só de leitura, com o pedido e o risco completos; Tab percorre o texto, «Recusar», «Parar» e «Aprovar». Não há aprovação predefinida. A janela não repete o texto ao Narrador a cada mudança do contador.
- Enter/Espaço, com foco em «Aprovar», exigem uma mensagem de teclado com origem admitida pelo Windows e sem a marca de entrada do agente. No botão de aprovação, também se valida o gesto de premir e soltar o ponteiro no mesmo pedido. O prazo é revisto antes de despachar a decisão.
- Um `BM_CLICK`, `WM_COMMAND` de aprovação ou uma invocação programática por UIA não substituem o gesto de entrada. A recusa e a paragem não têm essa restrição de origem, para permanecerem disponíveis. Esc e fechar a janela recusam o pedido, e a janela fecha quando o pedido é resolvido, expira ou é substituído. Num espaço visual insuficiente a aprovação da vista nativa fica desativada.
- A classificação `IMO_HARDWARE` não prova origem humana (pode incluir software UIAccess autorizado); não se promete compatibilidade universal com leitores de ecrã, ditado, acesso remoto ou todos os dispositivos de assistência. O treino gráfico, introduzido posteriormente, é uma janela separada de demonstração (descrita abaixo), nunca um pedido real de aprovação.

### Verificações futuras, não executadas

| Ensaio numa VM Windows autorizada | Resultado esperado |
| --- | --- |
| Atalho/seleção da bandeja por teclado, com Narrador ativo; Tab e Shift+Tab | Texto integral legível, nomes dos botões e foco anunciados, sem aprovar automaticamente. Foco inicial no texto. |
| Enter com foco no texto ou noutro controlo; foco no botão Aprovar e Enter/Espaço físicos | Só o gesto físico no botão pode aprovar, uma única vez e para o ID atual. |
| SendInput normal/marcado, `BM_CLICK`, `WM_COMMAND`, mensagens de tecla diretas e InvokePattern | Não aprovam. Confirmar que Recusar/Parar continuam acessíveis. |
| Abrir/fechar, Esc, recusa por Narrador, parar, alterar prazo, novo pedido/ID | Pedido existente termina apenas uma vez; nenhuma janela antiga ou comando atrasado aprova pedido diferente. |
| Redimensionar/reorientar e mudar DPI/alto contraste/movimento reduzido, foco no texto | Texto e controlos continuam legíveis; aprovação fica desativada se a área de leitura for insuficiente. |
| Captura indisponível/exclusão não suportada, janela criada mas não apresentada | Não publicar texto privado noutro HWND; cartão mantém a proteção e pode expirar/ser recusado. |
| Alternar foco entre aplicação alvo e vista de revisão, tentar entrada do agente com um pedido na fila | Não executar a entrada externa enquanto o pedido está pendente. Testar também com leitor de ecrã e acesso remoto. |

Nenhuma destas verificações foi corrida; são critérios de aceitação da implementação estática.

## Treino na interface (demonstração sem efeitos)

Na bandeja, «Treino - demonstração sem efeitos» permite escolher explicitamente uma das três pré-visualizações fictícias integradas no runtime: texto, navegação explícita ou ações sensíveis recusadas no exemplo. A seleção de outro cenário fecha apenas a demonstração anterior e abre um novo pedido de treino com identificador próprio. É uma janela nativa isolada, com título e cabeçalho próprios, área de texto só de leitura e botão «Fechar»; Tab, leitura por tecnologia assistiva e Esc ficam disponíveis. Nunca reutiliza a cápsula, a apresentação de respostas, o identificador de uma confirmação ou os controlos de aprovação reais. O único evento novo é o pedido de pré-visualização, com um identificador sequencial exclusivo de treino e um cenário fixo (`nonce:text`, `nonce:navigation` ou `nonce:sensitive`, sem conteúdo de uma ação); a janela não tem controlos que executem, autorizem, enviem texto a um fornecedor, abram microfone ou capturem ecrã.

A opção fica indisponível durante um estado real ocupado ou uma confirmação enfileirada. A resposta só é aceite se corresponder ao identificador do pedido de treino atual; é descartada se pertencer a um pedido anterior, se tiver sido invalidada ou se ultrapassar o prazo local de dez segundos. Uma recusa do runtime só mostra um aviso neutro da bandeja, sem abrir ou focar uma janela. A janela não é apresentada por cima de uma confirmação e fecha antes de uma nova ação real, ativação da barra de comandos, resposta ao vivo ou confirmação. Quando a operação está indisponível, o menu indica o motivo e pode surgir um pequeno aviso da bandeja; as notificações dependem das preferências do Windows. A estrela 07 é o ícone da janela, sem animações ou alteração do vidro da Ilha Dinâmica.

Validação futura (não executada): abrir a demonstração com a rede desligada e sem fornecedor; leitura por Narrador, Tab, Esc e Fechar; pedidos repetidos e resposta tardia; tentativa de abrir durante preparação de voz, execução e confirmação na fila; abrir tarefa real sem reativar a demonstração; verificar que nunca existe callback de aprovação, entrada física/injetada, leitura do ecrã, microfone, ligação a modelo ou persistência de autorização a partir da janela.

## Voz de resposta PT-PT local (SAPI)

As definições mostram uma lista nativa de **vozes de resposta** SAPI para Português de Portugal, separada do reconhecimento de voz. O seletor fica no cabeçalho de «Voz e comportamento», sem aumentar a altura da janela. A lista vem dos metadados instalados que o runtime validou (LANGID 0816); não equivale a uma audição ou confirmação de qualidade, e não ativa ditado local nem pré-escuta. A opção automática seleciona uma voz PT-PT segundo o runtime, não uma voz brasileira.

A abertura e gravação normal das definições não altera a preferência de voz. Se faltar uma voz anteriormente escolhida, o seletor mostra «Voz anterior indisponível»; se existir uma configuração remota anterior elegível, mostra «Voz remota já configurada». Estes marcadores conservam a escolha por omissão de campo na gravação. Só a alteração explícita para «Automática PT-PT» ou para um token local da lista inclui `sapiPortugalVoiceID` (vazio para automática). O identificador, não o nome visual, deve ser validado novamente pelo runtime; não é guardada a lista de nomes das vozes. A ausência de metadados é indicada como indisponibilidade, não como audição testada. Nomes iguais são distinguidos por numeração; nomes Unicode e IDs com escapes são tratados por um leitor delimitado, com limites de comprimento/quantidade e rejeição de metadados inconsistentes.

### Casos de integração a confirmar sem efeitos reais

| Estado entregue à GUI | Seleção inicial | JSON após guardar outra definição | Após escolher uma opção local |
| --- | --- | --- | --- |
| ID vazio, lista PT-PT `[a,b]`, sem remota | Automática PT-PT | Omitir `sapiPortugalVoiceID` | ID exato de `a`/`b` |
| ID `b` guardado, lista `[a,b]` | Nome de `b` | Omitir campo | Automática emite `""`; `a` emite `a` |
| ID `anterior`, lista `[a]` | Voz anterior indisponível | Omitir campo, preservar anterior | ID `a` ou `""`, explicitamente |
| Remota previamente configurada, lista `[a]` | Voz remota já configurada | Omitir campo, não mudar a remota | ID `a` ou `""`, opção local explícita |
| Lista vazia ou incompleta/duplicada/fora dos limites, ID anterior | Aviso/voz anterior indisponível | Omitir campo | Apenas automática, se o utilizador a escolher; runtime valida disponibilidade |
| JSON sem campo do ID, controlo não criado ou seleção inválida | Configuração indisponível | Omitir campo | Sem seleção válida, nada é alterado |

Validar ainda em Windows isolado: teclado e Narrador, nomes longos/iguais e caracteres Unicode, alteração de idioma, abrir/gravar sem tocar no seletor, remover voz instalada entre abertura e gravação, Cancelar e reabrir, 100/150/200% de DPI. Não foram efetuadas audições, enumerações de voz no computador do Rui, compilação ou testes executáveis nesta etapa.

## Aparência: vidro original, denso ou opaco

Na bandeja, «Aparência» oferece três escolhas independentes das definições de IA e de voz. O desenho original mantém-se predefinido, neutro e fumado; a estrela 07 é o único elemento dourado da identidade visual. Não se adicionam cores, animações ou opções que tornem a escuta mais chamativa. A posição e dimensões dos cartões, os botões e as decisões de segurança não mudam.

| Preferência | Cápsula (alfa da base / reflexo) | Resposta (alfa da base) | Definições (alfa da janela / reflexo do cabeçalho) |
| --- | --- | --- | --- |
| Vidro original (predefinido) | 177 / 52 | 246 | 222 / 28 |
| Vidro mais denso (maior legibilidade) | 218 / 26 | 252 | 240 / 14 |
| Fundo opaco | 255 / sem reflexo de vidro | 255 | 255 / sem reflexo de vidro |

Os valores são parâmetros de composição de 0–255, não medições de contraste; a leitura depende do fundo real e do compositor. A opção opaca continua a ter esquinas arredondadas e sombra exterior. Os cartões de confirmação e erro mantêm sempre a base opaca. Alto contraste, transparência desativada no Windows ou ausência de composição suportada prevalecem sobre os três níveis, sem reescrever a preferência guardada; a bandeja indica quando o Windows impõe o fundo opaco. Não há aumento de transparência acima do original.

A escolha é guardada localmente por instalação/perfil de utilizador, na chave própria `HKCU\Software\Lumiere\Appearance`, valor DWORD `GlassDensity` (0, 1, 2). A aplicação apenas lê essa chave ao arrancar; não a cria ao iniciar nem altera as definições globais do Windows. Só uma escolha diferente no menu pode escrever esse valor; uma gravação falhada preserva a preferência ativa e mostra um aviso quando disponível. Valores em falta, inválidos ou de tipo incorreto utilizam o desenho original. A opção fica suspensa durante pedidos reais ou confirmações pendentes/enfileiradas e o estado é revalidado depois de fechar o menu. Não são alterados provedores, credenciais, áudio, autorizações, textos ou telemetria.

### Checklist de regressões (por validar no Windows autorizado)

- Perfil novo sem a chave: vidro original, nenhum valor criado apenas ao arrancar; confirmar que a lista marca o nível correto ao abrir novamente a bandeja.
- Selecionar vidro denso e depois opaco: reflexos mais discretos, maior opacidade das mesmas janelas; guardar/reabrir, escolher o original e confirmar persistência exclusivamente da preferência visual. Falha de escrita não deve alterar a aparência ativa nem criar autorizações.
- Testar cada nível com fundos claros/escuros, DPI 100/150/200%, diferentes monitores, texto comprido e zoom/tamanho de texto do sistema. Contraste/DSR/legibilidade ainda requerem ensaio; não alegar medições nem classificação de acessibilidade concluída.
- Alternar alto contraste, transparência do Windows e redução de movimento: fundo opaco quando imposto, preferência pessoal preservada para depois; só as barras de áudio se mexem ao ouvir, ícone e moldura não animam. Confirmar que os controlos de recusa/paragem permanecem visíveis.
- Abrir o menu antes de se enfileirar uma confirmação, tentar selecionar aparência enquanto o pedido chega: recusar mudança, não reutilizar nem dispensar a decisão. A vista nativa de confirmação e o treino continuam a usar controlos do sistema, sem adotar este alfa.
- Escolher os três cenários de treino consecutivamente: rótulos explícitos, resumo fictício, zero efeitos reais, novo identificador por escolha; resposta de cenário anterior não substitui a atual. Tentar treino ocupado e verificar que recusa não altera foco nem abre janela. Esc/Fechar só afetam a demonstração.

Este trabalho foi revisto por leitura dos ficheiros e do diff. Não se compilou, correu a aplicação, alteraram preferências num Windows real ou executaram os ensaios acima.
