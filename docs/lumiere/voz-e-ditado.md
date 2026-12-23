# Voz e Ditado no Lumière (`Lumiere.exe`)

Este guia explica como configurar e utilizar as capacidades de voz no **Lumière** para Windows, tanto para ouvir respostas lidas em voz alta como para ditar pedidos por microfone.

---

## 1. Como funciona a voz na Lumière

Na Lumière, a voz divide-se em duas capacidades independentes:

| Capacidade | O que faz | Exemplos na Lumière |
| --- | --- | --- |
| **Falar (TTS — *Text-to-Speech*)** | A Lumière lê as respostas em voz alta. | Vozes locais do Windows (WinRT/SAPI `pt-PT`) ou **Azure AI Speech Neural** (opcional). |
| **Ouvir (STT — *Speech-to-Text* / Ditado)** | Tu falas ao microfone e a Lumière transcreve o teu pedido para texto. | **Azure AI Speech (STT)**, **Whisper Local Offline (`whisper.cpp`)**, ou um fornecedor compatível com **OpenAI (`/audio/transcriptions`)**. |

### Regra estrita de Português Europeu (`pt-PT`)

- Em português, a Lumière aceita **exclusivamente `pt-PT`**.
- **Nunca existe *fallback* silencioso para `pt-BR`** nem troca automática para outro idioma ou fornecedor sem escolha explícita do utilizador.
- Ter um fornecedor de texto configurado (por exemplo, OpenCode Go, Ollama ou outro) **não** activa automaticamente voz nem envia áudio sem autorização explícita nas **Definições → Voz**.
- Se a síntese de voz falhar ou atingir um limite de quota, **a resposta escrita permanece sempre visível** na cápsula da Lumière.

---

## 2. Opção 1 — Azure AI Speech (Plano Gratuito F0)

> **Recomendado para começar sem ocupar espaço em disco.**

O escalão gratuito permanente **Free F0** da Microsoft Azure AI Speech inclui todos os meses, sem custo e usando a **mesma chave e a mesma região**:

- **500 000 caracteres/mês** de **Voz Neural (TTS)**;
- **5 horas/mês** de **Reconhecimento de Voz (STT)**.

### Idiomas e catálogo de 16 vozes neurais

A Lumière expõe um catálogo explícito de **16 vozes neurais** distribuídas por 5 idiomas:

| Idioma | Vozes neurais disponíveis |
| --- | --- |
| **Português de Portugal (`pt-PT`)** | `pt-PT-RaquelNeural` *(por omissão)*, `pt-PT-DuarteNeural`, `pt-PT-FernandaNeural` |
| **Inglês — Reino Unido (`en-GB`)** | `en-GB-SoniaNeural`, `en-GB-RyanNeural` |
| **Inglês — EUA (`en-US`)** | `en-US-AvaMultilingualNeural`, `en-US-AndrewMultilingualNeural`, `en-US-AriaNeural`, `en-US-GuyNeural` |
| **Espanhol — Espanha (`es-ES`)** | `es-ES-ElviraNeural`, `es-ES-AlvaroNeural`, `es-ES-AbrilNeural` |
| **Francês — França (`fr-FR`)** | `fr-FR-DeniseNeural`, `fr-FR-HenriNeural`, `fr-FR-VivienneMultilingualNeural`, `fr-FR-RemyMultilingualNeural` |

Pedidos em `pt-BR` ou combinações incoerentes entre voz e idioma são recusados pela Lumière sem *fallback* silencioso.

### Como criar o recurso no Portal Azure

