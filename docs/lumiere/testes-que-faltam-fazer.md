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
- [ ] Instalar/desinstalar num Windows 11 x64 limpo sem toolchain e sem administrador; arranque automático desligado; testar atualização e manter credenciais isoladas. Confirmar assinatura Authenticode antes de qualquer distribuição.
- [ ] Sessão de QA prolongada, falhas de rede e de dispositivos, recuperação, uso de CPU/memória, estabilidade e testes do Windows compatível. ARM64 e Windows 10 são específicos e não estão confirmados.

## Revisão adicional da cápsula (23/12)

- [ ] Preparar e verificar isolamento e ponto de recuperação, de acordo com [Hyper-V](qa-hyperv-provisionamento.md) ou, em alternativa, [VMware](qa-vmware-provisionamento.md). Não criar a VM nem executar o projeto sem autorizações específicas.
- [ ] Verificar visualmente a [cápsula](interface-ilha-dinamica.md), transparência em fundos claros e escuros, redução de movimento, alto contraste e escalas 100/150/200%. Escuta deve animar só as ondas, e apenas quando microfone está aberto; confirmar em silêncio e voz, local indisponível e entrada por escrito.
- [ ] Testar confirmações com temporizadores em atraso, falha de compositor, perda de monitor e tentativa de aprovação por input injetado. A fonte reportada pelo Windows não é garantia universal de presença humana; teclado físico e Narrador requerem ensaio. **Gate antes de ações reais:** o helper C de passagem de input ainda devolve void; não presumir que todos os despachos recusam a passagem enquanto o cartão está activo.
- [ ] Testar ciclos de fim de sessão, pedido novo durante interrupção antiga, UI/voz simultâneas e paragem durante arrasto. Não confundir recusa ou perda de foco com sucesso; não repetir comando se perdeu âmbito. Só ensaiar sobre contas, janelas e dados fictícios.
- [ ] Confirmar que a árvore e a imagem vêm da mesma janela, com máscaras completas e geração válida antes do envio; simular mudança de foco e reinício. CLI clássico sem janela explícita não oferece a mesma garantia de âmbito; não usar com dados pessoais.
- [ ] Instalar apenas motor de reconhecimento local revisto e aprovado; antes disso testar que modo local fica em escrita, sem abrir microfone. Validar PT-PT real e mensagens de segurança, sem fallback BR ou cloud. Os testes escritos desta revisão não foram executados.
