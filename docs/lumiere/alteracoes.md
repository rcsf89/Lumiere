# Alterações — Lumière

## 23/12/2026 — Fase A, alterações estáticas integradas

Base Windows `8bd9566` e referência Mac `b5c5190` preservadas. A aplicação está em desenvolvimento; **não foi compilada nem executada**.

- Segurança: regras reforçadas de confirmação de operações sensíveis e de distinção entre conteúdo ditado e instruções; novas declarações de teste.
- Captura: seleção explícita falha se perder o alvo em vez de capturar o monitor principal; seleção por processo e árvore de acessibilidade limitadas à janela identificada, ambiguidades recusadas.
- Privacidade: histórico desligado por omissão; revogação limpa índice, sessão não inicia fornecedores ao abrir a aplicação; configuração e credenciais próprias de Lumière, consola exige destinatário e modelo explícitos.
- PT-PT: interface Lumière, idioma configurável, português europeu de origem, comandos de separadores, transcrição com preferência ortográfica PT-PT, SAPI sem fallback silencioso para outra região; preferência Windows isolada. Validação real de fala e sotaque pendente.
- Empacotamento: pastas novas sem remoção recursiva, validações de dependências/PE, hashes e instalador de desenvolvimento PT-PT sem arranque automático ou elevação. Assinatura para distribuição pendente.
- Modelos locais: política de seleção e transporte restrito a Ollama/LM Studio no loopback, sem fallback cloud nem chaves, modelo fixo e visão explícita. O seletor Windows está integrado no código: modo local e sem fornecedor de origem, Ollama/LM Studio opt-in, visão facultativa e sem transcrição remota. O transporte recusa redirecionamentos e pedidos quando deteta proxies de ambiente HTTP/HTTPS/ALL_PROXY. Os ensaios de rede e de inferência estão pendentes. Não é uma garantia de isolamento de rede do processo que serve o modelo.
- Documentação: relatório, plano, guia de modelos locais, critérios de distribuição e lista de testes por fazer. GitHub Actions desativado; histórico original mantido.

Verificação realizada: leitura de código, comparação de commits, revisão de contratos de integração e `git diff --check`. Nenhuma destas verificações substitui uma compilação ou ensaio real. O código não está certificado como seguro.

Revisão final desta fase: `git diff --check` sem erros, licença, aviso de atribuição e workflows mantidos. Foram adicionadas 59 declarações de testes Swift e 11 verificações do empacotamento escritas, sem execução. As correções de âmbito recusam a combinação monitor explícito com envio ao modelo enquanto o texto UIA não pode ser igualmente limitado. A porta de loopback guardada é preservada ao reabrir as definições.

**Próximo gate:** apenas após aprovação específica de Rui, preparar uma máquina Windows isolada e sem contas/dados pessoais, rever as ferramentas de compilação e executar os ensaios documentados. A leitura de código não garante comportamento nem segurança em execução.

## 23/12/2026 — Revisão adicional antes da validação isolada

- Identidade visual: cápsula de vidro fumado translúcido com reflexos neutros, estrela original 07 dourada (incluindo ícones nativos e ICO em dez resoluções); A ouvir mantém o símbolo e o contorno imóveis, apenas as ondas respondem à amplitude. A pensar, A trabalhar e Concluído têm movimentos distintos. Definições seguem o mesmo tema com alternativa opaca quando necessário. [Especificação visual](interface-ilha-dinamica.md).
- Estados: o indicador de escuta exige entrada de áudio efectivamente iniciada; preparação de voz não inicia observação nem aquece fornecedores. A conclusão requer efeito aplicado e final explícito válido; paragem, erro, recusa e resposta escrita não constituem êxito de uma ação. A geração protege contra interrupções e temporizadores tardios.
- Segurança de entrada: revalidar foco, âmbito e cancelamento antes de despachar input; perda do foco/aplicação aprovados não provoca replaneamento automático. Arrasto Windows interrompido tenta apenas libertar o botão. O sistema operativo pode já ter recebido um comando; não há garantia de reversão. Confirmações são identificadas, expiram por prazo absoluto, recusam cliques de origem desconhecida ou injetada e falhas de apresentação; a origem reportada como hardware não prova universalmente presença humana.
- Privacidade: credenciais limitadas à origem previamente autorizada; teste de fornecedor não grava segredos nem repete chaves; transcrição integral removida dos diagnósticos Windows. Captura GUI falha fechada perante janela, identidade, cobertura UIA ou máscaras incertas; janela única verificada, sem fallback ao monitor. O CLI clássico era uma via distinta com cobertura inferior nesta revisão; a correção está descrita na etapa seguinte. [Auditoria](auditoria-privacidade-windows.md).
- Voz: contrato de STT PT-PT no processo, sem motor de produção aprovado ainda; em modo local, microfone só abre com um motor validado, caso contrário preserva escrita, sem fallback remoto. Mais mensagens de segurança, relógio e síntese CLI respeitam o idioma escolhido. Não se demonstrou ainda reconhecimento nem sotaque. [Voz offline](voz-offline-pt-pt.md).
- Empacotamento: ícone próprio multi-resolução e reconhecimento de winsqlite3.dll como componente do Windows; nenhum artefacto compilado. [QA isolada](qa-windows-isolado.md), [Hyper-V](qa-hyperv-provisionamento.md) e [VMware alternativo](qa-vmware-provisionamento.md).

