# Encerramento do anfitrião Win32

Fechar o anfitrião impede imediatamente a admissão de comandos. Uma chamada nativa já admitida mantém uma referência até regressar, mesmo se o callback pedir para fechar. Não se mantém um lock Swift durante a chamada nem se espera pela própria thread da interface. Um callback que já estava em curso pode terminar; a aplicação não lhe promete revogação retroactiva.

O motor nativo pertence à chamada de criação e à thread da interface separadamente. Ao sair, cada uma liberta a sua referência. As janelas são desmontadas na thread que as criou; só após ambas as libertações se destrói o motor e o contexto de callbacks. Se a inicialização ultrapassar oito segundos, o anfitrião não é entregue ao chamador. Uma thread ainda bloqueada conserva os seus recursos; não há garantia de libertação imediata nesse caso. A via sem handle, usada para consultar controlos sob a cápsula, envia uma mensagem sem ponteiros à janela da instância e não altera uma confirmação visível.

**Verificação pendente numa VM Windows isolada:** alternar o atalho e consultar um ponto durante o encerramento; pedir a saída a partir de um callback; simular arranque lento e falha de criação de janela; verificar que não há callback tardio com contexto libertado, bloqueio no fim da sessão ou transparência aos cliques num pedido de confirmação. Os testes Swift da posse podem ser corridos sem abrir janelas; não substituem esta validação Win32.

## Perda de foco durante uma ação

A aplicação distingue uma árvore de acessibilidade desatualizada da perda do campo ou da aplicação aprovada. Os erros tipados do executor `focusMoved` e `appLeftFront` interrompem a tarefa por segurança: não há replaneamento automático nem nova tentativa com outro destino. A causa pode ser uma pessoa, a aplicação ou o sistema; o sinal não identifica quem mudou o foco. Os efeitos parciais continuam registados, sem declarar conclusão. Um controlo simplesmente oculto, relido ou desaparecido continua sob a política de nova observação existente. Esta distinção não garante que o foco não possa mudar entre a última observação e uma chamada ao Windows.
