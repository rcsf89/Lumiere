# Desfazer e refazer no Windows: limite atual

Não existe, no código de base, um fornecedor de reversão Windows ligado à execução. O diário genérico tem estratégias para restaurar um valor e emitir um atalho de Desfazer, mas não há chamadores que executem essas estratégias e comprovem o restauro. Um pedido «desfaz» ou «refaz» era interpretado pela gramática como Ctrl+Z/Ctrl+Shift+Z. A pilha de alterações é da aplicação: mesmo HWND, PID e campo não provam que a alteração seguinte a desfazer foi feita pelo Lumière. Uma intervenção da pessoa, a aplicação ou um autosave podem ter alterado essa pilha. Uma confirmação do comando também não constitui essa prova.

## Decisão da fase estática

- Não oferecer reversão automática no Windows. Um pedido inequívoco recebe uma recusa clara em português de Portugal; nenhum comando de histórico é enviado. Não se diz que uma alteração foi revertida.
- Recusar atalhos reconhecidos de Desfazer/Refazer, incluindo Ctrl+Z, Ctrl+Y, Ctrl+Shift+Z e Alt+Backspace, quer sejam pedidos pelo utilizador, resultem de repetição ou sugeridos pelo modelo. Bloquear também os controlos de histórico identificados na árvore de acessibilidade, incluindo um rótulo dentro de um botão, e operações UIA reconhecidas de Desfazer/Refazer.
- O diário Windows conserva registos minimizados dos resultados, mas não cria estratégias de reversão, não guarda valores anteriores como payload de undo e não pode marcar uma entrada como revertida. Mac mantém a política anterior. O modo de treino continua sintético.
- Uma ação irreversível (envio, pagamento, eliminação de dados, por exemplo) não passa a reversível ao aparecer num diário. Não existe retoma automática, abertura de outra aplicação ou tentativa compensatória.

## Para oferecer reversão no futuro

É necessário um adaptador explícito para operações cuja inversa seja conhecida, com evidência em memória da geração original, processo, janela e elemento, estado prévio e estado esperado depois da ação. Um novo pedido inequívoco deve verificar que o estado posterior ainda é exatamente o observado e obter confirmação quando o risco o exigir. Só após aplicar a inversa e validar o estado restaurado pode o diário registar uma reversão. Se a evidência faltar ou o alvo mudar, a reversão é recusada; nunca se assume que Ctrl+Z corresponde à última ação do assistente.

A recusa de atalhos e dos controlos identificados não é uma sandbox do sistema operativo nem uma classificação exaustiva de toda a semântica de cada aplicação. Controlo sem rótulo, atalho específico e alteração indireta podem não ser reconhecidos. As verificações de identidade de janela da fase anterior continuam obrigatórias para ações normais. Foram escritos testes sintéticos da política, do diário sem payload, da recusa antes do despacho e da inexistência de sucesso artificial; não foram executados. O ensaio num Windows isolado permanece pendente.