**Limites:** nenhuma compilação, execução do projeto/testes, instalação ou CI; revisão estática não certifica segurança. Não foi criada uma VM. Hyper-V é a opção provisória, dependente de espaço livre e autorização específica para criação, seguida de uma autorização distinta de ensaio. A utilização de dados reais fica vedada enquanto as proteções não forem validadas.


## 23/12/2026 — Etapa de desenvolvimento estático adicional

- **Reconhecimento local:** candidato Whisper em CPU, via contrato offline PT-PT no processo. Desativado por omissão, sem SDK/modelo incluído. A futura ativação exige biblioteca estática e pesos multilingues aprovados e verificados; Whisper usa `pt` e não certifica a variante de Portugal. [Candidato e gate de validação](voz-whisper-candidato.md).
- **Captura CLI:** o agente clássico passa a exigir uma janela de primeiro plano verificável mesmo sem PID explícito, com máscara e árvore coerentes. Captura diagnóstica de monitor continua comando separado; sem garantia de OCR nem isolamento universal. A conexão CLI de loopback recusa proxies, redirecionamentos e credenciais, com modelo fixo e sem alternativa remota automática. O próprio servidor local pode fazer pedidos externos; não há garantia de isolamento ponta a ponta.
- **Autorização de entrada:** o nativo distingue ausência de host explicitamente sem interface, autorização, recusa e indisponibilidade/timeout. Confirmações enfileiradas ou activas bloqueiam comandos; o cancelamento ainda permite soltar o botão que já havia sido premido. A última verificação não é atómica com o despacho do sistema operativo.
- **Acessibilidade:** vista separada opcional do mesmo pedido de confirmação, com controlos standard, navegação por teclado, recusa e paragem. Mantém identificador, prazo e verificação de origem; não aprova com comandos de UIA ou clique sintético normal. A compatibilidade com Narrador e dispositivos de assistência precisa de ensaio. A cápsula, vidro e animações mantêm a identidade aprovada.
- **Treino e resumo:** comandos CLI `train` e `run --dry-run` restritos a exemplos/ficheiros sintéticos explícitos, sem abrir modelos, microfone, captura ou executar ações. Resumo opcional agrega contagens sem conteúdo, nomes ou argumentos; não é sanitização universal de outros logs, nem prova de efeitos. Sem botão de treino GUI nesta etapa. [Treino](../windows-training.md).
- **Proveniência:** empacotamento exige SHA aprovado, árvore limpa e rejeita conteúdos não rastreados/ignorados fora de `.build`; verificador compara manifesto, fase de preparação e hashes independentes. Fixture em duas janelas com dados fictícios e critérios de Authenticode. [Documentação de build](qa-build-proveniencia.md).

Não houve compilação, ensaios, execução, instalação, downloads de motores, alterações aos workflows ou activação da CI. A criação do ambiente Hyper-V e a compilação/testes isolados continuam a exigir autorização à parte.

## 23/12/2026 — Treino gráfico, selecção vocal e limites de sessão

- **Treino gráfico:** opção explícita da bandeja mostra apenas uma demonstração sintética numa janela separada de leitura, sem inicializar sessão real, dispositivos, modelos ou cofre. A primeira sessão real é criada só quando necessária. Pedidos reais reservados/activos impedem abrir o treino; respostas tardias são ignoradas pelo identificador do pedido. A escuta exige paragem explícita e não é interrompida automaticamente.
- **Voz local SAPI PT-PT:** lista apenas metadados de vozes Microsoft instaladas com idioma exclusivo PT-PT, guarda ID exacto ou selecção expressa de voz automática portuguesa. Voz seleccionada ausente não força substituição. A opção local e a modalidade remota previamente autorizada mantêm-se distintas; não há recurso automático a remoto/BR após falha local. A lista não é um ensaio da voz, da assinatura do motor COM ou da rede. [Voz SAPI](voz-sapi-pt-pt.md).
- **Âmbito de ações:** cada turno e primitiva Windows associam janela, processo e geometria verificados. Transição de aplicação exige navegação autorizada, sem adotar outra janela por reacção a perda de foco. Teclado, rato e UIA revalidam o alvo. Mudanças legítimas de janela ou menus podem exigir novo pedido. [Escopo](escopo-janela.md).
- **Privacidade entre sessões:** observador, captura, transportes e leituras de cofre ficam ligados a uma geração revogável; alteração de configurações retira a sessão anterior antes de substituir o contexto. Limpa cache e diário da sessão, descarta respostas tardias; texto sem capacidade de visão não pede imagem. Guardar definições também revoga testes de ligação que ainda não foram admitidos e descarta respostas tardias. Não revoga bytes já enviados nem chamadas do SO em curso; não promete isolamento total. [Auditoria](auditoria-privacidade-windows.md).
- **Recuperação:** instalador QA sem assinatura limitado a pasta própria nova, sem atualização no local, recusa destinos preexistentes/redirecionados e não escreve nem elimina entradas de arranque automático. Preservação de dados, credenciais e recuperação por checkpoints aguardam testes. [Plano de recuperação](qa-recuperacao-atualizacao.md).

