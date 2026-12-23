# Testes que faltam fazer

**Todos os ensaios de execução abaixo estão pendentes. Não os iniciar sem autorização de Rui após revisão da Fase A.** A autorização para desenvolver e guardar código não é autorização para executar o projeto.

## Gate de segurança e ambiente de teste

- [ ] Rever alterações e dependências da revisão fixada; confirmar que CI permanece desligado e a compilação não executa scripts não revistos.
- [ ] Obter autorização para compilação/execução isolada. Usar Windows 11 x64 descartável, utilizador normal, sem ficheiros, contas, histórico ou credenciais pessoais; rede controlada, dados fictícios e fornecedores simulados.
- [ ] Compilar e executar suites Core, Runtime, Providers, Platform, Windows e verificações de empacotamento; registar comando, revisão, resultados e exclusões (não inferir resultado a partir do código).
- [ ] Primeiro arranque sem modelo, sem rede de fornecedor, sem leitura de histórico. Consentimento explícito e revogação sem repovoamento do índice. Chaves/configuração de outra aplicação não herdadas.

## Segurança, âmbito e estabilidade

- [ ] Testar ação segura no Bloco de Notas, confirmação de eliminação/instalação com alvos fictícios, recusa por teclado, expiração, parar durante operação e proteção contra instruções apresentadas no ecrã.
- [ ] Selecionar janela concreta com duas janelas do mesmo browser, títulos semelhantes, duas escalas de DPI e monitores com origem negativa. Fechar/mover janela e desligar monitor; não capturar outro alvo por fallback. Verificar que máscara não expõe segredos fictícios, e não tomar âmbito de captura por sandbox total de ações.
- [ ] Testar esquemas/hosts/portas de fornecedores, redirecionamentos, proxy e V2 de captura; verificar tráfego efetivo com dados fictícios. Nenhuma transmissão sem consentimento explícito.
- [ ] Verificar seletor de idioma/fornecedor, atalhos em conflito, posição do cartão no monitor certo, Narrador, teclado e recuperação ao perder o dispositivo de áudio.

## Voz e modelos locais

- [ ] Testar PT-PT escrito e falado: «muda para o próximo separador», «abre o Explorador de Ficheiros», «pára», diferentes sotaques. Testar TTS no idioma escolhido e mensagem quando não existe voz PT-PT; nunca mudar silenciosamente para PT-BR.
- [ ] Ensaiar Ollama e LM Studio em loopback com modelo já instalado. Confirmar texto, ausência de modelo, falha do servidor sem fallback remoto, HTTP sem chaves, redirecionamento bloqueado, imagem só com opção de visão. Bloquear saída à Internet de app e motor para confirmar privacidade ponta a ponta. Não executar servidores de Rui sem aprovação.
- [ ] Validar futura transcrição local, latência, falsos acionamentos e interrupção durante fala. STT local ainda não está implementado como requisito de offline total.

## Empacotamento e distribuição

- [ ] Validação de caminho de preparação, junções e colisões, DLL desconhecida/ausente, verificação do cabeçalho, inventário SHA-256 e ausência de downloads inesperados.
- [ ] Instalar/desinstalar num Windows 11 x64 limpo sem toolchain e sem administrador; nenhuma escrita/eliminação de entradas de arranque; testar recusa de destino existente e de atualização no local, manter credenciais isoladas. [Atualização e recuperação](qa-recuperacao-atualizacao.md) dependem de validação própria. Confirmar assinatura Authenticode antes de qualquer distribuição.
- [ ] Sessão de QA prolongada, falhas de rede e de dispositivos, recuperação, uso de CPU/memória, estabilidade e testes do Windows compatível. ARM64 e Windows 10 são específicos e não estão confirmados.

## Revisão adicional da cápsula (23/12)

