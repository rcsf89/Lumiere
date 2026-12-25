# Plano de construção — Lumière

**Objetivo:** construir um assistente pessoal nativo para Windows que supere a base original, com português europeu de raiz, suporte local e controlo explícito de acesso ao ecrã, microfone e ações.

## Origem e âmbito

- Repositório privado: https://github.com/rcsf89/Lumiere.
- Base Windows: `8bd9566f19f9fcd37a89172a530d1c38cf81b608`, do ramo `danjour/Versailles:feat/windows-port` (PR #406).
- Referência Mac: `b5c519000b333ba0259d691f64eaaf6d7ba2d00f`, de `graseeel/Versailles:main`, no ramo `upstream-mac`.
- Preservar histórico, LICENSE e NOTICE (Apache-2.0). A aplicação chama-se Lumière; os nomes técnicos herdados podem permanecer enquanto forem necessários para a compatibilidade.
- **Proibição nesta fase:** não compilar, executar testes que corram código da aplicação, instalar, criar instaladores, correr scripts do projeto ou ativar GitHub Actions até revisão de segurança e autorização específica de Rui. Nada será publicado como aplicação pronta.

## Fase A — segurança e base estática (alterações integradas; sem execução)

1. Desativar histórico por defeito, permitir opt-in explícito, limpar índice ao revogar, separar credenciais e configurações do projeto de origem.
2. Reforçar confirmação de instalações/eliminação de ficheiros e proteção contra instruções contidas em páginas ou notas; incorporar correções do Mac seletivamente.
3. Recusar âmbito de captura inválido/ambíguo em vez de trocar de monitor/janela; proteger credenciais e metadados; delimitar claramente o que ainda não é uma sandbox de ações.
4. Empacotamento sem eliminação recursiva de pasta indicada, sem downloads automáticos, com inventário e hashes de artefactos; não executar o instalador nesta fase.
5. PT-PT: interface, idioma selecionável, pedidos escritos, comandos de voz, seleção de voz local sem fallback brasileiro; criar testes sem executar.
6. Modelos locais: avaliar Ollama e LM Studio em loopback, texto/visão, sem chaves cloud ou fallback remoto neste modo; não prometer funcionamento offline de voz antes de implementar e validar STT local. A escolha de fornecedor remoto deve ser explícita.
7. Integração e revisão estática dos commits. Guardar as alterações e listar testes ainda por fazer; nada de alegar segurança certificada por mera leitura.

## Fase B — validação controlada da base (aguarda aprovação)

Windows 11 x64 isolado, utilizador normal, dados fictícios, sem contas pessoais. Validar build reproduzível, teste de comandos locais, janela restrita, ações perigosas recusadas, paragem e ausência de tráfego inesperado. Só usar rede de teste/local, fornecedor simulado e credenciais fictícias; qualquer acesso real deve ser autorizado. Testar dois monitores, escalas diferentes, janelas do mesmo browser, mudança de foco e perda de monitor. Não testar no PC pessoal antes do ensaio isolado ser aprovado.

## Fase C — português europeu e modo local

Concluir léxico PT-PT, interface, STT offline opcional e TTS PT-PT escolhido por nome/pré-escuta. Validar reconhecimento de voz, resposta, interrupção, latência e ambiente com ruído. Testar Ollama/LM Studio com um modelo de visão e fornecedores locais ou simulados; modo local sem deslocação de dados à cloud, sem fallback; indicar claramente quando só texto está disponível. O apoio a modelo local não garante que o software externo do modelo seja offline; testar a rede.

## Fase D — superar o Mac

Acrescentar menus/separadores por UI Automation e alternativas semânticas, melhor recuperação de sessão, seleção da janela e monitor nativas, atalhos configuráveis, pausa/paragem de emergência, confirmação acessível (Narrador e teclado), modo de treino inofensivo, escolha explícita de leitor multimédia, métricas de latência e resumo de ações local sem segredos. Acrescentar voz com palavra de ativação opcional, filtro de eco e música e interrupção durante fala. Atualizar o motor comum com testes a cada mudança, sem merge cego de upstream.

## Fase E — distribuição e QA

Após aprovação e testes, inventariar dependências e hashes, garantir origem e assinatura Authenticode antes de distribuição, validar instalação/atualização/desinstalação em Windows limpo sem toolchain, estabilidade, privacidade e PT-PT. Não forçar arranque automático, privilégios elevados ou rede externa. ARM64, Windows anteriores e acessibilidade têm matriz própria.

## Critérios de conclusão

- Fase A: revisão estática integrada, diferenças identificadas, nenhuma compilação nem execução.
- Fase B: testes de build e QA isolados demonstrados com resultados conservados; falta de prova nunca deve ser indicada como sucesso.
- Fases C/D: escolhas de idioma/fornecedor preservadas, confidencialidade verificada e tarefas reais controladas com cancelamento fiável.
- Fase E: pacote validado e assinado, sem permissões inesperadas nem segredos no repositório, e aprovação de Rui antes de instalar/distribuir.

Consultar também [relatório inicial](relatorio-comparacao.md) e [documento de distribuição](../lumiere-distribuicao-windows.md).

## Estado de execução — 23/12/2026, 21h45 UTC

A autorização inicial permitiu compilar e ensaiar na VM dedicada. QA3 compilou e Rui confirmou uma resposta escrita pelo OpenCode Go. Os testes automáticos não chegaram a executar; a voz audível, o controlo nativo real, a privacidade do modo local e o instalador continuam sem validação. A autorização mais recente suspende os ensaios: completar primeiro o código nas fases C, D e E, sem compilar, testar, instalar ou activar CI. A rede completa da VM não é prova de isolamento. Aplicar esta instrução mais recente às referências históricas às etapas de autorização acima.