O treino e as novas proteções foram desenvolvidos estaticamente. Não houve compilação, instalação, execução do projeto ou testes, criação de VM nem alteração de CI. A criação e validação em Windows isolado constituem etapas separadas de autorização.

## 23/12/2026 — Personalização e preparação do primeiro ensaio

- **Aparência:** menu local com vidro original, vidro mais denso ou fundo opaco. Escolha explícita, persistida separadamente; alto contraste, DWM e transparência do sistema prevalecem. Estrela 07, contorno neutro e escuta só com ondas preservados.
- **Treino:** três cenários fictícios selecionáveis (escrita, navegação e recusas sensíveis), na janela de treino e no CLI. Exibe veredictos simulados e riscos; não usa modelos, ecrã, microfone ou credenciais, nem executa o plano.
- **Reconhecimento vocal:** inventário oficial de referência, manifesto com aprovação desativada e verificações de identidade, revisão, arquitectura e hashes dos artefactos. Nenhum peso ou SDK descarregado; Whisper continua desativado por omissão, sem alegar PT-PT real. [Aprovação do candidato](voz-whisper-aprovacao.md).
- **Privacidade:** os subprocessos Claude no Windows ficam limitados ao fornecedor remoto explicitamente escolhido e à sessão activa, sem pré-aquecimento global. Revogação recusa lançamentos/envios posteriores e solicita término dos processos registados; não controla universalmente descendentes nem recupera dados já enviados.
- **Reversão:** Windows recusa Desfazer/Refazer automáticos sem prova do estado, efeito e identidade. Não retém payload de reversão no diário. O utilizador continua a poder desfazer manualmente na aplicação; não confundir confirmação de envio com prova de efeito reversível. [Reversão](reversao-windows.md).
- **Primeira compilação:** roteiro G1, referências oficiais das ferramentas, manifesto de pinagem por aprovar e preflight apenas de leitura. O requisito de Python 3.10 já sem suporte exige resolução prévia; não instalar versão obsoleta por conveniência. [Procedimento G1](qa-g1-primeira-compilacao.md).

A revisão cruzada dos contratos C++/Swift e do preflight foi exclusivamente estática. Nenhuma compilação, execução, instalação, download de modelo ou ativação de CI. A criação da VM, verificação do isolamento, aprovação das ferramentas e a autorização específica de compilação continuam pendentes.


### Primeiro ensaio Windows isolado — caixa de escrita e CRT

- A primeira compilação 4974633 concluiu (376 s). O executável abriu a barra de introdução; o Rui relatou bloqueio ao escrever. A janela de introdução usava `WS_EX_NOACTIVATE`; passa a aceitar activação e foco apenas quando está efectivamente em primeiro plano. A cápsula passiva permanece inalterada.
- Caixa de escrita compacta em vidro neutro translúcido, com estrela dourada, cantos arredondados, reflexo discreto e opacidade adaptável. O modo opaco e o alto contraste continuam disponíveis. Aspecto/foco precisam de validação real na VM.
- O empacotador detectou CRT oficial Microsoft 14.42.34433.0 incluído no Swift e 14.44.35211.0 do VS Build Tools. Ambas as assinaturas validadas na VM. Para a família permitida do CRT v14, seleccionar exclusivamente o conjunto x64 Microsoft do VS, verificar assinatura, arquitectura, versão coerente e não inferior à cópia Swift; manter a recusa de conflitos para outras DLL. Referência: https://learn.microsoft.com/en-us/cpp/porting/binary-compat-2015-2017?view=msvc-170.
- A primeira versão portátil foi preparada exclusivamente no Windows virtual sem rede; o instalador e a correcção de foco permanecem por testar até nova compilação.

### QA2 — diagnóstico de envio (23-12-2026)
- O executável 86b8dbc compilou em 381,26 s; empacotamento bloqueado pelo verificador de importações. O atalho anterior ainda apontava para QA1 (4974633).
- O Windows registou a falha QA1 ao enviar texto: exceção 0xc000001d em swiftCore.dll. Não prova, por si só, a causa.
- A escrita de diagnósticos deixa de usar a operação não-lançável de FileHandle; no Windows, verifica primeiro se existe stderr válido e ignora erros de escrita. Foi acrescentado um teste de regressão; a correção ainda requer confirmação na VM.
