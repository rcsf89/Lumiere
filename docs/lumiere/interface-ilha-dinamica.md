# Lumière para Windows: cápsula e definições

A decisão do Rui é manter o vidro e os reflexos da interface original do Versailles para Mac. A identidade nova é a **estrela 07**: quatro pontas cruzadas sobre quatro elementos em degraus, em dourado. Não aplicar dourado à moldura, às ondas nem aos controlos. A cor que se vê através do vidro depende do que está atrás da janela, não de uma tonalidade azul imposta.

## Estados e movimento

| Estado | A quem utiliza a aplicação é mostrado… | Regra |
| --- | --- | --- |
| A ouvir | Estrela fixa, sete barras claras de áudio, texto e botão de paragem. | **Só as barras variam**, a partir do nível do microfone; silêncio dá a linha de base. Não animar o contorno, a estrela ou o vidro. |
| A pensar | Dois arcos finos, com diferentes intensidades e aberturas, junto da estrela. | O movimento não indica percentagem de progresso. |
| A trabalhar | Uma banda de luz breve e suave na base da cápsula. | Mantém o texto visível sem alterar a opacidade da janela. |
| Concluído | Um visto, texto e um único pulso discreto no contorno interior, durante cerca de 1,25 s. | Só após indicação explícita do motor. Repouso, expiração, recusa e interrupção **não** são êxito. Não ocultar uma resposta completa nem uma decisão pendente. |
| Confirmação, interrupção ou erro | O cartão mantém o pedido e os controlos de segurança; os símbolos não substituem texto. | Fechar pelo identificador do pedido; um temporizador atrasado não dispensa o cartão seguinte. |

O conceito compacto ocupa cerca de **230–302 × 56 píxeis lógicos** e fica centrado no topo da área útil do monitor da aplicação. O texto secundário e uma decisão detalhada podem precisar de mais espaço. O posicionamento tem em conta a escala DPI; o botão de paragem mantém uma área clicável maior que o símbolo visível. O menu nativo continua a oferecer «Parar o assistente» e a recusa da decisão pendente.

## Vidro, definições e acessibilidade

- A cápsula usa composição alfa **por píxel**, uma base fumada neutra e um reflexo discreto. É transparência, não uma captura do ambiente de trabalho, um fundo falso ou uma promessa de desfoque acrílico.
- As definições mantêm controlos legíveis e uma translucidez mais discreta aplicada à janela (alfa 222/255). O cabeçalho repete o símbolo 07. Os campos não capturam o ecrã nem iniciam o microfone.
- Sem compositor compatível, com transparência desativada ou alto contraste, o fundo é opaco. Em alto contraste, o conteúdo normal da cápsula usa as cores do sistema (incluindo a estrela por razões de legibilidade); não se garante ainda cobertura do Narrador em todos os controlos personalizados das definições.
- Com animações desativadas, cada estado mantém nome e forma estáticos; o prazo das confirmações continua ativo. As mudanças de estado atualizam o nome acessível da janela sem lhe juntar o texto privado do pedido.

## Estado de validação

Implementação revista apenas no código. Numa sessão Windows que o Rui autorize mais tarde: verificar transparência perante fundos claros, escuros e com texto; deslocação entre dois monitores a 100/150/200%; preferências de alto contraste/redução de movimento; leitura do estado com o Narrador; permuta entre conclusão, erro e confirmação; inexistência de animação da estrela ou do contorno enquanto o microfone está ativo.

## Aprovação pelo cartão (defesa em profundidade)

O botão «Aprovar» só aceita uma mensagem de ponteiro que o Windows classifique como `IMO_HARDWARE`, com um dispositivo de apontar identificado e sem a marca de entrada do próprio Lumière. Se a origem não for identificável, a aprovação não ocorre e o cartão permanece disponível até ao prazo. «Recusar», «Parar» e a opção de recusa do menu nativo continuam disponíveis; a navegação por teclado físico nesse menu deve ser verificada. Não existe ainda um percurso independente de aprovação pelo teclado no cartão.

Esta verificação é deliberadamente limitada: aplicações autorizadas com UIAccess podem também ser classificadas como `IMO_HARDWARE`; não constitui uma garantia universal de origem humana. Mantém-se a validação do identificador e do prazo no motor. O suporte de dispositivos assistivos, toque, caneta, touchpad e acesso remoto deve ser verificado num Windows isolado autorizado; quando a origem for ambígua, é preferível recusar a decisão ou deixar o prazo expirar a contornar a verificação. Não se anuncia compatibilidade integral com o Narrador.

Referência oficial: [GetCurrentInputMessageSource](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getcurrentinputmessagesource) e [INPUT_MESSAGE_ORIGIN_ID](https://learn.microsoft.com/en-us/windows/win32/api/winuser/ne-winuser-input_message_origin_id). Validação exclusivamente estática até autorização para executar a aplicação em ambiente de teste: clique real, clique via SendInput com e sem marca, mensagem direta sem origem de dispositivo, expiração e recusa após tentativa injetada. Nenhum destes ensaios foi executado.
