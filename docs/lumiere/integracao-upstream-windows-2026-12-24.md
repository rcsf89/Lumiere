# Integração seletiva Versailles Windows — 24/12/2026

Base privada 270cce3ca69016631f4a1c271176bb0248a8f907, revisão intermédia 0927871f97cf3f548d7b6a5cb479014d14315c45 preserva os sete patches anteriores. Origem pública 64dc63b5eef184e50a65d16b1de0d8952bc06d5c, PR #406. Quatro agentes Astra 6.2 Ultra; não houve compilação, execução, ensaios, downloads de modelos nem publicação.

## Integrado em código
- WASAPI: conversão PCM contínua, drenagem cancelável, consulta de microfone em STA/MTA e proteção de callbacks ao desligar dispositivo. Cancelamento de eco, SAPI e PT-PT preservados.
- UIA: serialização de percursos/listas, inicialização protegida e falha segura; nomes Office e aliases PT-PT com distinção entre abrir aplicação e documento. Proteções de captura da janela não foram relaxadas.
- Reconhecimento local: catálogo Parakeet/Fluid Speech Pro, tamanho e SHA dos grafos/tokens/sidecars, paths locais fixos, seleção explícita e adaptador para Sherpa-ONNX estático aprovado. Não contém o motor nem os modelos, não usa DLL dinâmica nem recorre à nuvem. Whisper e Azure permanecem no código. O reconhecimento ainda não está disponível sem build estático aprovado, metadado SHA completo, modelos verificados e teste PT-PT.
- Interface: colagem integral multilinha, cápsula expansível até três linhas e ocultação antes do envio; reabrir Definições minimizadas/ocultas; seletor explícito do motor de ditado; guardar preferências apenas após configuração aceite, revogações imediatas. Mantém estrela dourada, estilo de vidro e animações existentes.
- Tema das barras: vidro escuro predefinido, vidro claro ou acompanhar o tema do Windows por opção. Densidade de vidro independente, prioridade às opções de contraste do Windows; confirmações e privacidade mantidas.

## Validação pendente
As correções passaram a verificação de aplicabilidade e de formatação Git. Testes de regressão escritos e não executados. Falta compilar e validar em Windows: áudio/hardware e perda de microfone, concorrência UIA, alias de aplicações vs documentos, acessibilidade e DPI, colagem e foco, transparência/contraste em todos os temas, armazenamento das preferências, dependências estáticas/modelos e ditado PT-PT. Não é uma versão pronta para distribuir. O checkout original e o repositório remoto permanecem intactos.