- [ ] Preparar e verificar isolamento e ponto de recuperação, de acordo com [Hyper-V](qa-hyperv-provisionamento.md) ou, em alternativa, [VMware](qa-vmware-provisionamento.md). Não criar a VM nem executar o projeto sem autorizações específicas.
- [ ] Verificar visualmente a [cápsula](interface-ilha-dinamica.md), transparência em fundos claros e escuros, redução de movimento, alto contraste e escalas 100/150/200%. Escuta deve animar só as ondas, e apenas quando microfone está aberto; confirmar em silêncio e voz, local indisponível e entrada por escrito.
- [ ] Testar confirmações com temporizadores em atraso, falha de compositor, perda de monitor e tentativa de aprovação por input injetado. A fonte reportada pelo Windows não é garantia universal de presença humana; teclado físico e Narrador requerem ensaio. **Gate antes de ações reais:** validar o novo contrato do helper C de passagem de input, incluindo recusas, indisponibilidade ou confirmações enfileiradas; não presumir que todos os despachos recusam a passagem enquanto o cartão está activo sem teste.
- [ ] Testar ciclos de fim de sessão, pedido novo durante interrupção antiga, UI/voz simultâneas e paragem durante arrasto. Não confundir recusa ou perda de foco com sucesso; não repetir comando se perdeu âmbito. Só ensaiar sobre contas, janelas e dados fictícios.
- [ ] Confirmar que a árvore e a imagem vêm da mesma janela, com máscaras completas e geração válida antes do envio; simular mudança de foco e reinício. Verificar também o CLI clássico com e sem PID após a correção da etapa seguinte; não usar dados pessoais.
- [ ] Instalar apenas motor de reconhecimento local revisto e aprovado; antes disso testar que modo local fica em escrita, sem abrir microfone. Validar PT-PT real e mensagens de segurança, sem fallback BR ou cloud. Os testes escritos desta revisão não foram executados.


## Etapa adicional de validação (23/12)

- [ ] Verificar CLI clássico com e sem PID e mudança de janela, cobertura incompleta, campos protegidos e rejeição de monitor completo como agente. Ensaiar apenas a captura de diagnóstico explicitamente pedida e local separadamente. Validar também que CLI loopback recusa proxies, redirecionamentos, chaves e mudança de modelo; verificar rede do servidor local à parte.
- [ ] Testar gate nativo: confirmação pendente/enfileirada, timeout, ausência inesperada do host, recusa explícita e encerramento concorrente. Verificar que não há replaneamento nem despacho após recusa; garantir a libertação de rato já premido sem novas ações.
- [ ] Vista nativa de confirmação: Tab/Shift+Tab, leitura por Narrador, teclado real, recusa, Esc e fim de prazo; tentativa de aprovação por UIA/BM_CLICK/SendInput normal; confirmar que a exclusão de captura funciona. Não interpretar origem de hardware como prova universal de consentimento.
- [ ] Com modelo de voz ainda ausente, confirmar modo de texto e nenhuma abertura do microfone; só depois de aprovar/obter/verificar os artefactos, ensaiar Whisper com corpus PT-PT fictício, cancelamento e latência. Não existe modelo Whisper por omissão.
- [ ] Modo treino: confirmar 0 ações reais, sem screen, modelo, voz e rede; ficheiro sintético local opcional com tamanho limitado e rejeição de caminhos proibidos. Resumo contém apenas métricas agregadas; verificar que não apresenta o comando como concluído só por o despacho ter retornado.
- [ ] Verificar duas builds de origem limpa no SHA especificado, dependências oficiais pinadas e manifesto/instalador/stage com hashes independentes. Assinatura Authenticode e identidade do editor só após validação e aprovação. Consultar [proveniência](qa-build-proveniencia.md).

## Treino gráfico, voz instalada e recuperação

- [ ] Abrir demonstração gráfica imediatamente após iniciar sem configuração real; testar que não lê cofre, abre microfone, controla ecrã nem contacta modelo. Durante tarefa real, Esc/Parar e confirmação continuam independentes; treino recusado sem roubar foco. Testar nonce tardio e expiração.
- [ ] Enumerar vozes PT-PT instaladas sem reproduzir áudio. Escolher ID exacto, mudar idioma, guardar/reabrir, simular remoção daquela voz. Verificar seleção explícita local/remota, falha fechada e ausência de fallback PT-BR; a qualidade PT-PT exige amostras e avaliação real. Whisper candidato continua desligado.
- [ ] Confirmar que cada pedido e primitiva usa a janela aprovada; em navegação explícita testar mudança para outra app e resultado desconhecido. Mudar foco durante uma ação, mudar tamanho, esconder/fechar janela e confirmar recusa segura sem replaneamento inesperado.
- [ ] Revogar visão e trocar fornecedor/idioma durante observação ou resposta, descartar cache, chaves e resultados antigos; testar concorrência e modelo só de texto. Simular teste de fornecedor pausado na consulta de chave, guardar modo local e confirmar ausência de novo envio/resposta antiga. Observar o tráfego e não presumir capacidade de recuperar dados já enviados.
- [ ] Instalar somente no destino QA próprio vazio, recusar reparse/destino existente, simular desinstalação e testar limpeza sem tocar entradas de arranque ou dados alheios. Não usar em dados reais. [Recuperação](qa-recuperacao-atualizacao.md).

