# Renomeacao integral - 25/12/2026

Base: `2dd9b49d3120b7d450191c1d09147016403b799b` (compilacao e 4 081 testes reportados antes desta mudanca). A identidade do produto passa a ser Lumière; nomes tecnicos ASCII usam `Lumiere` / `lumiere` / `LUMIERE`.

- Modulos Swift, diretorios, suites, erros, simbolos C/C++, cabecalhos, classes de janela, CLI e nome do app foram renomeados em conjunto. O executavel de desenvolvimento e `LumiereWinApp.exe`; o instalador continua a distribuir `Lumiere.exe`. CLI: `lumiere-win`; MCP: `lumiere-mcp`.
- Namespaces, chaves de preferencias, bundle IDs, servicos, logs e constantes de configuracao usam a identidade nova. Nao copiar preferencias antigas ou credenciais de outro produto; chaves anteriormente com o nome antigo podem regressar aos valores predefinidos. As credenciais Windows ja guardadas em `dev.lumiere.secrets` e as pastas ja identificadas como Lumiere permanecem inalteradas. Confirmar a persistencia ao atualizar uma instalacao QA.
- Canais herdados de release e relay referenciam apenas `rcsf89/Lumiere`, sem ativar GitHub Actions, publicar release, ou permitir instalacao automatica sem as verificacoes exigidas. Nao se presume um relay implantado ou uma release disponivel.
- A estrela dourada 07 do Windows foi mantida; recursos Mac/SVG e metadados do instalador foram alinhados, sem usar o logotipo original. O ficheiro binario DS_Store foi regenerado com os pacotes fixados no projeto, e nao por substituicao bruta de bytes.
- A licenca, NOTICE, atribuicao do projeto de origem e referencias de proveniencia necessarias nos relatorios historicos permanecem intactos. Os nomes de executaveis e suites nesses relatos descrevem a compilacao anterior, nao a nova.

## Compilar e validar (outro modelo)

1. Atualizar a copia de trabalho para a revisao desta renomeacao. Nao misturar artefactos `.build` anteriores; usar uma pasta de compilacao nova. Os nomes de todos os imports, targets e filtros de testes mudaram.
2. `scripts\build-windows.cmd build --build-system native --build-tests`
3. Testar `LumiereCoreTests`, `LumierePlatformTests`, `LumiereProvidersTests`, `LumiereRuntimeTests` e `LumiereWindowsTests`; documentar qualquer exclusao. Testar especialmente variantes da palavra de ativacao, nomes das janelas, paths, preferencias e mutex de instancia. Confirmar a regressao anteriormente excluida.
4. Compilar `--product LumiereWinApp`, preparar o instalador com `scripts/package-windows.ps1` e confirmar que o ficheiro distribuido e `Lumiere.exe`. Validar a interface, audio e voz PT-PT na configuracao autorizada. A dependencia estatica Sherpa e pesos continuam pendentes de aprovacao/revisao; nao ativar fallback silencioso.
5. Confirmar que os recursos do instalador, os logs, as mensagens, o binario e a interface da aplicacao nao identificam a marca anterior. A licenca e atribuicao legal devem continuar presentes.

Nao foi compilada nem executada a aplicacao nesta ronda; as contagens do relatorio anterior nao validam a renomeacao. Nenhum dado pessoal, instalacao existente ou chave do utilizador foi alterado.

## Verificacao efetuada

- SwiftPM `dump-package`, com o wrapper Windows do projeto, reconhece o pacote Lumiere e todos os targets e produtos Windows renomeados; nao foi compilado o produto. A invocacao Swift direta sem inicializar MSVC nao tinha stdlib.h; o wrapper resolveu a configuracao.
- Inventario: 1 467 ficheiros da base, mais este relatorio; nenhum caminho com a marca anterior. Nenhuma ocorrencia nos modulos de codigo, testes, scripts, recursos, relay, ferramentas, benchmarks ou workflow. As excecoes sao NOTICE, creditos do README e documentos de proveniencia/historico.
- LICENSE, NOTICE e AppIcon.ico Windows comparados byte a byte com a copia original. JSONL de 262 entradas validado. Recursos DS_Store e ICNS reabertos nos leitores de formato.
- Fechar qualquer instancia QA anterior antes da proxima instalacao: o mutex e nomes de classes mudaram.
