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
- Privacidade: credenciais limitadas à origem previamente autorizada; teste de fornecedor não grava segredos nem repete chaves; transcrição integral removida dos diagnósticos Windows. Captura GUI falha fechada perante janela, identidade, cobertura UIA ou máscaras incertas; janela única verificada, sem fallback ao monitor. CLI clássico é uma via distinta e não tem a mesma cobertura. [Auditoria](auditoria-privacidade-windows.md).
- Voz: contrato de STT PT-PT no processo, sem motor de produção aprovado ainda; em modo local, microfone só abre com um motor validado, caso contrário preserva escrita, sem fallback remoto. Mais mensagens de segurança, relógio e síntese CLI respeitam o idioma escolhido. Não se demonstrou ainda reconhecimento nem sotaque. [Voz offline](voz-offline-pt-pt.md).
- Empacotamento: ícone próprio multi-resolução e reconhecimento de winsqlite3.dll como componente do Windows; nenhum artefacto compilado. [QA isolada](qa-windows-isolado.md), [Hyper-V](qa-hyperv-provisionamento.md) e [VMware alternativo](qa-vmware-provisionamento.md).

**Limites:** nenhuma compilação, execução do projeto/testes, instalação ou CI; revisão estática não certifica segurança. Não foi criada uma VM. Hyper-V é a opção provisória, dependente de espaço livre e autorização específica para criação, seguida de uma autorização distinta de ensaio. A utilização de dados reais fica vedada enquanto as proteções não forem validadas.
