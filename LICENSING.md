# Licenciamento do Lumière

Este repositório contém material com mais do que uma licença. A MIT License
aplica-se apenas ao código novo/original do Lumière; não substitui a Apache
License 2.0 do Versailles nem as licenças de terceiros.

## MIT: código novo do Lumière

Salvo indicação expressa em contrário num ficheiro ou acordo separado, a
[MIT License](LICENSE-MIT) cobre as adições e modificações originais criadas
por ou para Rui Ferreira para o Lumière, apenas na medida dos direitos detidos
nessas contribuições e da sua parte original/separável. Exemplos incluem, nas
suas partes originais:

- código novo de segurança, privacidade, âmbito de janela e confirmações;
- integrações novas de voz PT-PT, Azure Speech e modelos/fornecedores locais;
- textos e documentação originais do Lumière;
- testes novos escritos para comportamento novo do Lumière;
- identidade visual e recursos originais do Lumière;
- modificações originais introduzidas em ficheiros herdados, sem que isso
  altere a licença do material herdado presente nesses ficheiros.

A data ou o autor de um commit, por si só, não determinam a licença. O que
conta é a origem do material: código copiado ou adaptado de upstream continua
a ser upstream mesmo quando é integrado num commit posterior do Lumière.

## Apache-2.0: Versailles e base herdada

Continuam sujeitos à [Apache License 2.0](LICENSE), com as atribuições em
[NOTICE](NOTICE):

- o Versailles original (`graseeel/Versailles`);
- a adaptação Windows do PR #406 (`danjour/Versailles:feat/windows-port`),
  cuja base registada neste projeto é
  `8bd9566f19f9fcd37a89172a530d1c38cf81b608`;
- qualquer código Versailles Mac ou Windows integrado seletivamente depois
  dessa base, incluindo as integrações upstream de 24–25 de dezembro de 2026;
- ficheiros, estruturas, textos e recursos herdados, mesmo quando renomeados,
  reformatados ou traduzidos, na medida em que derivem do material upstream.

## Terceiros

Material de terceiros mantém sempre a licença do respetivo titular. Isto
inclui, entre outros, FluidAudio/Parakeet, modelos e pesos referenciados,
sherpa-onnx, ONNX Runtime e qualquer código, recurso ou dependência futura de
terceiros. As atribuições conhecidas estão em [NOTICE](NOTICE). A referência
ao Sotto não transfere código nem direitos desse projeto para o Lumière.

## Ficheiros mistos

Muitos ficheiros contêm simultaneamente código herdado e modificações novas.
Nesses casos:

1. a parte herdada ou adaptada de upstream permanece Apache-2.0;
2. apenas a modificação original do Lumière é MIT;
3. redistribuir o ficheiro ou uma obra derivada exige cumprir ambas as
   licenças, incluindo preservar `LICENSE`, `NOTICE`, avisos de copyright e
   assinalar alterações quando a Apache-2.0 o exige;
4. renomear, mover, reformatar ou traduzir um ficheiro herdado não o torna,
   por si só, um ficheiro MIT.

Para ficheiros novos e integralmente originais do Lumière, recomenda-se o
cabeçalho:

```text
Copyright (c) 2026 Rui Ferreira
SPDX-License-Identifier: MIT
```

Não se deve colocar esse cabeçalho, sem qualificação, num ficheiro misto ou
derivado de upstream.

## Contribuições futuras e marcas

Salvo acordo ou indicação expressa em contrário, contribuições originais
submetidas para o Lumière são licenciadas sob MIT; contribuições copiadas ou
adaptadas de terceiros têm de identificar a origem e manter a licença
original. Nenhuma destas licenças concede direitos sobre nomes, marcas ou
logótipos de Rui Ferreira, do Versailles ou de terceiros, além do uso
permitido pela licença aplicável para descrever a origem do software.

Em caso de dúvida sobre a origem de um excerto, deve tratar-se esse excerto
como material upstream/terceiro até a proveniência ser demonstrada.
