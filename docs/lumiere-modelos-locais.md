# Lumière: modelos locais no Windows (Fase A)

**Proxy e isolamento:** a aplicação recusa pedidos de modelos locais e testes ao catálogo se o processo tiver uma variável de proxy HTTP, HTTPS ou global não vazia (`http_proxy`, `https_proxy` ou `all_proxy`, em qualquer combinação de maiúsculas e minúsculas). Nem `NO_PROXY` anula a recusa. Os valores não são registados nem é alterado o ambiente global. Este controlo não prova a ausência de proxies, túneis, filtros de sistema ou reencaminhamentos configurados por outras vias. Antes de usar dados reais é obrigatório testar numa máquina virtual com **saída para a Internet bloqueada**, tanto para o Lumière como para o motor local. Um nome de modelo ou um endereço de loopback, por si só, não certifica inferência sem rede.

O código já incluía conectores compatíveis com Ollama e LM Studio. Uma preferência por um modelo local, por si só, não excluía os geradores remotos listados na mesma sessão. A nova política de fornecedores separa as duas utilizações.

## Configuração da sessão

Exemplo de `providers.json` para Ollama. Substitui `modelo-instalado` pelo identificador exacto de um modelo já disponível **no teu computador**. Esta configuração do Lumière não instala nem inicia o servidor ou os modelos.

```json
{
  "version": 1,
  "sessionProviderPolicy": "localOnly",
  "providers": [{
    "id": "ollama",
    "type": "openAICompatible",
    "model": "modelo-instalado",
    "baseURL": "http://127.0.0.1:11434/v1",
    "priority": 50,
    "enabled": true,
    "capabilities": ["textInput", "textGeneration", "streamingOutput"],
    "options": {"localServer": "ollama"}
  }]
}
```

Para LM Studio, muda `id` e `options.localServer` para `lmstudio`, usa o modelo local carregado nesse programa e aponta para `http://127.0.0.1:1234/v1` (ou para a porta local que escolheste). Nas Definições do Windows, a instalação começa em «Sem fornecedor», no modo local. Escolhe Ollama ou LM Studio, indica o nome do modelo e guarda. Um ficheiro antigo sem política explícita não ativa a nuvem. O formato de configuração do macOS não muda.

- **Sem alternativa na nuvem:** mesmo que estejam guardados, os fornecedores remotos não entram na sessão, não são preparados e não recebem pedidos se um modelo local falhar. Sem um dos dois fornecedores locais válidos, não há gerador. Uma política desconhecida ou nula é inválida; no Windows, um ficheiro antigo, sem campo de política, passa a modo local. No macOS, mantém o comportamento anterior.
- **Destino:** só são aceites as predefinições assinaladas como Ollama ou LM Studio, sem chave, num endereço de loopback. `localhost` é substituído pelo endereço numérico, e os pedidos ficam limitados ao esquema, endereço e porta escolhidos. A sessão de rede dedicada recusa redireccionamentos; não reutiliza credenciais, cookies, cache ou preparação de ligações. O identificador do modelo não pode ser substituído em cada pedido; os sufixos explícitos `:cloud` e `-cloud` também são recusados.
- **Visão:** a predefinição é texto. Acrescenta `imageInput` às capacidades apenas se o modelo que carregaste aceitar imagens. Isto declara uma capacidade, não a testa; a autorização para captar o ecrã é separada. A voz local tem requisitos próprios, independentes do modelo de texto/visão.
- **Limite:** esta política aplica-se à seleção e ao transporte dos fornecedores da sessão, não a toda a aplicação nem ao processo que escuta na porta. Não atesta os pesos nem impede um servidor local, túnel ou proxy de reenviar dados; para privacidade de ponta a ponta, usa modelos já descarregados e restringe as saídas de rede de ambos os processos. Não uses serviços com nomes locais que redireccionem para processamento remoto. O botão «Testar» dos dois modelos locais no Windows valida o mesmo endereço antes de consultar o catálogo, sem chave, capturas nem redirecionamentos. Uma resposta apenas confirma que o servidor respondeu, não que o modelo tenha sido carregado ou executado. Um teste externo pressupõe uma mudança de modo explicitamente guardada. A interface de linha de comandos tem uma política própria.

## Critérios para a fase de execução (não executados)

Em Windows de teste isolado: internet bloqueada para a aplicação e o motor, modelo já descarregado, confirmar resposta de texto; desligar os motores e verificar falha sem pedidos remotos; testar com um modelo visual e uma imagem de ensaio sem dados pessoais; confirmar que o modelo só de texto não recebe a imagem; verificar comportamento com proxy de sistema e captação de tráfego. Nenhum destes ensaios foi executado na fase estática.
