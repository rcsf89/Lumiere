# Respostas faladas em português de Portugal no Windows

O reconhecimento pelo microfone e a leitura das respostas são funções diferentes. A leitura local não requer microfone, chave de API nem um modelo de IA instalado na máquina. O modelo produz o texto; o Windows sintetiza o som. A falta de uma voz não invalida a resposta escrita.

## De onde vem a voz

- **Catálogo moderno do Windows:** o Lumière consulta `Windows.Media.SpeechSynthesis.SpeechSynthesizer.AllVoices` e aceita exclusivamente o idioma `pt-PT`. A Microsoft documenta que este sintetizador usa vozes instaladas no sistema e assinadas pela Microsoft. A seleção usa um identificador exato, com prefixo interno `winrt:`, e confirma o identificador e o idioma depois de selecionar a voz. A síntese recebe texto simples, não SSML.
- **SAPI clássico:** continuam válidas as escolhas já guardadas. O Lumière exige um token de voz de sistema Microsoft instalado na máquina, cujo único idioma seja `0816` (Portugal). Volta a verificar a identidade depois de selecionar o token. Estes atributos de registo não constituem, por si sós, prova da assinatura do motor. Não se copiam nem alteram chaves de registo do OneCore.
- **Automática (Portugal):** só considera vozes locais pt-PT. Entre as vozes modernas elegíveis, usa uma ordem estável por identificador. Se o motor moderno não conseguir sintetizar, o SAPI clássico pode ser usado, mas continua limitado a pt-PT. Nunca usa a voz predefinida do Windows, português do Brasil, inglês ou um serviço remoto como alternativa.
- **Voz escolhida pela pessoa:** se a voz desaparecer ou falhar, não é substituída. O valor `Lumiere.sapiPortugalVoiceID` é conservado. A pessoa pode escolher outra voz ou continuar a ler. Uma configuração de voz remota previamente escolhida é independente; o modo exclusivamente local nunca a usa.

A enumeração não reproduz áudio nem lê dados do utilizador. Os dois catálogos são independentes: um erro de leitura não apaga as vozes confirmadas no outro. No código, `WindowsSapiPortugalVoices.inventory()` devolve a lista e indica se a pesquisa ficou completa. Uma lista incompleta e vazia **não** prova que não existem vozes instaladas. Metadados válidos também não provam que a síntese e a coluna de som funcionam.

## Se a voz não aparecer

O Windows pode ter apenas vozes em inglês. Nas definições de **Voz** do próprio Windows, em **Gerir vozes → Adicionar vozes**, pode instalar-se **Português (Portugal)**. A Microsoft lista **Helia** para Portugal; o Lumière identifica o idioma e o identificador, não exige esse nome. A instalação é uma decisão da pessoa e pode exigir Internet. O Lumière não instala nem descarrega pacotes automaticamente. Depois da instalação, voltar a abrir as definições do Lumière atualiza a lista.

Num Windows virtual, é preciso ainda que o áudio da sessão esteja disponível para se ouvir a resposta. Isto não exige partilhar discos ou o microfone.

## Interromper uma resposta

Parar, silenciar ou iniciar outra resposta invalida a reprodução anterior. O dispositivo de saída pertence a uma única thread: só essa thread abre, escreve, esvazia e fecha o dispositivo. Ao interromper, descarta-se o som ainda em fila, em vez de aguardar que toque. Tanto a produção SAPI como a produção WinRT observam o cancelamento; cancelar uma frase não tenta outra voz. Um controlador que não aceite mais amostras não mantém uma escrita à espera indefinidamente enquanto continua a devolver o estado do buffer.

Nada disto abre o microfone. A decisão de reconhecer uma interrupção pela voz, quando há captação expressamente ativa, pertence ao percurso de entrada. O detetor de nível do motor dispõe de limiares temporais para reduzir ruído e falsos disparos por eco; não equivale a cancelamento acústico de eco. A eficácia com altifalantes, auscultadores ou áudio redirecionado exige medição num Windows real. Não foi acrescentado um modo de escuta permanente, nem uma promessa de supressão de som ambiente.

## Estado desta alteração

Implementação revista no código-fonte, sem compilação, síntese, instalação, ensaio de áudio ou acesso às credenciais da máquina virtual nesta ronda. O fluxo PT-PT audível e o comportamento numa máquina sem voz portuguesa não foram validados em execução.

Referências: [SpeechSynthesizer e vozes do sistema](https://learn.microsoft.com/en-us/uwp/api/windows.media.speechsynthesis.speechsynthesizer), [vozes suportadas e instruções para adicionar uma voz](https://support.microsoft.com/pt-pt/accessibility/windows/narrator/appendix-a-supported-languages-and-voices), [atributos dos tokens SAPI](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/ee450856(v=vs.85)).
