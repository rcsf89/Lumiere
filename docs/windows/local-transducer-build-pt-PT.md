# Compilação opcional: Parakeet / Fluid Speech Pro no Windows

**Entrega para o outro agente de compilação.** O código está preparado, mas não inclui uma dependência previamente revista nem pesos. A primeira compilação deve ser a normal. Este perfil é separado, não substitui o script normal nem as exigências de segurança e assinatura do instalador.

## Versões de referência

- [Sherpa-onnx v1.12.37](https://github.com/k2-fsa/sherpa-onnx/releases/tag/v1.12.37), [commit 932f9164ec942b0dc7599cc2aa11499b76cf74bd](https://github.com/k2-fsa/sherpa-onnx/commit/932f9164ec942b0dc7599cc2aa11499b76cf74bd). Não assumir que esta versão de referência é a mais segura: rever o código e dependências da compilação efetiva.
- O [CMake desta versão](https://github.com/k2-fsa/sherpa-onnx/blob/932f9164ec942b0dc7599cc2aa11499b76cf74bd/cmake/onnxruntime-win-x64-static.cmake) prevê ONNX Runtime 1.23.2 estático para Windows x64. Para Release com a CRT dinâmica comum ao MSVC (/MD), indica `onnxruntime-win-x64-static_lib-MD-Release-1.23.2.tar.bz2`, SHA-256 `f4596146f3aea7d9c557e466eb55af1cf8bb8e9f2a291ce4c428dd93d0501e33`. Esta é a referência primária do autor, não uma verificação de um arquivo descarregado.
- Nenhum arquivo partilhado de Sherpa/ONNX, pacote Python, download automático de modelos, ou DLL do diretório de um modelo é admissível. Não basta trocar a extensão de uma import library.

## Passos para a compilação delegada (não executados nesta ronda)

1. Preparar Windows x64 isolado, sem rede, e uma toolchain revista (Visual Studio 2022, SDK Windows/C++/WinRT, Swift/MSVC compatíveis, Git e CMake). Usar pastas dedicadas em disco fixo, com nomes ASCII sem espaços. Não reutilizar a árvore de compilação da aplicação normal.
2. Obter por via separada e autorizada a revisão exata de Sherpa e toda a árvore de dependências correspondente. Confirmar o SHA integral do código e o SHA de cada arquivo antes de o extrair para uma área vazia, não partilhada. Rever segurança, licenças (Sherpa Apache-2.0, ORT MIT e dependências transitivas) e a ausência de plugins dinâmicos. Não usar os binários de uma release partilhada que o código original descarregava.
3. Na árvore de Sherpa revista, usar o perfil [sherpa-static-windows.cmake](sherpa-static-windows.cmake). **Todas** as dependências de FetchContent têm de estar previamente fornecidas como fontes locais ou devidamente populadas e verificadas. O perfil não descarrega nem prepara esses arquivos. Exemplo de configuração a adaptar às pastas aprovadas:

```powershell
# Executar só depois de aprovar as dependências completas e desligar a rede.
cmake -S C:\Reviewed\sherpa -B C:\Reviewed\sherpa-build -G "Visual Studio 17 2022" -A x64 -C C:\Lumiere\docs\windows\sherpa-static-windows.cmake -DCMAKE_INSTALL_PREFIX=C:\Reviewed\sherpa-install
cmake --build C:\Reviewed\sherpa-build --config Release --target install
```

Não alterar o perfil para obter uma compilação com bibliotecas partilhadas, GPU ou downloads. Confirmar no cache e nos comandos de link/compile que a configuração efetiva é estática, CPU, Release e /MD. O cabeçalho oficial e os binários têm de pertencer à mesma revisão. Uma diferença de CRT ou de conjunto de símbolos é um bloqueio, não motivo para ignorar erros do linker.

4. Reunir numa pasta de aprovação externa ao projeto **apenas** os elementos necessários: `include/sherpa-onnx/c-api/c-api.h` e restantes cabeçalhos realmente necessários; `lib/sherpa-onnx-c-api.lib` e toda a cadeia de bibliotecas estáticas transitivas (incluindo os `.lib` de ORT); `notices/` com textos de licença e atribuições. Usar a ligação do alvo CMake como inventário de referência, auditando também as diretivas DEFAULTLIB, import objects e dependências transitivas. Não adivinhar uma lista de bibliotecas a partir destes exemplos. O script verifica o inventário fechado, os tamanhos, os digests e a assinatura básica de arquivo COFF; não é um verificador completo de código de terceiros.

5. Criar uma cópia externa do [manifesto de revisão](transducer-review.template.json). O modelo é **propositadamente inválido**. Preencher o commit final aprovado de Lumière, evidência de revisão, de toolchain e de ligação estática / ausência de plugins, nomes de importação PE diretos autorizados (componentes Windows, CRT e Swift de uma compilação de referência, mais os componentes Windows necessários revistos), e todos os ficheiros da pasta com tamanho e SHA-256. Só depois de revisão real, assinalar as duas aprovações booleanas. Fixar separadamente o SHA-256 desse manifesto. Este inventário não aprova a si próprio.

6. Num clone limpo e na imagem isolada, chamar o novo script por caminho absoluto; sem `-Build`, executa apenas a verificação de configuração/media:

```powershell
.\scripts\build-reviewed-transducer-windows.ps1 -Bundle C:\Reviewed\Speech -ReviewedManifest C:\Reviewed\review.json -ExpectedManifestSHA256 <SHA256_APROVADO> -ExpectedCommit <COMMIT_LUMIERE_APROVADO>
```

Só repetir com `-Build` após a verificação e autorização. O script chama `build-windows.cmd` e passa `-Xcxx -DLUMIERE_WITH_REVIEWED_TRANSDUCER=1`, cabeçalhos da pasta revista, cada biblioteca por caminho absoluto e bcrypt; os caminhos e opções não são escolhidos pelo utilizador da aplicação. Mantém abertos os ficheiros aprovados sem partilha de escrita/eliminação. O wrapper valida as importações normais e com carregamento atrasado do PE x64 e imprime o SHA do executável; não inicia nenhum programa de teste, não cria um instalador, não publica nem marca automaticamente a compilação como aprovada. Um ficheiro produzido antes de uma falha de verificação permanece apenas na pasta de compilação isolada e **não pode ser distribuído**.

7. Num passo posterior, separado e autorizado, preparar por via revista os pesos dos modelos e o respetivo catálogo de SHA/tamanhos previsto no código. Só escutar depois de adquirir a opção expressamente, no modo local. Não abrir outro fornecedor se o modelo falhar. Validar o reconhecimento real em português de Portugal, isolamento de rede, rejeição de ficheiros manipulados (todos os grafos e sidecars), ausência de DLLs/plugins e cancelamento. Ver também [restrições locais](local-transducer-pt-PT.md). A versão de referência dos modelos conhece português e não constitui certificação da variante europeia.

## Estado

Nada foi obtido, compilado, instalado, aberto ou testado nesta ronda. Falta a dependência estática completa revista, respetivos valores de integridade e confirmação de ligação no Windows. O outro agente dispõe de um caminho explícito e reproduzível a partir de uma pasta aprovada; não deve preencher o manifesto por tentativa e erro nem relaxar as verificações para fazer passar a compilação.
