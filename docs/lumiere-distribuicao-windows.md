# Lumière para Windows: distribuição e critérios de aceitação

**Estado:** proposta de empacotamento; validação por leitura do código. Não foi compilado, instalado, executado, assinado nem publicado. O pacote que este script pretende produzir é **só para validação local**. Não é uma versão de lançamento.

## O que muda

- A versão e o commit completo aprovado são explícitos (`-Version`, `-ExpectedCommit`); o script não herda a versão de uma etiqueta do projeto original. O nome visível passa a Lumière. O executável entregue usa o nome ASCII `Lumiere.exe`, mas o alvo Swift continua a ser `VersaillesWinApp`.
- Não há parâmetros para escolher as pastas de preparação/saída, nem opção de saltar a compilação. O empacotador não apaga nenhuma pasta. Em cada tentativa cria `.build/lumiere-dist/run-<identificador>/stage`, `out` e uma área nova para o SwiftPM de raiz no repositório, verifica componentes do caminho e recusa pontos de reanálise (incluindo junções) nas pastas verificadas. O SwiftPM recebe explicitamente essa área nova; não reutiliza resultados de compilação anteriores. Uma tentativa falhada pode deixar ficheiros de diagnóstico. A limpeza fica a cargo do operador; **nunca apontar para dados pessoais**.
- A preparação pressupõe uma cópia local de origem e uma imagem de compilação limpa, de confiança, x64, com uma só versão relevante dos componentes Swift e MSVC. Não instalar ferramentas no computador pessoal para verificar este documento. A inexistência de uma dependência deve interromper o processo, não lançar um instalador que a vá procurar na Internet.
- A lista de importações PE é lida diretamente pelo utilitário oficial do MSVC. Os contratos API do Windows não são ficheiros distribuíveis. Para DLL do sistema conhecidas, verifica-se a sua presença no Windows de compilação; as restantes importações diretas e transitivas declaradas têm de ser encontradas nas pastas dos runtimes selecionados. Cópias do mesmo nome com conteúdo diferente provocam erro. Esta análise **não cobre bibliotecas carregadas dinamicamente nem prova compatibilidade com outras versões do Windows**.
- O cabeçalho do executável tem de indicar x64, PE32+ e aplicação gráfica. Só entram no instalador nomes enumerados explicitamente: executável, bibliotecas resolvidas, ícone, licença, aviso de autoria e manifesto. A distribuição contém `payload-manifest.json` com tamanhos e SHA-256, versão e revisão de origem. O manifesto não inclui o seu próprio hash. A soma de verificação do instalador é escrita à parte. A revisão não prova, por si só, que a árvore estava limpa; o script verifica o SHA aprovado e rejeita alterações, ficheiros não rastreados e ignorados fora de .build nos limites de compilação/empacotamento. O [roteiro de proveniência](lumiere/qa-build-proveniencia.md) documenta as limitações e a comparação independente.
- O instalador é por utilizador, não pede elevação, oferece português de Portugal e inglês e não abre a aplicação nem ativa o arranque automático por predefinição. Tem identidade própria; o nome do mutex acompanha o do executável. Isto **não garante permissões restritas da aplicação** nem isolamento de definições do projeto original em tempo de execução.
- Um hash entregue pelo mesmo canal que o executável apenas deteta alterações acidentais; **não autentica o editor**. Não há assinatura, atualizador, URL de lançamento ou canal público. O nome do artefacto inclui `unsigned-dev`.
- Os caminhos validados são uma defesa contra erros e ligações pré-existentes, não uma fronteira entre utilizadores maliciosos que escrevam ao mesmo tempo na mesma pasta. Usar um workspace privado e local por execução. Não criar candidatos dentro de pastas sincronizadas ou partilhadas.

## Plano de validação futuro (não executado)

Depois de Rui autorizar expressamente a compilação, usar um Windows 11 x64 descartável, sem contas pessoais, com cópia da revisão aprovada e ferramentas obtidas de fontes oficiais com versões fixas. Não usar certificados, credenciais, áudio ou capturas reais nestes ensaios.

| Cenário | Critério de aprovação |
|---|---|
| Argumentos livres de destino ou versão inválida | Rejeição antes da compilação. Nenhum ficheiro externo é criado, alterado ou apagado. |
| Pasta .build usada através de junção, pasta de preparação existente, DLL em falta ou duas DLL diferentes com o mesmo nome | O empacotamento pára; não reaproveita o destino nem assume que uma DLL desconhecida existe no sistema. |
| Executável com arquitetura ou subsistema diferente | Não é criado instalador. Guardar o erro para diagnóstico, não contornar o teste. |
| Artefacto válido | Recalcular a soma do instalador e os hashes de cada elemento instalado por uma ferramenta independente, comparando o conteúdo do manifesto. |
| Instalação sem SDK/Swift/MSVC numa segunda VM e conta sem administrador | Não há elevação, transferências, arranque automático, abertura da aplicação ou interferência com o Versailles. Confirmar atalhos, idioma PT-PT e comportamento offline. |
| Atualização e remoção | Não apagar dados do utilizador ou ficheiros do Versailles. Confirmar que desinstalar remove as entradas de arranque registadas por este pacote. A opção de arranque, se ativada num teste prévio, tem de ficar visível para o utilizador. |
| Matriz | Windows 11 x64 com instalação limpa e atualização; configuração PT-PT e EN. Windows em ARM64 sob emulação é uma linha de ensaio independente, não suporte confirmado; não há executável ARM64 nativo. |

Antes de recomendar distribuição: revisão independente, proveniência e inventário de licenças de todas as DLL, imagem de compilação fixada, executável/instalador com assinatura Authenticode e carimbo temporal, verificação do editor no Windows e publicação da soma por um canal de confiança. Não foi ativada nem modificada nenhuma automatização.
