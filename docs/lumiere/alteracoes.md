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
