# Escolher um modelo no Lumière para Windows

O campo da chave fica vazio quando voltas às definições. Se a interface indicar que há uma chave guardada, deixa-o vazio para a manter. Nunca introduzas uma chave num endereço diferente do fornecedor que a emitiu.

### OpenCode Go ou saldo da API?

Se queres usar a subscrição **OpenCode Go**, escolhe esse plano, não «OpenCode» com saldo da API nem «OpenRouter». Nas definições, a verificação de Go consulta a utilização da subscrição e o catálogo de modelos dessa mesma conta. São duas consultas de leitura, com a mesma chave: não enviam uma mensagem, não abrem o microfone e não recorrem ao saldo alternativo para testar.

Um modelo constar de uma página pública não significa que esteja disponível para a tua chave ou seja compatível com este cliente. Se a escolha for recusada, mantém a chave e escolhe outro identificador permitido. Kimi K3 (kimi-k3) respondeu por escrito na configuração do Rui; isto não é uma garantia para outras contas nem para voz ou visão. A consulta do catálogo não demonstra que o modelo respondeu.

O fornecedor descreve o Go como um plano para agentes de programação, não como garantia de aceitação de todos os pedidos de um assistente de secretária. O Lumière identifica-se pelo próprio nome. Se não quiseres que o fornecedor cobre pedidos para lá dos limites, verifica que a opção **Use balance** está desligada na consola do OpenCode. A aplicação não altera essa definição da conta.

- [Planos, modelos, utilização e limites do OpenCode Go](https://opencode.ai/docs/console/go/)
- [Catálogo público de Go](https://opencode.ai/inference/go/v1/models)

### Ollama e LM Studio

Os modelos locais não vêm incluídos na aplicação. Escolhe um servidor que já tenhas instalado no mesmo Windows e indica o identificador que esse servidor anuncia. No Ollama, um nome sem etiqueta corresponde também à sua entrada literal «:latest»; no LM Studio, usa o identificador exacto. O teste lê o catálogo: não carrega nem descarrega um modelo e não invoca a geração. Um servidor que apenas devolva HTTP 200 já não chega para confirmar o modelo.

A opção de imagens continua separada. A presença de um modelo no catálogo não demonstra que aceite imagens. Se houver um proxy no ambiente do processo, o pedido ao servidor local é recusado; o endereço do proxy não é mostrado. Uma ligação de loopback restringe o destino da aplicação, mas não garante que o próprio servidor nunca encaminhe dados para fora.

### Azure AI Speech (Voz Neural TTS + Ditado STT — Plano F0 gratuito)

Para quem procura uma voz neural menos genérica do que a síntese clássica local SAPI/WinRT **e/ou** reconhecimento de voz sem ocupar disco, o Lumière integra o fornecedor opcional (*opt-in*) **Azure AI Speech**, compatível com o plano gratuito permanente **Free F0** da Microsoft, usando a **mesma chave e a mesma região** para ambos os serviços:

- **Quota mensal gratuita (Free F0):** **500 000 caracteres/mês** de Voz Neural (TTS) + **5 horas/mês** de Reconhecimento de Voz (STT).
- **Catálogo explícito (16 vozes neurais):**
  - **Português de Portugal (`pt-PT`):** `pt-PT-RaquelNeural` (por omissão), `pt-PT-DuarteNeural`, `pt-PT-FernandaNeural`
  - **Inglês — Reino Unido (`en-GB`):** `en-GB-SoniaNeural`, `en-GB-RyanNeural`
  - **Inglês — EUA (`en-US`):** `en-US-AvaMultilingualNeural`, `en-US-AndrewMultilingualNeural`, `en-US-AriaNeural`, `en-US-GuyNeural`
  - **Espanhol — Espanha (`es-ES`):** `es-ES-ElviraNeural`, `es-ES-AlvaroNeural`, `es-ES-AbrilNeural`
  - **Francês — França (`fr-FR`):** `fr-FR-DeniseNeural`, `fr-FR-HenriNeural`, `fr-FR-VivienneMultilingualNeural`, `fr-FR-RemyMultilingualNeural`
- **Configuração e nota prática de região:**
  - Em **Definições → Voz**, activa **Voz Azure Neural** (TTS) e/ou **Ouvir com Azure (STT)** com a mesma região e chave F0 (guardada apenas no **Cofre de Credenciais do Windows**).
  - Caso `westeurope` devolva `locationineligible` ao criar o recurso no Portal Azure, escolhe **`francecentral`** (ou outra região europeia elegível).
- **Regras de segurança e fidelidade:**
  - Exige *opt-in* explícito, região Azure oficial validada (anti-SSRF) e chave de subscrição própria (`Ocp-Apim-Subscription-Key`, nunca exposta em logs ou erros e nunca guardada no repositório Git).
  - Fica desactivado automaticamente em **Modo Local (`.localOnly`)**.
  - Em Português, aceita exclusivamente `pt-PT`; pedidos `pt-BR` ou pares voz/idioma incoerentes são recusados sem *fallback* silencioso.
  - Todo o texto é escapado em XML/SSML antes do envio, com *streaming* directo em PCM 24 kHz mono e preservação da resposta escrita em caso de erro ou limite de quota (HTTP 429).

### Whisper Local Offline (`whisper.cpp`)

Para ditado **100% offline** e sem limites mensais (compatível com Modo Local `.localOnly`), o Lumière permite configurar um modelo Whisper GGML local nas **Definições → Voz → Whisper Local (Offline)**:

- **Sem binários nem pesos no repositório Git:** o utilizador descarrega apenas o motor `whisper.cpp` e o perfil de modelo pretendido para uma pasta local (ex.: `C:\LumiereWhisper`).
- **Três perfis suportados nas Definições:** `ggml-base.bin` (~155 MB), `ggml-small-q5_1.bin` (~195 MB) e `ggml-large-v3-turbo-q5_0.bin` (~560 MB, qualidade excelente em `pt-PT`, `en-GB`, `en-US`, `es-ES` e `fr-FR`, com 0% CPU em repouso).

Para instruções passo a passo (Portal Azure, tabela comparativa de modelos Whisper, CPU vs. GPU e OpenAI/Groq `/audio/transcriptions`), consulta o **[Guia completo de Voz e Ditado](voz-e-ditado.md)**.

Esta revisão é de código. Não constitui um ensaio da interface, da voz, da visão nem de uma instalação nova.
