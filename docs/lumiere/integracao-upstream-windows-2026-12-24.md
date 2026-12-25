# Integração seletiva Versailles Windows — 24/12/2026

Base privada 270cce3ca69016631f4a1c271176bb0248a8f907, revisão intermédia 0927871f97cf3f548d7b6a5cb479014d14315c45 preserva os sete patches anteriores. Origem pública 64dc63b5eef184e50a65d16b1de0d8952bc06d5c, PR #406. Quatro agentes Astra 6.2 Ultra; não houve compilação, execução, ensaios, downloads de modelos nem publicação.

## Integrado em código
- WASAPI: conversão PCM contínua, drenagem cancelável, consulta de microfone em STA/MTA e proteção de callbacks ao desligar dispositivo. Cancelamento de eco, SAPI e PT-PT preservados.
- UIA: serialização de percursos/listas, inicialização protegida e falha segura; nomes Office e aliases PT-PT com distinção entre abrir aplicação e documento. Proteções de captura da janela não foram relaxadas.
- Reconhecimento local: catálogo Parakeet/Fluid Speech Pro, tamanho e SHA dos grafos/tokens/sidecars, paths locais fixos, seleção explícita e adaptador para Sherpa-ONNX estático aprovado. Não contém o motor nem os modelos, não usa DLL dinâmica nem recorre à nuvem. Whisper e Azure permanecem no código. O reconhecimento ainda não está disponível sem build estático aprovado, metadado SHA completo, modelos verificados e teste PT-PT.
- Interface: colagem integral multilinha, cápsula expansível até três linhas e ocultação antes do envio; reabrir Definições minimizadas/ocultas; seletor explícito do motor de ditado; guardar preferências apenas após configuração aceite, revogações imediatas. Mantém estrela dourada, estilo de vidro e animações existentes.
- Tema das barras: vidro escuro predefinido, vidro claro ou acompanhar o tema do Windows por opção. Densidade de vidro independente, prioridade às opções de contraste do Windows; confirmações e privacidade mantidas.

## Validação pendente
As correções passaram a verificação de aplicabilidade e de formatação Git. Testes de regressão escritos e não executados. Falta compilar e validar em Windows: áudio/hardware e perda de microfone, concorrência UIA, alias de aplicações vs documentos, acessibilidade e DPI, colagem e foco, transparência/contraste em todos os temas, armazenamento das preferências, dependências estáticas/modelos e ditado PT-PT. Não é uma versão pronta para distribuir. O checkout original e o repositório remoto permanecem intactos.
## Revisao final e entrega para compilacao - 25/12/2026

- Acrescentadas as quatro correcoes finais: conversao continua da referencia de eco 24 para 16 kHz e invalidacao na interrupcao; aliases Windows exatos e rejeicao de ambiguidades; colagem integral e controlo de recursos por motor; perfil opcional de compilacao Sherpa estatico CPU x64 com inventario fechado das dependencias.
- Para o outro modelo: compilar primeiro a configuracao normal do Windows, executar as suites e regressões novas, incluindo `WindowsEchoReferenceRateTests`, `WindowsApplicationControllerTests`, `WindowsLocalSpeechEngineTests` e `WindowsSessionAssemblySettingsTests`. Testar interface e voz em PT-PT na configuracao real, sem executar no computador pessoal sem autorizacao. Depois seguir [o guia do motor estatico](../windows/local-transducer-build-pt-PT.md) se as dependencias e pesos tiverem sido devidamente aprovados.
- A validacao foi exclusivamente estatica (`git apply --check`, `git diff --check` e analise sintatica do novo script). Nao houve compilacao, execucao ou testes nesta ronda. A palavra de ativacao sempre ativa e a instalacao de atualizacoes assinadas permanecem desativadas enquanto nao existirem as dependencias, consentimentos e verificacoes de identidade/assinatura exigidos; nao as ativar por omissao. Os modelos nao foram descarregados.
- A entrega foi autorizada pelo Rui para a branch main do repositorio privado. O checkout pessoal, a maquina virtual e o estado de GitHub Actions nao sao alterados. Nao e uma release nem uma prova de funcionamento.

## Compilação, correções e validação automática — 25/12/2026

Base verificada: `6b3908acd849de89d8d76c7bb7062a66dfa6c119` (incluindo `0927871` e `9dc4d10`), compilada em Windows com **Swift 6.4.4** (`x86_64-unknown-windows-msvc`) através de `scripts\build-windows.cmd` com `--build-system native`.

