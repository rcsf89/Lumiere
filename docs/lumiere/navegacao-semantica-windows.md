# Navegação semântica: paridade Mac / Windows

Revisão estática do motor e dos adaptadores (sem compilar nem executar).

## O que já existe no Windows

- A bridge UI Automation expõe Tab, TabItem, MenuBar, Menu e MenuItem nas funções comuns. A leitura de TabStrip usa os separadores visíveis e os estados de selecção; reconhece grupos nas páginas web, distintos dos separadores do navegador.
- TabCommands reconhece «separador» e «separadores», bem como os atalhos de navegação por posição. KnownApplications contém os executáveis dos navegadores Windows. WindowsInputDriver.windowsChord já traduz ctrl+cmd+f em F11 e os atalhos de navegação e encerramento conhecidos.
- A autorização de acções da sessão gráfica continua vinculada à janela observada (PID, identificador e geometria), ao elemento e ao mecanismo de confirmação.

## Melhoria desta ronda

- ScreenIntentResolver reconhece os nomes PT-PT de ecrã inteiro e ecrã completo. No Windows, uma entrada correspondente, visível na árvore da própria janela, sob um menu de primeiro nível, pode ser convertida num passo de acção normal. Não é uma chamada directa de mutação pelo encaminhador. Exige árvore não truncada, PID concordante, título exacto normalizado, geometria e AXPress; uma correspondência ambígua não é executada por esse atalho. Não abre menus ocultos, não visita submenus nem usa a árvore de outra aplicação.
- O adaptador nativo trata AXPress sobre um TabItem como uma selecção UIA real. Um elemento desactivado, fora do ecrã ou sem padrão SelectionItem é recusado; nunca passa para Invoke/Toggle como alternativa. Após Select, confirma o estado se possível; uma falha depois do envio é devolvida como resultado incerto, não como ausência de tentativa.
- Mantém-se o percurso de segurança comum, incluindo a exigência de confirmação da selecção antes de uma acção de fechar subsequente. Não se alterou a política de consentimento, nem a interface de credenciais.

## O que ainda não deve ser anunciado como portado

1. **AXMenuCommand**: no Mac, procura os itens directos de menus que ainda não foram abertos e envia AXPress com uma janela temporal limitada. O router comum chama o adaptador directamente. Não basta injectá-lo no Windows: abrir menus UIA ou invocar um item em pesquisa necessita de passos com identidade, cancelamento e autorização comprovados. A melhoria actual só usa itens já visíveis.
2. **AXTabSearchSurface / TabSearch**: no Mac, usa a pesquisa nativa de separadores Chromium, o foco do campo e as linhas vizinhas; envia teclas de pesquisa e depois confirma o destino. A sessão Windows não fornece esse adaptador. Falta distinguir páginas web normais de superfícies internas (incluindo os processos/elementos UIA diferentes), ancorar foco e janela durante a operação e comprovar a selecção antes de fechar. Não simular Ctrl+Shift+A ou enviar texto até ter essa prova.
3. **AXNewItemMenuProbe**: o Mac verifica comandos de criação nos menus, incluindo a alternativa de menus quando atalhos não são adequados. A sessão Windows não lhe fornece equivalente. Falta uma pesquisa limitada, sem efeitos de navegação e com associação inequívoca à janela antes de sugerir criação.

Estes percursos precisam de validação posterior com aplicações Windows reais: Edge, Chrome, Firefox, Explorador e aplicações com menus nativos e WinUI; menus fechados, árvore incompleta, nomes repetidos, mudanças de foco, recusa/Stop e selecção incerta são casos essenciais. Esta ronda não corre nenhum deles.
