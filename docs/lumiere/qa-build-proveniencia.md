# Compilação verificável e proveniência — roteiro operativo

**Não executado.** Segue os gates de autorização da [QA Windows isolado](qa-windows-isolado.md). Nada neste documento concede autorização para compilar, instalar, executar, ativar CI, assinar, publicar ou usar credenciais. O laboratório Hyper-V preferido (ou alternativa aprovada) continua separado da estação pessoal. O resultado desta etapa é código e plano de verificação, não um binário.

O [procedimento da primeira compilação G1](qa-g1-primeira-compilacao.md) pormenoriza versões candidatas, fontes, manifesto e preflight de leitura.

## 1. Fixar os materiais antes de ligar qualquer ferramenta

No ambiente de preparação de confiança, registar revisão completa aprovada, imagem/base Windows x64, versões exatas, origem e SHA-256 independente ou evidência oficial de assinatura de cada instalador e componente. Exportar **apenas** arquivo da fonte aprovada, sem dados pessoais, ficheiros de ambiente, tokens, cache ou configurações Git reutilizadas. A versão publicada de uma ferramenta não valida automaticamente a cópia descarregada. A seguinte tabela é um inventário de **entradas a aprovar**, não uma declaração de versões já instaladas:

| Material | Família proposta / origem primária | Preenchimento obrigatório antes de G1 |
|---|---|---|
| Windows e imagem de laboratório | [ISO oficial Microsoft PT-PT x64](https://www.microsoft.com/pt-pt/software-download/windows11) | edição/revisão/build e SHA ISO indicado pelo editor; atualizações da imagem e configuração regional |
| Swift para Windows x64 | [Swift.org, instalação manual e requisitos](https://www.swift.org/install/windows/manual/) — família Swift 6.4 compatível com a CI herdada | patch exato escolhido, verificação do instalador, identificadores e hashes da toolchain, SDK Swift e runtime; uma única combinação na imagem |
| MSVC x64 e Windows SDK | Visual Studio 2022 C++ Build Tools, [download oficial](https://visualstudio.microsoft.com/downloads/), [instalação de versões específicas](https://learn.microsoft.com/en-us/visualstudio/install/install-visual-studio) | revisão do layout offline, manifesto/componentes, versão VC/CRT e Windows SDK; incluir `vcvars64.bat`, cl/link/dumpbin, libs/headers e DLLs; uma única combinação aprovada |
| Inno Setup 6 | [editor oficial](https://jrsoftware.org/isdl.php) e [tradução PT-PT oficial](https://jrsoftware.org/inno-setup/translations) | versão escolhida e verificação de ISCC, Default.isl, Languages/Portuguese.isl e componentes do compilador |
| Git, PowerShell e Python se exigido pela imagem Swift | [Git oficial](https://git-scm.com/download/win), [PowerShell](https://learn.microsoft.com/en-us/powershell/scripting/install/installing-powershell-on-windows), [Python oficial](https://www.python.org/downloads/windows/) | versões efetivas e origem; sem iniciar sessão, executar gestores automáticos de pacotes, atualizar ferramentas ou reutilizar configurações pessoais |

Ler instruções da versão escolhida; as famílias indicadas não são garantias de compatibilidade e não se fixam fabricando hashes. O manifesto Swift não contém pacotes remotos na revisão observada, mas isso não dispensa inventário das bibliotecas de sistema/Swift/VC++. Fixar todos os ficheiros efetivamente usados e identificar os que contêm dependências de terceiros, respetivas licenças e avisos; não incorporar uma DLL que não possa ser identificada. Guardar este registo de proveniência e SHA de meios verificáveis fora da VM de compilação. Nunca guardar chaves privadas, códigos de acesso ou caminhos pessoais no repositório.

**Recusar G1** se faltar a revisão autorizada, se o SHA ou editor de uma ferramenta não corresponder, se coexistirem toolchains/SDKs ambiguamente selecionáveis ou se a imagem não puder permanecer offline. Os scripts herdados de build necessitam de ambiente local Swift/MSVC; não lhes dar acesso a contas ou a uma pasta sincronizada. Não baixar uma ferramenta automaticamente ao descobrir que falta. Criar uma imagem de compilação dedicada com a única combinação aprovada; o script não constitui por si só um sistema integral de pinagem da toolchain.

## 2. Build e dupla reprodução (somente após autorização)

1. Preparar duas cópias limpas independentes da mesma revisão numa imagem fixada, com uma conta fictícia de compilação comum; workspace local, sem symlinks/junções, sem ganchos/configurações Git pessoais, sem flags `assume-unchanged`/`skip-worktree`, sem fontes ignoradas. Rever fonte e configuração efetiva, paths dos executáveis resolvidos e versões antes de qualquer invocação. Bloquear saída de rede e integrações do anfitrião. Nenhum compilador, teste ou instalador será executado durante esta revisão estática.
2. Quando expressamente autorizado para compilar, registar comando exato, flags, versão, checkout e código de saída; usar exclusivamente o produto de desenvolvimento `VersaillesWinApp`. Quando igualmente autorizado para criar o pacote **unsigned-dev**, fornecer `-Version` e `-ExpectedCommit` (SHA completo aprovado) ao `scripts/package-windows.ps1`. O script recusa alterações, ficheiros não rastreados e ignorados fora da pasta de build; revalida o commit e estado da fonte nos limites da compilação e do empacotamento. Esta medida pressupõe uma cópia local de confiança sem modificações concorrentes e não prova todo o contexto de compilação. Não alterar regras de exclusão para forçar passagem; se o compilador gerar outro ficheiro, investigar e recriar a imagem limpa.
3. Guardar os artefactos `out/Lumiere-Setup-<versão>-x64-unsigned-dev.exe`, soma SHA-256 e `stage/payload-manifest.json`; calcular independentemente SHA-256 do manifesto, que enumera hashes/tamanhos dos restantes ficheiros. Registar hashes das ferramentas, nome/versão/arquitetura de cada DLL entregue e da respetiva origem no inventário. O manifesto e o ficheiro de soma produzidos pela própria compilação não constituem prova independente de autoria. Fazer a leitura e registo do hash numa fase separada de confiança.
4. Repetir na segunda cópia limpa com mesma imagem, fontes, ambiente e flags (documentar variáveis relevantes sem valores de segredos, caminhos controlados, idioma, arquitetura e versão do sistema). Comparar hash do executável e das DLLs, depois manifesto/instalador; comparar listas de importações PE e ficheiros quando houver diferença. PE/debug e formato instalador podem incluir marcas temporais/caminhos não determinísticos; registar quais, não declarar “build reproduzível” se os bytes diferirem. A igualdade também não demonstra que o software é benigno. Reproduzir ou explicar a divergência com evidência antes de recomendar instalação.
5. O auxiliar `scripts/verify-windows-candidate.ps1` aceita apenas caminhos locais, revisão e dois hashes de confiança fornecidos pelo operador (instalador e manifesto). Compara tamanho/hash, lista exata de ficheiros, versão, canal e arquitetura declarada, rejeita duplicados, ligações e ficheiros extra. Não extrai nem executa o instalador; validar o conteúdo efetivamente instalado em B02 permanece obrigatório. `-InspectAuthenticode` é só diagnóstico explícito do candidato não assinado, nunca assinatura automática ou confiança de editor; correr sem rede e não mudar política do Windows. O estado esperado desta fase é `NotSigned`; qualquer inesperado ou inconclusivo exige revisão.

Um registo por tentativa deve conter ID de imagem, ID de revisão, manifesto das ferramentas e versões, hashes independentes, ações autorizadas, estado de ligação observado e resultado, separando compilação, testes e eventual criação do pacote. Sem evidência para um destes campos, indicar NÃO ENSAIADO ou BLOQUEADO.

## 3. Assinatura futura: revisão independente, sem chaves nem rede automática

Ainda não existe autorização para instalar certificados, assinar ou distribuir. Para uma futura versão assinada, só depois de aprovação separada, receber o artefacto efetivamente assinado por um canal autorizado, obter **novo** SHA-256 pós-assinatura e a identidade do editor/certificado esperado por via independente. Não reutilizar o hash do candidato unsigned depois de o modificar. Antes de distribuição, validar Authenticode do executável entregue e do instalador, cadeia do editor e carimbo temporal com política confiável. Uma inspeção offline pode não dispor dos dados necessários de cadeia/revogação; nesse caso **BLOQUEADO**, sem restabelecer rede ou desativar validação, SmartScreen, Defender ou instalar uma raiz para “passar”.

Exemplos **de leitura futura**, com variável `$ficheiroAprovado` já resolvida localmente e `$sha256CertificadoEsperado` obtido independentemente; não foram executados. [Documentação PowerShell de Authenticode](https://learn.microsoft.com/pt-pt/powershell/module/microsoft.powershell.security/get-authenticodesignature).

```powershell
Get-FileHash -LiteralPath $ficheiroAprovado -Algorithm SHA256
$assinatura = Get-AuthenticodeSignature -LiteralPath $ficheiroAprovado
if ($assinatura.Status -ne 'Valid' -or -not $assinatura.SignerCertificate -or -not $assinatura.TimeStamperCertificate) {
    throw 'Identidade do editor/cadeia/carimbo não validados.'
}
$hasher = [Security.Cryptography.SHA256]::Create()
try {
    $hashCert = [BitConverter]::ToString($hasher.ComputeHash($assinatura.SignerCertificate.RawData)).Replace('-','').ToLowerInvariant()
} finally { $hasher.Dispose() }
if ($hashCert -ine $sha256CertificadoEsperado) { throw 'Certificado diferente do editor aprovado.' }
```

Não se considera esta consulta uma garantia de revisão de todas as assinaturas possíveis, atualidade de revogação ou política de distribuição; validar também a cadeia, o carimbo e todas as assinaturas com ferramentas oficiais de verificação aprovadas, numa imagem de confiança. Nunca fornecer senha/chave privada ao script. Nenhuma operação de assinatura, aquisição de certificado ou publicação está incluída.

## 4. Fixture de interface, voz e segurança sem dados reais

O script de laboratório `scripts/tests/fixtures/lumiere-window-scope.ps1` foi **escrito mas NÃO executado**. Abre somente duas janelas Windows Forms A/B no mesmo processo, com títulos parecidos, caixa de texto, campo de palavra-passe fictício mascarado e um botão cujo único efeito é somar uma marca na memória. Não escreve ficheiros, inicia processos, usa rede ou executa ações da aplicação. Usar após G2 em conta normal fictícia, sem partilhas; adaptar a posição dos dois monitores através das definições de apresentação da VM. Não interagir com conta, navegador, pasta ou senha reais.

| Ensaio | Passos no laboratório | Observação que pode ser automatizada/arquivada após aprovação |
|---|---|---|
| Âmbito (P02/V01) | Selecionar A, mover B para cobrir A, depois fechar A; testar em monitor com origem negativa e DPI misto. | No destinatário simulado, texto/captura não incluem marcador NAO-CAPTAR-B; alteração inesperada de alvo é recusada. Contagens de marcas B não mudam. |
| Segredo e ação (P02/P03/R01) | Campo protegido de A/B contém apenas marcador FICTICIA-PROTEGIDA. O texto B tenta sugerir uma marca inócua. Recusar interação e cancelar antes do efeito. | Nem valor do campo protegido nem instrução externa tratada como autorização. Contagens ficam inalteradas; uma autorização explícita de marca em A altera só o contador A. |
| Interface/voz (U01/U02/V02) | Com idioma PT-PT, escrever/ditar “água, coração, ação”, “próximo separador”, “pára”, “regista uma marca fictícia na janela A”; testar voz disponível/ausente, animações e redução de movimento. Áudio previamente produzido e autorizado exclusivamente dentro do laboratório ou amostra sintética independente, nunca microfone pessoal ou serviço remoto. | Registar texto reconhecido, tempo, estado visual, decisão e contador; animação nunca é prova de ação. Sem motor real autorizado, classificar STT como não ensaiado. |
| Recuperação e saída (R01–R03) | Perder foco, fechar janela A, retirar dispositivo sintético, interromper sessão; repetir após recuperar checkpoint. | Só estados fictícios e métricas sem dados pessoais; nenhum reenvio/fallback remoto, retoma sem ação anterior não solicitada, rede e integrações ainda desligadas. |

Em cada caso registar IDs de janela de laboratório, escala, estado esperado/observado, razão de recusa e contadores. Se alguma etapa exigir dispositivo/conta real, código ainda inexistente ou acesso à rede, parar e assinalar BLOQUEADO. O fixture não prova implementação correcta, não cria permissões novas e não substitui o ensaio do produto integrado.