## Personalização, treino e preparação G1

- [ ] Alternar os três níveis de vidro e reiniciar; confirmar preservação de preferências, alto contraste e redução de movimento, confirmação opaca e estrela imóvel durante escuta.
- [ ] Abrir os três cenários fictícios de treino; confirmar 0 ações reais em GUI e CLI. Um pedido novo invalida a pré-visualização antiga; a seleção não pode aceitar comandos ou caminhos arbitrários.
- [ ] Confirmar que Whisper permanece indisponível sem manifesto/pesos/SDK aprovados. Só provisionar após revisão de licenças, hashes e artefacto exato; testar falhas de manifesto e cancelamento, sem abrir microfone se não estiver preparado.
- [ ] Revogar fornecedor remoto durante preparação ou execução de subprocesso e confirmar ausência de pré-aquecimento e lançamentos tardios. Não supor garantia sobre descendentes e bytes já aceites; observar rede em VM isolada.
- [ ] Testar recusa de reversão não verificada por comandos, atalhos e controlos UIA. Não prometer inversão de efeitos já aplicados; revisão de um futuro adaptador inverso exige identidade, geração e estado pós-ação verificáveis.
- [ ] Completar a pinagem independente e executar somente o preflight G1 autorizado, sem descarregar nem compilar; obter aprovação separada para a primeira compilação e resolver compatibilidade Python. [G1](qa-g1-primeira-compilacao.md).


### Regressão da primeira VM (4974633)

- Compilação do alvo Windows: concluída na VM, 376 s; o primeiro empacotamento recusou a versão dupla de MSVCP140.dll. Verificar a instalação de ensaio corrigida e hashes do payload. O CRT escolhido deve ser Microsoft x64 v14, consistente e não inferior ao Swift; DLL desconhecida ou divergência não CRT continua a falhar.
- Abertura da caixa de escrita com Ctrl+Alt+Espaço: confirmada pelo Rui. Testar clique no campo, teclado, Enter, Escape, volta ao foco da aplicação anterior e confirmação de que não escreve noutra janela. Testar vidro original/denso/opaco, alto contraste e DPI.
- Nenhuma tarefa real/modelo ou teste de segurança em execução está validado nesta data.

## Ronda C/D/E — validação posterior (suspensa por Rui)

- [ ] Compilar a revisão integrada com o SDK incluindo C++/WinRT e obter resultados reais da suite; confirmar que a QA3 prévia apenas demonstrou texto com Go, sem regressão automatizada executada.
- [ ] Verificar voz moderna e SAPI PT-PT, ausência/remoção da voz escolhida, dispositivo virtual, cancelamento e ausência de fallback, erros sem perda do texto; Whisper só após aprovar e incluir artefactos, corpus PT-PT, condições de silêncio/ruído/eco e interrupções. Nenhuma prova de AEC.
- [ ] Confirmar caixa, vidro real, IME, teclado, atalhos, animações e listas de modelos com o aspecto aprovado, incluindo invalidação de respostas tardias, indicador de chave, uso sem nova configuração repetida.
- [ ] Validar Go com chave de teste autorizada, sem uso do saldo; ausência de modelo/configuração, erros úteis, sem fallback; Ollama/LM Studio com modelos reais em loopback, e bloqueio de proxies/redirecionamentos. Opt-in separado de visão e revogação em trânsito; não confundir bloqueio de imagens com bloqueio total de contexto de acessibilidade.
- [ ] Testar menus/separadores reais com recusa, ambiguidade, foco perdido e selecção incerta; completar os adaptadores Mac ainda em falta apenas com âmbito provado. Validar todas as funções de controlo nativo restantes, acessibilidade e segurança.
- [ ] Produzir pacote com parser PE, dependências, manifestos/hash e atalhos, validar instalação/desinstalação/recuperação em Windows limpo; assinatura antes de distribuição. A presente revisão não é candidata validada.

**Não iniciar esta lista até indicação expressa do Rui.** A VM tem rede completa por escolha anterior; os ensaios de privacidade requerem isolamento adequado e não devem usar chaves ou dados pessoais existentes.