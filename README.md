# Lumière

Assistente pessoal para Windows, em desenvolvimento. Prioridades: português europeu, privacidade, controlo por voz e modelos locais.

## Estado

A revisão anterior passou a compilação Windows e 4 081 testes automáticos, com uma exclusão. Esta renomeação ainda precisa de regressão completa e QA no Windows. Não há uma distribuição final aprovada. GitHub Actions deve permanecer desativado.

## Documentação

- [Plano de construção](docs/lumiere/plano-construcao.md)
- [Distribuição Windows e QA](docs/lumiere-distribuicao-windows.md)
- [Modelos locais](docs/lumiere-modelos-locais.md)
- [Voz e ditado](docs/lumiere/voz-e-ditado.md)
- [Histórico](docs/lumiere/alteracoes.md)
- [Testes que faltam fazer](docs/lumiere/testes-que-faltam-fazer.md)
- [Renomeação e passos para compilar](docs/lumiere/renomeacao-2026-12-25.md)

## Compilação Windows

Com a toolchain aprovada e num ambiente de QA autorizado:

```powershell
scripts\build-windows.cmd build --build-system native --build-tests
scripts\build-windows.cmd build --build-system native -c release --product LumiereWinApp -Xlinker /SUBSYSTEM:WINDOWS -Xlinker /ENTRY:mainCRTStartup
```

A distribuição Windows usa `scripts/package-windows.ps1` e `Lumiere.exe`; não executar nem instalar a versão no computador pessoal sem autorização.

## Community and safety

- [Contributing](CONTRIBUTING.md)
- [Security policy](SECURITY.md)
- [Privacy](PRIVACY.md)
- [Agent risk warning](AGENT-RISK.md)
- [Asset provenance](ASSET-PROVENANCE.md)

## Licença e atribuição

O Lumière é derivado de [graseeel/Versailles](https://github.com/graseeel/Versailles) e da adaptação Windows [PR #406](https://github.com/graseeel/Versailles/pull/406). O código e os materiais upstream continuam sujeitos à Apache License 2.0 em [LICENSE](LICENSE), com as atribuições em [NOTICE](NOTICE).

As adições e modificações originais do Lumière, criadas por ou para Rui Ferreira, são licenciadas sob a MIT License em [LICENSE-MIT](LICENSE-MIT), apenas na medida dos direitos detidos e da parte original/separável dessas contribuições. Isto não relicencia código Versailles nem código de terceiros, incluindo código upstream integrado posteriormente.

Em ficheiros mistos, as partes upstream permanecem Apache-2.0 e apenas as modificações originais do Lumière são MIT; quem redistribuir tem de cumprir ambas as licenças. A fronteira completa está definida em [LICENSING.md](LICENSING.md). Os créditos não representam a identidade nem o canal de atualizações do Lumière.