1. Abre a página oficial de criação do serviço de Voz no Portal Azure:
   [https://portal.azure.com/#create/Microsoft.CognitiveServicesSpeechServices](https://portal.azure.com/#create/Microsoft.CognitiveServicesSpeechServices)
2. Inicia sessão com a tua conta Microsoft/Azure e selecciona a tua **Subscrição** e um **Grupo de recursos** (podes criar um novo, ex.: `rg-lumiere-voz`).
3. Em **Região**, escolhe uma região europeia próxima.
   - **Nota prática:** caso `westeurope` devolva o erro `locationineligible` (indisponibilidade temporária do escalão F0 nessa região), escolhe **`francecentral`** (ou outra região europeia elegível, como `northeurope` ou `swedencentral`).
4. Em **Escalão de preços**, selecciona **Free F0** (1 recurso gratuito por subscrição).
5. Clica em **Rever + criar** e depois em **Criar**.
6. Quando o recurso estiver pronto, abre-o e vai a **Gestão de Recursos → Chaves e ponto final** (*Keys and Endpoint*). Copia:
   - **CHAVE 1** (ou CHAVE 2);
   - **Localização/Região** (o identificador técnico em minúsculas, ex.: `francecentral`).

### Como configurar nas Definições da Lumière

1. Abre o **Lumière** (`Lumiere.exe`) e acede a **Definições → Voz**.
2. **Para a Lumière falar (TTS):**
   - Activa **Voz Azure Neural**.
   - Introduz a **Região** exactamente como aparece no Portal Azure (ex.: `francecentral`).
   - Cola a tua **Chave F0** no campo da chave. A chave é guardada **apenas no Cofre de Credenciais do Windows** (o campo aparece vazio quando voltas a abrir as definições; deixa-o vazio se já indicar chave guardada).
   - Escolhe a **Voz neural** pretendida (por exemplo, `pt-PT-RaquelNeural` ou `pt-PT-DuarteNeural`).
3. **Para falares para a Lumière (STT):**
   - Na mesma secção, activa **Ouvir com Azure (STT)**.
   - A Lumière reutiliza automaticamente a **mesma chave e a mesma região** configuradas acima — não precisas de criar um segundo recurso.
4. Guarda as definições.

### Privacidade e segurança (Azure AI Speech)

- **Modo Local (`.localOnly`):** quando o Modo Local está activo na Lumière, tanto o TTS como o STT da Azure ficam **desactivados automaticamente** — nenhum áudio nem texto é enviado para a nuvem.
- **Segredos protegidos:** a chave nunca é escrita em ficheiros de configuração de texto simples, nunca é exposta em logs ou mensagens de erro e **nunca deve ser guardada no repositório Git**.
- **Validação de destino e SSML:** a região é validada contra regiões oficiais da Azure (protecção anti-SSRF) e todo o texto enviado para TTS é escapado em XML/SSML antes da transmissão.

---

## 3. Opção 2 — Whisper Local Offline (`whisper.cpp`)

> **100% offline, privado e sem limites mensais.**

A Lumière suporta transcrição local através do motor **Whisper (`whisper.cpp`)** a correr directamente no teu PC Windows, sem enviar áudio para qualquer servidor externo.

**Importante sobre o repositório:** **nenhum binário nem modelo pesado é incluído no repositório Git** da Lumière. O utilizador descarrega apenas o motor oficial e o modelo GGML que preferir, mantendo o controlo total sobre o espaço ocupado em disco.

### Comparação dos 3 perfis disponíveis nas Definições

| Perfil de modelo | Espaço em disco | Memória RAM (em uso) | Desempenho típico em CPU | Qualidade de transcrição |
| --- | --- | --- | --- | --- |
| **`ggml-base.bin`** | ~155 MB | ~300–400 MB | Muito rápido em CPU | Razoável em `pt-PT` (ideal para máquinas com poucos recursos). |
| **`ggml-small-q5_1.bin`** | ~195 MB | ~450–600 MB | Rápido em CPU | Boa qualidade em `pt-PT` (equilíbrio leve entre tamanho e precisão). |
| **`ggml-large-v3-turbo-q5_0.bin`** | ~560 MB | ~700 MB–1 GB | ~0,5–1,5 s por frase num CPU moderno multi-core (0% CPU em repouso) | Excelente qualidade em `pt-PT`, `en-GB`, `en-US`, `es-ES` e `fr-FR`. |

### Impacto real no PC em funcionamento

- **0% de CPU em repouso:** enquanto não estás a ditar, o motor Whisper não consome processador em segundo plano.
- **Pico curto apenas no fim da frase:** o processamento ocorre apenas numa rajada breve quando terminas de falar, libertando o CPU logo após devolver a transcrição.
- **CPU vs. GPU:**
  - **Build CPU:** é a opção mais leve em disco, não requer drivers gráficos específicos e funciona em qualquer PC Windows x64.
  - **Build GPU (CUDA / Vulkan):** oferece transcrições ainda mais rápidas, mas traz DLLs e dependências significativamente maiores em disco.

### Onde obter os ficheiros oficiais

1. **Motor `whisper.cpp` (binários oficiais para Windows):**
   [https://github.com/ggml-org/whisper.cpp/releases](https://github.com/ggml-org/whisper.cpp/releases)
2. **Modelos GGML oficiais (`.bin`):**
   [https://huggingface.co/ggerganov/whisper.cpp/tree/main](https://huggingface.co/ggerganov/whisper.cpp/tree/main)

Descarrega apenas o ficheiro `.bin` correspondente ao perfil escolhido (`ggml-base.bin`, `ggml-small-q5_1.bin` ou `ggml-large-v3-turbo-q5_0.bin`).

### Como configurar nas Definições da Lumière

1. Cria uma pasta local no teu PC, por exemplo:
   `C:\LumiereWhisper`
2. Coloca dentro dessa pasta o ficheiro `.bin` do modelo escolhido (e os ficheiros do motor `whisper.cpp`, conforme a instalação local).
3. Abre o **Lumière** (`Lumiere.exe`) e vai a **Definições → Voz → Whisper Local (Offline)**.
4. Selecciona o **perfil do modelo** correspondente ao ficheiro descarregado (`ggml-base.bin`, `ggml-small-q5_1.bin` ou `ggml-large-v3-turbo-q5_0.bin`).
5. Indica a **pasta local** onde colocaste o ficheiro `.bin` (ex.: `C:\LumiereWhisper`).
6. Guarda as definições.

O Whisper Local funciona integralmente offline, incluindo quando o **Modo Local (`.localOnly`)** está activado.

---

## 4. Opção 3 — Fornecedor compatível com OpenAI (`/audio/transcriptions`)

Se já utilizas uma chave de API de um fornecedor compatível com o *endpoint* padrão `/audio/transcriptions`, podes usá-lo para o ditado por voz:

- **OpenAI:** modelos como `whisper-1` ou `gpt-4o-mini-transcribe`;
- **Groq:** modelos como `whisper-large-v3-turbo`.

### Como activar

1. Abre **Definições** no Lumière e confirma que o teu fornecedor e a respectiva chave (guardada no Cofre de Credenciais do Windows) estão configurados.
2. Em **Definições → Voz**, activa explicitamente **Reconhecimento de voz** e indica o modelo de transcrição suportado pelo teu fornecedor.
3. Guarda as definições.

Tal como a Azure AI Speech, esta opção exige *opt-in* explícito e fica **desactivada automaticamente em Modo Local (`.localOnly`)**.

---

## 5. Qual opção escolher?

| Necessidade | Opção recomendada |
| --- | --- |
| Quero voz neural natural em `pt-PT` **e** ditado sem ocupar disco nem pagar | **Azure AI Speech (Free F0)** — 500 000 caracteres/mês TTS + 5 horas/mês STT. |
| Quero ditado **100% offline**, privado e sem quotas mensais | **Whisper Local Offline (`whisper.cpp`)** — `ggml-large-v3-turbo-q5_0.bin` para máxima qualidade ou `ggml-small-q5_1.bin` para menor consumo. |
| Já tenho conta OpenAI ou Groq e quero usar a mesma API para ditado | **Fornecedor compatível com OpenAI (`/audio/transcriptions`)**. |

### Documentação relacionada

- [Fornecedores e modelos](fornecedores-e-modelos.md)
- [Voz local SAPI `pt-PT`](voz-sapi-pt-pt.md)
- [Voz offline `pt-PT`](voz-offline-pt-pt.md)
- [Aprovação do candidato Whisper](voz-whisper-aprovacao.md)

---

*Documentação elaborada por **Antigravity (Google Gemini)**.*