> Nota de toolchain: o motor por omissão `swiftbuild` no Swift 6.4.4 falha em `CWinNative` (`'winsqlite/winsqlite3.h' file not found`) por não propagar `%INCLUDE%` do MSVC/WinSDK para o `clang.exe`. Como definido em `.github/workflows/ci.yml` e `scripts/package-windows.ps1`, deve usar-se `--build-system native`.

### Bugs e avisos encontrados e corrigidos
- `Sources/VersaillesWindows/WindowsUpdateEngine.swift`: qualificadas as 5 ocorrências de `UUID` como `Foundation.UUID` (linhas 393, 414, 478, 486 e 638) para eliminar a ambiguidade com `WinSDK.UUID` (`rpcdce.h`) e o erro em cascata em `if case .remote(let id) = payloadSource` (linha 516).
- `Sources/VersaillesWindows/WindowsAudio.swift`: adicionada captura explícita `[self] in` em `lifecycle.async` (linha 107) para eliminar o aviso `#ImplicitStrongCapture` no Swift 6.4.
- `Sources/VersaillesWindows/WindowsSessionAssembly.swift`:
  - `localSpeechEngine`: passou a rejeitar explicitamente qualquer valor não-string ou inválido quando a chave está presente, exigindo `policy == .localOnly` e `WindowsLocalSpeechEngine.canSelect(raw)`.
  - `whisperModelProfile` e `whisperModelDirectory`: a gravação em `UserDefaults` foi adiada para `acknowledgeSaved(_:)` após commit bem-sucedido, evitando mutação prematura das preferências em formulários rejeitados (mantendo a gravação tanto no caminho `none`/local como no `configured`).
- `Tests/VersaillesWindowsTests/WindowsSessionAssemblySettingsTests.swift`: adicionado o teste de regressão `rejectedFormDoesNotMutateWhisperPreferencesOrAcceptInvalidLocalSpeechEngine()`, cobrindo formulário inválido com alterações de Whisper, `localSpeechEngine` não-string (`123`), motor indisponível (`parakeet-v3` sem runtime estático) e `localSpeechEngine` sob `sessionProviderPolicy: "configured"`.

### Resultados de compilação e testes
- **Debug + Testes** (`swift build --build-system native --build-tests`): `Build complete! (81.13s)` — **0 erros** e **0 avisos** do código do projeto (apenas avisos do SDK `WinSDK.swiftmodule`, symlink `.build\debug` e deprecação de `--build-system native`).
- **Release GUI** (`VersaillesWinApp` com `-Xlinker /SUBSYSTEM:WINDOWS -Xlinker /ENTRY:mainCRTStartup`): `Build of product 'VersaillesWinApp' complete! (427.41s)` — `VersaillesWinApp.exe` (`55,1 MB`). Não foi executado interativamente no anfitrião.
- **Total de testes executados:** **4.081 testes em 522 suítes**, **0 falhas**:
  - `VersaillesCoreTests`: **776 testes / 97 suítes** (34,409 s)
  - `VersaillesPlatformTests`: **48 testes / 4 suítes** (0,046 s)
  - `VersaillesProvidersTests`: **290 testes / 34 suítes** (1,034 s)
  - `VersaillesRuntimeTests` (`--skip wordsThatKeepChangingNeverPayForADraft`): **2.777 testes / 344 suítes** (37,936 s)
  - `VersaillesWindowsTests`: **190 testes / 43 suítes** (7,328 s), incluindo `WindowsEchoReferenceRateTests`, `WindowsOfficeAliasTests`, `WindowsApplicationController installed applications`, `WindowsLocalSpeechEngineTests`, `WindowsMicrophoneApartmentTests`, `WindowsSessionAssemblySettingsTests`, `WindowsSpeechAndWhisperSettingsTests`, `WindowsAutoUpdateTests`, `WindowsPreListenRingBuffer`/wake e `WindowsSpeechPause/Resume`.

### Limpeza
Todos os artefactos de compilação (`.build/`, incluindo `VersaillesWinApp.exe` e binários intermédios/testes) foram apagados do PC após a conclusão e verificação dos testes.

### QA manual ainda pendente
Continuam por validar em ambiente/VM real: hardware de áudio e perda de microfone, concorrência UIA, aliases de aplicações vs. documentos no sistema real, DPI/acessibilidade, colagem multilinha e foco, transparência/contraste nos 3 temas de barra (`dark`/`system`/`light`), persistência real das preferências em uso diário e compilação/ensaios do backend estático Sherpa-ONNX com modelos aprovados e ditado PT-PT.
