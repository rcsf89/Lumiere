# Lumière — Lista do que falta fazer (actualizada)

**23 de Dezembro de 2026, 21h56 UTC** — revisão de código [`a381f06`](https://github.com/rcsf89/Lumiere/commit/a381f06903e5b8b632e20b9af64d460ee7938408), confirmada na branch `main`. Seis agentes Astra 6.2 Ultra concluíram a ronda, com alterações em 39 ficheiros. Nenhuma compilação, instalação, execução ou teste foi realizado nesta ronda.

## Estado comprovado

- QA3 (`9190bb3`): aplicação compilada na VM Windows; Rui obteve uma resposta escrita depois de configurar um modelo OpenCode Go compatível.
- QA3 não comprova voz, controlo de aplicações, privacidade ou funcionamento do instalador. Os testes automáticos não chegaram a executar devido a erros ao compilar o alvo dos testes.
- A revisão actual é código-fonte, não um produto compilado ou instalador. A VM tem rede completa por escolha anterior; não há prova de isolamento por rede.

Legenda: **[Código]** implementado/revisto estaticamente, ainda não validado em execução; **[Falta]** implementação ou preparação ainda necessária; **[Validar]** ensaio a realizar posteriormente. Não confundir código integrado com produto pronto.

## P0 — Voz, interface e fornecedores

### 1. Voz em português de Portugal
- **[Código]** Síntese WinRT/SAPI com vozes instaladas exclusivamente PT-PT, selecção exacta, leitura de respostas, preservação da resposta escrita em caso de falha e cancelamento. Não há fallback PT-BR ou cloud sem escolha explícita.
- **[Código]** Entrada WASAPI, indicador «A ouvir» só após abertura real, transcrição remota com formato/limites correctos e descarte de transcrições tardias. Mecanismo local Whisper ligado a recursos verificados.
- [ ] **[Falta]** Motor e pesos Whisper locais aprovados, incluídos e verificados. Sem eles, ditado local não está disponível. Preparar voz PT-PT instalada e áudio na VM, quando autorizado.
- [ ] **[Falta]** Pré-escuta integrada, palavra de activação facultativa e cancelamento acústico de eco; redução de ruído e interrupção são heurísticas, não AEC demonstrado. Pausa/retoma ao mesmo ponto ainda não implementada.
- [ ] **[Validar]** Voz audível PT-PT, pronúncia, reconhecimento, ruído, silêncio, música, interrupção, latência e falhas/remoção da voz; nunca recorrer silenciosamente a outra variante.

### 2. Interface e experiência
- **[Código]** Caixa de escrita integrada na cápsula de vidro, foco/teclado/IME, estados de voz, indicação de chave guardada, selector Go por clique e atalhos configuráveis; estrela 07 dourada e estética aprovada preservadas no código.
- [ ] **[Validar]** Transparência e reflexos reais sobre fundos diferentes, animações em tamanho compacto, estrela imóvel e apenas ondas em escuta, estados de erro/resposta/trabalho e conclusão apenas após efeito comprovado.
- [ ] **[Validar]** Consistência das definições, alto contraste, diferentes escalas/DPI, acessibilidade, teclado/rato e focos de janela. Ajustar o acabamento após observação autorizada.

### 3. Fornecedores e modelos
- **[Código]** Catálogo OpenCode Go explicitamente solicitado, validação do modelo/rota e chave guardada, sem inferência durante o teste do catálogo nem mudança automática para saldo/gerador alternativo.
- **[Código]** Ollama e LM Studio em loopback, verificação do modelo anunciado; visão local opcional e consentimento separado para captura de imagens enviada a fornecedor remoto. Mudanças de chave/URL/modelo revogam o consentimento anterior.
- [ ] **[Validar]** Go real com modelo compatível e ausência de fallback, erros de configuração/serviço, escolha de modelo de visão e fornecedores locais. Testar egress/isolamento: servidor local pode ele próprio encaminhar dados; texto de acessibilidade tem âmbito distinto de imagens.
- [ ] **[Falta/Validar]** Avaliar fornecedores de voz e visão que ainda não têm integração validada; não assumir que subscrição de texto inclui STT/TTS.

## P1 — Superar o Versailles

### 4. Controlo nativo de Windows
- **[Código]** Menus UIA visíveis de primeiro nível, comandos PT-PT de ecrã inteiro e selecção real e confirmada de separadores. Mantidos verificação de identidade/escopo, paragem, consentimento e treino sem efeitos reais.
- [ ] **[Falta]** Adaptar pesquisa de menus ainda fechados (`AXMenuCommand`), pesquisa nativa de separadores Chromium (`AXTabSearchSurface`/`TabSearch`) e sondagem de criação de itens por menu (`AXNewItemMenuProbe`). Não fazer navegação cega; identidade, foco, cancelamento e autorização devem estar demonstrados.
- [ ] **[Falta/Validar]** Concluir e verificar selecção de janela/monitor, recuperação de sessão, comandos por voz, escolha de leitor multimédia, latência, resumo local de acções e confirmações acessíveis.
- [ ] **[Validar]** Aplicações e janelas distintas, menus ambíguos, foco perdido, mudança de monitor, paragem de emergência, treino sem efeitos, captura e recusa de acções sensíveis. Reforçar funcionalidades Mac ainda em falta apenas com evidência e sem merge cego.

### 5. Empacotamento e distribuição
- **[Código]** Empacotador com análise PE normal/diferida, runtime Swift e CRT coerente, `swiftCore.dll` obrigatório, manifesto SHA-256, verificação do payload, atalhos, desinstalação conservadora e recuperação QA documentada. Scripts verificam o SDK C++/WinRT.
- [ ] **[Falta]** Produzir instalador x64, actualização e desinstalação verificadas em Windows limpo; mecanismo de actualização automática ainda não concluído; assinatura Authenticode antes da distribuição.
- [ ] **[Validar]** Integridade, versão, recuperação e preservação de dados/credenciais; nenhum arranque automático imposto, acesso inesperado ou eliminação de dados de terceiros.

## P2 — Validação final (suspensa por Rui)

- [ ] Compilar a revisão integrada; corrigir erros reais de compilação da aplicação e suite.
- [ ] Executar a regressão automática e ensaios de interface, voz, fornecedores, segurança e acções reais apenas num ambiente adequado e com dados fictícios.
- [ ] Verificar estabilidade, acessibilidade, desempenho, Windows 11 x64 e compatibilidade separada para Windows 10/ARM64.
- [ ] Validar instalador e assinatura, e preparar lançamento apenas depois da aprovação.

**Limites:** não iniciar testes, compilação, instalações, alterações da VM ou CI nesta fase. A última autorização foi para guardar código e documentação no GitHub privado, não para executar o produto.

## Recibo de desenvolvimento

6 agentes lançados e concluídos; 0 falhas de agentes; máximo de 6 activos simultaneamente; Astra 6.2 Ultra. 39 ficheiros integrados, revisão estática do diff sem erros. A compilação e a suite automática estão por validar.

[Plano](plano-construcao.md) · [Comparação original Mac/Windows](relatorio-comparacao.md) · [Histórico de alterações](alteracoes.md) · [Lista de testes](testes-que-faltam-fazer.md)
