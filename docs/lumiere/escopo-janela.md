# Âmbito de ações em janelas no Windows

## Contrato de segurança

O coordenador Windows exige identificação nativa de uma janela para ações visuais. Uma observação nova pode atualizar a posição e dimensões da mesma janela, mas não permite adotar outra janela ou aplicação por ela ter ganho o foco. A autorização de uma ação deriva da observação avaliada pelo gate, e não de uma leitura posterior de uma aplicação diferente.

- Antes de cada ação visual, valida-se o contexto da janela observada. Uma sondagem rápida de disponibilidade, que não contém identidade nativa, não substitui a leitura real.
- Uma mudança de aplicação exige uma navegação pedida pelo utilizador, reconhecida pela gramática local, explicitamente mencionada no pedido, ou uma confirmação do passo. Abrir/ativar uma aplicação permite vincular a primeira janela verificada dessa aplicação; abrir um URL num navegador predefinido cujo destino não ficou identificado não autoriza atuar numa janela diferente.
- Na execução Windows, a identidade nativa da janela e da raiz de acessibilidade acompanha a ação apenas em memória. A posição e dimensões, PID e HWND são novamente verificados imediatamente antes da entrada de teclado/rato e das mutações UIA. Os pontos de rato também têm de atingir a mesma janela de nível superior; um identificador de acessibilidade de outra janela não é aceite.
- Os controlos multimédia/volume globais, quando pedidos através da gramática local, não requerem uma janela de uma aplicação. Os passos de deslocação contínua no Windows voltam a passar pelo gate completo.
- A perda comprovada do âmbito termina o pedido. Não é tratada como erro ordinário que permita tentar noutra aplicação.

## Limites e validação pendente

Estas são salvaguardas ao nível da aplicação, não uma sandbox ou um controlo de acesso do sistema operativo. O Windows pode alterar o foco, o conteúdo ou reutilizar identificadores entre a última observação e a entrega de um comando. Um efeito já entregue pode ser irreversível. A abertura de uma nova janela dentro da mesma aplicação, um diálogo, o movimento de uma janela durante um arrasto ou um navegador predefinido não identificado podem exigir um novo pedido explícito.

O Mac mantém o contrato anterior. O CLI clássico conserva os seus próprios limites de janela e de entrada.

Foram escritos testes sintéticos da política de âmbito e da propagação local de identidade; não foram executados. Antes de aprovar utilização, validar num Windows isolado troca entre duas janelas da mesma aplicação, troca entre aplicações, passagem de um monitor para outro, abertura explícita de destino, abertura automática de diálogos e interrupção durante escrita/arrasto. Confirmar também que nenhum identificador nativo aparece nos pedidos externos ou nos registos persistentes.
