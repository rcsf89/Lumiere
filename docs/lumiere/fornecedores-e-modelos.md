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

Esta revisão é de código. Não constitui um ensaio da interface, da voz, da visão nem de uma instalação nova.
