# Voz local em português de Portugal no Windows

**Estado: arquitetura e adaptador implementados e revistos por leitura. Não há reconhecedor de produção incluído, modelos instalados, avaliação de sotaque nem ensaios de execução.** Com esta cópia tal como é entregue, o modo local deixa usar o teclado; não transcreve o microfone. A possibilidade de reproduzir uma resposta com uma voz de Portugal é distinta da possibilidade de reconhecer a fala.

## O que já está ligado

- O arranque do Windows usa a mesma leitura de configuração para escolher modelos e voz. No modo local seleciona **apenas** o adaptador PT-PT para reconhecimento e SAPI para síntese. Não tenta um fornecedor remoto quando falta uma voz ou um reconhecedor. No modo de fornecedores configurados explicitamente mantém-se a escolha anterior; não é uma promessa de funcionamento offline.
- Somente código de arranque de confiança pode fornecer um objeto `OfflinePortugalDecoder`; o ficheiro de configurações não aceita DLL, comando, caminho para executável, serviço HTTP ou identificador que descarregue um modelo. Por defeito não é fornecido objeto algum. A API não tem instalação automática nem pedidos de rede.
- `VoicePipeline.start` prepara primeiro a sessão de reconhecimento e só depois pede ao dispositivo para captar áudio. Sem motor injetado, preparação bem-sucedida e formato exato, falha antes de abrir o microfone. Não é uma palavra de ativação nem escuta contínua.
- O adaptador aceita apenas PT-PT, PCM16 mono a 16 kHz, até 30 segundos por frase (960 000 bytes). Mantém os dados em memória e rejeita toda a frase se o limite ou o formato falhar. Produz uma transcrição final, não parciais. O cancelamento descarta resultados tardios; não há garantia de apagamento físico de RAM. O motor futuro terá de cooperar para também interromper o cálculo.
- A síntese SAPI usa os atributos de idioma das vozes já instaladas. Para `pt-PT` exige o identificador 0816 e não aceita 0416 (Brasil). Se a voz portuguesa não estiver disponível o fornecedor devolve erro; os caminhos que ainda descartam erros de síntese podem ficar silenciosos. Escolha por nome e pré-escuta ainda não estão validadas.

## Escolha de implementação

O caminho de transcrição compatível com OpenAI já existente envia o WAV a um servidor e não é utilizado para a garantia local. O Parakeet da versão Mac usa Core ML; a presença desse código não instala nem valida um motor para Windows. A existência de síntese SAPI também não prova que exista ditado offline de Portugal.

Para a fase seguinte, o candidato preferido é um motor multilingue **incorporado no processo**, com modelo previamente obtido e versão fixada (por exemplo, uma integração a avaliar com whisper.cpp). Não foi incluído código, binário nem modelo desse projeto. Uma implementação Windows de ditado nativo só é alternativa se oferecer ditado livre na variante pretendida e funcionar com rede bloqueada. Não escolher automaticamente um reconhecedor COM de terceiros instalado no computador. Um serviço HTTP na máquina, por si só, também não prova processamento offline.

## Critério para ligar um motor real

1. Rever origem, versão, licença, integridade e permissões do motor e dos pesos. Confirmar política sem transferências, subprocessos, telemetria nem rede; não usar ficheiros privados para a avaliação.
2. Implementar `prepare()` para verificar os recursos locais sem os descarregar; implementar `transcribe(pcm16:)` no processo. A API recebe áudio sem nomes de ficheiros nem credenciais. Conter tempo, memória e cancelamento. O contrato não é uma sandbox de componentes nativos.
3. **Apenas após autorização para executar:** em Windows isolado, bloquear a saída para a rede, usar PCM artificial e depois gravações PT-PT autorizadas. Confirmar transcrição, tempo entre fim da fala e texto, exatidão de «separador»/«ficheiro»/«ecrã», silêncio, limite de 30 segundos, cancelamento e ausência de ligações. Um ficheiro de teste só demonstra o resultado nessa configuração; falta testar microfone real e ruído.
4. Não expor a opção como reconhecedor funcional antes desses resultados. Não trocar para pt-BR nem para a nuvem quando algo falhar.
